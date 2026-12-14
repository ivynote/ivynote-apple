import Foundation
import IvynoteKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Custom `NSAttributedString.Key` attributes consumed by `IvyTextLayoutFragment`
/// and interactive hit-testing on both macOS and iOS.
public extension NSAttributedString.Key {
    static let ivyQuoteDecoration = NSAttributedString.Key("app.ivynote.render.quote")
    static let ivyCardDecoration = NSAttributedString.Key("app.ivynote.render.card")
    static let ivyListMarkerDecoration = NSAttributedString.Key("app.ivynote.render.listMarker")
    static let ivyRuleDecoration = NSAttributedString.Key("app.ivynote.render.rule")
    static let ivyInlineBoxDecoration = NSAttributedString.Key("app.ivynote.render.inlineBox")
    static let ivyLinkDecoration = NSAttributedString.Key("app.ivynote.render.link")
    static let ivyHeadingMetadata = NSAttributedString.Key("app.ivynote.render.heading")
}

// MARK: - Block Decorations

public final class IvyQuoteDecoration: NSObject, Sendable {
    public struct Bar: Sendable {
        public let id: Int
        public let barX: CGFloat
        public let continuesFromPrevious: Bool
        public let continuesToNext: Bool
    }

    public let bars: [Bar]
    public let barWidth: CGFloat
    public let barColor: RenderRGBA

    public init(bars: [Bar], barWidth: CGFloat, barColor: RenderRGBA) {
        self.bars = bars
        self.barWidth = barWidth
        self.barColor = barColor
    }
}

public final class IvyCardDecoration: NSObject, Sendable {
    public enum Role: Sendable {
        case single
        case first
        case middle
        case last
    }

    public let groupID: Int
    public let role: Role
    public let leftIndent: CGFloat
    public let spaceBefore: CGFloat
    public let padX: CGFloat
    public let padY: CGFloat
    public let cornerRadius: CGFloat
    public let backgroundColor: RenderRGBA

    public init(
        groupID: Int,
        role: Role,
        leftIndent: CGFloat,
        spaceBefore: CGFloat,
        padX: CGFloat,
        padY: CGFloat,
        cornerRadius: CGFloat,
        backgroundColor: RenderRGBA
    ) {
        self.groupID = groupID
        self.role = role
        self.leftIndent = leftIndent
        self.spaceBefore = spaceBefore
        self.padX = padX
        self.padY = padY
        self.cornerRadius = cornerRadius
        self.backgroundColor = backgroundColor
    }
}

public final class IvyListMarkerDecoration: NSObject, Sendable {
    public enum Kind: Sendable {
        case bullet(depth: Int)
        case ordered(String)
        case task(checked: Bool, index: Int)
    }

    public let kind: Kind
    public let markerOriginX: CGFloat
    public let contentIndent: CGFloat
    public let markerColor: RenderRGBA
    public let fontSize: CGFloat
    public let taskBoxSize: CGFloat
    public let taskBoxTop: CGFloat
    public let taskRadius: CGFloat
    public let taskBorderWidth: CGFloat
    public let taskBorderColor: RenderRGBA
    public let taskCheckedColor: RenderRGBA
    public let taskCheckColor: RenderRGBA
    public let taskSurfaceColor: RenderRGBA
    public let interactive: Bool

    public init(
        kind: Kind,
        markerOriginX: CGFloat,
        contentIndent: CGFloat,
        markerColor: RenderRGBA,
        fontSize: CGFloat,
        taskBoxSize: CGFloat = 0,
        taskBoxTop: CGFloat = 0,
        taskRadius: CGFloat = 0,
        taskBorderWidth: CGFloat = 0,
        taskBorderColor: RenderRGBA = .transparent,
        taskCheckedColor: RenderRGBA = .transparent,
        taskCheckColor: RenderRGBA = .transparent,
        taskSurfaceColor: RenderRGBA = .transparent,
        interactive: Bool = false
    ) {
        self.kind = kind
        self.markerOriginX = markerOriginX
        self.contentIndent = contentIndent
        self.markerColor = markerColor
        self.fontSize = fontSize
        self.taskBoxSize = taskBoxSize
        self.taskBoxTop = taskBoxTop
        self.taskRadius = taskRadius
        self.taskBorderWidth = taskBorderWidth
        self.taskBorderColor = taskBorderColor
        self.taskCheckedColor = taskCheckedColor
        self.taskCheckColor = taskCheckColor
        self.taskSurfaceColor = taskSurfaceColor
        self.interactive = interactive
    }
}

