import CoreGraphics
import Foundation
import IvynoteKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

private extension NSAttributedString {
    func ivyBoundingRect(with size: CGSize) -> CGRect {
        #if os(macOS)
        return boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading])
        #elseif os(iOS)
        return boundingRect(with: size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        #endif
    }
}

// MARK: - Spacer Attachment (Inline Code Horizontal Padding)

/// Zero-height horizontal spacer used at the edges of inline code runs so the
/// rounded background has exact `padX` breathing room without overlapping
/// neighboring words. Stripped automatically on plain-text copy.
public final class IvySpacerAttachment: NSTextAttachment, @unchecked Sendable {
    public let spacerWidth: CGFloat

    public init(width: CGFloat) {
        self.spacerWidth = width
        super.init(data: nil, ofType: nil)
        self.bounds = CGRect(x: 0, y: 0, width: width, height: 0.5)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    #if os(macOS)
    public override func image(
        forBounds imageBounds: NSRect,
        textContainer: NSTextContainer?,
        characterIndex charIndex: Int
    ) -> NSImage? {
        nil
    }
    #elseif os(iOS)
    public override func image(
        forBounds imageBounds: CGRect,
        textContainer: NSTextContainer?,
        characterIndex charIndex: Int
    ) -> UIImage? {
        nil
    }
    #endif
}

// MARK: - Pill Attachment (Due Chips & Inline File Cards)

/// Atomic inline pill rendered cleanly at Retina resolution for task due chips
/// (`📅 ...`, `🔁 ...`, `✅ ...`) and file cards (`📎 filename`).
public final class IvyPillAttachment: NSTextAttachment, IvyPlainTextAttachment, @unchecked Sendable {
    public let plainText: String
    public let action: IvyLinkDecoration.Action?
    public let marginLeft: CGFloat
    public let pillSize: CGSize

    private struct PillCacheKey: Hashable {
        let text: String
        let fontSizeTenths: Int
        let textColor: RenderRGBA
        let backgroundColor: RenderRGBA
        let cornerRadiusTenths: Int
        let padXTenths: Int
        let padYTenths: Int
        let marginLeftTenths: Int
        let targetLineHeightTenths: Int
    }

    private struct CachedPill {
        let image: RenderPlatformImage
        let totalSize: CGSize
    }

    @MainActor private static var pillCache: [PillCacheKey: CachedPill] = [:]

