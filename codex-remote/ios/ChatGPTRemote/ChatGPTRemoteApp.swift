import SwiftUI

@main
struct ChatGPTRemoteApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            HostListView()
                .environmentObject(model)
                .remotePreferences()
                .tint(.teal)
                .onChange(of: phase) { value in model.setForeground(value == .active) }
                .alert("连接提示", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                    Button("知道了", role: .cancel) { model.errorMessage = nil }
                } message: { Text(model.errorMessage ?? "") }
        }
    }
}
