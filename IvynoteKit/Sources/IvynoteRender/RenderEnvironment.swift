import Foundation
import IvynoteKit

/// Configuration controlling visual presentation of a rendered Markdown note.
public struct RenderConfiguration: Sendable {
    public var theme: RenderTheme
    public var variant: RenderVariant
    /// User base font size preference (13–22pt); `nil` uses the variant/prose default.
    public var baseFontSize: Double?
    /// Available text column width in points (excluding outer horizontal padding).
    public var columnWidth: Double
    /// Viewport height in points, used to resolve `image.maxHeight` (`70vh`).
    public var viewportHeight: Double
    /// Whether task checkboxes respond to taps/clicks.
    public var interactiveTasks: Bool
    /// Interface strings for notices, due labels, and accessibility.
    public var strings: any Strings
    /// Reference date for due chip relative labels and overdue highlighting.
    public var today: Tasks.Due

    public init(
        theme: RenderTheme = .light,
        variant: RenderVariant = .standard,
        baseFontSize: Double? = nil,
        columnWidth: Double = 680,
        viewportHeight: Double = 800,
        interactiveTasks: Bool = false,
        strings: any Strings = L10n.s,
        today: Tasks.Due = Tasks.Due(date: Date())
    ) {
        self.theme = theme
        self.variant = variant
        self.baseFontSize = baseFontSize
        self.columnWidth = columnWidth
        self.viewportHeight = viewportHeight
        self.interactiveTasks = interactiveTasks
        self.strings = strings
        self.today = today
    }

    public var palette: RenderPalette {
        RenderTokens.palette(for: theme)
    }

    public var prose: RenderProseTokens {
        RenderTokens.prose(variant: variant, baseFontSize: baseFontSize)
    }
}

/// Callbacks and resolvers connecting `IvynoteRender` to host app services
/// (`SyncEngine`, `MediaLoader`, navigation, or static snapshot fixtures).
@MainActor
public struct RenderCallbacks {
    /// Resolves a wiki target title to an existing note ID, or `nil` if missing.
    public var resolveWikiTitle: ((String) -> String?)?
    /// Resolves an attachment ID to its kind (`"image"`, `"video"`, `"audio"`, `"file"`).
    public var resourceKind: ((String) -> String?)?
    /// Loads image bytes asynchronously for `ivy://res/<id>` (`resID != nil`) or `https://` (`src`).
    public var loadImage: ((_ src: String, _ resID: String?) async -> RenderPlatformImage?)?
    /// Synchronous preloaded image lookup (used by snapshot testing or in-memory cache hits).
    public var cachedImage: ((_ src: String, _ resID: String?) -> RenderPlatformImage?)?
    /// Called when the user activates an external URL link (`http`, `https`, `mailto`, `tel`).
    public var onOpenURL: ((URL) -> Void)?
    /// Called when the user activates a `ivy://note/<id>` link.
    public var onOpenNote: ((_ id: String, _ heading: String?) -> Void)?
    /// Called when the user activates a `[[wiki]]` link (`noteID` is nil if missing -> create note).
    public var onOpenWiki: ((_ target: String, _ noteID: String?, _ heading: String?) -> Void)?
    /// Called when the user activates a `ivy://res/<id>` attachment / file card.
    public var onOpenResource: ((_ id: String, _ name: String) -> Void)?
    /// Called when the user toggles a task checkbox by its 0-based document index.
    public var onToggleTask: ((_ index: Int) -> Void)?

    public init(
        resolveWikiTitle: ((String) -> String?)? = nil,
        resourceKind: ((String) -> String?)? = nil,
        loadImage: ((_ src: String, _ resID: String?) async -> RenderPlatformImage?)? = nil,
        cachedImage: ((_ src: String, _ resID: String?) -> RenderPlatformImage?)? = nil,
        onOpenURL: ((URL) -> Void)? = nil,
        onOpenNote: ((_ id: String, _ heading: String?) -> Void)? = nil,
        onOpenWiki: ((_ target: String, _ noteID: String?, _ heading: String?) -> Void)? = nil,
        onOpenResource: ((_ id: String, _ name: String) -> Void)? = nil,
        onToggleTask: ((_ index: Int) -> Void)? = nil
    ) {
        self.resolveWikiTitle = resolveWikiTitle
        self.resourceKind = resourceKind
        self.loadImage = loadImage
        self.cachedImage = cachedImage
        self.onOpenURL = onOpenURL
        self.onOpenNote = onOpenNote
        self.onOpenWiki = onOpenWiki
        self.onOpenResource = onOpenResource
        self.onToggleTask = onToggleTask
    }
}