public final class IvyRuleDecoration: NSObject, Sendable {
    public let leftIndent: CGFloat
    public let spaceBefore: CGFloat
    public let height: CGFloat
    public let color: RenderRGBA

    public init(leftIndent: CGFloat, spaceBefore: CGFloat, height: CGFloat, color: RenderRGBA) {
        self.leftIndent = leftIndent
        self.spaceBefore = spaceBefore
        self.height = height
        self.color = color
    }
}

// MARK: - Inline Decorations

public final class IvyInlineBoxDecoration: NSObject, Sendable {
    public let backgroundColor: RenderRGBA
    public let cornerRadius: CGFloat
    public let expandX: CGFloat
    public let padY: CGFloat

    public init(backgroundColor: RenderRGBA, cornerRadius: CGFloat, expandX: CGFloat, padY: CGFloat) {
        self.backgroundColor = backgroundColor
        self.cornerRadius = cornerRadius
        self.expandX = expandX
        self.padY = padY
    }
}

public final class IvyLinkDecoration: NSObject, Sendable {
    public enum Action: Sendable, Equatable {
        case url(URL)
        case note(id: String, heading: String?)
        case wiki(target: String, noteID: String?, heading: String?)
        case resource(id: String, name: String)
        case fragment(slug: String)
        case none
    }

    public let action: Action
    public let underlineColor: RenderRGBA
    public let hoverUnderlineColor: RenderRGBA
    public let thickness: CGFloat
    public let offset: CGFloat
    public let dashed: Bool

    public init(
        action: Action,
        underlineColor: RenderRGBA,
        hoverUnderlineColor: RenderRGBA,
        thickness: CGFloat,
        offset: CGFloat,
        dashed: Bool
    ) {
        self.action = action
        self.underlineColor = underlineColor
        self.hoverUnderlineColor = hoverUnderlineColor
        self.thickness = thickness
        self.offset = offset
        self.dashed = dashed
    }
}

public final class IvyHeadingMetadata: NSObject, Sendable {
    public let level: Int
    public let slug: String
    public let title: String

    public init(level: Int, slug: String, title: String) {
        self.level = level
        self.slug = slug
        self.title = title
    }
}

// MARK: - Plain Text Extraction for Copy

public enum RenderPlainTextExtractor {
    /// Extracts clean plain text from an attributed substring, replacing inline pill
    /// attachments with their readable text and stripping invisible padding spacers.
    public static func plainText(from attributed: NSAttributedString) -> String {
        let str = attributed.string as NSString
        var out = ""
        out.reserveCapacity(str.length)
        let full = NSRange(location: 0, length: str.length)
        attributed.enumerateAttribute(.attachment, in: full, options: []) { value, range, _ in
            if let spacer = value as? IvySpacerAttachment {
                _ = spacer
                return
            }
            if let pill = value as? IvyPillAttachment {
                out += pill.plainText
                return
            }
            if let img = value as? IvyImageAttachment {
                if !img.alt.isEmpty { out += img.alt }
                return
            }
            if let table = value as? IvyPlainTextAttachment {
                out += table.plainText
                return
            }
            let chunk = str.substring(with: range)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .replacingOccurrences(of: "\u{200B}", with: "")
                .replacingOccurrences(of: "\u{2060}", with: "")
            out += chunk
        }
        return out
    }
}

/// Protocol for custom attachments that provide clean plain text on copy.
public protocol IvyPlainTextAttachment: AnyObject {
    var plainText: String { get }
}
