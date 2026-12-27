import SwiftUI
import UIKit

struct HostListView: View {
    @Environment(\.remoteAccent) private var remoteAccent
    @EnvironmentObject private var model: AppModel
    #if LAN_UI_TEST && targetEnvironment(simulator)
    @State private var adding = ProcessInfo.processInfo.arguments.contains("-PreviewPairing")
    #else
    @State private var adding = false
    #endif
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
                            Text("手机和电脑接入同一局域网，电脑双击 Start-LAN.cmd，再用本应用扫码。")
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
    @State private var certificatePin: String?
    @State private var scannedAddress: String?
    @State private var deviceName = UIDevice.current.model
    @State private var scanner = false
    @State private var submitting = false
    @State private var error: String?
    @FocusState private var editing: Field?
    private enum Field: Hashable { case address, code, name }

    private var hasCode: Bool { !pairingCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var validForm: Bool {
        !submitting && hasCode && !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (certificatePin == nil || address == scannedAddress)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    scanSection
                    addressSection
                    pairingSection
                    if let error {
                        Section {
                            Label {
                                Text(verbatim: error).font(.subheadline).foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } icon: {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            }
                        }
                    }
                    Section {
                        Text("只添加你信任的电脑。配对后，本机可查看会话、发送指令和批准工具操作。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }.listRowBackground(Color.clear).id("pair-end")
                }
                .scrollDismissesKeyboard(.interactively)
                .disabled(submitting)
                .onChange(of: error) { value in
                    if value != nil {
                        DispatchQueue.main.async { withAnimation { proxy.scrollTo("pair-end", anchor: .bottom) } }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if editing == nil || submitting {
                    Button(action: submit) {
                        HStack {
                            if submitting { ProgressView() }
                            Text(submitting ? "正在配对…" : "配对并添加").bold()
                        }.frame(maxWidth: .infinity).padding(.vertical, 4)
                    }.remoteAction(prominent: true).controlSize(.large)
                        .disabled(!validForm)
                        .padding(.horizontal, 20).padding(.vertical, 8)
                        .background(.bar)
                }
            }
            .sheet(isPresented: $scanner) {
                PairScanner { origin, code, pin in
                    address = origin; scannedAddress = origin; certificatePin = pin
                    pairingCode = code; error = nil; scanner = false
                }
            }
            .navigationTitle("添加电脑").navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { pairingCode = ""; dismiss() }.disabled(submitting)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { editing = nil }
                }
            }
            .interactiveDismissDisabled(submitting)
            #if LAN_UI_TEST && targetEnvironment(simulator)
            .onAppear {
                guard ProcessInfo.processInfo.arguments.contains("-PreviewScanned") else { return }
                address = "https://192.168.12.34:8787/"
                scannedAddress = address
                certificatePin = String(repeating: "a1b2c3d4", count: 8)
                pairingCode = "0000-0000-0000-0000"
            }
            #endif
        }
    }

