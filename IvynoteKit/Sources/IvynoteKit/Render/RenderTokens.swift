// @generated from spec/render/tokens.json by scripts/gen-render-tokens.py — DO NOT EDIT.
// Regenerate with: make tokens

import Foundation

public struct RenderRGB: Equatable, Hashable, Sendable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r; self.g = g; self.b = b
    }

    public var red: Double { Double(r) / 255.0 }
    public var green: Double { Double(g) / 255.0 }
    public var blue: Double { Double(b) / 255.0 }
}

public struct RenderRGBA: Equatable, Hashable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double) {
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
    }

    public init(rgb: RenderRGB, alpha: Double = 1.0) {
        self.red = rgb.red; self.green = rgb.green; self.blue = rgb.blue; self.alpha = alpha
    }

    public static let transparent = RenderRGBA(red: 0, green: 0, blue: 0, alpha: 0)
}

public enum RenderColorToken: String, CaseIterable, Sendable {
    case canvas
    case surface
    case sunken
    case ink
    case ink2 = "ink-2"
    case muted
    case faint
    case line
    case hover
    case ivy
    case ivyHover = "ivy-hover"
    case ivySoft = "ivy-soft"
    case onIvy = "on-ivy"
    case ivyInk = "ivy-ink"
    case warn
    case warnInk = "warn-ink"
    case warnSoft = "warn-soft"
    case danger
    case dangerSoft = "danger-soft"
    case ok
    case codeBg = "code-bg"
}

public enum RenderColorSpec: Equatable, Hashable, Sendable {
    case token(RenderColorToken, alpha: Double)
    case fixed(RenderRGB, alpha: Double)
    case transparent

    public func resolve(in palette: RenderPalette) -> RenderRGBA {
        switch self {
        case .token(let t, let alpha):
            return RenderRGBA(rgb: palette[t], alpha: alpha)
        case .fixed(let rgb, let alpha):
            return RenderRGBA(rgb: rgb, alpha: alpha)
        case .transparent:
            return .transparent
        }
    }
}

public struct RenderPalette: Equatable, Sendable {
    public let canvas: RenderRGB
    public let surface: RenderRGB
    public let sunken: RenderRGB
    public let ink: RenderRGB
    public let ink2: RenderRGB
    public let muted: RenderRGB
    public let faint: RenderRGB
    public let line: RenderRGB
    public let hover: RenderRGB
    public let ivy: RenderRGB
    public let ivyHover: RenderRGB
    public let ivySoft: RenderRGB
    public let onIvy: RenderRGB
    public let ivyInk: RenderRGB
    public let warn: RenderRGB
    public let warnInk: RenderRGB
    public let warnSoft: RenderRGB
    public let danger: RenderRGB
    public let dangerSoft: RenderRGB
    public let ok: RenderRGB
    public let codeBg: RenderRGB

    public subscript(_ token: RenderColorToken) -> RenderRGB {
        switch token {
        case .canvas: return canvas
        case .surface: return surface
        case .sunken: return sunken
        case .ink: return ink
        case .ink2: return ink2
        case .muted: return muted
        case .faint: return faint
        case .line: return line
        case .hover: return hover
        case .ivy: return ivy
        case .ivyHover: return ivyHover
        case .ivySoft: return ivySoft
        case .onIvy: return onIvy
        case .ivyInk: return ivyInk
        case .warn: return warn
        case .warnInk: return warnInk
        case .warnSoft: return warnSoft
        case .danger: return danger
        case .dangerSoft: return dangerSoft
        case .ok: return ok
        case .codeBg: return codeBg
        }
    }
}

public enum RenderLength: Equatable, Hashable, Sendable {
    case px(Double)
    case em(Double)
    case vh(Double)

    /// Resolves this length against a reference font size (and viewport height for `vh`).
    public func resolve(fontSize: Double, viewportHeight: Double = 800.0) -> Double {
        switch self {
        case .px(let v): return v
        case .em(let v): return v * fontSize
        case .vh(let v): return (v / 100.0) * viewportHeight
        }
    }
}

public enum RenderFontFamily: String, CaseIterable, Sendable {
    case sans
    case serif
    case mono
}

public enum RenderTheme: String, CaseIterable, Sendable {
    case light
    case dark
}

