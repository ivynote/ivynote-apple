import CoreText
import Foundation
import IvynoteKit

#if os(macOS)
import AppKit
public typealias RenderPlatformColor = NSColor
public typealias RenderPlatformFont = NSFont
public typealias RenderPlatformImage = NSImage
#elseif os(iOS)
import UIKit
public typealias RenderPlatformColor = UIColor
public typealias RenderPlatformFont = UIFont
public typealias RenderPlatformImage = UIImage
#endif

public extension RenderRGBA {
    var platformColor: RenderPlatformColor {
        #if os(macOS)
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
        #elseif os(iOS)
        return UIColor(red: red, green: green, blue: blue, alpha: alpha)
        #endif
    }

    var cgColor: CGColor {
        platformColor.cgColor
    }
}

public extension RenderRGB {
    var platformColor: RenderPlatformColor {
        RenderRGBA(rgb: self, alpha: 1.0).platformColor
    }
}

/// Resolves `tokens.json` font stacks in strict fallback order, attaching a
/// CoreText cascade list so CJK glyphs pick up the stack's CJK fallbacks
/// (e.g. `Songti SC` for serif headings, `PingFang SC` for sans/mono).
@MainActor
public final class RenderFontResolver {
    public static let shared = RenderFontResolver()

    private struct CacheKey: Hashable {
        let family: RenderFontFamily
        let weight: Int
        let italic: Bool
        let sizeTenths: Int
    }

    private var cache: [CacheKey: RenderPlatformFont] = [:]
    private let installedFamilies: Set<String>

    private init() {
        #if os(macOS)
        installedFamilies = Set(NSFontManager.shared.availableFontFamilies)
        #elseif os(iOS)
        installedFamilies = Set(UIFont.familyNames)
        #endif
    }

    public func font(
        family: RenderFontFamily,
        size: CGFloat,
        weight: Int = 400,
        italic: Bool = false
    ) -> RenderPlatformFont {
        let key = CacheKey(
            family: family,
            weight: weight,
            italic: italic,
            sizeTenths: Int((size * 10).rounded())
        )
        if let hit = cache[key] { return hit }
        let resolved = buildFont(family: family, size: size, weight: weight, italic: italic)
        cache[key] = resolved
        return resolved
    }

    private func buildFont(
        family: RenderFontFamily,
        size: CGFloat,
        weight: Int,
        italic: Bool
    ) -> RenderPlatformFont {
        let stack = RenderTokens.fontStack(for: family)
        let platformWeight = mapWeight(weight)

        // Pick primary font from stack in order
        var base: RenderPlatformFont?
        var primaryIndex = -1
        for (idx, name) in stack.enumerated() {
            if let f = resolveSingle(name: name, size: size, weight: platformWeight, italic: italic) {
                base = f
                primaryIndex = idx
                break
            }
        }
        let primary = base ?? defaultFont(for: family, size: size, weight: platformWeight, italic: italic)

        // Build CoreText cascade list from remaining installed families in the stack
        // so CJK characters use the spec's serif/sans/mono fallbacks (e.g. Songti SC for serif).
        var cascadeDescriptors: [CTFontDescriptor] = []
        if primaryIndex + 1 < stack.count {
            for name in stack[(primaryIndex + 1)...] {
                guard installedFamilies.contains(name) else { continue }
                var attrs: [CFString: Any] = [kCTFontFamilyNameAttribute: name]
                var traits: [CFString: Any] = [kCTFontWeightTrait: ctWeight(weight)]
                if italic {
                    traits[kCTFontSymbolicTrait] = CTFontSymbolicTraits.traitItalic.rawValue
                }
                attrs[kCTFontTraitsAttribute] = traits
                cascadeDescriptors.append(CTFontDescriptorCreateWithAttributes(attrs as CFDictionary))
            }
        }

        guard !cascadeDescriptors.isEmpty else { return primary }
        let cascadeAttrs: [CFString: Any] = [kCTFontCascadeListAttribute: cascadeDescriptors]
        let cascadeDesc = CTFontDescriptorCreateWithAttributes(cascadeAttrs as CFDictionary)
        let ctFont = CTFontCreateCopyWithAttributes(primary as CTFont, size, nil, cascadeDesc)
        return ctFont as RenderPlatformFont
    }

