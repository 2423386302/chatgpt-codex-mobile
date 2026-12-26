import SwiftUI
import UIKit

struct NewThreadView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onCreated: (RemoteThread) -> Void
    @State private var selectedModel = ""
    @State private var cwd = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("在电脑上开始新的工作", systemImage: "square.and.pencil").font(.headline)
                    Text("使用电脑现有的 Codex 登录与配置，不需要在手机保存 API Key。新会话将由当前设备控制。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("工作目录") {
                    TextField("留空使用电脑默认工作区", text: $cwd).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("填写已授权工作区内的相对目录，例如 src。不能访问工作区外文件。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                RemoteModelPicker(selection: $selectedModel)
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section {
                    Button {
                        busy = true; error = nil
                        Task {
                            do { let thread = try await model.createThread(cwd: cwd, model: selectedModel); dismiss(); onCreated(thread) }
                            catch { self.error = error.localizedDescription }
                            busy = false
                        }
                    } label: { HStack { Spacer(); if busy { ProgressView() }; Text("创建会话").bold(); Spacer() } }
                        .remoteAction(prominent: true).controlSize(.large)
                        .listRowBackground(Color.clear).disabled(busy)
                }
            }
            .navigationTitle("新建会话").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
        }
    }
}

struct RemoteModelPicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var selection: String
    @State private var models: [JSONValue] = []
    @State private var loading = false
    @State private var error: String?
    @State private var cursor: String?

    var body: some View {
        Section("模型") {
            Picker("选择模型", selection: $selection) {
                Text("使用电脑默认模型").tag("")
                ForEach(Array(models.enumerated()), id: \.offset) { _, value in
                    Text(value["displayName"].string ?? value["model"].string ?? value["id"].string ?? "模型")
                        .tag(value["model"].string ?? value["id"].string ?? "")
                }
            }
            if loading { ProgressView("读取可用模型…") }
            if let cursor { Button("加载更多模型") { Task { await fetch(cursor: cursor) } }.disabled(loading) }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary); Button("重试") { Task { await fetch() } } }
        }.task { await fetch() }
    }

    private func fetch(cursor: String? = nil) async {
        guard !loading else { return }; loading = true; error = nil
        defer { loading = false }
        do {
            let response = try await model.gatewayRequest(["v1", "models"], query: cursor.map { ["cursor": $0] } ?? [:])
            if cursor == nil { models = response["data"].array } else { models += response["data"].array }
            self.cursor = response["nextCursor"].string
        } catch { self.error = error.localizedDescription }
    }
}

struct ModelSelectionView: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form { RemoteModelPicker(selection: $selection); Section { Text("选择应用于下一条消息；不会中断当前任务。") }.font(.caption).foregroundStyle(.secondary) }
                .navigationTitle("会话模型").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

struct WorkspaceBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    var onInsert: ((String) -> Void)? = nil
    var body: some View {
        NavigationStack {
            WorkspaceDirectoryView(path: "", title: "工作区文件", onInsert: onInsert)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

private struct WorkspaceDirectoryView: View {
    @Environment(\.remoteAccent) private var remoteAccent
    @EnvironmentObject private var model: AppModel
    let path: String
    let title: String
    let onInsert: ((String) -> Void)?
    @State private var entries: [RemoteFileEntry] = []
    @State private var loading = false
    @State private var error: String?
    @State private var search = ""
    @State private var truncated = false

    var body: some View {
        List {
            if !path.isEmpty { Section { Text(path).font(.caption.monospaced()).textSelection(.enabled) } }
            if loading { ProgressView("正在读取电脑文件…") }
            if truncated {
                Section { Label("此目录达到扫描上限，仅显示最多 500 项。搜索只匹配已加载项目；请缩小工作区或进入子目录查看。", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange) }
            }
            if let error { Section { Text(error).foregroundStyle(.red); Button("重试") { Task { await refresh() } } } }
            Section {
                ForEach(entries.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }) { entry in
                    NavigationLink {
                        if entry.isDirectory { WorkspaceDirectoryView(path: entry.path, title: entry.name, onInsert: onInsert) }
                        else { RemoteFilePreviewView(file: entry, onInsert: onInsert) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text").foregroundStyle(entry.isDirectory ? remoteAccent : Color.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name)
                                if !entry.isDirectory { Text(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                            }
                        }.padding(.vertical, 3)
                    }.contextMenu {
                        Button { UIPasteboard.general.string = entry.path } label: { Label("复制相对路径", systemImage: "doc.on.doc") }
                        if let onInsert { Button { onInsert(entry.path) } label: { Label("插入输入框", systemImage: "text.badge.plus") } }
                    }
                }
            }
            if entries.isEmpty, !loading, error == nil { Text("目录为空").foregroundStyle(.secondary) }
            Section { Text("仅浏览电脑明确授权的工作区。敏感文件、隐藏文件和符号链接由电脑端拒绝。") }.font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索当前目录")
        .refreshable { await refresh() }
        .task(id: path) { await refresh() }
    }

    private func refresh() async {
        loading = true; error = nil
        defer { loading = false }
        do {
            let reply = try await model.gatewayRequest(["v1", "workspace"], query: ["path": path])
            truncated = reply["truncated"].bool
            entries = reply["entries"].array.compactMap(RemoteFileEntry.init)
                .sorted { $0.isDirectory == $1.isDirectory ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.isDirectory }
        } catch { self.error = error.localizedDescription }
    }
}

private struct ShareFile: Identifiable { let id = UUID(); let url: URL }

private struct RemoteFilePreviewView: View {
    @EnvironmentObject private var model: AppModel
    let file: RemoteFileEntry
    let onInsert: ((String) -> Void)?
    @State private var preview: JSONValue = .null
    @State private var loading = false
    @State private var sharing = false
    @State private var shareFile: ShareFile?
    @State private var error: String?
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(file.path).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button { UIPasteboard.general.string = file.path; copied = true } label: { Label(copied ? "已复制" : "复制路径", systemImage: "doc.on.doc") }
                    Spacer()
                    if let onInsert { Button("插入输入框") { onInsert(file.path) } }
                }.font(.subheadline)
                if loading { ProgressView("加载预览…") }
                if let error { Text(error).foregroundStyle(.red) }
                if preview["truncated"].bool { Label("内容已截断，分享可下载原文件。", systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange) }
                if preview["kind"].string == "image", let encoded = preview["base64"].string, let bytes = Data(base64Encoded: encoded), let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16))
                } else if let text = preview["text"].string {
                    if file.name.lowercased().hasSuffix(".md") { MarkdownMessage(text: text) }
                    else { ScrollView(.horizontal) { Text(text).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled) } }
                } else if !loading, error == nil {
                    Label("此文件不支持内容预览，可下载后分享至其他 App。", systemImage: "doc.fill").foregroundStyle(.secondary)
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(file.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    sharing = true; error = nil
                    Task {
                        do { shareFile = ShareFile(url: try await model.downloadFile(path: file.path, name: file.name)) }
                        catch { self.error = error.localizedDescription }
                        sharing = false
                    }
                } label: { if sharing { ProgressView() } else { Image(systemName: "square.and.arrow.up") } }
                    .disabled(sharing).accessibilityLabel("下载并分享文件")
            }
        }
        .sheet(item: $shareFile) { item in
            NativeShareSheet(items: [item.url]) { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()); shareFile = nil }
        }
        .task {
            loading = true
            do { preview = try await model.gatewayRequest(["v1", "files", "preview"], query: ["path": file.path]) }
            catch { self.error = error.localizedDescription }
            loading = false
        }
    }
}

