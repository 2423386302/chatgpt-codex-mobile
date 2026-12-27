import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var hosts: [HostProfile] = []
    @Published private(set) var currentHost: HostProfile?
    @Published private(set) var threads: [RemoteThread] = []
    @Published private(set) var entries: [ChatEntry] = []
    @Published private(set) var requests: [PendingRequest] = []
    @Published private(set) var loadingThreads = false
    @Published private(set) var loadingHistory = false
    @Published private(set) var working = false
    @Published private(set) var connected = false
    @Published private(set) var connectionNote = "未连接"
    @Published private(set) var threadCursor: String?
    @Published private(set) var historyCursor: String?
    @Published private(set) var activeThreadID: String?
    @Published private(set) var activeTurnID: String?
    @Published private(set) var controlledThreads: Set<String> = []
    @Published var errorMessage: String?
    @Published private(set) var hostReachability: [UUID: Bool] = [:]

    private var api: RemoteAPI?
    private var pollTask: Task<Void, Never>?
    private var cursor: Int64 = 0
    private var replayDraining = true
    private var epoch = UUID()
    private var conversationEpoch = UUID()
    private var foreground = true
    private var snapshotItemIDs: Set<String> = []
    private var needsHistoryRefresh = false
    private var drafts: [String: String] = [:]
    private let storageKey = "chatgpt-remote.hosts.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([HostProfile].self, from: data) {
            hosts = saved.filter { $0.gateway != nil }
        }
    }

    func pair(address: String, code: String, deviceName: String, certificatePin: String? = nil) async throws {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let origin = GatewayOrigin(rootInput: input, certificatePin: certificatePin) else {
            throw RemoteError(code: "INVALID_ORIGIN", message: "请输入完整 HTTPS 地址，只包含主机与端口，不要包含路径、查询参数或登录信息。")
        }
        let pairingCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pairingCode.isEmpty, !deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RemoteError(code: "PAIRING_INPUT", message: "请填写电脑端配对码和设备名称。")
        }
        guard !hosts.contains(where: { $0.origin == origin.canonical }) else {
            throw RemoteError(code: "HOST_EXISTS", message: "这台电脑已经添加。如凭据已失效，请先删除该记录再配对。")
        }
        let client = RemoteAPI(origin: origin)
        defer { client.cancel() }
        let reply = try await client.request(["v1", "pair"], method: "POST", body: .object([
            "code": .string(pairingCode), "deviceName": .string(deviceName)
        ]))
        guard let token = reply["token"].string, !token.isEmpty,
              let deviceID = reply["deviceId"].string, !deviceID.isEmpty else {
            throw RemoteError(code: "PAIRING_RESPONSE", message: "电脑返回的配对响应不完整。")
        }
        let profile = HostProfile(id: UUID(), origin: origin.canonical,
                                  name: reply["name"].string ?? origin.rootURL.host ?? "我的电脑", deviceID: deviceID,
                                  certificatePin: origin.certificatePin)
        try KeychainStore.save(token, account: profile.keychainAccount)
        hosts.append(profile)
        saveHosts()
    }

    func connect(_ profile: HostProfile) async {
        if currentHost?.id == profile.id, api != nil {
            await refreshThreads()
            startPolling()
            return
        }
        disconnect()
        currentHost = profile
        guard let origin = profile.gateway else { return }
        do {
            api = RemoteAPI(origin: origin, token: try KeychainStore.read(account: profile.keychainAccount))
            connectionNote = "正在连接电脑…"
            await refreshThreads()
            startPolling()
        } catch { report(error); connectionNote = "需要重新配对" }
    }

    func disconnect() {
        epoch = UUID(); conversationEpoch = UUID()
        pollTask?.cancel(); pollTask = nil
        api?.cancel(); api = nil
        currentHost = nil; connected = false; cursor = 0; replayDraining = true; drafts = [:]
        threads = []; entries = []; requests = []
        activeThreadID = nil; activeTurnID = nil; controlledThreads = []
        threadCursor = nil; historyCursor = nil
        loadingThreads = false; loadingHistory = false; working = false
        snapshotItemIDs = []; needsHistoryRefresh = false
        connectionNote = "未连接"
    }

    func setForeground(_ isForeground: Bool) {
        foreground = isForeground
        if foreground { startPolling() }
        else { pollTask?.cancel(); pollTask = nil; connected = false; connectionNote = "后台暂停 · 返回后重连" }
    }

    func refreshThreads(more: Bool = false) async {
        guard let api, !loadingThreads else { return }
        let expected = epoch
        loadingThreads = true
        defer { if expected == epoch { loadingThreads = false } }
        do {
            var query: [String: String] = [:]
            if more, let threadCursor { query["cursor"] = threadCursor }
            let reply = try await api.request(["v1", "threads"], query: query)
            guard expected == epoch else { return }
            let page = reply["data"].array.compactMap(RemoteThread.init)
            if more {
                let existing = Set(threads.map(\.id))
                threads.append(contentsOf: page.filter { !existing.contains($0.id) })
            } else { threads = page }
            threadCursor = reply["nextCursor"].string
            connected = true; connectionNote = "已连接 · 本地 Codex"
        } catch { if expected == epoch, !isCancellation(error) { connected = false; report(error) } }
    }

    func openThread(_ threadID: String) async {
        conversationEpoch = UUID()
        activeThreadID = threadID; activeTurnID = nil
        entries = []; historyCursor = nil; loadingHistory = false
        snapshotItemIDs = []; needsHistoryRefresh = false
        await loadHistory()
    }

    func closeThread(_ threadID: String) {
        guard activeThreadID == threadID else { return }
        conversationEpoch = UUID(); activeThreadID = nil; activeTurnID = nil
        entries = []; historyCursor = nil; loadingHistory = false
        snapshotItemIDs = []; needsHistoryRefresh = false
    }

    func loadHistory(more: Bool = false) async {
        guard let api, let threadID = activeThreadID, !loadingHistory else { return }
        let expected = epoch; let conversation = conversationEpoch
        loadingHistory = true
        defer { if expected == epoch, conversation == conversationEpoch { loadingHistory = false } }
        do {
            var query: [String: String] = [:]
            if more, let historyCursor { query["cursor"] = historyCursor }
            let reply = try await api.request(["v1", "threads", threadID, "history"], query: query)
            guard expected == epoch, conversation == conversationEpoch else { return }
            // The host returns newest turns first. Reverse only turns, never the items within a turn.
            let turns = Array(reply["data"].array.reversed())
            let page = turns.flatMap { turn -> [ChatEntry] in
                guard let id = turn["id"].string else { return [] }
                return turn["items"].array.compactMap { value -> ChatEntry? in
                    guard var entry = ChatEntry(value, turnID: id) else { return nil }
                    if entry.status.isEmpty { entry.status = turn["status"].string ?? "" }
                    return entry
                }
            }
            snapshotItemIDs.formUnion(page.map(\.id))
            if more {
                let existing = Set(entries.map(\.id))
                entries.insert(contentsOf: page.filter { !existing.contains($0.id) }, at: 0)
            } else {
                // Keep live deltas already received while a history request was in flight.
                let existing = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                var reconciled = page.map { entry -> ChatEntry in
                    if entry.status == "inProgress", let live = existing[entry.id], live.kind == .assistant,
                       live.status != "completed", live.text.count > entry.text.count { return live }
                    return entry
                }
                let returned = Set(reconciled.map(\.id))
                reconciled.append(contentsOf: entries.filter { !returned.contains($0.id) })
                entries = reconciled
                if let running = turns.last(where: { $0["status"].string == "inProgress" })?["id"].string {
                    activeTurnID = running
                } else if let current = activeTurnID,
                          turns.contains(where: { $0["id"].string == current && ["completed", "interrupted", "failed"].contains($0["status"].string ?? "") }) {
                    activeTurnID = nil
                }
            }
            historyCursor = reply["nextCursor"].string
        } catch { if expected == epoch, conversation == conversationEpoch, !isCancellation(error) { report(error) } }
    }

    func takeControl() async {
        guard let api, let threadID = activeThreadID, !working else { return }
        let expected = epoch; let conversation = conversationEpoch
        working = true
        defer { if expected == epoch { working = false } }
        do {
            _ = try await api.request(["v1", "threads", threadID, "resume"], method: "POST", body: .object([:]))
            guard expected == epoch, conversation == conversationEpoch else { return }
            controlledThreads.insert(threadID)
            await loadHistory()
        } catch { if expected == epoch, !isCancellation(error) { handleThreadOperationError(error, threadID: threadID) } }
    }

    func send(_ text: String, attachments: [String] = [], selectedModel: String? = nil) async -> Bool {
        guard let api, let threadID = activeThreadID, controlledThreads.contains(threadID), !working, activeTurnID == nil else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return false }
        let expected = epoch; let conversation = conversationEpoch
        working = true
        defer { if expected == epoch { working = false } }
        do {
            var body: [String: JSONValue] = ["text": .string(trimmed)]
            if !attachments.isEmpty { body["attachments"] = .array(attachments.map(JSONValue.string)) }
            if let selectedModel, !selectedModel.isEmpty { body["model"] = .string(selectedModel) }
            let reply = try await api.request(["v1", "threads", threadID, "turns"], method: "POST", body: .object(body))
            guard expected == epoch, conversation == conversationEpoch else { return false }
            let turn = reply["turn"]
            activeTurnID = turn["id"].string
            // Events own the message IDs. Refresh recovers a user message if the bridge emitted it before the response.
            await loadHistory()
            return true
        } catch { if expected == epoch, !isCancellation(error) { handleThreadOperationError(error, threadID: threadID) }; return false }
    }

    func interrupt() async {
        guard let api, let threadID = activeThreadID, let turnID = activeTurnID,
              controlledThreads.contains(threadID), !working else { return }
        let expected = epoch
        working = true
        defer { if expected == epoch { working = false } }
        do {
            _ = try await api.request(["v1", "threads", threadID, "interrupt"], method: "POST", body: .object(["turnId": .string(turnID)]))
            // Do not pretend the process has stopped until its completion event/history confirms it.
            if expected == epoch { await loadHistory() }
        } catch { if expected == epoch, !isCancellation(error) { handleThreadOperationError(error, threadID: threadID) } }
    }

    func answer(_ request: PendingRequest, result: JSONValue) async throws {
        guard let api, requests.contains(where: { $0.id == request.id }) else {
            throw RemoteError(code: "STALE_REQUEST", message: "这个请求已经失效，请等待列表刷新。")
        }
        let expected = epoch
        _ = try await api.request(["v1", "requests", request.id], method: "POST", body: .object(["result": result]))
        guard expected == epoch else { return }
        requests.removeAll { $0.id == request.id }
    }

    func remove(_ host: HostProfile, revoke: Bool) async throws {
        if revoke {
            guard let origin = host.gateway else { return }
            let client = RemoteAPI(origin: origin, token: try KeychainStore.read(account: host.keychainAccount))
            defer { client.cancel() }
            _ = try await client.request(["v1", "devices", "self"], method: "DELETE")
        }
        try KeychainStore.delete(account: host.keychainAccount)
        if currentHost?.id == host.id { disconnect() }
        hosts.removeAll { $0.id == host.id }; saveHosts()
    }

    func draft(for threadID: String) -> String { drafts[threadID] ?? "" }
    func saveDraft(_ text: String, threadID: String) { drafts[threadID] = text }

    func gatewayRequest(_ path: [String], method: String = "GET", query: [String: String] = [:], body: JSONValue? = nil) async throws -> JSONValue {
        guard let api else { throw RemoteError(code: "NOT_CONNECTED", message: "请先连接一台电脑。") }
        let expected = epoch
        let result = try await api.request(path, method: method, query: query, body: body)
        guard expected == epoch else { throw CancellationError() }
        return result
    }

    func createThread(cwd: String, model: String) async throws -> RemoteThread {
        var body: [String: JSONValue] = [:]
        if !cwd.isEmpty { body["cwd"] = .string(cwd) }
        if !model.isEmpty { body["model"] = .string(model) }
        let result = try await gatewayRequest(["v1", "threads"], method: "POST", body: .object(body))
        guard let thread = RemoteThread(result["thread"]) else { throw RemoteError(code: "INVALID_RESPONSE", message: "新建会话响应无效。") }
        controlledThreads.insert(thread.id)
        threads.removeAll { $0.id == thread.id }; threads.insert(thread, at: 0)
        return thread
    }

    func uploadAttachment(data: Data, name: String, mime: String) async throws -> RemoteAttachment {
        let limit = mime.hasPrefix("image/") ? 8 * 1024 * 1024 : 64 * 1024
        guard !data.isEmpty, data.count <= limit else { throw RemoteError(code: "ATTACHMENT_SIZE", message: "附件过大或为空：图片最多 8 MB，文本最多 64 KB。") }
        let result = try await gatewayRequest(["v1", "attachments"], method: "POST", body: .object([
            "name": .string(name), "mime": .string(mime), "base64": .string(data.base64EncodedString())
        ]))
        guard let value = RemoteAttachment(result) else { throw RemoteError(code: "INVALID_RESPONSE", message: "附件上传响应无效。") }
        return value
    }

    func downloadFile(path: String, name: String) async throws -> URL {
        guard let api else { throw RemoteError(code: "NOT_CONNECTED", message: "请先连接电脑。") }
        let expected = epoch
        let data = try await api.downloadFile(path: path)
        guard expected == epoch else { throw CancellationError() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RemoteShare-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let filename = (name as NSString).lastPathComponent
        let url = directory.appendingPathComponent(filename.isEmpty ? "download" : filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    func probeHosts() async {
        guard foreground else { return }
        let profiles = hosts
        await withTaskGroup(of: (UUID, Bool).self) { group in
            for host in profiles {
                group.addTask {
                    guard let origin = host.gateway else { return (host.id, false) }
                    let client = RemoteAPI(origin: origin, timeout: 5)
                    defer { client.cancel() }
                    do { _ = try await client.request(["health"]); return (host.id, true) }
                    catch { return (host.id, false) }
                }
            }
            for await (id, reachable) in group { if hosts.contains(where: { $0.id == id }) { hostReachability[id] = reachable } }
        }
    }

    private func saveHosts() {
        if let data = try? JSONEncoder().encode(hosts) { UserDefaults.standard.set(data, forKey: storageKey) }
    }

    private func startPolling() {
        guard foreground, api != nil, pollTask == nil else { return }
        let expected = epoch
        pollTask = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled {
                guard let self, self.epoch == expected, self.foreground else { return }
                let succeeded = await self.pollOnce(expected: expected)
                if Task.isCancelled { return }
                failures = succeeded ? 0 : min(failures + 1, 5)
                let delay = succeeded ? 1.0 : min(15.0, Double(1 << failures))
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) } catch { return }
            }
        }
    }

    private func pollOnce(expected: UUID) async -> Bool {
        guard let api else { return false }
        do {
            let replaying = replayDraining || cursor == 0
            let reply = try await api.request(["v1", "events"], query: ["after": String(cursor)])
            guard expected == epoch, !Task.isCancelled else { return false }
            for event in reply["events"].array { apply(event, notify: !replaying) }
            if let value = reply["cursor"].int64 { cursor = value }
            let oldRequests = Set(requests.map(\.id))
            requests = reply["requests"].array.compactMap(PendingRequest.init)
            if !replaying {
                for request in requests where !oldRequests.contains(request.id) {
                    RemoteAlerts.post(request.isQuestion ? "input" : "approval")
                }
            }
            if replaying && reply["events"].array.count < 200 { replayDraining = false }
            connected = true; connectionNote = "已连接 · 本地 Codex"
            if needsHistoryRefresh, !loadingHistory {
                needsHistoryRefresh = false
                await loadHistory()
            }
            return true
        } catch {
            guard expected == epoch, !isCancellation(error) else { return false }
            connected = false
            if let remote = error as? RemoteError, ["EVENTS_EXPIRED", "BRIDGE_RESTARTED"].contains(remote.code) {
                cursor = 0; replayDraining = true; requests = []
                if remote.code == "BRIDGE_RESTARTED" { controlledThreads = []; activeTurnID = nil }
                connectionNote = "事件已更新 · 正在重载会话"
                await loadHistory()
            } else if let remote = error as? RemoteError, remote.code == "HTTP_401" || remote.code.contains("UNAUTHORIZED") || remote.code.contains("TOKEN") {
                controlledThreads = []; requests = []
                connectionNote = "配对授权失效 · 请重新配对"
            } else { connectionNote = "连接中断 · 正在重试" }
            return false
        }
    }

    private func apply(_ event: JSONValue, notify: Bool) {
        guard let method = event["method"].string, !method.lowercased().contains("reasoning") else { return }
        if method == "bridge/refreshRequired" { needsHistoryRefresh = true; return }
        let params = event["params"]
        let thread = params["threadId"].string ?? params["thread"]["id"].string
        // Notifications belong to controlled work, not to the currently open conversation.
        // UI updates below still remain scoped to the visible thread.
        if notify, let thread, controlledThreads.contains(thread) {
            if method == "turn/completed" {
                let status = params["turn"]["status"].string ?? "completed"
                RemoteAlerts.post(["failed", "interrupted"].contains(status) ? status : "completed")
            } else if method == "error", !params["willRetry"].bool {
                RemoteAlerts.post("error")
            }
        }
        guard thread == activeThreadID, activeThreadID != nil else { return }
        let turnID = params["turnId"].string ?? params["turn"]["id"].string ?? activeTurnID ?? "unknown"
        switch method {
        case "turn/started": activeTurnID = turnID
        case "turn/completed":
            if activeTurnID == turnID { activeTurnID = nil }
            let state = params["turn"]["status"].string ?? "completed"
            for index in entries.indices where entries[index].turnID == turnID && entries[index].status == "inProgress" { entries[index].status = state }
            if let message = params["turn"]["error"]["message"].string { errorMessage = message }
        case "item/started", "item/completed":
            guard var entry = ChatEntry(params["item"], turnID: turnID) else { return }
            if entry.status.isEmpty { entry.status = method == "item/completed" ? "completed" : "inProgress" }
            if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                if method == "item/started", snapshotItemIDs.contains(entry.id) { return }
                entries[index] = entry
            }
            else { entries.append(entry) }
        case "item/agentMessage/delta":
            guard let id = params["itemId"].string, let delta = params["delta"].string else { return }
            // A resumed item's snapshot can already contain this replayed delta.
            // Refresh such items instead of duplicating text. Fresh live items stream normally.
            if snapshotItemIDs.contains(id) { needsHistoryRefresh = true; return }
            if let index = entries.firstIndex(where: { $0.id == id }) { entries[index].text += delta }
            else { entries.append(ChatEntry(id: id, turnID: turnID, kind: .assistant, title: "Codex", text: delta, status: "inProgress")) }
        case "item/commandExecution/outputDelta":
            guard let id = params["itemId"].string, let delta = params["delta"].string,
                  let index = entries.firstIndex(where: { $0.id == id }) else { return }
            if snapshotItemIDs.contains(id) { needsHistoryRefresh = true; return }
            entries[index].detail = String((entries[index].detail + delta).suffix(30_000))
        case "error":
            if let message = params["error"]["message"].string, !params["willRetry"].bool {
                errorMessage = message
            }
        default: break
        }
    }

    private func handleThreadOperationError(_ error: Error, threadID: String) {
        guard let remote = error as? RemoteError, remote.code == "TAKEOVER_REQUIRED" else {
            report(error)
            return
        }
        controlledThreads.remove(threadID)
        requests.removeAll { $0.threadID == threadID }
        if activeThreadID == threadID { activeTurnID = nil }
        errorMessage = "此会话的控制权已失效或已被另一台设备接管。请先停止其他设备上的同一会话，再点击“接管此会话”。未发送的草稿已保留。"
        // Never automatically retry the operation or reclaim another device's ownership.
    }

    func report(_ error: Error) { if !isCancellation(error) { errorMessage = error.localizedDescription } }
    private func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
