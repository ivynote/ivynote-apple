#if os(macOS)
import AppKit
import IvynoteKit
import SwiftUI

/// Mac lifecycle: whether closing the last window quits, and saving before quit.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set by the app once its scene is up; flushed before quitting.
    weak var uploads: BackgroundUploadManager?
    private var terminating = false

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        CloseBehavior.current() == .quit
    }

    /// Every quit (⌘Q, the menu bar item, the Dock, logout, closing the last
    /// window in "quit" mode) saves and gives pending changes one short push.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let uploads, !terminating else { return .terminateNow }
        terminating = true
        // AppKit runs the main run loop in a common mode until the reply, so
        // main-actor tasks keep running meanwhile.
        Task { @MainActor in
            await uploads.flushBeforeQuit()
            self.allowTermination(sender)
        }
        // Never hold up a quit (or a logout) for long: offline, slow server.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            self.allowTermination(sender)
        }
        return .terminateLater
    }

    private var replied = false

    private func allowTermination(_ sender: NSApplication) {
        guard !replied else { return }
        replied = true
        sender.reply(toApplicationShouldTerminate: true)
    }
}

/// Finds the main note window, or opens one.
@MainActor
enum MainWindowFinder {
    static let id = "main"

    static func isMainWindow(_ window: NSWindow) -> Bool {
        guard window.isVisible || window.isMiniaturized else { return false }
        let identifier = window.identifier?.rawValue ?? ""
        // SwiftUI names WindowGroup windows "<scene id>-AppWindow-<n>".
        if identifier.hasPrefix(id) { return true }
        return window.canBecomeMain && window.styleMask.contains(.titled)
            && !(window is NSPanel) && !identifier.localizedCaseInsensitiveContains("settings")
    }

    static func show(_ openWindow: OpenWindowAction) {
        NSApp.activate()
        if let window = NSApp.windows.first(where: isMainWindow) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: id)
        }
    }
}

/// The menu of the menu bar item.
struct MenuBarContent: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(L.openApp) { MainWindowFinder.show(openWindow) }
        Divider()
        Button(L.quitApp) { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// Settings (⌘,): device preferences of the Mac app.
struct MacSettingsView: View {
    @AppStorage(CloseBehavior.defaultsKey) private var closeBehavior: CloseBehavior = .menuBar

    var body: some View {
        Form {
            Section {
                Picker(L.closeWindowAction, selection: $closeBehavior) {
                    Text(L.closeToMenuBar).tag(CloseBehavior.menuBar)
                    Text(L.closeQuits).tag(CloseBehavior.quit)
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text(closeBehavior == .menuBar ? L.closeToMenuBarHint : L.closeQuitsHint)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .navigationTitle(L.general)
    }
}
#endif
