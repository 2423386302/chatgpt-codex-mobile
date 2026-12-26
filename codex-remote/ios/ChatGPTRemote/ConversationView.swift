import SwiftUI

struct ConversationView: View {
    @EnvironmentObject private var model: AppModel
    let thread: RemoteThread
    @State private var draft = ""
    @State private var takeover = false
    @State private var selectedRequest: PendingRequest?
    @State private var followBottom = true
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
                            .font(.title2).padding(10).background(.regularMaterial, in: Circle())
                    }.padding(12).accessibilityLabel(followBottom ? "关闭自动跟随新消息" : "跟随新消息")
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
                Button { Task { await model.loadHistory() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(model.loadingHistory).accessibilityLabel("刷新历史")
            }
        }
        .confirmationDialog("接管此会话", isPresented: $takeover, titleVisibility: .visible) {
            Button("电脑端已停止，接管会话") { Task { await model.takeControl() } }
            Button("取消", role: .cancel) { }
        } message: {
            Text("请先停止电脑端同一会话的运行。不同 app-server 进程不能保证并发编辑协调；此操作不会自动终止电脑端任务。手机将通过电脑端 Host 继续该会话。")
        }
        .sheet(item: $selectedRequest) { RequestView(request: $0) }
        .task(id: thread.id) { await model.openThread(thread.id) }
        .onDisappear { draft = ""; model.closeThread(thread.id) }
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 6, height: 6)
            Text(model.connectionNote).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Text(hasControl ? "已接管" : "只读浏览")
                .font(.caption2.bold()).foregroundStyle(hasControl ? Color.teal : Color.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background((hasControl ? Color.teal : Color.secondary).opacity(0.1), in: Capsule())
        }.padding(.horizontal, 16).padding(.vertical, 8).background(Color(uiColor: .secondarySystemBackground))
    }

    private var composer: some View {
        VStack(spacing: 8) {
            Divider()
            if !hasControl {
                Button { takeover = true } label: {
                    HStack { if model.working { ProgressView() }; Label("接管此会话", systemImage: "hand.tap").bold() }.frame(maxWidth: .infinity).padding(.vertical, 8)
                }.buttonStyle(.borderedProminent).disabled(model.working || !model.connected).padding(.horizontal, 14)
                Text("先停止电脑端同一会话，再在手机继续操作").font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("继续这段会话…", text: $draft, axis: .vertical)
                        .lineLimit(1...6).padding(12)
                        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18))
                        .focused($inputFocused).disabled(model.working)
                    if model.activeTurnID != nil {
                        Button { Task { await model.interrupt() } } label: {
                            Image(systemName: "stop.fill").font(.title3).frame(width: 44, height: 44)
                        }.buttonStyle(.bordered).tint(.orange).disabled(model.working || !model.connected).accessibilityLabel("停止当前任务")
                    } else {
                        Button {
                            let text = draft
                            Task { if await model.send(text), draft == text { draft = "" } }
                        } label: {
                            Group { if model.working { ProgressView().tint(.white) } else { Image(systemName: "arrow.up").font(.title3.bold()) } }
                                .frame(width: 44, height: 44).foregroundStyle(.white)
                                .background(Color.teal, in: Circle())
                        }
                        .disabled(model.working || !model.connected || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(model.working || !model.connected || draft.isEmpty ? 0.45 : 1)
                        .accessibilityLabel("发送消息")
                    }
                }.padding(.horizontal, 12)
                if model.activeTurnID != nil { Text("Codex 正在电脑上运行 · 可停止任务").font(.caption2).foregroundStyle(.secondary) }
            }
        }.padding(.bottom, 8).background(.regularMaterial)
    }
}

struct MessageView: View {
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
                Image(systemName: icon).foregroundStyle(entry.kind == .user ? Color.secondary : Color.teal)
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
                    HStack(alignment: .top, spacing: 10) { RoundedRectangle(cornerRadius: 2).fill(Color.teal.opacity(0.6)).frame(width: 3); Text(inline(block.text)).foregroundStyle(.secondary).textSelection(.enabled) }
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
