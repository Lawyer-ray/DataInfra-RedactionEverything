import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // File-open and quit events may arrive before a SwiftUI window appears.
    lazy var model = AppModel()
    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first {
            DispatchQueue.main.async { self.model.open(url: url) }
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = self.model
        Task { @MainActor in
            await model.prepareForTermination()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async { self.model.applyAppearance() }
        // Support `RedactionApp <file>` CLI invocation (dev/test automation).
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let path = args.first, FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.model.open(url: url) }
        }
    }
}

@main
struct RedactionEverythingApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var sidebar = SidebarState()
    var body: some Scene {
        WindowGroup("RedactionEverything") {
            ContentView()
                .environmentObject(delegate.model)
                .environmentObject(sidebar)
                .frame(minWidth: 1040, minHeight: 680)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open File…") { delegate.model.pickFile() }.keyboardShortcut("o")
            }
        }
    }
}
