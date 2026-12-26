import SwiftUI
import UIKit

struct HostListView: View {
    @Environment(\.remoteAccent) private var remoteAccent
    @EnvironmentObject private var model: AppModel
    @State private var adding = false
    @State private var settingsHost: HostProfile?
    @State private var preferences = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Image(systemName: "laptopcomputer.and.iphone")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(.tint)
                                .frame(width: 58, height: 58)
                                .background(remoteAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                            VStack(alignment: .leading, spacing: 4) {
                                Text("工作，随时接续").font(.title3.bold())
                                Text("连接你的电脑，继续 Codex 会话").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Text("非官方客户端 · 仅连接本地 Codex，会话与工具仍在电脑运行。不连接普通 ChatGPT 云聊天。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 8)
                }

                Section {
                    NavigationLink { LocalSkillReader() } label: {
                        Label("本地技能阅读器", systemImage: "books.vertical")
                    }
                } footer: { Text("无需配对，直接打开 iPhone 或 iPad 上的 SKILL.md。") }
                Section("我的电脑") {
                    if model.hosts.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "personalhotspot").font(.largeTitle).foregroundStyle(.tertiary)
                            Text("添加第一台电脑").font(.headline)
                            Text("先在电脑启动 Codex Remote Host，再使用 HTTPS 地址与配对码连接。")
                                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            Button { adding = true } label: { Label("添加电脑", systemImage: "plus") }
                                .controlSize(.large).remoteAction(prominent: true)
                        }.frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                    ForEach(model.hosts) { host in
                        NavigationLink { ThreadListView(host: host) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "desktopcomputer").font(.title2).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(host.name).font(.headline)
                                    Text(host.origin).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if let reachable = model.hostReachability[host.id] {
                                    Text(reachable ? "可达" : "离线").font(.caption2).foregroundStyle(reachable ? remoteAccent : Color.secondary)
                                    Circle().fill(reachable ? Color.green : Color.gray).frame(width: 7, height: 7)
                                }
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
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) { Button { preferences = true } label: { Image(systemName: "slider.horizontal.3") }.accessibilityLabel("偏好设置") }
                ToolbarItem(placement: .navigationBarTrailing) { Button { adding = true } label: { Image(systemName: "plus.circle.fill") }.accessibilityLabel("添加电脑") }
            }
            .refreshable { await model.probeHosts() }
            .task { while !Task.isCancelled { await model.probeHosts(); do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return } } }
            .sheet(isPresented: $preferences) { NavigationStack { PreferencesView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { preferences = false } } } } }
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
    @State private var scanner = false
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
                Section {
                    Button { scanner = true } label: {
                        Label("扫描电脑配对二维码", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.remoteAction(prominent: true).listRowBackground(Color.clear)
                    NavigationLink { ConnectGuide() } label: { Label("手机与电脑怎么连接？", systemImage: "questionmark.circle") }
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
                    }.remoteAction(prominent: true).controlSize(.large)
                        .listRowBackground(Color.clear)
                        .disabled(submitting || address.isEmpty || pairingCode.isEmpty || deviceName.isEmpty)
                }
            }
            .sheet(isPresented: $scanner) { PairScanner { origin, code in address = origin; pairingCode = code; scanner = false } }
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
                Section("电脑管理") {
                    NavigationLink { DeviceManagementView() } label: { Label("配对设备", systemImage: "iphone.gen3.radiowaves.left.and.right") }
                    NavigationLink { DiagnosticsView() } label: { Label("连接诊断", systemImage: "stethoscope") }
                }.disabled(model.currentHost?.id != host.id)
                Section("关于") {
                    Text("ChatGPT Remote " + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")).font(.headline)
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
    @Environment(\.remoteAccent) private var remoteAccent
    @EnvironmentObject private var model: AppModel
    let host: HostProfile
    @State private var search = ""
    @State private var showSettings = false
    @State private var showNewThread = false
    @State private var showWorkspace = false
    @State private var showBooks = false
    @AppStorage("remote.sidebarWidth") private var preferredWidth = 320.0
    @GestureState private var drag: CGFloat = 0
    @State private var navigateCreated = false
    @State private var selectedThread: RemoteThread?
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var filtered: [RemoteThread] {
        guard !search.isEmpty else { return model.threads }
        return model.threads.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.preview.localizedCaseInsensitiveContains(search) || $0.cwd.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        Group {
            if sizeClass == .regular {
                HStack(spacing: 0) {
                    threadList.frame(width: min(420, max(230, CGFloat(preferredWidth) + drag)))
                    ZStack {
                        Divider()
                        Capsule().fill(Color.secondary.opacity(0.6)).frame(width: 4, height: 40)
                    }
                    .frame(width: 16).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($drag) { value, state, _ in state = value.translation.width }
                        .onEnded { value in preferredWidth = min(420, max(230, preferredWidth + Double(value.translation.width))) })
                    .accessibilityLabel("拖动调节会话栏宽度")
                    if let selectedThread { ConversationView(thread: selectedThread).id(selectedThread.id) }
                    else {
                        VStack(spacing: 14) {
                            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 48)).foregroundStyle(remoteAccent.opacity(0.6))
                            Text("选择一段会话，继续工作").font(.title2.bold())
                            Text("消息与工具留在电脑，手机和平板负责连接。") .foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else { threadList }
        }
    }

    private var threadList: some View {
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
            Section {
                Button { showBooks = true } label: { Label("技能阅读器", systemImage: "books.vertical") }
            }
            Section("会话") {
                ForEach(filtered) { thread in
                    if sizeClass == .regular {
                        Button { selectedThread = thread } label: { threadLabel(thread) }
                            .buttonStyle(.plain)
                            .listRowBackground(selectedThread?.id == thread.id ? remoteAccent.opacity(0.1) : Color.clear)
                    } else {
                        NavigationLink { ConversationView(thread: thread) } label: { threadLabel(thread) }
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
                .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button { showWorkspace = true } label: { Image(systemName: "folder") }.accessibilityLabel("工作区文件")
                Button { showNewThread = true } label: { Image(systemName: "square.and.pencil") }.accessibilityLabel("新建会话")
                Button { showSettings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("电脑设置")
            }
        }
        .sheet(isPresented: $showBooks) { SkillReaderView() }
        .sheet(isPresented: $showWorkspace) { WorkspaceBrowserView() }
        .sheet(isPresented: $showNewThread) { NewThreadView { thread in selectedThread = thread; if sizeClass != .regular { navigateCreated = true } } }
        .navigationDestination(isPresented: $navigateCreated) { if let selectedThread { ConversationView(thread: selectedThread) } }
        .sheet(isPresented: $showSettings) { HostSettingsView(host: host) }
        .task(id: host.id) { await model.connect(host) }
    }
    private func threadLabel(_ thread: RemoteThread) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(thread.title).font(.headline).foregroundStyle(.primary).lineLimit(2)
                if thread.running { Image(systemName: "waveform").font(.caption).foregroundStyle(.tint) }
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

private struct ConnectGuide: View {
    var body: some View {
        List {
            Section("1 · 连接到同一私有网络") {
                Text("电脑安装并登录 Codex，准备 Node.js 24 或更高版本。在电脑和 iPhone 上安装 Tailscale、登录同一网络并保持连接。")
            }
            Section("2 · 在 Windows PowerShell 中运行") {
                command("tailscale serve --bg http://127.0.0.1:8787")
                command("tailscale serve status")
                Text("首次使用时，按 Tailscale 的提示开启 Serve。记下状态中显示的 https://…ts.net 地址。不要使用 127.0.0.1 作为手机地址。")
            }
            Section("3 · 启动电脑端") {
                Text("解压电脑端 ZIP，双击 codex-remote 目录中的 Start-Host.cmd，粘贴刚才的 HTTPS 地址并回车。保持窗口打开。")
            }
            Section("4 · 在此设备配对") {
                Text("返回“添加电脑”，扫描电脑窗口里的二维码。核对地址后点“配对并添加”。也可手动输入 HTTPS 地址、一次性配对码和设备名。")
                Text("配对码仅用一次，10 分钟后失效。在电脑主机窗口输入 pair 可生成新码。请勿分享配对信息。")
            }
            Section("如果连接失败") {
                Text("先用本机 Safari 打开同一 HTTPS 地址，出现配对页就说明网络可达，不用在网页另行配对。若打不开，请确认电脑未休眠、主机仍运行，两端 Tailscale 均在线且允许互访。")
            }
        }.navigationTitle("连接指南").navigationBarTitleDisplayMode(.inline)
    }
    private func command(_ value: String) -> some View {
        Text(verbatim: value).font(.system(.subheadline, design: .monospaced))
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