    private func resolveSingle(
        name: String,
        size: CGFloat,
        weight: RenderPlatformFont.Weight,
        italic: Bool
    ) -> RenderPlatformFont? {
        switch name {
        case "-apple-system", "BlinkMacSystemFont", "SF Pro Text", "sans-serif":
            return applyItalic(to: RenderPlatformFont.systemFont(ofSize: size, weight: weight), italic: italic)
        case "SF Mono", "ui-monospace", "SFMono-Regular", "monospace":
            return applyItalic(to: RenderPlatformFont.monospacedSystemFont(ofSize: size, weight: weight), italic: italic)
        case "serif":
            return defaultFont(for: .serif, size: size, weight: weight, italic: italic)
        default:
            guard installedFamilies.contains(name) else { return nil }
            return fontForInstalledFamily(name, size: size, weight: weight, italic: italic)
        }
    }

    private func defaultFont(
        for family: RenderFontFamily,
        size: CGFloat,
        weight: RenderPlatformFont.Weight,
        italic: Bool
    ) -> RenderPlatformFont {
        switch family {
        case .sans:
            return applyItalic(to: RenderPlatformFont.systemFont(ofSize: size, weight: weight), italic: italic)
        case .mono:
            return applyItalic(to: RenderPlatformFont.monospacedSystemFont(ofSize: size, weight: weight), italic: italic)
        case .serif:
            #if os(macOS)
            let base = RenderPlatformFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: desc, size: size) {
                return applyItalic(to: f, italic: italic)
            }
            return applyItalic(to: base, italic: italic)
            #elseif os(iOS)
            let base = RenderPlatformFont.systemFont(ofSize: size, weight: weight)
            if let desc = base.fontDescriptor.withDesign(.serif) {
                return applyItalic(to: UIFont(descriptor: desc, size: size), italic: italic)
            }
            return applyItalic(to: base, italic: italic)
            #endif
        }
    }

    private func fontForInstalledFamily(
        _ familyName: String,
        size: CGFloat,
        weight: RenderPlatformFont.Weight,
        italic: Bool
    ) -> RenderPlatformFont? {
        #if os(macOS)
        var traits: NSFontTraitMask = []
        if italic { traits.insert(.italicFontMask) }
        let nsWeight: Int
        if weight.rawValue >= NSFont.Weight.bold.rawValue - 0.01 {
            nsWeight = 9
        } else if weight.rawValue >= NSFont.Weight.semibold.rawValue - 0.01 {
            nsWeight = 8
        } else {
            nsWeight = 5
        }
        if let f = NSFontManager.shared.font(withFamily: familyName, traits: traits, weight: nsWeight, size: size) {
            return f
        }
        // Fallback: descriptor with weight + italic
        var sym: NSFontDescriptor.SymbolicTraits = []
        if weight.rawValue >= NSFont.Weight.semibold.rawValue - 0.01 { sym.insert(.bold) }
        if italic { sym.insert(.italic) }
        let desc = NSFontDescriptor(fontAttributes: [
            .family: familyName,
            .traits: [NSFontDescriptor.TraitKey.weight: weight.rawValue, NSFontDescriptor.TraitKey.symbolic: sym.rawValue],
        ])
        return NSFont(descriptor: desc, size: size) ?? NSFont(name: familyName, size: size)
        #elseif os(iOS)
        var sym: UIFontDescriptor.SymbolicTraits = []
        if weight.rawValue >= UIFont.Weight.semibold.rawValue - 0.01 { sym.insert(.traitBold) }
        if italic { sym.insert(.traitItalic) }
        let desc = UIFontDescriptor(fontAttributes: [
            .family: familyName,
            .traits: [UIFontDescriptor.TraitKey.weight: weight.rawValue, UIFontDescriptor.TraitKey.symbolic: sym.rawValue],
        ])
        let font = UIFont(descriptor: desc, size: size)
        if font.familyName == familyName { return font }
        return UIFont(name: familyName, size: size)
        #endif
    }

    private func applyItalic(to font: RenderPlatformFont, italic: Bool) -> RenderPlatformFont {
        guard italic else { return font }
        #if os(macOS)
        return NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        #elseif os(iOS)
        var traits = font.fontDescriptor.symbolicTraits
        traits.insert(.traitItalic)
        if let desc = font.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: desc, size: font.pointSize)
        }
        return font
        #endif
    }

    private func mapWeight(_ weight: Int) -> RenderPlatformFont.Weight {
        switch weight {
        case ...450: return .regular
        case 451...649: return .semibold
        default: return .bold
        }
    }

    private func ctWeight(_ weight: Int) -> CGFloat {
        switch weight {
        case ...450: return 0.0
        case 451...649: return 0.3
        default: return 0.4
        }
    }

    /// Natural line height of a font (`ascender - descender + leading`), used to
    /// center glyphs vertically within the spec's CSS-style `lineHeight`.
    public static func naturalLineHeight(of font: RenderPlatformFont) -> CGFloat {
        #if os(macOS)
        return font.ascender - font.descender + font.leading
        #elseif os(iOS)
        return font.lineHeight
        #endif
    }
}
