import Foundation

public struct DebugHTTPRequest: Equatable {
    public var method: String
    public var path: String
    public var headers: [String: String]
    public var body: Data

    public init(method: String, path: String, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.headers = headers
        self.body = body
    }
}

public struct DebugHTTPResponse {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public func serialized() -> Data {
        var text = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        for (name, value) in headers {
            text += "\(name): \(value)\r\n"
        }
        text += "\r\n"
        var data = Data(text.utf8)
        data.append(body)
        return data
    }

    private static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 404: return "Not Found"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        default: return "Error"
        }
    }
}

public enum DebugHTTPParse: Equatable {
    case incomplete
    case ready(DebugHTTPRequest)
    case invalid
}

/// HTTP/1.1 for `POST /ingest/<sessionId>` and the CORS preflight.
public enum DebugHTTP {
    public static let maxBodyBytes = 1024 * 1024

    public static let allowHeaders = [
        "Content-Type",
        "Authorization",
        "Accept",
        "Origin",
        "X-Requested-With",
        "X-Debug-Session-Id",
        "X-Debug-Hypothesis-Id",
        "X-Debug-Session",
        "traceparent",
        "tracestate",
        "baggage"
    ].joined(separator: ", ")

    public static func parse(_ buffer: Data) -> DebugHTTPParse {
        let marker = Data([0x0D, 0x0A, 0x0D, 0x0A])
        guard let range = buffer.range(of: marker) else {
            if buffer.count > 16 * 1024 { return .invalid }
            return .incomplete
        }
        let headerData = buffer.subdata(in: buffer.startIndex..<range.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return .invalid }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .invalid }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return .invalid }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let bodyStart = range.upperBound
        let available = buffer.count - bodyStart
        if method == "POST" {
            guard let lengthText = headers["content-length"], let length = Int(lengthText), length >= 0 else {
                let request = DebugHTTPRequest(method: method, path: path, headers: headers, body: Data())
                return .ready(request)
            }
            if length > maxBodyBytes {
                let request = DebugHTTPRequest(method: method, path: path, headers: headers, body: Data())
                return .ready(request)
            }
            if available < length { return .incomplete }
            let body = buffer.subdata(in: bodyStart..<(bodyStart + length))
            return .ready(DebugHTTPRequest(method: method, path: path, headers: headers, body: body))
        }
        return .ready(DebugHTTPRequest(method: method, path: path, headers: headers, body: Data()))
    }

    public static func handle(_ request: DebugHTTPRequest, store: DebugLogStore) -> DebugHTTPResponse {
        let requestedHeaders = request.headers["access-control-request-headers"]
        let allow = (requestedHeaders?.isEmpty == false) ? requestedHeaders! : allowHeaders
        if request.method == "OPTIONS" {
            return DebugHTTPResponse(status: 204, headers: cors(allow: allow), body: Data())
        }
        guard request.method == "POST" else {
            return json(status: 404, allow: allow, object: ["ok": false, "error": "not_found"])
        }
        guard let sessionID = sessionID(from: request.path) else {
            return json(status: 404, allow: allow, object: ["ok": false, "error": "not_found"])
        }
        if request.headers["content-length"] == nil {
            return json(status: 411, allow: allow, object: ["ok": false, "error": "length_required"])
        }
        if let length = Int(request.headers["content-length"] ?? ""), length > maxBodyBytes {
            return json(status: 413, allow: allow, object: ["ok": false, "error": "too_large"])
        }
        do {
            let accepted = try store.ingest(sessionID: sessionID, body: request.body)
            return json(status: 200, allow: allow, object: ["ok": true, "accepted": accepted])
        } catch let error as DebugLogError {
            switch error {
            case .eventTooLarge, .bodyTooLarge:
                return json(status: 413, allow: allow, object: ["ok": false, "error": "too_large"])
            case .invalidSessionID, .emptyBody, .invalidJSON:
                return json(status: 400, allow: allow, object: ["ok": false, "error": "bad_request"])
            case .sessionNotFound:
                return json(status: 404, allow: allow, object: ["ok": false, "error": "not_found"])
            }
        } catch {
            return json(status: 400, allow: allow, object: ["ok": false, "error": "bad_request"])
        }
    }

    public static func sessionID(from path: String) -> String? {
        let pathOnly = path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? path
        let parts = pathOnly.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard parts.count == 2, parts[0] == "ingest" else { return nil }
        guard DebugLogStore.isValidSessionID(parts[1]) else { return nil }
        return parts[1]
    }

    private static func cors(allow: String) -> [(String, String)] {
        [
            ("Access-Control-Allow-Origin", "*"),
            ("Access-Control-Allow-Methods", "POST, OPTIONS"),
            ("Access-Control-Allow-Headers", allow),
            ("Access-Control-Allow-Private-Network", "true"),
            ("Access-Control-Max-Age", "86400"),
            ("Content-Length", "0"),
            ("Connection", "close")
        ]
    }

    private static func json(status: Int, allow: String, object: [String: Any]) -> DebugHTTPResponse {
        let body = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        var headers = cors(allow: allow).filter { $0.0 != "Content-Length" }
        headers.append(("Content-Type", "application/json; charset=utf-8"))
        headers.append(("Content-Length", String(body.count)))
        return DebugHTTPResponse(status: status, headers: headers, body: body)
    }
}