    private var scanSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Label("同一局域网配对", systemImage: "wifi").font(.headline)
                Text("手机和电脑连接同一个路由器。电脑双击 Start-LAN.cmd，再用这里的扫码按钮连接。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    editing = nil; scanner = true
                } label: {
                    Label("扫描电脑配对二维码", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                }.remoteAction(prominent: true)
            }.padding(.vertical, 6)
            NavigationLink { ConnectGuide() } label: {
                Label("手机与电脑怎么连接？", systemImage: "questionmark.circle")
            }
        }
    }

    private var addressSection: some View {
        Section("电脑地址") {
            if let pin = certificatePin {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: address).foregroundStyle(.primary).textSelection(.enabled)
                    Label("已锁定局域网证书指纹", systemImage: "lock.shield.fill").font(.subheadline.bold())
                    Text(verbatim: "SHA-256  \(pin.prefix(12))…\(pin.suffix(8))")
                        .font(.caption.monospaced()).textSelection(.enabled)
                    Text("连接时会核对指纹。更换电脑或地址后，请重新扫码。")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.vertical, 4)
                Button("清除扫码信息，改为手动输入") {
                    address = ""; scannedAddress = nil; certificatePin = nil
                    pairingCode = ""; error = nil; editing = .address
                }
            } else {
                TextField("https://your-computer.example", text: Binding(
                    get: { address },
                    set: { value in
                        if value != address {
                            pairingCode = ""; scannedAddress = nil; error = nil
                            address = value
                        }
                    }
                ))
                .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never)
                .autocorrectionDisabled().focused($editing, equals: .address).submitLabel(.next)
                .onSubmit { editing = .code }
                Text("手动输入仅适用于有系统可信证书的 HTTPS 地址。局域网请扫码，或在扫码页粘贴电脑显示的完整配对链接。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var pairingSection: some View {
        Section("配对") {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("配对码").font(.subheadline.bold())
                    Spacer()
                    if hasCode {
                        Label("已填写", systemImage: "checkmark.circle.fill").font(.caption)
                    } else {
                        Text("未填写").font(.caption).foregroundStyle(.secondary)
                    }
                }
                SecureField("电脑显示的配对码", text: $pairingCode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textContentType(.oneTimeCode).focused($editing, equals: .code)
                    .accessibilityLabel("配对码").submitLabel(.next)
                    .onSubmit { editing = .name }
                    .onChange(of: pairingCode) { _ in error = nil }
            }.padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 6) {
                Text("本机名称").font(.subheadline.bold())
                TextField("本机名称", text: $deviceName)
                    .focused($editing, equals: .name).submitLabel(.done)
                    .onChange(of: deviceName) { _ in error = nil }
            }.padding(.vertical, 4)
        }
    }

    private func submit() {
        guard validForm else { return }
        editing = nil; submitting = true; error = nil
        let endpoint = address, code = pairingCode, name = deviceName, pin = certificatePin
        Task {
            defer { submitting = false }
            do {
                try await model.pair(address: endpoint, code: code, deviceName: name, certificatePin: pin)
                pairingCode = ""; dismiss()
            } catch {
                self.error = pairingFailure(error)
            }
        }
    }

    private func pairingFailure(_ failure: Error) -> String {
        if let remote = failure as? RemoteError {
            switch remote.code {
            case "PAIRING_FAILED", "INVALID_CODE":
                return "配对码无效、已使用或已过期。在电脑窗口输入 pair 回车，再扫描新二维码。"
            case "RATE_LIMITED": return "配对次数过多。请等待一分钟，再核对配对码重试。"
            case "DEVICE_LIMIT": return "电脑已达到配对上限。请先在电脑端撤销不再使用的设备。"
            case "INVALID_DEVICE_NAME": return "本机名称需为 1 至 80 个可打印字符。"
            case "CODEX_UNAVAILABLE": return "电脑端 Codex 未就绪。请重启电脑端并重新扫码。"
            case "HOST_REJECTED", "ORIGIN_REJECTED": return "地址与电脑当前设置不符，请扫描最新的配对二维码。"
            default: return remote.message
            }
        }
        if let urlError = failure as? URLError {
            switch urlError.code {
            case .cannotFindHost, .dnsLookupFailed:
                if URL(string: address)?.host?.lowercased().hasSuffix(".ts.net") == true {
                    return "这是 Tailscale 远程地址，手机暂时找不到它。使用局域网时，请在电脑双击 Start-LAN.cmd，再重新扫码。"
                }
                return "找不到电脑地址。请确认手机和电脑连接同一局域网，再扫描最新二维码。"
            case .notConnectedToInternet, .dataNotAllowed:
                return "网络不可用。请连接 Wi-Fi，并在系统设置 → 隐私与安全性 → 本地网络中允许本应用访问。"
            case .timedOut, .cannotConnectToHost, .networkConnectionLost:
                return "连接不上电脑。请检查同一局域网、本地网络权限、电脑端窗口和防火墙，再重新扫码。"
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid, .secureConnectionFailed, .cancelled, .userCancelledAuthentication:
                return "未能验证安全连接。请核对电脑和手机时间，只扫描你信任的电脑刚生成的二维码。"
            default: break
            }
        }
        return "配对未完成。请检查网络及电脑端状态，再扫描最新二维码重试。"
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
            Section("1 · 使用同一个路由器") {
                Text("手机连接家里的 Wi-Fi。电脑可以连同一 Wi-Fi，也可以用网线连接同一个路由器。无需 Tailscale。")
            }
            Section("2 · 在 Windows 启动电脑端") {
                Text("登录电脑上的 Codex，确保已安装 Node.js 24 或更高版本。解压新版电脑端 ZIP，双击 codex-remote 文件夹里的 Start-LAN.cmd。")
                Text("保持电脑唤醒，保留显示二维码的窗口。若 Windows 弹出防火墙提示，只允许受信任的专用网络。")
            }
            Section("3 · 用本应用扫码") {
                Text("返回“添加电脑”，点“扫描电脑配对二维码”，对准电脑上的局域网二维码。不要使用系统相机或 Safari。")
                Text("核对电脑地址后点“配对并添加”。首次连接时请允许访问本地网络。局域网证书指纹由二维码提供，无需安装证书。")
                Text("配对码只能使用一次，10 分钟后过期。可在电脑窗口输入 pair 并按回车，再扫描新二维码。不要分享二维码或链接。")
            }
            Section("连不上怎么办？") {
                Text("在系统设置 → 隐私与安全性 → 本地网络中开启本应用的权限。检查两端是否在同一局域网，避开访客网络及设备隔离。")
                Text("电脑地址变更或出现旧的 .ts.net 域名时，重新运行 Start-LAN.cmd 并扫描新二维码。")
            }
        }
        .navigationTitle("连接指南").navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
    }
}
