import SwiftUI
import UIKit

struct HostListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var adding = false
    @State private var settingsHost: HostProfile?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer.and.iphone")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(.teal)
                                .frame(width: 58, height: 58)
                                .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("工作，随时接续").font(.title3.bold())
                                Text("连接你的电脑，继续 Codex 会话").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Text("非官方客户端 · 仅连接本地 Codex，会话与工具仍在电脑运行。不连接普通 ChatGPT 云聊天。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 8)
                }

                Section("我的电脑") {
                    if model.hosts.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "personalhotspot").font(.largeTitle).foregroundStyle(.tertiary)
                            Text("添加第一台电脑").font(.headline)
                            Text("先在电脑启动 Codex Remote Host，再使用 HTTPS 地址与配对码连接。")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button("添加电脑") { adding = true }.buttonStyle(.borderedProminent)
                        }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                    ForEach(model.hosts) { host in
                        NavigationLink { ThreadListView(host: host) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.teal)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(host.name).font(.headline)
                                    Text(host.origin).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if model.currentHost?.id == host.id, model.connected { Circle().fill(.green).frame(width: 7, height: 7) }
                            }.padding(.vertical, 8)
                        }
                        .contextMenu { Button { settingsHost = host } label: { Label("电脑设置", systemImage: "gearshape") } }
                    }
                }
                Section {
                    Label("配对凭据只保存在此设备钥匙串", systemImage: "lock.shield")
                    Label("聊天内容不会写入手机本地存储", systemImage: "internaldrive")
                    Label("电脑需要保持开启并可通过 HTTPS 访问", systemImage: "network")
                }.font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("ChatGPT Remote")
            .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { adding = true } label: { Image(systemName: "plus.circle.fill") }.accessibilityLabel("添加电脑") } }
            .sheet(isPresented: $adding) { AddHostView() }
            .sheet(item: $settingsHost) { HostSettingsView(host: $0) }
        }
    }
}

struct AddHostView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var pairingCode = ""
    @State private var deviceName = UIDevice.current.model
    @State private var submitting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("只连接你信任的电脑", systemImage: "lock.shield.fill").font(.headline)
                    Text("配对后，此设备可以查看会话、发送指令以及批准电脑上的工具操作。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Section("电脑地址") {
                    TextField("https://your-computer.example", text: $address)
                        .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Text("只填写 HTTPS Origin（域名/IP 与端口）。证书必须受 iOS 信任；不提供跳过 TLS 校验。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("配对") {
                    SecureField("电脑显示的配对码", text: $pairingCode)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.oneTimeCode)
                    TextField("本机名称", text: $deviceName)
                }
                if let error { Section { Text(error).foregroundStyle(.red).font(.subheadline) } }
                Section {
                    Button {
                        submitting = true; error = nil
                        Task {
                            do {
                                try await model.pair(address: address, code: pairingCode, deviceName: deviceName)
                                pairingCode = ""; dismiss()
                            } catch { self.error = error.localizedDescription }
                            submitting = false
                        }
                    } label: {
                        HStack { Spacer(); if submitting { ProgressView() }; Text(submitting ? "正在配对…" : "配对并添加").bold(); Spacer() }
                    }.disabled(submitting || address.isEmpty || pairingCode.isEmpty || deviceName.isEmpty)
                }
            }
            .navigationTitle("添加电脑").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { pairingCode = ""; dismiss() }.disabled(submitting) } }
            .interactiveDismissDisabled(submitting)
        }
    }
}