public enum RenderVariant: String, CaseIterable, Sendable {
    case standard
    case reading
    case compact
}

public enum RenderUnderlineStyle: String, Sendable {
    case solid
    case dashed
}

public struct RenderBaseTokens: Equatable, Sendable {
    public var font: RenderFontFamily
    public var size: Double
    public var lineHeight: Double
    public var color: RenderColorSpec
}

public struct RenderHeadingTokens: Equatable, Sendable {
    public var font: RenderFontFamily?
    public var weight: Int
    public var size: RenderLength?
    public var lineHeight: Double?
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderSpacingTokens: Equatable, Sendable {
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderListTokens: Equatable, Sendable {
    public var before: RenderLength
    public var after: RenderLength
    public var indent: Double
    public var itemGap: Double
    public var nestedBefore: Double
    public var nestedAfter: Double
    public var marker: RenderColorSpec
}

public struct RenderTaskTokens: Equatable, Sendable {
    public var box: RenderLength
    public var boxTop: RenderLength
    public var radius: RenderLength
    public var border: Double
    public var borderColor: RenderColorSpec
    public var checked: RenderColorSpec
    public var check: RenderColorSpec
    public var gap: Double
    public var doneColor: RenderColorSpec
    public var doneStrike: Bool
}

public struct RenderLinkTokens: Equatable, Sendable {
    public var color: RenderColorSpec
    public var underline: RenderColorSpec
    public var hoverUnderline: RenderColorSpec
    public var thickness: Double
    public var offset: Double
}

public struct RenderWikiMissingTokens: Equatable, Sendable {
    public var color: RenderColorSpec
    public var style: RenderUnderlineStyle
}

public struct RenderStrongTokens: Equatable, Sendable {
    public var weight: Int
}

public struct RenderInlineCodeTokens: Equatable, Sendable {
    public var font: RenderFontFamily
    public var size: RenderLength
    public var background: RenderColorSpec
    public var radius: Double
    public var padX: Double
    public var padY: Double
}

public struct RenderCodeBlockTokens: Equatable, Sendable {
    public var font: RenderFontFamily
    public var size: Double
    public var lineHeight: Double
    public var background: RenderColorSpec
    public var radius: Double
    public var padX: Double
    public var padY: Double
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderBlockquoteTokens: Equatable, Sendable {
    public var font: RenderFontFamily
    public var color: RenderColorSpec
    public var bar: Double
    public var barColor: RenderColorSpec
    public var padLeft: Double
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderRuleTokens: Equatable, Sendable {
    public var height: Double
    public var color: RenderColorSpec
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderImageTokens: Equatable, Sendable {
    public var radius: Double
    public var maxHeight: RenderLength
    public var before: RenderLength
    public var after: RenderLength
    public var placeholder: RenderColorSpec
    public var placeholderHeight: Double
}

public struct RenderTableTokens: Equatable, Sendable {
    public var size: RenderLength
    public var lineHeight: Double
    public var before: RenderLength
    public var after: RenderLength
    public var padX: Double
    public var padY: Double
    public var border: Double
    public var borderColor: RenderColorSpec
    public var headWeight: Int
    public var headColor: RenderColorSpec
    public var headBackground: RenderColorSpec
}

public struct RenderMarkTokens: Equatable, Sendable {
    public var background: RenderColorSpec
    public var radius: Double
    public var padX: Double
}

public struct RenderFileCardTokens: Equatable, Sendable {
    public var size: Double
    public var background: RenderColorSpec
    public var color: RenderColorSpec
    public var radius: Double
    public var padX: Double
    public var padY: Double
    public var gap: Double
    public var before: RenderLength
    public var after: RenderLength
}

public struct RenderDueStateTokens: Equatable, Sendable {
    public var color: RenderColorSpec
    public var background: RenderColorSpec
}

public struct RenderDueTokens: Equatable, Sendable {
    public var size: RenderLength
    public var lineHeight: Double
    public var padX: Double
    public var marginLeft: Double
    public var radius: Double
    public var normal: RenderDueStateTokens
    public var today: RenderDueStateTokens
    public var over: RenderDueStateTokens
    public var `repeat`: RenderDueStateTokens
    public var done: RenderDueStateTokens
}

public struct RenderPropertiesTokens: Equatable, Sendable {
    public var size: RenderLength
    public var background: RenderColorSpec
    public var radius: Double
    public var padX: Double
    public var padY: Double
    public var rowGap: Double
    public var keyMinWidth: RenderLength
    public var keyColor: RenderColorSpec
    public var keyGap: Double
}

public struct RenderNoticeTokens: Equatable, Sendable {
    public var size: RenderLength
    public var color: RenderColorSpec
}

public struct RenderProseTokens: Equatable, Sendable {
    public var base: RenderBaseTokens
    public var h1: RenderHeadingTokens
    public var h2: RenderHeadingTokens
    public var h3: RenderHeadingTokens
    public var h4: RenderHeadingTokens
    public var h5: RenderHeadingTokens
    public var h6: RenderHeadingTokens
    public var paragraph: RenderSpacingTokens
    public var list: RenderListTokens
    public var task: RenderTaskTokens
    public var link: RenderLinkTokens
    public var wikiMissing: RenderWikiMissingTokens
    public var strong: RenderStrongTokens
    public var inlineCode: RenderInlineCodeTokens
    public var codeBlock: RenderCodeBlockTokens
    public var blockquote: RenderBlockquoteTokens
    public var rule: RenderRuleTokens
    public var image: RenderImageTokens
    public var table: RenderTableTokens
    public var mark: RenderMarkTokens
    public var fileCard: RenderFileCardTokens
    public var due: RenderDueTokens
    public var properties: RenderPropertiesTokens
    public var notice: RenderNoticeTokens
    public var selection: RenderColorSpec

    public func heading(_ level: Int) -> RenderHeadingTokens {
        switch level {
        case 1: return h1
        case 2: return h2
        case 3: return h3
        case 4: return h4
        case 5: return h5
        default: return h6
        }
    }
}

public enum RenderTokens {
    public static let version: Int = 1
    public static let sourceSHA256: String = "ae36fb397c76435486e41b3529b457b553a794792daf5feefa1e269b247c5b80"
    /// The ivynote version (git describe) and commit the render spec comes from.
    public static let coreDescribe: String = "v0.3.1-1-gf472148"
    public static let coreCommit: String = "f47214869fa09a937ebb2d56568ecaf157ea7008"

    public static let lightPalette = RenderPalette(
        canvas: RenderRGB(r: 247, g: 248, b: 249),
        surface: RenderRGB(r: 255, g: 255, b: 255),
        sunken: RenderRGB(r: 241, g: 243, b: 245),
        ink: RenderRGB(r: 28, g: 31, b: 34),
        ink2: RenderRGB(r: 70, g: 75, b: 80),
        muted: RenderRGB(r: 112, g: 118, b: 124),
        faint: RenderRGB(r: 160, g: 166, b: 172),
        line: RenderRGB(r: 230, g: 233, b: 236),
        hover: RenderRGB(r: 234, g: 237, b: 240),
        ivy: RenderRGB(r: 40, g: 122, b: 82),
        ivyHover: RenderRGB(r: 31, g: 104, b: 69),
        ivySoft: RenderRGB(r: 229, g: 243, b: 235),
        onIvy: RenderRGB(r: 255, g: 255, b: 255),
        ivyInk: RenderRGB(r: 27, g: 92, b: 60),
        warn: RenderRGB(r: 190, g: 134, b: 48),
        warnInk: RenderRGB(r: 110, g: 78, b: 26),
        warnSoft: RenderRGB(r: 252, g: 244, b: 228),
        danger: RenderRGB(r: 176, g: 62, b: 54),
        dangerSoft: RenderRGB(r: 252, g: 235, b: 233),
        ok: RenderRGB(r: 74, g: 142, b: 104),
        codeBg: RenderRGB(r: 244, g: 246, b: 248)
    )

    public static let darkPalette = RenderPalette(
        canvas: RenderRGB(r: 16, g: 18, b: 20),
        surface: RenderRGB(r: 25, g: 27, b: 30),
        sunken: RenderRGB(r: 34, g: 37, b: 41),
        ink: RenderRGB(r: 232, g: 235, b: 238),
        ink2: RenderRGB(r: 190, g: 195, b: 200),
        muted: RenderRGB(r: 138, g: 144, b: 150),
        faint: RenderRGB(r: 96, g: 101, b: 107),
        line: RenderRGB(r: 44, g: 48, b: 52),
        hover: RenderRGB(r: 38, g: 41, b: 45),
        ivy: RenderRGB(r: 86, g: 180, b: 130),
        ivyHover: RenderRGB(r: 110, g: 196, b: 150),
        ivySoft: RenderRGB(r: 28, g: 50, b: 39),
        onIvy: RenderRGB(r: 10, g: 28, b: 18),
        ivyInk: RenderRGB(r: 150, g: 224, b: 182),
        warn: RenderRGB(r: 214, g: 170, b: 98),
        warnInk: RenderRGB(r: 232, g: 205, b: 158),
        warnSoft: RenderRGB(r: 48, g: 40, b: 26),
        danger: RenderRGB(r: 226, g: 128, b: 116),
        dangerSoft: RenderRGB(r: 58, g: 33, b: 31),
        ok: RenderRGB(r: 124, g: 190, b: 150),
        codeBg: RenderRGB(r: 31, g: 34, b: 38)
    )

    public static func palette(for theme: RenderTheme) -> RenderPalette {
        theme == .dark ? darkPalette : lightPalette
    }

    public static let fontSans: [String] = [
        "-apple-system", "BlinkMacSystemFont", "SF Pro Text", "Inter", "Segoe UI", "PingFang SC", "Hiragino Sans GB", "Noto Sans SC", "Noto Sans CJK SC", "Source Han Sans SC", "Microsoft YaHei", "sans-serif"
    ]
    public static let fontSerif: [String] = [
        "Iowan Old Style", "Charter", "Source Serif 4", "Noto Serif", "Georgia", "Songti SC", "Noto Serif SC", "Noto Serif CJK SC", "Source Han Serif SC", "STSong", "serif"
    ]
    public static let fontMono: [String] = [
        "SF Mono", "JetBrains Mono", "ui-monospace", "SFMono-Regular", "Menlo", "Consolas", "PingFang SC", "monospace"
    ]

    public static func fontStack(for family: RenderFontFamily) -> [String] {
        switch family {
        case .sans: return fontSans
        case .serif: return fontSerif
        case .mono: return fontMono
        }
    }

    public static let prose = RenderProseTokens(
        base: RenderBaseTokens(font: .sans, size: 16.0, lineHeight: 1.85, color: .token(.ink, alpha: 1.0)),
        h1: RenderHeadingTokens(font: .serif, weight: 600, size: .em(1.6), lineHeight: 1.375, before: .px(40.0), after: .px(12.0)),
        h2: RenderHeadingTokens(font: .serif, weight: 600, size: .em(1.3), lineHeight: 1.375, before: .px(36.0), after: .px(8.0)),
        h3: RenderHeadingTokens(font: .serif, weight: 600, size: .em(1.1), lineHeight: nil, before: .px(28.0), after: .px(8.0)),
        h4: RenderHeadingTokens(font: nil, weight: 600, size: nil, lineHeight: nil, before: .px(24.0), after: .px(6.0)),
        h5: RenderHeadingTokens(font: nil, weight: 600, size: nil, lineHeight: nil, before: .px(24.0), after: .px(6.0)),
        h6: RenderHeadingTokens(font: nil, weight: 600, size: nil, lineHeight: nil, before: .px(24.0), after: .px(6.0)),
        paragraph: RenderSpacingTokens(before: .px(16.0), after: .px(16.0)),
        list: RenderListTokens(before: .px(16.0), after: .px(16.0), indent: 24.0, itemGap: 6.0, nestedBefore: 6.0, nestedAfter: 6.0, marker: .token(.faint, alpha: 1.0)),
        task: RenderTaskTokens(box: .em(1.05), boxTop: .em(0.42), radius: .em(0.3), border: 1.5, borderColor: .token(.faint, alpha: 1.0), checked: .token(.ivy, alpha: 1.0), check: .fixed(RenderRGB(r: 255, g: 255, b: 255), alpha: 1.0), gap: 9.6, doneColor: .token(.muted, alpha: 1.0), doneStrike: true),
        link: RenderLinkTokens(color: .token(.ivy, alpha: 1.0), underline: .token(.ivy, alpha: 0.3), hoverUnderline: .token(.ivy, alpha: 1.0), thickness: 1.0, offset: 3.0),
        wikiMissing: RenderWikiMissingTokens(color: .token(.muted, alpha: 1.0), style: .dashed),
        strong: RenderStrongTokens(weight: 700),
        inlineCode: RenderInlineCodeTokens(font: .mono, size: .em(0.85), background: .token(.codeBg, alpha: 1.0), radius: 6.0, padX: 6.0, padY: 2.0),
        codeBlock: RenderCodeBlockTokens(font: .mono, size: 13.0, lineHeight: 1.7, background: .token(.codeBg, alpha: 1.0), radius: 16.0, padX: 20.0, padY: 16.0, before: .px(20.0), after: .px(20.0)),
        blockquote: RenderBlockquoteTokens(font: .serif, color: .token(.ink2, alpha: 1.0), bar: 2.0, barColor: .token(.ivy, alpha: 0.35), padLeft: 20.0, before: .px(20.0), after: .px(20.0)),
        rule: RenderRuleTokens(height: 1.0, color: .token(.line, alpha: 1.0), before: .px(36.0), after: .px(36.0)),
        image: RenderImageTokens(radius: 16.0, maxHeight: .vh(70.0), before: .px(20.0), after: .px(20.0), placeholder: .token(.sunken, alpha: 1.0), placeholderHeight: 180.0),
        table: RenderTableTokens(size: .em(0.92), lineHeight: 1.55, before: .px(20.0), after: .px(20.0), padX: 12.0, padY: 6.0, border: 1.0, borderColor: .token(.line, alpha: 1.0), headWeight: 600, headColor: .token(.ink, alpha: 1.0), headBackground: .token(.codeBg, alpha: 0.6)),
        mark: RenderMarkTokens(background: .token(.warn, alpha: 0.22), radius: 3.0, padX: 2.0),
        fileCard: RenderFileCardTokens(size: 13.0, background: .token(.codeBg, alpha: 1.0), color: .token(.ink, alpha: 1.0), radius: 12.0, padX: 14.0, padY: 8.0, gap: 8.0, before: .px(8.0), after: .px(8.0)),
        due: RenderDueTokens(size: .em(0.78), lineHeight: 1.7, padX: 8.0, marginLeft: 6.0, radius: 999.0, normal: RenderDueStateTokens(color: .token(.ink2, alpha: 1.0), background: .token(.sunken, alpha: 1.0)), today: RenderDueStateTokens(color: .token(.ivyInk, alpha: 1.0), background: .token(.ivySoft, alpha: 1.0)), over: RenderDueStateTokens(color: .token(.danger, alpha: 1.0), background: .token(.dangerSoft, alpha: 1.0)), repeat: RenderDueStateTokens(color: .token(.muted, alpha: 1.0), background: .token(.sunken, alpha: 1.0)), done: RenderDueStateTokens(color: .token(.faint, alpha: 1.0), background: .transparent)),
        properties: RenderPropertiesTokens(size: .em(0.88), background: .token(.codeBg, alpha: 0.55), radius: 14.0, padX: 14.0, padY: 10.0, rowGap: 2.0, keyMinWidth: .em(5.0), keyColor: .token(.muted, alpha: 1.0), keyGap: 12.0),
        notice: RenderNoticeTokens(size: .em(0.92), color: .token(.muted, alpha: 1.0)),
        selection: .token(.ivy, alpha: 0.18)
    )

    /// Returns prose tokens with variant overrides applied and optional user base font size.
    public static func prose(variant: RenderVariant = .standard, baseFontSize: Double? = nil) -> RenderProseTokens {
        var out = prose
        switch variant {
        case .standard:
            break
        case .reading:
            out.base.lineHeight = 1.9
            out.h1.before = .px(48.0)
            out.h2.before = .px(44.0)
            out.h2.after = .px(12.0)
            out.h3.before = .px(32.0)
            out.paragraph.before = .em(1.1)
            out.paragraph.after = .em(1.1)
        case .compact:
            out.base.size = 15.0
            out.base.lineHeight = 1.8
            out.paragraph.before = .px(10.0)
            out.paragraph.after = .px(10.0)
        }
        if let baseFontSize {
            out.base.size = baseFontSize
        }
        return out
    }
}
