import Foundation

/// Mac: what closing the last main window does. Kept per device.
public enum CloseBehavior: String, CaseIterable, Sendable {
    /// The app keeps running, with an icon in the menu bar (the default).
    case menuBar
    /// The app quits.
    case quit

    public static let defaultsKey = "ivy.closeBehavior"

    /// The stored choice; `.menuBar` when unset or unreadable.
    public static func current(_ defaults: UserDefaults = .standard) -> CloseBehavior {
        defaults.string(forKey: defaultsKey).flatMap(CloseBehavior.init(rawValue:)) ?? .menuBar
    }
}
