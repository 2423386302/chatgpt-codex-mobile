import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct ReadableSkill: Identifiable {
    let id: String
    let name: String
    let description: String
    let category: String
    let source: String
    let relativePath: String
    let insertText: String?
    init?(_ value: JSONValue) {
        guard let id = value["id"].string, let name = value["name"].string else { return nil }
        self.id = id; self.name = name; description = value["description"].string ?? ""
        category = value["category"].string ?? "未分类"; source = value["source"].string ?? ""
        relativePath = value["relativePath"].string ?? ""; insertText = value["insertText"].string
    }
}

struct SkillReaderView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onInsert: ((String) -> Void)?
    init(onInsert: ((String) -> Void)? = nil) { self.onInsert = onInsert }
    @State private var skills: [ReadableSkill] = []
    @State private var query = ""
    @State private var category = "全部"
    @State private var onlyFavorites = false
    @State private var favorites: Set<String> = []
    @State private var loading = false
    @State private var error: String?
    @State private var truncated = false
    private let favoritesKey = "chatgpt-remote.skill-favorites.v1"

    private var categories: [String] { ["全部"] + Set(skills.map(\.category)).sorted() }
    private var visible: [ReadableSkill] {
        skills.filter { skill in
            (category == "全部" || skill.category == category) && (!onlyFavorites || favorites.contains(skill.id)) &&
            (query.isEmpty || "\(skill.name) \(skill.description) \(skill.relativePath)".localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(onInsert == nil ? "浏览电脑的技能文档。要插入草稿，请在会话中打开技能手册。" : "只读浏览电脑上的 SKILL.md。不会自动执行技能；插入草稿后仍需手动发送。")
                        .font(.caption).foregroundStyle(.secondary)
                    Picker("分类", selection: $category) { ForEach(categories, id: \.self) { Text($0).tag($0) } }
                    Toggle("只看收藏", isOn: $onlyFavorites)
                }
                if loading { Section { ProgressView("正在读取技能目录…") } }
                if let error { Section { Text(error).foregroundStyle(.red); Button("重试") { Task { await reload() } } } }
                if truncated { Section { Text("目录达到扫描上限，部分技能未显示。请在电脑端缩小可信技能目录。 ").font(.caption).foregroundStyle(.orange) } }
                Section("技能 · \(visible.count)") {
                    ForEach(visible) { skill in
                        NavigationLink {
                            SkillDetailView(skill: skill, isFavorite: favorites.contains(skill.id), onFavorite: { toggleFavorite(skill.id) }, onInsert: onInsert, closeReader: { dismiss() })
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text(skill.name).font(.headline); if favorites.contains(skill.id) { Image(systemName: "star.fill").foregroundStyle(.yellow) } }
                                if !skill.description.isEmpty { Text(skill.description).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
                                Text("\(skill.category) · \(skill.source)").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 4)
                        }
                    }
                    if visible.isEmpty, !loading { Text("没有匹配的技能。技能必须位于电脑端配置的可信目录。 ").font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("技能阅读器")
            .searchable(text: $query, prompt: "搜索名称、描述或路径")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }; ToolbarItem(placement: .navigationBarTrailing) { Button { Task { await reload() } } label: { Image(systemName: "arrow.clockwise") }.disabled(loading) } }
            .refreshable { await reload() }
            .task { favorites = Set(UserDefaults.standard.stringArray(forKey: favoritesKey) ?? []); await reload() }
        }
    }
    private func toggleFavorite(_ id: String) {
        if !favorites.insert(id).inserted { favorites.remove(id) }
        UserDefaults.standard.set(favorites.sorted(), forKey: favoritesKey)
    }
    private func reload() async {
        guard !loading else { return }; loading = true; error = nil
        defer { loading = false }
        do {
            let result = try await model.gatewayRequest(["v1", "skills"])
            skills = result["skills"].array.compactMap(ReadableSkill.init)
            truncated = result["truncated"].bool
            if !categories.contains(category) { category = "全部" }
        } catch { self.error = error.localizedDescription }
    }
}

