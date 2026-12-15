import Foundation

/// Text the user copies from the panel and hands to an assistant.
public enum LogHandoff {
    public static func text(session: DebugSession, port: UInt16, serviceRunning: Bool) -> String {
        let base = "http://127.0.0.1:\(port)"
        let url = "\(base)/ingest/\(session.id)"
        let binary = "/Applications/个人工具.app/Contents/MacOS/PersonalTools"
        let running = serviceRunning
            ? "日志服务正在运行，只监听 127.0.0.1:\(port)。"
            : "日志服务当前没有运行。文件追加仍然可以写入 incoming；合并进正式日志需要先在工具面板里启动服务。"
        return """
        个人工具日志接入（本机，不经过外网）
        \(running)
        不要把密钥、令牌或隐私正文写进日志。

        HTTP：POST \(url)
        请求体可以是一个 JSON 对象，或 application/x-ndjson（一行一个 JSON）。
        字段：hypothesisId、location、message、data、timestamp。
        服务会补上 seq（接收顺序）和 receivedAt（接收时间）。
        浏览器跨域预检 OPTIONS 已放行，调试请求头可以带 Content-Type、X-Debug-Session-Id。

        正式日志：\(session.logPath)
        追加文件：\(session.incomingPath)
        不能发本机 HTTP 时，往追加文件写一行 JSON，末尾要有换行。没写完的最后一行会留在文件里，不会被吃掉。
        单条最大 64KB。单个会话日志超过 5MB 后，旧内容转到同目录的 log.ndjson.1。

        浏览器或调试代码示例：
        fetch("\(url)", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            hypothesisId: "H1",
            location: "App.swift:10",
            message: "checkpoint",
            data: { ok: true },
            timestamp: Date.now()
          })
        }).catch(() => {});

        只能写文件时（Python）：
        python3 -c 'import json,time; p="\(session.incomingPath)"; open(p,"a",encoding="utf-8").write(json.dumps({"hypothesisId":"H1","location":"app.py:1","message":"checkpoint","data":{},"timestamp":int(time.time()*1000)},ensure_ascii=False)+"\\n")'

        助手自己读取，不用用户粘贴：
        "\(binary)" log list
        "\(binary)" log show \(session.id)
        "\(binary)" log show \(session.id) --hypothesis H1
        "\(binary)" log show \(session.id) --query checkpoint
        "\(binary)" log clear \(session.id)

        也可以用应用里的 personal-tools-log，参数相同，例如：
        "/Applications/个人工具.app/Contents/Resources/personal-tools-log" show \(session.id)
        """
    }
}
