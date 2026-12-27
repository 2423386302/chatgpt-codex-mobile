import Foundation

enum JSONValue: Codable, Equatable {
    case object([String: JSONValue]), array([JSONValue]), string(String), number(Double), bool(Bool), null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    subscript(_ key: String) -> JSONValue {
        guard case .object(let value) = self else { return .null }
        return value[key] ?? .null
    }
    var string: String? { if case .string(let value) = self { return value }; return nil }
    var array: [JSONValue] { if case .array(let value) = self { return value }; return [] }
    var bool: Bool { if case .bool(let value) = self { return value }; return false }
    var int64: Int64? {
        guard case .number(let value) = self, value.isFinite,
              value >= 0, value <= 9_007_199_254_740_991,
              value.rounded(.towardZero) == value else { return nil }
        return Int64(value)
    }
    var object: [String: JSONValue] { if case .object(let value) = self { return value }; return [:] }
}

struct HostProfile: Identifiable, Codable, Hashable {
    let id: UUID
    let origin: String
    var name: String
    let deviceID: String
    // Public certificate fingerprint only. Existing profiles decode with nil
    // and keep their original keychain account and system trust policy.
    let certificatePin: String?
    var gateway: GatewayOrigin? { GatewayOrigin(rootInput: origin, certificatePin: certificatePin) }
    var keychainAccount: String {
        origin + "|" + deviceID + (certificatePin.map { "|" + $0 } ?? "")
    }
}

struct RemoteThread: Identifiable, Equatable {
    let id: String
    let title: String
    let preview: String
    let cwd: String
    let updatedAt: Date?
    let running: Bool

    init?(_ value: JSONValue) {
        guard let id = value["id"].string, !id.isEmpty else { return nil }
        self.id = id
        preview = value["preview"].string ?? ""
        title = value["name"].string ?? value["title"].string ?? (preview.isEmpty ? "未命名会话" : String(preview.prefix(72)))
        cwd = value["cwd"].string ?? ""
        let seconds = value["updatedAt"].int64 ?? value["createdAt"].int64
        updatedAt = seconds.map { Date(timeIntervalSince1970: Double($0 > 10_000_000_000 ? $0 / 1000 : $0)) }
        let state = value["status"]["type"].string ?? value["status"].string ?? ""
        running = state == "active" || state == "running" || state == "inProgress"
    }
}

struct ChatEntry: Identifiable, Equatable {
    enum Kind: Equatable { case user, assistant, command, files, tool, notice }
    let id: String
    let turnID: String
    var kind: Kind
    var title: String
    var text: String
    var detail: String
    var status: String

    init(id: String, turnID: String, kind: Kind, title: String, text: String, detail: String = "", status: String = "") {
        self.id = id; self.turnID = turnID; self.kind = kind
        self.title = title; self.text = text; self.detail = detail; self.status = status
    }

    init?(_ item: JSONValue, turnID: String) {
        guard let id = item["id"].string, let type = item["type"].string else { return nil }
        self.id = id; self.turnID = turnID
        detail = ""; status = item["status"].string ?? ""
        switch type {
        case "userMessage":
            kind = .user; title = "你"
            text = item["content"].array.compactMap { content -> String? in
                switch content["type"].string {
                case "text", "inputText": return content["text"].string
                case "image", "inputImage", "localImage": return "[图片附件]"
                case "mention": return content["name"].string.map { "@" + $0 }
                default: return nil
                }
            }.joined(separator: "\n")
        case "agentMessage":
            kind = .assistant; title = "Codex"; text = item["text"].string ?? ""
        case "commandExecution":
            kind = .command; title = "命令执行"; text = item["command"].string ?? "命令"
            detail = String((item["aggregatedOutput"].string ?? "").suffix(30_000))
        case "fileChange":
            kind = .files; title = "文件变更"
            text = item["changes"].array.map { change in
                let kind = change["kind"]["type"].string ?? change["kind"].string ?? "update"
                return "\(kind) · \(change["path"].string ?? "文件")"
            }.joined(separator: "\n")
            detail = String(item["changes"].array.compactMap { $0["diff"].string }.joined(separator: "\n\n").prefix(30_000))
        case "mcpToolCall":
            kind = .tool; title = "工具调用"; text = [item["server"].string, item["tool"].string].compactMap { $0 }.joined(separator: " / ")
        case "webSearch":
            kind = .tool; title = "网页搜索"; text = item["query"].string ?? "搜索"
        case "plan":
            kind = .notice; title = "计划"; text = item["text"].string ?? ""
        case "collabAgentToolCall":
            kind = .tool; title = "协作任务"; text = item["tool"].string ?? "子任务"
        case "imageGeneration":
            kind = .tool; title = "图片生成"; text = item["status"].string ?? "处理图片"
        default:
            // Reasoning, raw model responses and unknown records are intentionally never rendered.
            return nil
        }
    }
}

struct PendingRequest: Identifiable, Equatable {
    let id: String
    let method: String
    let params: JSONValue
    var threadID: String? { params["threadId"].string ?? params["thread_id"].string }
    var isQuestion: Bool { method == "item/tool/requestUserInput" }
    var isApproval: Bool {
        method == "item/commandExecution/requestApproval" || method == "item/fileChange/requestApproval"
    }
    var title: String { isQuestion ? "Codex 需要你的回答" : (method.contains("fileChange") ? "确认文件变更" : "确认执行命令") }
    init?(_ value: JSONValue) {
        guard let id = value["id"].string, let method = value["method"].string else { return nil }
        self.id = id; self.method = method; params = value["params"]
    }
}

struct RemoteError: LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? { message }
}

struct RemoteAttachment: Identifiable, Equatable {
    let id: String
    let name: String
    let mime: String
    let kind: String
    init?(_ value: JSONValue) {
        guard let id = value["id"].string else { return nil }
        self.id = id; name = value["name"].string ?? "附件"
        mime = value["mime"].string ?? "application/octet-stream"; kind = value["kind"].string ?? "text"
    }
}

struct RemoteFileEntry: Identifiable {
    let path: String
    let name: String
    let isDirectory: Bool
    let size: Int64
    var id: String { path }
    init?(_ value: JSONValue) {
        guard let path = value["path"].string, let name = value["name"].string else { return nil }
        self.path = path; self.name = name
        isDirectory = value["type"].string == "directory"; size = value["size"].int64 ?? 0
    }
}