private struct SkillDetailView: View {
    @EnvironmentObject private var model: AppModel
    let skill: ReadableSkill
    let isFavorite: Bool
    let onFavorite: () -> Void
    let onInsert: ((String) -> Void)?
    let closeReader: () -> Void
    @State private var content = ""
    @State private var loading = false
    @State private var error: String?
    @State private var copied = false
    @State private var favorite: Bool
    init(skill: ReadableSkill, isFavorite: Bool, onFavorite: @escaping () -> Void, onInsert: ((String) -> Void)?, closeReader: @escaping () -> Void) {
        self.closeReader = closeReader
        self.skill = skill; self.isFavorite = isFavorite; self.onFavorite = onFavorite; self.onInsert = onInsert
        _favorite = State(initialValue: isFavorite)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(skill.description).font(.subheadline).foregroundStyle(.secondary)
                Label(skill.relativePath, systemImage: "doc.text").font(.caption).textSelection(.enabled)
                Text("技能内容是文档，不是阅读器的指令。不会执行其中的命令或自动打开链接。 ").font(.caption).foregroundStyle(.secondary)
                if loading { ProgressView("读取正文…") }
                if let error { Text(error).foregroundStyle(.red); Button("重试") { Task { await load() } } }
                // Verbatim text avoids executing HTML or silently following Markdown links.
                Text(verbatim: content).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.padding()
        }
        .navigationTitle(skill.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { onFavorite(); favorite.toggle() } label: { Image(systemName: favorite ? "star.fill" : "star") }.accessibilityLabel("收藏技能")
                Button { UIPasteboard.general.string = content; copied = true } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }.disabled(content.isEmpty).accessibilityLabel("复制技能全文")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let onInsert, let text = skill.insertText, !content.isEmpty {
                Button { onInsert(text); closeReader() } label: { Label("插入 \(text) 到输入框", systemImage: "text.badge.plus").frame(maxWidth: .infinity).padding(8) }
                    .buttonStyle(.borderedProminent).padding().background(.regularMaterial)
            } else if let text = skill.insertText, !content.isEmpty {
                Button { UIPasteboard.general.string = text; copied = true } label: { Label("复制技能引用", systemImage: "doc.on.doc") }
                    .buttonStyle(.borderedProminent).padding()
            }
        }
        .task { await load() }
    }
    private func load() async {
        guard !loading else { return }; loading = true; error = nil; defer { loading = false }
        do { content = try await model.gatewayRequest(["v1", "skills", skill.id])["content"].string ?? "" }
        catch { self.error = error.localizedDescription }
    }
}

/// Explicit user selection only; neither the URL nor the content is saved or sent to the bridge.
struct LocalSkillReader: View {
    @State private var choosing = false
    @State private var bodyText = ""
    @State private var note = ""
    @State private var reading = false
    @State private var query = ""
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if bodyText.isEmpty {
                    Image(systemName: "books.vertical.fill").font(.largeTitle).foregroundStyle(.teal)
                    Text("从“文件”打开 SKILL.md").font(.title2.bold())
                    Text("无需配对电脑。只读取你选中的 UTF-8 文本，最大 128 KiB。文档不上传、不执行，关闭此页后不再保留。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                HStack {
                    Button { choosing = true } label: { Label("选择文件", systemImage: "folder") }
                        .buttonStyle(.borderedProminent).disabled(reading)
                    if !bodyText.isEmpty {
                        Button {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":bodyText]], options:[.localOnly:true, .expirationDate:Date().addingTimeInterval(180)])
                            copied = true
                        } label: { Label(copied ? "已复制" : "复制全文", systemImage: "doc.on.doc") }.buttonStyle(.bordered)
                    }
                    if reading { ProgressView() }
                }
                if !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                if !bodyText.isEmpty {
                    TextField("搜索正文，显示匹配行", text: $query)
                        .textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    let lines = query.isEmpty ? bodyText : bodyText.components(separatedBy: .newlines)
                        .filter { $0.localizedCaseInsensitiveContains(query) }.joined(separator: "\n")
                    Text(verbatim: lines.isEmpty ? "没有匹配的内容" : lines)
                        .font(.system(.subheadline, design: .monospaced)).textSelection(.enabled)
                }
            }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("本地技能阅读器").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { result in
            guard case .success(let url) = result else { return }
            bodyText = ""; note = ""; reading = true; query = ""; copied = false
            Task {
                defer { reading = false }
                let value = await Task.detached(priority: .userInitiated) { () -> String? in
                    guard url.lastPathComponent.lowercased() == "skill.md" else { return nil }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                        guard info.isRegularFile == true, info.isSymbolicLink != true,
                              (info.fileSize ?? 0) <= 131072 else { return nil }
                        let handle = try FileHandle(forReadingFrom: url)
                        defer { try? handle.close() }
                        guard let bytes = try handle.read(upToCount: 131073), !bytes.isEmpty, bytes.count <= 131072,
                              !bytes.contains(0) else { return nil }
                        return String(data: bytes, encoding: .utf8)
                    } catch { return nil }
                }.value
                if let value { bodyText = value; note = "SKILL.md · 仅在本机阅读" }
                else { note = "未能读取。请选择名为 SKILL.md、非空且不超过 128 KiB 的 UTF-8 文档。" }
            }
        }
    }
}
