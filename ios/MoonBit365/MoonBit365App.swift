import SwiftUI

@main struct MoonBit365App: App {
    @UIApplicationDelegateAdaptor(PushNotifications.self) private var push
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup { ConsoleScreen(push: push).ignoresSafeArea() }
            .onChange(of: phase) { _, phase in
                if phase == .active { push.refresh() }
            }
    }
}

private struct ConsoleScreen: UIViewControllerRepresentable {
    let push: PushNotifications
    func makeUIViewController(context: Context) -> ConsoleController {
        ConsoleController(websiteDataStore: .default(), pageDefaults: .standard, push: push)
    }
    func updateUIViewController(_ controller: ConsoleController, context: Context) {}
}
