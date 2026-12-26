import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit
import ImageIO

struct ConversationView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.remoteAccent) private var remoteAccent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let thread: RemoteThread
    @State private var draft = ""
    @State private var takeover = false
    @State private var selectedRequest: PendingRequest?
    @State private var followBottom = true
    @State private var showSkills = false
    @State private var showWorkspace = false
    @State private var showModels = false
    @State private var showImporter = false
    @State private var photo: PhotosPickerItem?
    @State private var attachments: [RemoteAttachment] = []
    @State private var uploading = false
    @State private var selectedModel = ""
    @FocusState private var inputFocused: Bool

    private var hasControl: Bool { model.controlledThreads.contains(thread.id) }
    private var pending: [PendingRequest] { model.requests.filter { $0.threadID == thread.id || $0.threadID == nil } }

    var body: some View {
        VStack(spacing: 0) {
            statusBar
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        if model.historyCursor != nil {
                            Button { Task { await model.loadHistory(more: true) } } label: {
                                HStack { Spacer(); if model.loadingHistory { ProgressView() }; Text("加载更早消息"); Spacer() }
                            }.disabled(model.loadingHistory).padding(.vertical, 6)
                        }
                        if model.loadingHistory, model.entries.isEmpty { ProgressView("正在读取电脑会话…").frame(maxWidth: .infinity).padding(.top, 35) }
                        if !model.loadingHistory, model.entries.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "bubble.left.and.bubble.right").font(.largeTitle).foregroundStyle(.tertiary)
                                Text("会话已准备好").font(.headline)
                                Text("接管后即可继续发送消息。所有操作在你的电脑执行。")
                                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity).padding(.vertical, 40)
                        }
                        ForEach(model.entries) { entry in MessageView(entry: entry).id(entry.id) }
                        Color.clear.frame(height: 1).id("conversation-bottom")
                    }.padding(16).frame(maxWidth: 900).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.entries.count) { _ in if followBottom { reader.scrollTo("conversation-bottom", anchor: .bottom) } }
                .onChange(of: model.entries.last?.text) { _ in if followBottom { reader.scrollTo("conversation-bottom", anchor: .bottom) } }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        followBottom.toggle()
                        if followBottom { withAnimation { reader.scrollTo("conversation-bottom", anchor: .bottom) } }
                    } label: {
                        Image(systemName: followBottom ? "arrow.down.to.line.circle.fill" : "arrow.down.to.line.circle")
                            .font(.title2).frame(minWidth: 32, minHeight: 32)
                    }
                    .modifier(ConversationButtonChrome(prominent: false, circular: true))
                    .tint(remoteAccent)
                    .padding(12).accessibilityLabel(followBottom ? "关闭自动跟随新消息" : "跟随新消息")
                }
            }
            if !pending.isEmpty {
                VStack(spacing: 8) {
                    ForEach(pending) { request in
                        Button { selectedRequest = request; inputFocused = false } label: {
                            HStack(spacing: 10) {
                                Image(systemName: request.isQuestion ? "questionmark.bubble.fill" : "hand.raised.fill")
                                Text(request.isQuestion || request.isApproval ? request.title : "待处理请求 · 请在电脑确认").font(.subheadline.bold())
                                Spacer(); Image(systemName: "chevron.right").font(.caption)
                            }.padding(12).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                        }.tint(.orange)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 6)
            }
            composer
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(thread.title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { showSkills = true } label: { Label("技能手册", systemImage: "books.vertical") }
                    Button { showWorkspace = true } label: { Label("工作区文件", systemImage: "folder") }
                    Button { showModels = true } label: { Label("选择模型", systemImage: "cpu") }
                    Button { Task { await model.loadHistory() } } label: { Label("刷新历史", systemImage: "arrow.clockwise") }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("会话工具")
            }
        }
        .confirmationDialog("接管此会话", isPresented: $takeover, titleVisibility: .visible) {
            Button("电脑端已停止，接管会话") { Task { await model.takeControl() } }
            Button("取消", role: .cancel) { }
        } message: {
            Text("请先停止电脑端同一会话的运行。不同 app-server 进程不能保证并发编辑协调；此操作不会自动终止电脑端任务。手机将通过电脑端 Host 继续该会话。")
        }
        .sheet(item: $selectedRequest) { RequestView(request: $0) }
        .sheet(isPresented: $showSkills) { SkillReaderView { text in appendDraft(text); showSkills = false } }
        .sheet(isPresented: $showWorkspace) { WorkspaceBrowserView { path in appendDraft("@" + path); showWorkspace = false } }
        .sheet(isPresented: $showModels) { ModelSelectionView(selection: $selectedModel) }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .sourceCode, .json, .xml, .image], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls): if let url = urls.first { Task { await importFile(url) } }
            case .failure(let error): model.report(error)
            }
        }
        .onChange(of: photo) { item in
            guard let item else { return }
            Task {
                uploading = true
                defer { uploading = false; photo = nil }
                do {
                    let hostID = model.currentHost?.id
                    guard let bytes = try await item.loadTransferable(type: Data.self) else {
                        throw RemoteError(code: "IMAGE_READ", message: "无法读取图片，请选择其他文件。")
                    }
                    let jpeg = try await Task.detached(priority: .userInitiated) { try AttachmentImageProcessor.jpeg(bytes) }.value
                    guard model.currentHost?.id == hostID else { throw CancellationError() }
                    attachments.append(try await model.uploadAttachment(data: jpeg, name: "photo-" + String(UUID().uuidString.prefix(8)) + ".jpg", mime: "image/jpeg"))
                } catch { model.report(error) }
            }
        }
        .onChange(of: draft) { model.saveDraft($0, threadID: thread.id) }
        .task(id: thread.id) { draft = model.draft(for: thread.id); await model.openThread(thread.id) }
        .onDisappear { model.saveDraft(draft, threadID: thread.id); model.closeThread(thread.id) }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 6, height: 6)
            Text(model.connectionNote).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(hasControl ? "已接管" : "只读浏览")
                .font(.caption2.bold()).foregroundStyle(hasControl ? remoteAccent : Color.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((hasControl ? remoteAccent : Color.secondary).opacity(0.12), in: Capsule())
        }.padding(.horizontal, 16).padding(.vertical, 8).background(Color(uiColor: .secondarySystemBackground))
    }

    @ViewBuilder
    private var composer: some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            // Related controls share one native sampling region; message content is never glass.
            GlassEffectContainer(spacing: 12) { composerContent }
        } else {
            composerContent.background(Color(uiColor: .systemBackground))
        }
    }

    private var composerContent: some View {
        VStack(spacing: 10) {
            if !hasControl {
                Button { takeover = true } label: {
                    HStack { if model.working { ProgressView() }; Label("接管此会话", systemImage: "hand.tap").bold() }.frame(maxWidth: .infinity).padding(.vertical, 8)
                }
                .modifier(ConversationButtonChrome(prominent: true))
                .tint(remoteAccent)
                .disabled(model.working || !model.connected).padding(.horizontal, 14)
                Text("先停止电脑端同一会话，再在手机继续操作").font(.caption2).foregroundStyle(.secondary)
            } else {
                if !attachments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(attachments) { item in
                                HStack(spacing: 6) {
                                    Image(systemName: item.kind == "image" ? "photo" : "doc.text")
                                    Text(item.name).lineLimit(1)
                                    Button { attachments.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark.circle.fill") }.disabled(model.working)
                                }.font(.caption).padding(.horizontal, 12).padding(.vertical, 10)
                                    .modifier(ConversationGlassSurface(tint: remoteAccent.opacity(0.16), cornerRadius: 24))
                            }
                        }.padding(.horizontal, 12)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        PhotosPicker(selection: $photo, matching: .images) { Label("图片", systemImage: "photo").fixedSize() }
                            .disabled(uploading || model.working || attachments.count >= 8)
                        Button { showImporter = true } label: { Label("附件", systemImage: "paperclip").fixedSize() }
                            .disabled(uploading || model.working || attachments.count >= 8)
                        Button { showSkills = true } label: { Label("技能", systemImage: "books.vertical").fixedSize() }
                        if uploading { ProgressView().controlSize(.small).padding(.horizontal, 6) }
                        Button { showModels = true } label: {
                            Label(selectedModel.isEmpty ? "默认模型" : selectedModel, systemImage: "cpu").fixedSize()
                        }
                    }
                    .font(.subheadline)
                    .modifier(ConversationButtonChrome(prominent: false))
                    .tint(remoteAccent)
                    .padding(.horizontal, 12).padding(.vertical, 3)
                }
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("继续这段会话…", text: $draft, axis: .vertical)
                        .lineLimit(1...(dynamicTypeSize.isAccessibilitySize ? 4 : 6)).padding(14)
                        .modifier(ConversationGlassSurface(tint: nil, cornerRadius: 24))
                        .focused($inputFocused).disabled(model.working)
                    if model.activeTurnID != nil {
                        Button { Task { await model.interrupt() } } label: {
                            Image(systemName: "stop.fill").font(.title3).frame(width: 44, height: 44)
                        }
                        .modifier(ConversationButtonChrome(prominent: false, circular: true))
                        .tint(.orange).disabled(model.working || !model.connected).accessibilityLabel("停止当前任务")
                    } else {
                        Button {
                            let text = draft
                            let ids = attachments.map(\.id)
                            Task {
                                if await model.send(text, attachments: ids, selectedModel: selectedModel) {
                                    if draft == text { draft = "" }
                                    attachments.removeAll { ids.contains($0.id) }
                                }
                            }
                        } label: {
                            Group { if model.working { ProgressView() } else { Image(systemName: "arrow.up").font(.title3.bold()) } }
                                .frame(minWidth: 28, minHeight: 28)
                        }
                        .modifier(ConversationButtonChrome(prominent: true, circular: true))
                        .tint(remoteAccent)
                        .disabled(model.working || uploading || !model.connected || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
                        .opacity(model.working || uploading || !model.connected || (draft.isEmpty && attachments.isEmpty) ? 0.45 : 1)
                        .accessibilityLabel("发送消息")
                    }
                }.padding(.horizontal, 12)
                if model.activeTurnID != nil { Text("Codex 正在电脑上运行 · 可停止任务").font(.caption2).foregroundStyle(.secondary) }
            }
        }.padding(.top, 8).padding(.bottom, 10)
    }
    private func appendDraft(_ text: String) {
        draft += (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text
    }

    private func importFile(_ url: URL) async {
        uploading = true
        let access = url.startAccessingSecurityScopedResource()
        let hostID = model.currentHost?.id
        defer { if access { url.stopAccessingSecurityScopedResource() }; uploading = false }
        do {
            let prepared = try await Task.detached(priority: .userInitiated) { () throws -> (Data, String, String) in
                let size = (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
                guard size <= 32 * 1024 * 1024 else { throw RemoteError(code: "ATTACHMENT_SIZE", message: "原始图片最多 32 MB，文本最多 64 KB。") }
                let type = UTType(filenameExtension: url.pathExtension)
                let data = try Data(contentsOf: url)
                if type?.conforms(to: .image) == true {
                    return (try AttachmentImageProcessor.jpeg(data), url.deletingPathExtension().lastPathComponent + ".jpg", "image/jpeg")
                }
                guard data.count <= 64 * 1024, String(data: data, encoding: .utf8) != nil else {
                    throw RemoteError(code: "TEXT_ENCODING", message: "文本附件需要 UTF-8 编码且最多 64 KB。")
                }
                return (data, url.lastPathComponent, "text/plain")
            }.value
            guard model.currentHost?.id == hostID else { throw CancellationError() }
            attachments.append(try await model.uploadAttachment(data: prepared.0, name: prepared.1, mime: prepared.2))
        } catch { model.report(error) }
    }

}

/// Uses Apple's native Liquid Glass on modern systems, opaque semantic surfaces otherwise.
/// Reduce Transparency deliberately skips glass rather than simulating it with another blur.
private struct ConversationGlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let tint: Color?
    let cornerRadius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            content.glassEffect(.regular.tint(tint).interactive(), in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            content
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: cornerRadius))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder((tint ?? Color.primary).opacity(reduceTransparency ? 0.24 : 0.1), lineWidth: 1))
        }
    }
}

