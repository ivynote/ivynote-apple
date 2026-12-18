import Foundation
import Testing
@testable import IvynoteKit

@Suite struct CloseBehaviorTests {
    @Test func defaultsToMenuBarAndReadsTheStoredChoice() {
        let name = "ivy.test.close.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(CloseBehavior.current(defaults) == .menuBar)
        defaults.set(CloseBehavior.quit.rawValue, forKey: CloseBehavior.defaultsKey)
        #expect(CloseBehavior.current(defaults) == .quit)
        defaults.set(CloseBehavior.menuBar.rawValue, forKey: CloseBehavior.defaultsKey)
        #expect(CloseBehavior.current(defaults) == .menuBar)
        // Anything unknown (a future value, a damaged plist) keeps the default.
        defaults.set("tray", forKey: CloseBehavior.defaultsKey)
        #expect(CloseBehavior.current(defaults) == .menuBar)
    }

    @Test func stringsExistInBothLanguages() {
        for s in [ZhStrings() as any Strings, EnStrings()] {
            #expect(!s.closeWindowAction.isEmpty)
            #expect(!s.closeToMenuBar.isEmpty)
            #expect(!s.closeQuits.isEmpty)
            #expect(!s.openApp.isEmpty)
            #expect(!s.quitApp.isEmpty)
        }
    }
}
