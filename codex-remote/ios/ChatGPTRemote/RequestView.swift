import SwiftUI

struct RequestView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let request: PendingRequest
    @State private var answers: [String: String] = [:]
    @State private var submitting = false
    @State private var error: String?

    private var questions: [JSONValue] { request.params["questions"].array }
    private var active: Bool { model.requests.contains { $0.id == request.id } }
    private var complete: Bool {
        !questions.isEmpty && questions.allSatisfy { question in
            guard let id = question["id"].string else { return false }
            return !(answers[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !active { Section { Label("请求已被处理或失效", systemImage: "checkmark.circle").foregroundStyle(.secondary) } }
                Section {
                    Label(request.isQuestion ? "需要你的输入" : "请先核对操作内容", systemImage: request.isQuestion ? "questionmark.bubble" : "hand.raised")
                        .font(.headline)
                    if let reason = request.params["reason"].string { Text(reason).font(.subheadline) }
                    if let cwd = request.params["cwd"].string { Label(cwd, systemImage: "folder").font(.caption).textSelection(.enabled) }
                }
                if request.isQuestion {
                    ForEach(Array(questions.enumerated()), id: \.offset) { _, question in questionFields(question) }
                    Section {
                        Button { submitAnswers() } label: { HStack { Spacer(); if submitting { ProgressView() }; Text("提交回答").bold(); Spacer() } }
                            .remoteAction(prominent: true).controlSize(.large)
                            .listRowBackground(Color.clear)
                            .disabled(!complete || submitting || !active)
                    } footer: { Text("输入仅发送到当前已配对电脑，不写入手机存储。标记为秘密的回答使用隐藏输入框。") }
                } else if request.isApproval {
                    if let command = request.params["command"].string {
                        Section("待执行命令") { Text(command).font(.system(.subheadline, design: .monospaced)).textSelection(.enabled) }
                    }
                    if let root = request.params["grantRoot"].string {
                        Section("目标目录") { Text(root).textSelection(.enabled) }
                    }
                    if let itemID = request.params["itemId"].string,
                       let entry = model.entries.first(where: { $0.id == itemID }) {
                        Section("操作摘要") {
                            Text(entry.text).textSelection(.enabled)
                            if !entry.detail.isEmpty { Text(entry.detail).font(.system(.caption, design: .monospaced)).textSelection(.enabled) }
                        }
                    }
                    Section {
                        Button("允许本次操作") { submit(.object(["decision": .string("accept")])) }.disabled(submitting || !active)
                        Button("拒绝", role: .destructive) { submit(.object(["decision": .string("decline")])) }.disabled(submitting || !active)
                    } footer: { Text("不会自动批准，也不会记住永久授权。若摘要不足以判断，请拒绝并在电脑端检查。") }
                } else {
                    Section {
                        Text("此类型暂不支持在手机处理，请回到电脑确认。")
                        Text(request.method).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle(request.isQuestion ? "回答问题" : "操作确认").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { answers = [:]; dismiss() }.disabled(submitting) } }
            .interactiveDismissDisabled(submitting)
            .onDisappear { answers = [:] }
        }
    }

    @ViewBuilder
    private func questionFields(_ question: JSONValue) -> some View {
        let id = question["id"].string ?? ""
        let binding = Binding<String>(get: { answers[id] ?? "" }, set: { answers[id] = $0 })
        Section(question["header"].string ?? "问题") {
            Text(question["question"].string ?? "请输入回答").font(.subheadline)
            if question["isSecret"].bool || question["secret"].bool {
                SecureField("秘密回答", text: binding).textInputAutocapitalization(.never).autocorrectionDisabled()
            } else {
                ForEach(Array(question["options"].array.enumerated()), id: \.offset) { _, option in
                    let label = option["label"].string ?? ""
                    Button { answers[id] = label } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(label).foregroundStyle(.primary)
                                if let detail = option["description"].string { Text(detail).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Image(systemName: answers[id] == label ? "checkmark.circle.fill" : "circle")
                        }
                    }.disabled(submitting || !active)
                }
                TextField("输入或补充回答", text: binding, axis: .vertical).lineLimit(1...5)
            }
        }.disabled(submitting || !active)
    }

    private func submitAnswers() {
        var output: [String: JSONValue] = [:]
        for question in questions {
            guard let id = question["id"].string, let answer = answers[id], !answer.isEmpty else { return }
            output[id] = .object(["answers": .array([.string(answer)])])
        }
        submit(.object(["answers": .object(output)]))
    }

    private func submit(_ result: JSONValue) {
        submitting = true; error = nil
        Task {
            do { try await model.answer(request, result: result); answers = [:]; dismiss() }
            catch { self.error = error.localizedDescription }
            submitting = false
        }
    }
}