private struct ConversationButtonChrome: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let prominent: Bool
    var circular = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            if prominent {
                content.buttonStyle(.glassProminent).buttonBorderShape(circular ? .circle : .capsule).controlSize(.large)
            } else {
                content.buttonStyle(.glass).buttonBorderShape(circular ? .circle : .capsule).controlSize(.regular)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
        } else {
            content.buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.regular)
        }
    }
}

private enum AttachmentImageProcessor {
    // ImageIO creates a bounded thumbnail without first decoding the full camera raster.
    // The caller invokes this CPU work on a detached task, never on the UI actor.
    static func jpeg(_ data: Data) throws -> Data {
        guard !data.isEmpty, data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            throw RemoteError(code: "IMAGE_READ", message: "图片为空、格式无效或超过 32 MB。")
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2048,
                                        kCGImageSourceShouldCacheImmediately: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let output = CFDataCreateMutable(kCFAllocatorDefault, 0),
              let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
            throw RemoteError(code: "IMAGE_READ", message: "无法处理此图片，请选择其他文件。")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination), let pointer = CFDataGetBytePtr(output) else {
            throw RemoteError(code: "IMAGE_WRITE", message: "图片转换失败。")
        }
        return Data(bytes: pointer, count: CFDataGetLength(output))
    }
}