struct HostSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let host: HostProfile
    @State private var confirmRevoke = false
    @State private var confirmForget = false
    @State private var submitting = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("连接信息") {
                    LabeledContent("电脑", value: host.name)
                    VStack(alignment: .leading, spacing: 6) { Text("HTTPS Origin").font(.caption).foregroundStyle(.secondary); Text(host.origin).textSelection(.enabled) }
                    VStack(alignment: .leading, spacing: 6) { Text("设备编号").font(.caption).foregroundStyle(.secondary); Text(host.deviceID).font(.caption.monospaced()).textSelection(.enabled) }
                }
                Section {
                    Button("撤销授权并删除电脑", role: .destructive) { confirmRevoke = true }.disabled(submitting)
                    Button("仅忘记此设备的记录", role: .destructive) { confirmForget = true }.disabled(submitting)
                } footer: {
                    Text("撤销会通知电脑使当前设备凭据失效；只忘记记录不会撤销电脑端授权。电脑无法连接时，应稍后在电脑端撤销此设备。")
                }
                if submitting { Section { ProgressView("正在处理…") } }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section("关于") {
                    Text("ChatGPT Remote 0.1.0").font(.headline)
                    Text("非 OpenAI 官方应用。参考 DSH Mobile 的远程访问设计；仅适配电脑上的 Codex app-server。")
                    Text("本版本不提供 APNs、后台持续运行或普通 ChatGPT 云聊天同步。")
                }.font(.caption)
            }
            .navigationTitle("电脑设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(submitting) } }
            .confirmationDialog("撤销这台设备在电脑上的授权？", isPresented: $confirmRevoke, titleVisibility: .visible) {
                Button("撤销并删除", role: .destructive) { remove(revoke: true) }
            }
            .confirmationDialog("仅删除本机记录？电脑端授权仍有效。", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("仅忘记记录", role: .destructive) { remove(revoke: false) }
            }
            .interactiveDismissDisabled(submitting)
        }
    }

    private func remove(revoke: Bool) {
        submitting = true; error = nil
        Task {
            do { try await model.remove(host, revoke: revoke); dismiss() }
            catch { self.error = error.localizedDescription }
            submitting = false
        }
    }
}

struct ThreadListView: View {
    @EnvironmentObject private var model: AppModel
    let host: HostProfile
    @State private var search = ""
    @State private var showSettings = false

    private var filtered: [RemoteThread] {
        guard !search.isEmpty else { return model.threads }
        return model.threads.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.preview.localizedCaseInsensitiveContains(search) || $0.cwd.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Circle().fill(model.connected ? Color.green : Color.orange).frame(width: 7, height: 7)
                    Text(model.connectionNote).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if model.loadingThreads { ProgressView().controlSize(.small) }
                }
            }
            if !model.requests.isEmpty {
                Section {
                    Label("有 \(model.requests.count) 个待处理请求，请打开对应会话。", systemImage: "hand.raised.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                }
            }
            Section("会话") {
                ForEach(filtered) { thread in
                    NavigationLink { ConversationView(thread: thread) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Text(thread.title).font(.headline).lineLimit(2)
                                if thread.running { Image(systemName: "waveform").font(.caption).foregroundStyle(.teal) }
                            }
                            if !thread.cwd.isEmpty { Label(thread.cwd, systemImage: "folder").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                            HStack {
                                if model.requests.contains(where: { $0.threadID == thread.id }) { Label("等待确认", systemImage: "hand.raised").foregroundStyle(.orange) }
                                Spacer()
                                if let date = thread.updatedAt { Text(date, style: .relative).foregroundStyle(.tertiary) }
                            }.font(.caption)
                        }.padding(.vertical, 5)
                    }
                }
                if filtered.isEmpty, !model.loadingThreads {
                    Text(search.isEmpty ? "还没有可显示的本地会话。请检查电脑端 Codex 登录与数据目录。" : "已加载的会话中没有匹配结果。")
                        .foregroundStyle(.secondary).font(.subheadline).padding(.vertical)
                }
                if model.threadCursor != nil {
                    Button("加载更多会话") { Task { await model.refreshThreads(more: true) } }.disabled(model.loadingThreads)
                }
            }
            Section { Text("搜索范围为已加载会话。远程操作前，请先让电脑端同一会话停止运行。") }.font(.caption).foregroundStyle(.secondary)
        }
        .navigationTitle(host.name).navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, prompt: "搜索会话或工作目录")
        .refreshable { await model.refreshThreads() }
        .toolbar { ToolbarItem(placement: .navigationBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("电脑设置") } }
        .sheet(isPresented: $showSettings) { HostSettingsView(host: host) }
        .task(id: host.id) { await model.connect(host) }
    }
}
