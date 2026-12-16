import CoreGraphics
import Foundation
import IvynoteKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Shared TextKit 2 layout manager delegate that supplies `IvyTextLayoutFragment`
/// for custom drawing of blockquote bars, code/properties cards, list markers,
/// task checkboxes, rules, inline code/mark pills, and offset link underlines.
public final class IvyTextLayoutManagerDelegate: NSObject, NSTextLayoutManagerDelegate, @unchecked Sendable {
    /// Currently hovered link range (macOS hover feedback; mutated on main thread).
    public var hoveredLinkRange: NSRange?

    public func textLayoutManager(
        _ textLayoutManager: NSTextLayoutManager,
        textLayoutFragmentFor location: any NSTextLocation,
        in textElement: NSTextElement
    ) -> NSTextLayoutFragment {
        let fragment = IvyTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
        fragment.layoutDelegate = self
        return fragment
    }
}

/// Custom TextKit 2 `NSTextLayoutFragment` responsible for all vector decorations
/// that attributed text alone cannot express cleanly on macOS and iOS.
public final class IvyTextLayoutFragment: NSTextLayoutFragment {
    weak var layoutDelegate: IvyTextLayoutManagerDelegate?

    private var paragraphAttributedString: NSAttributedString? {
        (textElement as? NSTextParagraph)?.attributedString
    }

    /// Expands the rendering surface so TextKit 2 never clips left-margin markers,
    /// checkboxes, quote bars, full-width cards, or card bottom padding.
    public override var renderingSurfaceBounds: CGRect {
        var bounds = super.renderingSurfaceBounds
        guard let attr = paragraphAttributedString, attr.length > 0 else { return bounds }

        let fragX = layoutFragmentFrame.origin.x
        let containerWidth = textLayoutManager?.textContainer?.size.width ?? max(bounds.maxX + fragX, 680)

        if fragX > 0 {
            let leftMin = -fragX - 4
            if leftMin < bounds.minX {
                let delta = bounds.minX - leftMin
                bounds.origin.x = leftMin
                bounds.size.width += delta
            }
        }

        let rightMax = containerWidth - fragX + 4
        if rightMax > bounds.maxX {
            bounds.size.width = rightMax - bounds.origin.x
        }

        if let card = attr.attribute(.ivyCardDecoration, at: 0, effectiveRange: nil) as? IvyCardDecoration {
            let extraBottom: CGFloat = (card.role == .single || card.role == .last) ? card.padY + 2 : 2
            let neededMaxY = (textLineFragments.last?.typographicBounds.maxY ?? bounds.maxY) + extraBottom
            if neededMaxY > bounds.maxY {
                bounds.size.height = neededMaxY - bounds.origin.y
            }
        }

        if attr.attribute(.ivyLinkDecoration, at: 0, effectiveRange: nil) != nil {
            bounds.size.height += 6
        }

        return bounds
    }