struct NativeShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onComplete: () -> Void = {}
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DeviceManagementView: View {
    @EnvironmentObject private var model: AppModel
    @State private var devices: [JSONValue] = []
    @State private var revokeID: String?
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        List {
            Section { Text("配对设备可操作电脑上的 Codex。丢失或不再使用的设备应及时撤销。") }.font(.caption).foregroundStyle(.secondary)
            if busy { ProgressView() }
            ForEach(Array(devices.enumerated()), id: \.offset) { _, device in
                HStack {
                    Image(systemName: "iphone").foregroundStyle(.tint)
                    VStack(alignment: .leading) {
                        Text(device["name"].string ?? "已配对设备").font(.headline)
                        Text(device["id"].string ?? "").font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    if device["current"].bool { Text("本机").font(.caption).foregroundStyle(.secondary) }
                    else { Button("撤销", role: .destructive) { revokeID = device["id"].string }.disabled(busy) }
                }.padding(.vertical, 5)
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("配对设备").navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }.task { await refresh() }
        .confirmationDialog("撤销此设备访问电脑的权限？", isPresented: Binding(get: { revokeID != nil }, set: { if !$0 { revokeID = nil } }), titleVisibility: .visible) {
            Button("撤销设备", role: .destructive) {
                guard let id = revokeID else { return }; revokeID = nil; busy = true
                Task {
                    do { _ = try await model.gatewayRequest(["v1", "devices", id], method: "DELETE"); await refresh() }
                    catch { self.error = error.localizedDescription }
                    busy = false
                }
            }
        }
    }
    private func refresh() async {
        error = nil
        do { devices = try await model.gatewayRequest(["v1", "devices"])["devices"].array }
        catch { self.error = error.localizedDescription }
    }
}

struct DiagnosticsView: View {
    @Environment(\.remoteAccent) private var remoteAccent
    @EnvironmentObject private var model: AppModel
    @State private var result: JSONValue = .null
    @State private var error: String?
    @State private var loading = false
    private var report: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(result)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    var body: some View {
        List {
            Section {
                Label(model.connected ? "当前电脑已连接" : "连接需要检查", systemImage: model.connected ? "checkmark.shield.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.connected ? remoteAccent : Color.orange)
                Text("报告仅包含服务状态和功能开关，不包含令牌、私钥或会话正文。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if loading { ProgressView("运行诊断…") }
            if let error { Text(error).foregroundStyle(.red) }
            if result != .null {
                Section("服务状态") {
                    LabeledContent("版本", value: result["version"].string ?? "未知")
                    LabeledContent("连接模式", value: result["mode"].string ?? "未知")
                    LabeledContent("Codex", value: result["codexReady"].bool ? "就绪" : "未就绪")
                    LabeledContent("工作区", value: result["workspaceEnabled"].bool ? "已启用" : "未配置")
                    LabeledContent("配对设备", value: String(result["pairedDeviceCount"].int64 ?? 0))
                }
                Section("完整诊断") { Text(report).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                Section {
                    Button { UIPasteboard.general.string = report } label: { Label("复制诊断报告", systemImage: "doc.on.doc") }
                    ShareLink(item: report) { Label("分享脱敏报告", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .navigationTitle("连接诊断").navigationBarTitleDisplayMode(.inline)
        .refreshable { await refresh() }.task { await refresh() }
    }
    private func refresh() async {
        loading = true; error = nil
        defer { loading = false }
        do { result = try await model.gatewayRequest(["v1", "diagnostics"]) }
        catch { self.error = error.localizedDescription }
    }
}
