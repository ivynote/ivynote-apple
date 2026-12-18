import IvynoteKit
import SwiftUI

@main
struct IvynoteApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(CloseBehavior.defaultsKey) private var closeBehavior: CloseBehavior = .menuBar
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @State private var catalog: LibraryCatalog = {
        let c = LibraryCatalog()
        c.migrateLegacy()
        return c
    }()
    @State private var uploads = BackgroundUploadManager()

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView()
                .environment(catalog)
                .environment(uploads)
                .interfaceLanguage()
                .task {
                    #if os(macOS)
                    appDelegate.uploads = uploads
                    #endif
                    uploads.scanPendingUploads(catalog: catalog)
                }
                .onChange(of: scenePhase) { _, phase in
                    uploads.handleScenePhase(phase, catalog: catalog)
                }
        }
        #if os(macOS)
        .defaultSize(width: 1100, height: 760)
        #endif

        #if os(macOS)
        Settings {
            MacSettingsView()
                .interfaceLanguage()
        }

        // Shown while closing the window keeps the app running, so it can be
        // found and quit from the menu bar.
        MenuBarExtra(L.appName, systemImage: "leaf", isInserted: Binding(
            get: { closeBehavior == .menuBar },
            // Removed from the menu bar by hand (⌘-drag): closing quits again.
            set: { if !$0 { closeBehavior = .quit } }
        )) {
            MenuBarContent()
                .interfaceLanguage()
        }
        #endif
    }
}

/// The open library, or the list of libraries when none is open.
struct RootView: View {
    @Environment(LibraryCatalog.self) private var catalog

    var body: some View {
        #if DEBUG
        if let fixturePath = UserDefaults.standard.string(forKey: "ivyRenderFixture"),
           let markdown = try? String(contentsOfFile: fixturePath, encoding: .utf8) {
            let isDark = UserDefaults.standard.string(forKey: "ivyRenderTheme") == "dark"
            DebugRenderFixtureView(markdown: markdown, theme: isDark ? .dark : .light)
        } else {
            mainContent
        }
        #else
        mainContent
        #endif
    }

    private var mainContent: some View {
        Group {
            if let ref = catalog.active {
                LibraryRoot(ref: ref)
                    // Another library is another world: fresh state for it.
                    .id(ref.id)
            } else {
                LibrariesView()
            }
        }
        .animation(.default, value: catalog.activeID)
    }
}
