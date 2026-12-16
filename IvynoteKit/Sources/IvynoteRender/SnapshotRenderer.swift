#if os(macOS)
import AppKit
import Foundation
import IvynoteKit

/// Offscreen macOS TextKit 2 snapshot renderer matching the spec reference geometry:
/// 680pt text column, 40pt vertical padding, 48pt horizontal padding (total 776pt wide),
/// rendered at `@2x` scale in light or dark mode.
@MainActor
public enum RenderSnapshotter {
    public struct Geometry: Sendable {
        public var columnWidth: CGFloat
        public var paddingX: CGFloat
        public var paddingY: CGFloat
        public var scale: CGFloat

        public static let specReference = Geometry(columnWidth: 680, paddingX: 48, paddingY: 40, scale: 2.0)

        public init(columnWidth: CGFloat, paddingX: CGFloat, paddingY: CGFloat, scale: CGFloat) {
            self.columnWidth = columnWidth
            self.paddingX = paddingX
            self.paddingY = paddingY
            self.scale = scale
        }
    }

    /// Generates the same 480x240 green-circle sample image used by `spec/render/tools/page.ts`
    /// so visual comparison against `spec/render/reference/05-links.*.png` is apples-to-apples.
    public static func makeReferenceSampleImage() -> NSImage {
        let size = CGSize(width: 480, height: 240)
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 960,
            pixelsHigh: 480,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            NSColor(srgbRed: 0x9e / 255.0, green: 0xc9 / 255.0, blue: 0xb0 / 255.0, alpha: 1.0).setFill()
            NSBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
            NSColor(srgbRed: 0x28 / 255.0, green: 0x7a / 255.0, blue: 0x52 / 255.0, alpha: 1.0).setFill()
            NSBezierPath(ovalIn: CGRect(x: 60, y: 60, width: 120, height: 120)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }

    /// Standard callbacks matching `spec/render/tools/page.ts` for fixture snapshotting.
    public static func referenceFixtureCallbacks() -> RenderCallbacks {
        let sample = makeReferenceSampleImage()
        return RenderCallbacks(
            resolveWikiTitle: { title in
                (title == "附件存储方案" || title == "Wiki") ? "note00001" : nil
            },
            resourceKind: { id in
                id.hasPrefix("file") ? "file" : "image"
            },
            cachedImage: { src, resID in
                if resID != nil || src == "https://example.com/a.png" {
                    return sample
                }
                return nil
            }
        )
    }

    /// Renders a Markdown string to PNG data at `@2x` using TextKit 2.
    public static func renderPNG(
        markdown: String,
        theme: RenderTheme,
        variant: RenderVariant = .standard,
        geometry: Geometry = .specReference,
        strings: any Strings = ZhStrings(),
        today: Tasks.Due = Tasks.Due(date: Date()),
        callbacks: RenderCallbacks? = nil
    ) -> Data? {
        let doc = MarkdownParser.parse(markdown)
        return renderPNG(
            doc: doc,
            theme: theme,
            variant: variant,
            geometry: geometry,
            strings: strings,
            today: today,
            callbacks: callbacks ?? referenceFixtureCallbacks()
        )
    }

    public static func renderPNG(
        doc: RenderDoc,
        theme: RenderTheme,
        variant: RenderVariant = .standard,
        geometry: Geometry = .specReference,
        strings: any Strings = ZhStrings(),
        today: Tasks.Due = Tasks.Due(date: Date()),
        callbacks: RenderCallbacks = RenderCallbacks()
    ) -> Data? {
        let config = RenderConfiguration(
            theme: theme,
            variant: variant,
            columnWidth: Double(geometry.columnWidth),
            viewportHeight: 600,
            interactiveTasks: true,
            strings: strings,
            today: today
        )
        let built = AttributedDocumentBuilder.build(doc: doc, config: config, callbacks: callbacks)

        let tv = IvyMacTextView.makeTextKit2View()
        let totalWidth = geometry.columnWidth + geometry.paddingX * 2
        let surface = RenderTokens.palette(for: theme).surface.platformColor
        tv.backgroundColor = surface
        tv.drawsBackground = true
        tv.textContainerInset = NSSize(width: geometry.paddingX, height: geometry.paddingY)
        tv.textContainer?.size = CGSize(width: geometry.columnWidth, height: CGFloat.greatestFiniteMagnitude)
        tv.appearance = NSAppearance(named: theme == .dark ? .darkAqua : .aqua)

        if let cs = tv.textContentStorage {
            cs.performEditingTransaction {
                cs.attributedString = built.attributedString
            }
        }
        guard let tlm = tv.textLayoutManager else { return nil }
        tlm.ensureLayout(for: tlm.documentRange)

        // Compute exact vertical extent across all laid-out fragments (including card bottom padding)
        var contentHeight: CGFloat = 0
        tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { frag in
            let surfaceMaxY = frag.layoutFragmentFrame.minY + frag.renderingSurfaceBounds.maxY
            contentHeight = max(contentHeight, frag.layoutFragmentFrame.maxY, surfaceMaxY)
            return true
        }
        let totalHeight = max(geometry.paddingY * 2 + 24, ceil(contentHeight) + geometry.paddingY * 2)
        tv.frame = CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight)

        let pixelsW = max(1, Int(ceil(totalWidth * geometry.scale)))
        let pixelsH = max(1, Int(ceil(totalHeight * geometry.scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsW,
            pixelsHigh: pixelsH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = CGSize(width: totalWidth, height: totalHeight)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            let cg = ctx.cgContext
            // Flip to top-down coordinates matching NSTextView's flipped coordinate system
            cg.translateBy(x: 0, y: totalHeight)
            cg.scaleBy(x: 1, y: -1)
            cg.setFillColor(surface.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: totalWidth, height: totalHeight))

            let origin = CGPoint(x: geometry.paddingX, y: geometry.paddingY)
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { frag in
                let fragOrigin = CGPoint(
                    x: origin.x + frag.layoutFragmentFrame.origin.x,
                    y: origin.y + frag.layoutFragmentFrame.origin.y
                )
                frag.draw(at: fragOrigin, in: cg)
                return true
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        return rep.representation(using: .png, properties: [:])
    }
}
#endif
