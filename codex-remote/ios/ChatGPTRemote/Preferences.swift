import SwiftUI
import UserNotifications

private final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(UserDefaults.standard.bool(forKey: "alerts.enabled") ? [.banner, .sound] : [])
    }
}

// Keep the original stored identifiers, so upgrading does not reset a chosen accent.
private enum RemoteTone: String, CaseIterable, Identifiable {
    case mint, blue, purple, pink
    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .mint: return "青绿"
        case .blue: return "蓝色"
        case .purple: return "紫色"
        case .pink: return "粉色"
        }
    }
    var value: Color {
        switch self {
        case .mint: return .teal
        case .blue: return .blue
        case .purple: return .purple
        case .pink: return .pink
        }
    }
}

private struct RemoteAccentKey: EnvironmentKey {
    static var defaultValue: Color { .teal }
}
extension EnvironmentValues {
    var remoteAccent: Color {
        get { self[RemoteAccentKey.self] }
        set { self[RemoteAccentKey.self] = newValue }
    }
}
private struct RemoteAppearance: ViewModifier {
    @AppStorage("ui.lang") private var language = ""
    @AppStorage("ui.theme") private var theme = "auto"
    @AppStorage("ui.color") private var color = "mint"
    @AppStorage("ui.size") private var size = "auto"
    @Environment(\.dynamicTypeSize) private var systemSize
    func body(content: Content) -> some View {
        let accent = (RemoteTone(rawValue: color) ?? .mint).value
        content
            .onAppear { UNUserNotificationCenter.current().delegate = AlertPresenter.shared }
            .environment(\.locale, language.isEmpty ? Locale.autoupdatingCurrent : Locale(identifier: language))
            .preferredColorScheme(theme == "auto" ? nil : (theme == "dark" ? .dark : .light))
            .environment(\.remoteAccent, accent)
            .tint(accent)
            .dynamicTypeSize(size == "auto" ? systemSize : (size == "large" ? .xxLarge : .medium))
    }
}
extension View {
    func remotePreferences() -> some View { modifier(RemoteAppearance()) }
}

/// Apply native glass only to controls. Text, command previews and list rows remain content.
private struct RemoteActionStyle: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let prominent: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !reduceTransparency {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        } else if prominent { content.buttonStyle(.borderedProminent) }
        else { content.buttonStyle(.bordered) }
    }
}
extension View {
    func remoteAction(prominent: Bool = false) -> some View {
        modifier(RemoteActionStyle(prominent: prominent))
    }
}

private struct AccentChoices: View {
    @Binding var selection: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var selected: RemoteTone { RemoteTone(rawValue: selection) ?? .mint }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("强调色") { Text(selected.title).foregroundStyle(.secondary) }
            if #available(iOS 26.0, *), !reduceTransparency {
                GlassEffectContainer(spacing: 6) { swatches }
            } else { swatches }
        }.padding(.vertical, 5)
    }
    private var swatches: some View {
        HStack(spacing: 12) {
            ForEach(RemoteTone.allCases) { choice in
                Button { selection = choice.rawValue } label: {
                    sample(choice)
                        .frame(width: 46, height: 46)
                        .contentShape(Circle())
                }.buttonStyle(.plain)
                    .accessibilityLabel(Text(choice.title))
                    .accessibilityAddTraits(selected == choice ? .isSelected : [])
            }
        }.frame(maxWidth: .infinity, alignment: .center)
    }
    @ViewBuilder private func sample(_ tone: RemoteTone) -> some View {
        let mark = Image(systemName: "checkmark")
            .font(.body.weight(.bold)).foregroundStyle(.white)
            .shadow(color: .black.opacity(0.4), radius: 1)
            .opacity(selected == tone ? 1 : 0)
            .frame(width: 38, height: 38)
        if #available(iOS 26.0, *), !reduceTransparency {
            mark.glassEffect(.regular.tint(tone.value).interactive(), in: Circle())
        } else {
            mark.background(tone.value, in: Circle())
        }
    }
}

enum RemoteAlerts {
    static let options = [("completed", "任务完成"), ("failed", "任务失败"), ("interrupted", "任务已停止"),
                          ("error", "执行异常"), ("approval", "等待审批"), ("input", "等待回答")]
    static func post(_ category: String) {
        let store = UserDefaults.standard
        guard store.bool(forKey: "alerts.enabled"), store.object(forKey: "alerts." + category) as? Bool != false,
              let title = options.first(where: { $0.0 == category })?.1 else { return }
        let message = UNMutableNotificationContent()
        message.title = "ChatGPT Remote"
        message.body = title
        message.sound = .default
        let request = UNNotificationRequest(identifier: "remote." + category, content: message,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false))
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

struct PreferencesView: View {
    @AppStorage("ui.lang") private var language = ""
    @AppStorage("ui.theme") private var theme = "auto"
    @AppStorage("ui.color") private var color = "mint"
    @AppStorage("ui.size") private var size = "auto"
    @AppStorage("alerts.enabled") private var alerts = false
    @State private var denied = false
    private let languages = [("zh-Hans","简体中文"),("en","English"),("it","Italiano"),("ja","日本語"),
                             ("ko","한국어"),("es","Español"),("fr","Français"),("de","Deutsch")]
    var body: some View {
        Form {
            Section("外观") {
                Picker("语言", selection: $language) {
                    Text("跟随系统").tag("")
                    ForEach(languages, id: \.0) { entry in Text(verbatim: entry.1).tag(entry.0) }
                }
                Picker("主题", selection: $theme) {
                    Text("跟随系统").tag("auto"); Text("浅色").tag("light"); Text("深色").tag("dark")
                }
                AccentChoices(selection: $color)
                Picker("字号", selection: $size) {
                    Text("跟随系统").tag("auto"); Text("紧凑").tag("compact"); Text("大字").tag("large")
                }
            }
            Section {
                Toggle("本机提醒", isOn: Binding(get: { alerts }, set: { value in
                    if !value {
                        alerts = false
                        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
                        return
                    }
                    Task {
                        do { alerts = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
                        catch { alerts = false }
                        denied = !alerts
                    }
                }))
                if denied { Text("请在 iOS 系统设置中允许本应用发送通知。").foregroundStyle(.secondary) }
                if alerts {
                    ForEach(RemoteAlerts.options, id: \.0) { option in
                        AlertToggle(category: option.0, title: option.1)
                    }
                }
            } header: { Text("通知") } footer: {
                Text("仅提示已收到的事件，不显示消息正文。锁屏或切到后台后，原生应用不保证持续接收。需持续提醒时，请使用主屏幕 Web App 并开启网页推送。")
            }
            Section("关于") {
                LabeledContent("版本", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                Text("Codex 非官方配套客户端。技能阅读器不会自动执行技能，插入后请检查并手动发送。").font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
    }
}

private struct AlertToggle: View {
    let title: String
    @AppStorage private var enabled: Bool
    init(category: String, title: String) {
        self.title = title
        _enabled = AppStorage(wrappedValue: true, "alerts." + category)
    }
    var body: some View { Toggle(LocalizedStringKey(title), isOn: $enabled) }
}
