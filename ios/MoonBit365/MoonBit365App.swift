import SwiftUI

@main struct MoonBit365App: App {
    var body: some Scene {
        WindowGroup { ConsoleScreen().ignoresSafeArea() }
    }
}

private struct ConsoleScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ConsoleController { ConsoleController() }
    func updateUIViewController(_ controller: ConsoleController, context: Context) {}
}