    @MainActor
    public init(
        text: String,
        font: RenderPlatformFont,
        textColor: RenderRGBA,
        backgroundColor: RenderRGBA,
        cornerRadius: CGFloat,
        padX: CGFloat,
        padY: CGFloat,
        marginLeft: CGFloat,
        targetLineHeight: CGFloat?,
        baselineNudge: CGFloat = 0,
        parentFont: RenderPlatformFont,
        action: IvyLinkDecoration.Action? = nil
    ) {
        self.plainText = text
        self.action = action
        self.marginLeft = marginLeft

        let cacheKey = PillCacheKey(
            text: text,
            fontSizeTenths: Int((font.pointSize * 10).rounded()),
            textColor: textColor,
            backgroundColor: backgroundColor,
            cornerRadiusTenths: Int((cornerRadius * 10).rounded()),
            padXTenths: Int((padX * 10).rounded()),
            padYTenths: Int((padY * 10).rounded()),
            marginLeftTenths: Int((marginLeft * 10).rounded()),
            targetLineHeightTenths: targetLineHeight.map { Int(($0 * 10).rounded()) } ?? -1
        )

        let totalSize: CGSize
        let rendered: RenderPlatformImage
        if let hit = Self.pillCache[cacheKey] {
            totalSize = hit.totalSize
            rendered = hit.image
        } else {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor.platformColor,
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textBounds = attrStr.ivyBoundingRect(with: CGSize(width: 10_000, height: 1000))
            let textW = ceil(textBounds.width)
            let naturalH = ceil(RenderFontResolver.naturalLineHeight(of: font))
            let pillH = max(ceil(targetLineHeight ?? (naturalH + padY * 2)), ceil(textBounds.height) + padY * 2)
            let pillW = textW + padX * 2
            totalSize = CGSize(width: marginLeft + pillW, height: pillH)
            rendered = Self.renderPillImage(
                attrStr: attrStr,
                textBounds: textBounds,
                totalSize: totalSize,
                marginLeft: marginLeft,
                pillWidth: pillW,
                pillHeight: pillH,
                padX: padX,
                cornerRadius: min(cornerRadius, pillH / 2),
                backgroundColor: backgroundColor
            )
            if Self.pillCache.count > 512 { Self.pillCache.removeAll(keepingCapacity: true) }
            Self.pillCache[cacheKey] = CachedPill(image: rendered, totalSize: totalSize)
        }

        self.pillSize = totalSize
        super.init(data: nil, ofType: nil)
        self.image = rendered

        // Align pill vertically with parent font cap-height / baseline
        let parentMidY = (parentFont.ascender + parentFont.descender) / 2
        let yOffset = parentMidY - totalSize.height / 2 + baselineNudge
        self.bounds = CGRect(x: 0, y: yOffset, width: totalSize.width, height: totalSize.height)

        #if os(iOS)
        self.accessibilityLabel = text
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    private static func renderPillImage(
        attrStr: NSAttributedString,
        textBounds: CGRect,
        totalSize: CGSize,
        marginLeft: CGFloat,
        pillWidth: CGFloat,
        pillHeight: CGFloat,
        padX: CGFloat,
        cornerRadius: CGFloat,
        backgroundColor: RenderRGBA
    ) -> RenderPlatformImage {
        let pillRect = CGRect(x: marginLeft, y: 0, width: pillWidth, height: pillHeight)
        let textDrawRect = CGRect(
            x: marginLeft + padX,
            y: (pillHeight - ceil(textBounds.height)) / 2,
            width: ceil(textBounds.width) + 2,
            height: ceil(textBounds.height) + 1
        )

        #if os(macOS)
        let scale: CGFloat = 2.0
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(ceil(totalSize.width * scale))),
            pixelsHigh: max(1, Int(ceil(totalSize.height * scale))),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        )!
        rep.size = totalSize
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.cgContext.scaleBy(x: 1, y: 1)
            // Flip coordinate system to top-down for consistent layout
            ctx.cgContext.translateBy(x: 0, y: totalSize.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            if backgroundColor.alpha > 0.001 {
                let path = CGPath(
                    roundedRect: pillRect,
                    cornerWidth: cornerRadius,
                    cornerHeight: cornerRadius,
                    transform: nil
                )
                ctx.cgContext.setFillColor(backgroundColor.cgColor)
                ctx.cgContext.addPath(path)
                ctx.cgContext.fillPath()
            }
            // Flip back for NSAttributedString drawing in flipped NSGraphicsContext
            let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
            NSGraphicsContext.current = flipped
            attrStr.draw(with: textDrawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: totalSize)
        img.addRepresentation(rep)
        return img
        #elseif os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: totalSize, format: format)
        return renderer.image { ctx in
            if backgroundColor.alpha > 0.001 {
                let path = UIBezierPath(roundedRect: pillRect, cornerRadius: cornerRadius)
                backgroundColor.platformColor.setFill()
                path.fill()
            }
            attrStr.draw(with: textDrawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        #endif
    }
}

// MARK: - Block Image Attachment

/// Block-level image attachment implementing `spec/render/README.md` §5.8:
/// - Rounded corners (`image.radius`)
/// - Scales down to fit available width & `image.maxHeight` (`70vh`), NEVER scales up
/// - Rounded placeholder (`sunken`, `placeholderHeight: 180`) while loading or on failure
/// - Failure message with tap-to-retry support
/// - VoiceOver reads `alt` text
public final class IvyImageAttachment: NSTextAttachment, @unchecked Sendable {
    public enum LoadState: @unchecked Sendable {
        case loading
        case loaded(RenderPlatformImage)
        case failed
    }

    public let src: String
    public let alt: String
    public let title: String?
    public let resID: String?
    public let maxWidth: CGFloat
    public let maxHeight: CGFloat
    public let cornerRadius: CGFloat
    public let placeholderColor: RenderRGBA
    public let placeholderHeight: CGFloat
    public let mutedColor: RenderRGBA
    public let failedText: String
    public let retryText: String
    public private(set) var loadState: LoadState

    /// Character range in the document attributed string, set by the builder for targeted invalidation.
    public var documentRange: NSRange = NSRange(location: NSNotFound, length: 0)

    @MainActor
    public init(
        src: String,
        alt: String,
        title: String?,
        resID: String?,
        maxWidth: CGFloat,
        maxHeight: CGFloat,
        cornerRadius: CGFloat,
        placeholderColor: RenderRGBA,
        placeholderHeight: CGFloat,
        mutedColor: RenderRGBA,
        failedText: String,
        retryText: String,
        initialImage: RenderPlatformImage? = nil
    ) {
        self.src = src
        self.alt = alt
        self.title = title
        self.resID = resID
        self.maxWidth = max(40, maxWidth)
        self.maxHeight = max(80, maxHeight)
        self.cornerRadius = cornerRadius
        self.placeholderColor = placeholderColor
        self.placeholderHeight = placeholderHeight
        self.mutedColor = mutedColor
        self.failedText = failedText
        self.retryText = retryText
        self.loadState = initialImage.map { .loaded($0) } ?? .loading

        super.init(data: nil, ofType: nil)
        #if os(iOS)
        self.accessibilityLabel = alt.isEmpty ? nil : alt
        #endif
        rebuildRenderedImage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    public func updateState(_ newState: LoadState) {
        self.loadState = newState
        rebuildRenderedImage()
    }

    /// Computes final display size: scales down to fit `(maxWidth, maxHeight)` while preserving
    /// aspect ratio, and NEVER scales up beyond natural point dimensions.
    public static func fittedSize(natural: CGSize, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard natural.width > 0, natural.height > 0 else {
            return CGSize(width: maxWidth, height: 180)
        }
        let scaleW = maxWidth / natural.width
        let scaleH = maxHeight / natural.height
        let scale = min(1.0, min(scaleW, scaleH))
        return CGSize(width: floor(natural.width * scale), height: floor(natural.height * scale))
    }

    @MainActor
    private func rebuildRenderedImage() {
        switch loadState {
        case .loaded(let img):
            let fitted = Self.fittedSize(natural: img.size, maxWidth: maxWidth, maxHeight: maxHeight)
            self.image = renderRoundedImage(img, size: fitted)
            self.bounds = CGRect(origin: .zero, size: fitted)

        case .loading:
            let size = CGSize(width: maxWidth, height: placeholderHeight)
            self.image = renderPlaceholder(size: size, failed: false)
            self.bounds = CGRect(origin: .zero, size: size)

        case .failed:
            let size = CGSize(width: maxWidth, height: placeholderHeight)
            self.image = renderPlaceholder(size: size, failed: true)
            self.bounds = CGRect(origin: .zero, size: size)
        }
    }

    @MainActor
    private func renderRoundedImage(_ source: RenderPlatformImage, size: CGSize) -> RenderPlatformImage {
        let rect = CGRect(origin: .zero, size: size)
        #if os(macOS)
        let scale: CGFloat = 2.0
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(ceil(size.width * scale))),
            pixelsHigh: max(1, Int(ceil(size.height * scale))),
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
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            path.addClip()
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
        #elseif os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius).addClip()
            source.draw(in: rect)
        }
        #endif
    }

    @MainActor
    private func renderPlaceholder(size: CGSize, failed: Bool) -> RenderPlatformImage {
        let rect = CGRect(origin: .zero, size: size)
        let font = RenderFontResolver.shared.font(family: .sans, size: 13, weight: 400)
        let labelText = failed ? "\(failedText) · \(retryText)" : ""
        let attr = NSAttributedString(string: labelText, attributes: [
            .font: font,
            .foregroundColor: mutedColor.platformColor,
        ])
        let textBounds = attr.ivyBoundingRect(with: CGSize(width: max(40, size.width - 32), height: 100))

        #if os(macOS)
        let scale: CGFloat = 2.0
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(ceil(size.width * scale))),
            pixelsHigh: max(1, Int(ceil(size.height * scale))),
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
            let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
            placeholderColor.platformColor.setFill()
            path.fill()
            if failed {
                let drawRect = CGRect(
                    x: (size.width - textBounds.width) / 2,
                    y: (size.height - textBounds.height) / 2,
                    width: ceil(textBounds.width) + 2,
                    height: ceil(textBounds.height) + 2
                )
                attr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
        #elseif os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let path = UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius)
            placeholderColor.platformColor.setFill()
            path.fill()
            if failed {
                let drawRect = CGRect(
                    x: (size.width - textBounds.width) / 2,
                    y: (size.height - textBounds.height) / 2,
                    width: ceil(textBounds.width) + 2,
                    height: ceil(textBounds.height) + 2
                )
                attr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
        #endif
    }
}

// MARK: - Native Table Attachment (macOS & iOS TextKit 2)

/// Native table grid attachment for TextKit 2 on both macOS and iOS.
/// (macOS TextKit 2 does not render `NSTextTable` borders/grid; using a dedicated
/// table attachment keeps both platforms 100% TextKit 2 with crisp borders,
/// header tint, column alignments, inline formatting, and horizontal scrolling.)
public final class IvyTableAttachment: NSTextAttachment, IvyPlainTextAttachment, @unchecked Sendable {
    public struct Cell: @unchecked Sendable {
        public let attributed: NSAttributedString
        public let alignment: NSTextAlignment
        public let isHeader: Bool
    }

    public let rows: [[Cell]]
    public let padX: CGFloat
    public let padY: CGFloat
    public let borderWidth: CGFloat
    public let borderColor: RenderRGBA
    public let headBackground: RenderRGBA
    public let maxWidth: CGFloat
    public let plainText: String
    public let onActivateLink: ((IvyLinkDecoration.Action) -> Void)?

    public let colWidths: [CGFloat]
    public let rowHeights: [CGFloat]
    public let gridSize: CGSize
    public let displaySize: CGSize
    public private(set) var linkHitRects: [(CGRect, IvyLinkDecoration.Action)] = []

    @MainActor
    public init(
        rows: [[Cell]],
        padX: CGFloat,
        padY: CGFloat,
        borderWidth: CGFloat,
        borderColor: RenderRGBA,
        headBackground: RenderRGBA,
        maxWidth: CGFloat,
        onActivateLink: ((IvyLinkDecoration.Action) -> Void)?
    ) {
        self.rows = rows
        self.padX = padX
        self.padY = padY
        self.borderWidth = borderWidth
        self.borderColor = borderColor
        self.headBackground = headBackground
        self.maxWidth = max(80, maxWidth)
        self.onActivateLink = onActivateLink
        self.plainText = rows.map { row in
            row.map { RenderPlainTextExtractor.plainText(from: $0.attributed) }.joined(separator: "\t")
        }.joined(separator: "\n")

        let colCount = rows.map(\.count).max() ?? 0
        var widths = Array(repeating: CGFloat(44), count: colCount)
        let maxSingleColWidth = max(140, maxWidth * 0.65)
        for row in rows {
            for (c, cell) in row.enumerated() {
                let measured = cell.attributed.ivyBoundingRect(with: CGSize(width: maxSingleColWidth, height: 10_000))
                widths[c] = max(widths[c], ceil(measured.width) + padX * 2 + borderWidth + 2)
            }
        }
        var heights: [CGFloat] = []
        for row in rows {
            var h: CGFloat = 22 + padY * 2
            for (c, cell) in row.enumerated() {
                let innerW = max(16, widths[c] - padX * 2 - borderWidth)
                let measured = cell.attributed.ivyBoundingRect(with: CGSize(width: innerW, height: 10_000))
                h = max(h, ceil(measured.height) + padY * 2 + borderWidth)
            }
            heights.append(h)
        }

        self.colWidths = widths
        self.rowHeights = heights
        let totalW = widths.reduce(0, +) + borderWidth
        let totalH = heights.reduce(0, +) + borderWidth
        self.gridSize = CGSize(width: totalW, height: totalH)
        self.displaySize = CGSize(width: min(totalW, self.maxWidth), height: totalH)

        super.init(data: nil, ofType: nil)
        self.bounds = CGRect(origin: .zero, size: self.displaySize)

        // Pre-compute link hit rects and render crisp Retina image on both macOS & iOS
        self.linkHitRects = Self.collectLinkRects(rows: rows, colWidths: widths, rowHeights: heights, borderWidth: borderWidth)
        self.allowsTextAttachmentView = gridSize.width > displaySize.width
        #if os(macOS)
        self.image = renderMacTableImage()
        #elseif os(iOS)
        self.image = renderIOSTableImage()
        #endif
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func collectLinkRects(
        rows: [[Cell]],
        colWidths: [CGFloat],
        rowHeights: [CGFloat],
        borderWidth: CGFloat
    ) -> [(CGRect, IvyLinkDecoration.Action)] {
        var out: [(CGRect, IvyLinkDecoration.Action)] = []
        var y: CGFloat = borderWidth / 2
        for (rIdx, row) in rows.enumerated() {
            let rowH = rowHeights[rIdx]
            var x: CGFloat = borderWidth / 2
            for (cIdx, cell) in row.enumerated() {
                let colW = colWidths[cIdx]
                let cellRect = CGRect(x: x, y: y, width: colW, height: rowH)
                let full = NSRange(location: 0, length: cell.attributed.length)
                cell.attributed.enumerateAttribute(.ivyLinkDecoration, in: full, options: []) { val, _, _ in
                    if let link = val as? IvyLinkDecoration, link.action != .none {
                        out.append((cellRect, link.action))
                    }
                }
                x += colW
            }
            y += rowH
        }
        return out
    }

    /// Draws the complete ruled table grid into a top-down (flipped) CoreGraphics context.
    @MainActor
    public func drawGrid(in ctx: CGContext) {
        let bw = borderWidth
        var y: CGFloat = bw / 2

        for (rIdx, row) in rows.enumerated() {
            let rowH = rowHeights[rIdx]
            var x: CGFloat = bw / 2
            for (cIdx, cell) in row.enumerated() {
                let colW = colWidths[cIdx]
                let cellRect = CGRect(x: x, y: y, width: colW, height: rowH)

                if cell.isHeader, headBackground.alpha > 0.001 {
                    ctx.setFillColor(headBackground.cgColor)
                    ctx.fill(cellRect)
                }

                ctx.setStrokeColor(borderColor.cgColor)
                ctx.setLineWidth(bw)
                ctx.stroke(cellRect)

                let contentRect = cellRect.insetBy(dx: padX, dy: padY)
                drawCellAttributed(cell.attributed, alignment: cell.alignment, in: contentRect, ctx: ctx)
                x += colW
            }
            y += rowH
        }
    }

    @MainActor
    private func drawCellAttributed(_ attr: NSAttributedString, alignment: NSTextAlignment, in rect: CGRect, ctx: CGContext) {
        guard attr.length > 0 else { return }
        let full = NSRange(location: 0, length: attr.length)
        let totalBounds = attr.ivyBoundingRect(with: rect.size)
        let totalW = ceil(totalBounds.width)
        let originX: CGFloat
        switch alignment {
        case .center: originX = rect.minX + max(0, (rect.width - totalW) / 2)
        case .right: originX = rect.maxX - totalW
        default: originX = rect.minX
        }

        // Draw inline code / mark pills behind cell text
        attr.enumerateAttribute(.ivyInlineBoxDecoration, in: full, options: []) { val, range, _ in
            guard let box = val as? IvyInlineBoxDecoration else { return }
            let prefixW = range.location > 0
                ? ceil(attr.attributedSubstring(from: NSRange(location: 0, length: range.location)).ivyBoundingRect(with: rect.size).width)
                : 0
            let runStr = attr.attributedSubstring(from: range)
            let runBounds = runStr.ivyBoundingRect(with: rect.size)
            let font = attr.attribute(.font, at: range.location, effectiveRange: nil) as? RenderPlatformFont
            let natH = font.map { RenderFontResolver.naturalLineHeight(of: $0) } ?? ceil(runBounds.height)
            let pillH = natH + box.padY * 2
            let pillY = rect.minY + max(0, (ceil(totalBounds.height) - pillH) / 2)
            let pillRect = CGRect(
                x: originX + prefixW - box.expandX,
                y: pillY,
                width: ceil(runBounds.width) + box.expandX * 2,
                height: pillH
            )
            let r = min(box.cornerRadius, pillRect.height / 2, pillRect.width / 2)
            let path = CGPath(roundedRect: pillRect, cornerWidth: r, cornerHeight: r, transform: nil)
            ctx.setFillColor(box.backgroundColor.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        }

        #if os(macOS)
        attr.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        #elseif os(iOS)
        attr.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        #endif

        // Draw custom link underlines inside cell
        attr.enumerateAttribute(.ivyLinkDecoration, in: full, options: []) { val, range, _ in
            guard let link = val as? IvyLinkDecoration else { return }
            let prefixW = range.location > 0
                ? ceil(attr.attributedSubstring(from: NSRange(location: 0, length: range.location)).ivyBoundingRect(with: rect.size).width)
                : 0
            let runStr = attr.attributedSubstring(from: range)
            let runBounds = runStr.ivyBoundingRect(with: rect.size)
            let font = attr.attribute(.font, at: range.location, effectiveRange: nil) as? RenderPlatformFont
            let baseOffset = (attr.attribute(.baselineOffset, at: range.location, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
            let asc = font?.ascender ?? 12
            let lineH = (attr.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.minimumLineHeight ?? ceil(runBounds.height)
            let baselineY = rect.minY + (lineH - (font.map { RenderFontResolver.naturalLineHeight(of: $0) } ?? 16)) + asc - baseOffset
            let y = min(rect.maxY - 1, baselineY + link.offset)
            ctx.saveGState()
            ctx.setStrokeColor(link.underlineColor.cgColor)
            ctx.setLineWidth(link.thickness)
            if link.dashed { ctx.setLineDash(phase: 0, lengths: [3, 2.5]) }
            ctx.beginPath()
            ctx.move(to: CGPoint(x: originX + prefixW, y: y))
            ctx.addLine(to: CGPoint(x: originX + prefixW + ceil(runBounds.width), y: y))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    #if os(macOS)
    @MainActor
    private func renderMacTableImage() -> NSImage {
        let size = gridSize
        let scale: CGFloat = 2.0
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: max(1, Int(ceil(size.width * scale))),
            pixelsHigh: max(1, Int(ceil(size.height * scale))),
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
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
            NSGraphicsContext.current = flipped
            drawGrid(in: cg)
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }

    public override func viewProvider(
        for parentView: NSView?,
        location: any NSTextLocation,
        textContainer: NSTextContainer?
    ) -> NSTextAttachmentViewProvider? {
        // Use interactive horizontally scrollable view when table exceeds column width in a live view.
        guard parentView != nil, gridSize.width > displaySize.width else { return nil }
        return IvyMacTableViewProvider(
            textAttachment: self,
            parentView: parentView,
            textLayoutManager: textContainer?.textLayoutManager,
            location: location
        )
    }
    #elseif os(iOS)
    @MainActor
    private func renderIOSTableImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false
        return UIGraphicsImageRenderer(size: gridSize, format: format).image { ctx in
            drawGrid(in: ctx.cgContext)
        }
    }

    public override func viewProvider(
        for parentView: UIView?,
        location: any NSTextLocation,
        textContainer: NSTextContainer?
    ) -> NSTextAttachmentViewProvider? {
        guard parentView != nil, gridSize.width > displaySize.width else { return nil }
        return IvyIOSTableViewProvider(
            textAttachment: self,
            parentView: parentView,
            textLayoutManager: textContainer?.textLayoutManager,
            location: location
        )
    }
    #endif
}

private struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
}

#if os(macOS)
final class IvyMacTableViewProvider: NSTextAttachmentViewProvider {
    override init(
        textAttachment: NSTextAttachment,
        parentView: NSView?,
        textLayoutManager: NSTextLayoutManager?,
        location: any NSTextLocation
    ) {
        super.init(textAttachment: textAttachment, parentView: parentView, textLayoutManager: textLayoutManager, location: location)
        self.tracksTextAttachmentViewBounds = true
    }

    override func loadView() {
        let tableBox = UncheckedSendableBox(value: textAttachment as? IvyTableAttachment)
        let boxed = MainActor.assumeIsolated { () -> UncheckedSendableBox<NSView> in
            guard let table = tableBox.value else { return UncheckedSendableBox(value: NSView()) }
            let scroll = NSScrollView(frame: CGRect(origin: .zero, size: table.displaySize))
            scroll.hasHorizontalScroller = true
            scroll.hasVerticalScroller = false
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            let grid = IvyMacTableGridView(table: table)
            scroll.documentView = grid
            return UncheckedSendableBox(value: scroll)
        }
        self.view = boxed.value
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any],
        location: any NSTextLocation,
        textContainer: NSTextContainer?,
        proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        guard let table = textAttachment as? IvyTableAttachment else { return .zero }
        let w = min(table.gridSize.width, max(80, proposedLineFragment.width))
        return CGRect(x: 0, y: 0, width: w, height: table.gridSize.height)
    }
}

private final class IvyMacTableGridView: NSView {
    private let table: IvyTableAttachment

    init(table: IvyTableAttachment) {
        self.table = table
        super.init(frame: CGRect(origin: .zero, size: table.gridSize))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        table.drawGrid(in: ctx)
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for (rect, action) in table.linkHitRects where rect.contains(pt) {
            table.onActivateLink?(action)
            return
        }
        super.mouseDown(with: event)
    }
}

#elseif os(iOS)
final class IvyIOSTableViewProvider: NSTextAttachmentViewProvider {
    override init(
        textAttachment: NSTextAttachment,
        parentView: UIView?,
        textLayoutManager: NSTextLayoutManager?,
        location: any NSTextLocation
    ) {
        super.init(textAttachment: textAttachment, parentView: parentView, textLayoutManager: textLayoutManager, location: location)
        self.tracksTextAttachmentViewBounds = true
    }

    override func loadView() {
        let tableBox = UncheckedSendableBox(value: textAttachment as? IvyTableAttachment)
        let boxed = MainActor.assumeIsolated { () -> UncheckedSendableBox<UIView> in
            guard let table = tableBox.value else { return UncheckedSendableBox(value: UIView()) }
            let scroll = UIScrollView(frame: CGRect(origin: .zero, size: table.displaySize))
            scroll.showsHorizontalScrollIndicator = table.gridSize.width > table.displaySize.width
            scroll.showsVerticalScrollIndicator = false
            scroll.bounces = table.gridSize.width > table.displaySize.width
            scroll.contentSize = table.gridSize
            scroll.backgroundColor = .clear

            let grid = IvyIOSTableGridView(table: table)
            grid.frame = CGRect(origin: .zero, size: table.gridSize)
            scroll.addSubview(grid)
            return UncheckedSendableBox(value: scroll)
        }
        self.view = boxed.value
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any],
        location: any NSTextLocation,
        textContainer: NSTextContainer?,
        proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        guard let table = textAttachment as? IvyTableAttachment else { return .zero }
        let w = min(table.gridSize.width, max(80, proposedLineFragment.width))
        return CGRect(x: 0, y: 0, width: w, height: table.gridSize.height)
    }
}

private final class IvyIOSTableGridView: UIView {
    private let table: IvyTableAttachment

    init(table: IvyTableAttachment) {
        self.table = table
        super.init(frame: CGRect(origin: .zero, size: table.gridSize))
        self.isOpaque = false
        self.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        table.drawGrid(in: ctx)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        let pt = gesture.location(in: self)
        for (rect, action) in table.linkHitRects where rect.contains(pt) {
            table.onActivateLink?(action)
            return
        }
    }
}
#endif