struct MessageView: View {
    @Environment(\.remoteAccent) private var remoteAccent
    let entry: ChatEntry
    @State private var expanded = false

    private var icon: String {
        switch entry.kind {
        case .user: return "person.crop.circle.fill"
        case .assistant: return "sparkles"
        case .command: return "terminal"
        case .files: return "doc.badge.gearshape"
        case .tool: return "wrench.and.screwdriver"
        case .notice: return "list.bullet.clipboard"
        }
    }
    private var isTool: Bool { entry.kind == .command || entry.kind == .files || entry.kind == .tool }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(entry.kind == .user ? Color.secondary : remoteAccent)
                Text(entry.title).font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                if !entry.status.isEmpty { Text(statusLabel).font(.caption2).foregroundStyle(.secondary) }
            }
            if entry.kind == .assistant || entry.kind == .notice {
                MarkdownMessage(text: entry.text.isEmpty ? "…" : entry.text)
            } else if entry.kind == .command {
                Text(entry.text).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
            } else { Text(entry.text).font(.body).textSelection(.enabled) }
            if !entry.detail.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    ScrollView(.horizontal) {
                        Text(entry.detail).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                    }
                } label: { Text(entry.kind == .files ? "查看变更摘要" : "查看输出").font(.caption) }
            }
        }
        .padding(isTool || entry.kind == .user ? 14 : 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isTool || entry.kind == .user ? Color(uiColor: .secondarySystemBackground) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 16))
    }

    private var statusLabel: String {
        switch entry.status {
        case "inProgress", "running": return "进行中"
        case "completed": return "已完成"
        case "failed": return "失败"
        case "declined": return "已拒绝"
        case "interrupted": return "已停止"
        default: return entry.status
        }
    }
}

