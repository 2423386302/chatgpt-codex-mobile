import SwiftUI
import UIKit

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
    let onInsert: (String) -> Void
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
                    Text("只读浏览电脑上的 SKILL.md。不会自动执行技能；只有点击插入后才将技能名放入输入框，仍需你手动发送。")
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
                            SkillDetailView(skill: skill, isFavorite: favorites.contains(skill.id), onFavorite: { toggleFavorite(skill.id) }, onInsert: { text in onInsert(text); dismiss() })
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
    let onInsert: (String) -> Void
    @State private var content = ""
    @State private var loading = false
    @State private var error: String?
    @State private var copied = false
    @State private var favorite: Bool
    init(skill: ReadableSkill, isFavorite: Bool, onFavorite: @escaping () -> Void, onInsert: @escaping (String) -> Void) {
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
            if let text = skill.insertText {
                Button { onInsert(text) } label: { Label("插入 \(text) 到输入框", systemImage: "text.badge.plus").frame(maxWidth: .infinity).padding(8) }
                    .buttonStyle(.borderedProminent).padding().background(.regularMaterial)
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
