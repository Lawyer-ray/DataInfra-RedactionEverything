import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first {
            DispatchQueue.main.async { self.model?.open(url: url) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.model?.applyAppearance() }
        // Support `RedactionApp <file>` CLI invocation (dev/test automation).
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let path = args.first, FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.model?.open(url: url) }
        }
    }
}

@main
struct RedactionEverythingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    @StateObject private var sidebar = SidebarState()
    var body: some Scene {
        WindowGroup("RedactionEverything") {
            ContentView()
                .environmentObject(model)
                .environmentObject(sidebar)
                .frame(minWidth: 1040, minHeight: 680)
                .onAppear { delegate.model = model }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open File…") { model.pickFile() }.keyboardShortcut("o")
            }
        }
    }
}