private struct MarkdownBlock: Identifiable {
    enum Kind { case paragraph, code, heading, quote }
    let id: Int
    let kind: Kind
    let text: String
}

struct MarkdownMessage: View {
    @Environment(\.remoteAccent) private var remoteAccent
    let text: String
    @Environment(\.openURL) private var openURL
    @State private var pendingLink: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block.kind {
                case .code:
                    ScrollView(.horizontal) {
                        Text(block.text).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }.background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
                case .heading:
                    Text(inline(block.text)).font(.headline).textSelection(.enabled)
                case .quote:
                    HStack(alignment: .top, spacing: 10) { RoundedRectangle(cornerRadius: 2).fill(remoteAccent.opacity(0.6)).frame(width: 3); Text(inline(block.text)).foregroundStyle(.secondary).textSelection(.enabled) }
                case .paragraph:
                    Text(inline(block.text)).textSelection(.enabled)
                }
            }
        }
        .font(.body).frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.user == nil, url.password == nil else { return .discarded }
            pendingLink = url
            return .handled
        })
        .confirmationDialog("在浏览器打开外部链接？", isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } }), titleVisibility: .visible) {
            Button("打开浏览器") { if let url = pendingLink { pendingLink = nil; openURL(url) } }
            Button("取消", role: .cancel) { pendingLink = nil }
        } message: { Text(pendingLink?.absoluteString ?? "") }
    }

    private func inline(_ value: String) -> AttributedString {
        (try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(value)
    }

    private var blocks: [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        var lines: [String] = []
        var inCode = false
        func emit(_ kind: MarkdownBlock.Kind) {
            guard !lines.isEmpty else { return }
            result.append(MarkdownBlock(id: result.count, kind: kind, text: lines.joined(separator: "\n")))
            lines = []
        }
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                emit(inCode ? .code : .paragraph); inCode.toggle(); continue
            }
            if inCode { lines.append(line); continue }
            if line.hasPrefix("#"), let space = line.firstIndex(of: " "), line[..<space].allSatisfy({ $0 == "#" }) {
                emit(.paragraph)
                result.append(MarkdownBlock(id: result.count, kind: .heading, text: String(line[line.index(after: space)...])))
            } else if line.hasPrefix("> ") {
                emit(.paragraph); result.append(MarkdownBlock(id: result.count, kind: .quote, text: String(line.dropFirst(2))))
            } else if line.isEmpty { emit(.paragraph) }
            else { lines.append(line) }
        }
        emit(inCode ? .code : .paragraph)
        return result
    }
}
