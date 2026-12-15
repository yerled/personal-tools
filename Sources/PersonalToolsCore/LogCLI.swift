import Foundation

/// Commands an assistant can run on the user's Mac to read debug sessions
/// without the user copying files by hand.
public enum LogCLI {
    public struct Result: Equatable {
        public var status: Int32
        public var stdout: String
        public var stderr: String

        public init(status: Int32, stdout: String, stderr: String) {
            self.status = status
            self.stdout = stdout
            self.stderr = stderr
        }
    }

    public static func run(arguments: [String], root: URL) -> Int32 {
        let result = invoke(arguments: arguments, root: root)
        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        return result.status
    }

    public static func invoke(arguments: [String], root: URL) -> Result {
        let words = Array(arguments)
        let command = words.first == "log" ? Array(words.dropFirst()) : words
        guard let first = command.first else {
            return Result(status: 2, stdout: "", stderr: helpText())
        }
        let store: DebugLogStore
        do {
            store = try DebugLogStore(root: root)
        } catch {
            return Result(status: 1, stdout: "", stderr: "打不开日志目录 \(root.path)\n")
        }
        switch first {
        case "help", "-h", "--help":
            return Result(status: 0, stdout: helpText(), stderr: "")
        case "list":
            return list(store)
        case "show":
            return show(Array(command.dropFirst()), store: store)
        case "clear":
            return clear(Array(command.dropFirst()), store: store)
        default:
            return Result(status: 2, stdout: "", stderr: helpText())
        }
    }

    public static func helpText() -> String {
        """
        用法：
          PersonalTools log list
          PersonalTools log show [会话号] [--query 关键词] [--hypothesis H1]
          PersonalTools log clear [会话号]

        日志目录：\(DebugLogLocation.defaultRootPath)
        只读本机文件，不需要把日志贴出来。

        """
    }

    private static func list(_ store: DebugLogStore) -> Result {
        let snapshot = store.index()
        var lines = ["ROOT\t\(store.root.path)"]
        lines.append("CURRENT\t\(snapshot.currentSessionID ?? "-")")
        for session in snapshot.sessions {
            let rotated = store.rotatedLogPath(for: session) ?? "-"
            lines.append(
                ["SESSION", session.id, session.createdAt, session.logPath, session.incomingPath, rotated, session.name]
                    .joined(separator: "\t")
            )
        }
        return Result(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
    }

    private static func show(_ args: [String], store: DebugLogStore) -> Result {
        var sessionID: String?
        var query: String?
        var hypothesis: String?
        var index = 0
        while index < args.count {
            let word = args[index]
            if word == "--query" || word == "--hypothesis" || word == "--hypothesisId" {
                let value = index + 1 < args.count ? args[index + 1] : ""
                if word == "--query" {
                    query = value
                } else {
                    hypothesis = value
                }
                index += 2
                continue
            }
            if sessionID == nil, !word.hasPrefix("-") {
                sessionID = word
            }
            index += 1
        }
        let resolved = sessionID ?? store.currentSession()?.id
        guard let resolved else {
            return Result(status: 1, stdout: "", stderr: "没有会话。先在工具面板里新建一个。\n")
        }
        do {
            let lines = try store.readLines(sessionID: resolved, query: query, hypothesisID: hypothesis)
            if lines.isEmpty {
                return Result(status: 0, stdout: "", stderr: "")
            }
            return Result(status: 0, stdout: lines.joined(separator: "\n") + "\n", stderr: "")
        } catch DebugLogError.sessionNotFound {
            return Result(status: 1, stdout: "", stderr: "没有这个会话：\(resolved)\n")
        } catch {
            return Result(status: 1, stdout: "", stderr: "读日志失败：\(resolved)\n")
        }
    }

    private static func clear(_ args: [String], store: DebugLogStore) -> Result {
        let sessionID = args.first { !$0.hasPrefix("-") } ?? store.currentSession()?.id
        guard let sessionID else {
            return Result(status: 1, stdout: "", stderr: "没有会话。\n")
        }
        do {
            try store.clear(sessionID: sessionID)
            return Result(status: 0, stdout: "CLEARED\t\(sessionID)\n", stderr: "")
        } catch DebugLogError.sessionNotFound {
            return Result(status: 1, stdout: "", stderr: "没有这个会话：\(sessionID)\n")
        } catch {
            return Result(status: 1, stdout: "", stderr: "清空失败：\(sessionID)\n")
        }
    }
}