    /// Returns the checkbox hit rectangle in **fragment-local** coordinates, if this
    /// fragment begins a task item.
    public var taskCheckboxHitInfo: (index: Int, rectInFragment: CGRect)? {
        guard let attr = paragraphAttributedString,
              attr.length > 0,
              let marker = attr.attribute(.ivyListMarkerDecoration, at: 0, effectiveRange: nil) as? IvyListMarkerDecoration,
              case .task(_, let index) = marker.kind,
              let firstLine = textLineFragments.first else {
            return nil
        }
        let fragX = layoutFragmentFrame.origin.x
        // 1. Keep checkbox vertically aligned with text x-height midpoint
        let baseOffset = (attr.attribute(.baselineOffset, at: 0, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        let baselineY = firstLine.typographicBounds.minY + firstLine.glyphOrigin.y - baseOffset
        let boxY = (baselineY - marker.fontSize * 0.34 - marker.taskBoxSize / 2).rounded()
        let rect = CGRect(
            x: marker.markerOriginX - fragX,
            y: boxY,
            width: marker.taskBoxSize,
            height: marker.taskBoxSize
        )
        return (index, rect)
    }

    public override func draw(at point: CGPoint, in context: CGContext) {
        guard let attr = paragraphAttributedString, attr.length > 0 else {
            super.draw(at: point, in: context)
            return
        }

        context.saveGState()
        context.translateBy(x: point.x, y: point.y)

        let fragX = layoutFragmentFrame.origin.x
        let containerWidth = textLayoutManager?.textContainer?.size.width ?? (layoutFragmentFrame.width + fragX)
        let firstLine = textLineFragments.first
        let lastLine = textLineFragments.last

        // 1. Blockquote vertical bars (span continuously across paragraphs and gaps)
        if let quote = attr.attribute(.ivyQuoteDecoration, at: 0, effectiveRange: nil) as? IvyQuoteDecoration {
            drawQuoteBars(quote, fragX: fragX, firstLine: firstLine, lastLine: lastLine, in: context)
        }

        // 2. Rounded cards behind code blocks & properties blocks
        if let card = attr.attribute(.ivyCardDecoration, at: 0, effectiveRange: nil) as? IvyCardDecoration {
            drawCardBackground(card, fragX: fragX, containerWidth: containerWidth, firstLine: firstLine, lastLine: lastLine, in: context)
        }

        // 3. Horizontal rule
        if let rule = attr.attribute(.ivyRuleDecoration, at: 0, effectiveRange: nil) as? IvyRuleDecoration {
            drawHorizontalRule(rule, fragX: fragX, containerWidth: containerWidth, in: context)
        }

        // 4. Inline code & highlight (`==mark==`) rounded backgrounds (drawn BEHIND text)
        drawInlineBoxes(attr: attr, in: context)

        // 5. List marker or task checkbox in left margin
        if let marker = attr.attribute(.ivyListMarkerDecoration, at: 0, effectiveRange: nil) as? IvyListMarkerDecoration,
           let firstLine {
            drawListMarker(marker, attr: attr, fragX: fragX, firstLine: firstLine, in: context)
        }

        context.restoreGState()

        // 6. Standard TextKit 2 glyph + attachment rendering
        super.draw(at: point, in: context)

        // 7. Custom offset / dashed link underlines (drawn AFTER text)
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        drawLinkUnderlines(attr: attr, in: context)
        context.restoreGState()
    }

    // MARK: - Blockquote Bars

    private func drawQuoteBars(
        _ quote: IvyQuoteDecoration,
        fragX: CGFloat,
        firstLine: NSTextLineFragment?,
        lastLine: NSTextLineFragment?,
        in ctx: CGContext
    ) {
        let fragHeight = layoutFragmentFrame.height
        let textTop = firstLine?.typographicBounds.minY ?? 0
        let textBottom = lastLine?.typographicBounds.maxY ?? fragHeight

        ctx.setFillColor(quote.barColor.cgColor)
        for bar in quote.bars {
            let localX = bar.barX - fragX
            let yStart: CGFloat = bar.continuesFromPrevious ? 0 : textTop
            let yEnd: CGFloat = bar.continuesToNext ? fragHeight : textBottom
            guard yEnd > yStart else { continue }
            ctx.fill(CGRect(x: localX, y: yStart, width: quote.barWidth, height: yEnd - yStart))
        }
    }

    // MARK: - Code Block & Properties Rounded Cards

    private func drawCardBackground(
        _ card: IvyCardDecoration,
        fragX: CGFloat,
        containerWidth: CGFloat,
        firstLine: NSTextLineFragment?,
        lastLine: NSTextLineFragment?,
        in ctx: CGContext
    ) {
        let localX = card.leftIndent - fragX
        let width = max(40, containerWidth - card.leftIndent)
        let fragH = layoutFragmentFrame.height

        let yStart: CGFloat
        let yEnd: CGFloat
        switch card.role {
        case .single:
            let top = max(0, (firstLine?.typographicBounds.minY ?? (card.spaceBefore + card.padY)) - card.padY)
            let bottom = (lastLine?.typographicBounds.maxY ?? max(top, fragH - card.padY)) + card.padY
            yStart = top
            yEnd = max(top + card.padY * 2, bottom)
        case .first:
            let top = max(0, (firstLine?.typographicBounds.minY ?? (card.spaceBefore + card.padY)) - card.padY)
            yStart = top
            yEnd = fragH + 0.5
        case .middle:
            yStart = -0.5
            yEnd = fragH + 0.5
        case .last:
            yStart = -0.5
            let bottom = (lastLine?.typographicBounds.maxY ?? max(0, fragH - card.padY)) + card.padY
            yEnd = max(fragH, bottom)
        }

        let rect = CGRect(x: localX, y: yStart, width: width, height: max(1, yEnd - yStart))
        let r = min(card.cornerRadius, rect.height / 2, rect.width / 2)

        let path = CGMutablePath()
        switch card.role {
        case .single:
            path.addRoundedRect(in: rect, cornerWidth: r, cornerHeight: r)
        case .first:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
        case .middle:
            path.addRect(rect)
        case .last:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
            path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
            path.closeSubpath()
        }

        ctx.setFillColor(card.backgroundColor.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
    }

    // MARK: - Horizontal Rule

    private func drawHorizontalRule(_ rule: IvyRuleDecoration, fragX: CGFloat, containerWidth: CGFloat, in ctx: CGContext) {
        let localX = rule.leftIndent - fragX
        let width = max(1, containerWidth - rule.leftIndent)
        let y = (textLineFragments.first?.typographicBounds.midY) ?? (rule.spaceBefore + rule.height / 2)
        ctx.setFillColor(rule.color.cgColor)
        ctx.fill(CGRect(x: localX, y: floor(y), width: width, height: rule.height))
    }

    // MARK: - List Markers & Task Checkboxes

    private func drawListMarker(
        _ marker: IvyListMarkerDecoration,
        attr: NSAttributedString,
        fragX: CGFloat,
        firstLine: NSTextLineFragment,
        in ctx: CGContext
    ) {
        let lineBounds = firstLine.typographicBounds
        let baseOffset = (attr.attribute(.baselineOffset, at: 0, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
        // In TextKit 2, glyphOrigin is relative to typographicBounds.origin.
        let baselineY = lineBounds.minY + firstLine.glyphOrigin.y - baseOffset

        switch marker.kind {
        case .bullet:
            let diameter: CGFloat = max(4.5, marker.fontSize * 0.30)
            let cx = (marker.contentIndent - fragX) - 12.0
            let cy = baselineY - marker.fontSize * 0.33
            let dotRect = CGRect(x: cx - diameter / 2, y: cy - diameter / 2, width: diameter, height: diameter)
            ctx.setFillColor(marker.markerColor.cgColor)
            ctx.fillEllipse(in: dotRect)

        case .ordered(let label):
            let font = RenderPlatformFont.systemFont(ofSize: marker.fontSize, weight: .regular)
            let labelAttr = NSAttributedString(string: label, attributes: [
                .font: font,
                .foregroundColor: marker.markerColor.platformColor,
            ])
            let ctLine = CTLineCreateWithAttributedString(labelAttr)
            let width = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
            let drawX = (marker.contentIndent - fragX) - width - 6.0
            ctx.saveGState()
            ctx.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
            ctx.textPosition = CGPoint(x: drawX, y: baselineY)
            CTLineDraw(ctLine, ctx)
            ctx.restoreGState()

        case .task(let checked, _):
            let box = marker.taskBoxSize
            let localX = marker.markerOriginX - fragX
            let boxY = (baselineY - marker.fontSize * 0.34 - box / 2).rounded()
            let rect = CGRect(
                x: localX,
                y: boxY,
                width: box,
                height: box
            )
            let r = min(marker.taskRadius, box / 2)
            let insetRect = rect.insetBy(dx: marker.taskBorderWidth / 2, dy: marker.taskBorderWidth / 2)
            let path = CGPath(roundedRect: insetRect, cornerWidth: r, cornerHeight: r, transform: nil)

            if checked {
                ctx.setFillColor(marker.taskCheckedColor.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(marker.taskCheckedColor.cgColor)
                ctx.setLineWidth(marker.taskBorderWidth)
                ctx.addPath(path)
                ctx.strokePath()

                // Crisp white checkmark matching web SVG: M3.5 8.5 l3 3 l6 -7 in 16x16 viewBox
                let s = box / 16.0
                ctx.saveGState()
                ctx.setStrokeColor(marker.taskCheckColor.cgColor)
                ctx.setLineWidth(max(1.5, 2.2 * s))
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.beginPath()
                ctx.move(to: CGPoint(x: rect.minX + 3.5 * s, y: rect.minY + 8.5 * s))
                ctx.addLine(to: CGPoint(x: rect.minX + 6.5 * s, y: rect.minY + 11.5 * s))
                ctx.addLine(to: CGPoint(x: rect.minX + 12.5 * s, y: rect.minY + 4.5 * s))
                ctx.strokePath()
                ctx.restoreGState()
            } else {
                ctx.setFillColor(marker.taskSurfaceColor.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.setStrokeColor(marker.taskBorderColor.cgColor)
                ctx.setLineWidth(marker.taskBorderWidth)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
    }

    // MARK: - Inline Code & Mark Rounded Backgrounds

    private func drawInlineBoxes(attr: NSAttributedString, in ctx: CGContext) {
        let full = NSRange(location: 0, length: attr.length)
        var hasBoxes = false
        attr.enumerateAttribute(.ivyInlineBoxDecoration, in: full, options: []) { val, _, stop in
            if val != nil {
                hasBoxes = true
                stop.pointee = true
            }
        }
        guard hasBoxes else { return }

        for line in textLineFragments {
            let lineRange = line.characterRange
            guard lineRange.length > 0 else { continue }
            let clamped = NSIntersectionRange(lineRange, full)
            guard clamped.length > 0 else { continue }
            let lineOrigin = line.typographicBounds.origin

            attr.enumerateAttribute(.ivyInlineBoxDecoration, in: clamped, options: []) { val, runRange, _ in
                guard let box = val as? IvyInlineBoxDecoration, runRange.length > 0 else { return }
                let localStart = runRange.location - lineRange.location
                let localEnd = localStart + runRange.length
                let startX = lineOrigin.x + line.locationForCharacter(at: localStart).x
                let endX: CGFloat
                if localEnd < lineRange.length {
                    endX = lineOrigin.x + line.locationForCharacter(at: localEnd).x
                } else {
                    endX = line.typographicBounds.maxX
                }
                guard endX > startX else { return }

                let font = attr.attribute(.font, at: runRange.location, effectiveRange: nil) as? RenderPlatformFont
                let baseOffset = (attr.attribute(.baselineOffset, at: runRange.location, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
                let ascender = font?.ascender ?? 13
                let descender = font?.descender ?? -3
                let baselineY = lineOrigin.y + line.glyphOrigin.y - baseOffset
                let top = baselineY - ascender - box.padY
                let height = (ascender - descender) + box.padY * 2

                let rect = CGRect(
                    x: startX - box.expandX,
                    y: top,
                    width: (endX - startX) + box.expandX * 2,
                    height: height
                )
                let r = min(box.cornerRadius, rect.height / 2, rect.width / 2)
                let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
                ctx.setFillColor(box.backgroundColor.cgColor)
                ctx.addPath(path)
                ctx.fillPath()
            }
        }
    }

    // MARK: - Link Underlines

    private func drawLinkUnderlines(attr: NSAttributedString, in ctx: CGContext) {
        let full = NSRange(location: 0, length: attr.length)
        var hasLinks = false
        attr.enumerateAttribute(.ivyLinkDecoration, in: full, options: []) { val, _, stop in
            if val != nil {
                hasLinks = true
                stop.pointee = true
            }
        }
        guard hasLinks else { return }

        let hoveredRange = layoutDelegate?.hoveredLinkRange
        let fragmentDocOffset: Int? = {
            guard let tlm = textLayoutManager,
                  let tcm = tlm.textContentManager,
                  let elemRange = textElement?.elementRange else { return nil }
            return tcm.offset(from: tcm.documentRange.location, to: elemRange.location)
        }()

        for line in textLineFragments {
            let lineRange = line.characterRange
            guard lineRange.length > 0 else { continue }
            let clamped = NSIntersectionRange(lineRange, full)
            guard clamped.length > 0 else { continue }
            let lineOrigin = line.typographicBounds.origin

            attr.enumerateAttribute(.ivyLinkDecoration, in: clamped, options: []) { val, runRange, _ in
                guard let link = val as? IvyLinkDecoration, runRange.length > 0 else { return }
                let localStart = runRange.location - lineRange.location
                let localEnd = localStart + runRange.length
                let startX = lineOrigin.x + line.locationForCharacter(at: localStart).x
                let endX: CGFloat
                if localEnd < lineRange.length {
                    endX = lineOrigin.x + line.locationForCharacter(at: localEnd).x
                } else {
                    endX = line.typographicBounds.maxX
                }
                guard endX > startX else { return }

                let isHovered: Bool
                if let hoveredRange, let baseOffset = fragmentDocOffset {
                    let docRun = NSRange(location: baseOffset + runRange.location, length: runRange.length)
                    isHovered = NSIntersectionRange(hoveredRange, docRun).length > 0
                } else {
                    isHovered = false
                }

                let baseOffset = (attr.attribute(.baselineOffset, at: runRange.location, effectiveRange: nil) as? NSNumber).map { CGFloat($0.doubleValue) } ?? 0
                let baselineY = lineOrigin.y + line.glyphOrigin.y - baseOffset
                let color = isHovered ? link.hoverUnderlineColor : link.underlineColor
                let y = baselineY + link.offset
                ctx.saveGState()
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(link.thickness)
                if link.dashed {
                    ctx.setLineDash(phase: 0, lengths: [3, 2.5])
                }
                ctx.beginPath()
                ctx.move(to: CGPoint(x: startX, y: y))
                ctx.addLine(to: CGPoint(x: endX, y: y))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }
}
