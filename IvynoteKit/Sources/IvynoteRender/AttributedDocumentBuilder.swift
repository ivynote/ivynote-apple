import Foundation
import IvynoteKit

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Result of building a rendered document from `RenderDoc` + `RenderConfiguration`.
/// Reusable across SwiftUI views, widgets, Quick Look, and snapshot testing.
@MainActor
public final class BuiltRenderDocument {
    public struct HeadingAnchor: Sendable {
        public let level: Int
        public let slug: String
        public let title: String
        public let range: NSRange
    }

    public let attributedString: NSAttributedString
    public let headings: [HeadingAnchor]
    public let images: [IvyImageAttachment]
    public let palette: RenderPalette
    public let prose: RenderProseTokens

    public init(
        attributedString: NSAttributedString,
        headings: [HeadingAnchor],
        images: [IvyImageAttachment],
        palette: RenderPalette,
        prose: RenderProseTokens
    ) {
        self.attributedString = attributedString
        self.headings = headings
        self.images = images
        self.palette = palette
        self.prose = prose
    }
}

/// Converts a `RenderDoc` AST + `RenderConfiguration` into a styled `NSAttributedString`
/// with TextKit 2 custom decorations, attachments, and accessibility metadata.
@MainActor
public enum AttributedDocumentBuilder {
    public static func build(
        doc: RenderDoc,
        config: RenderConfiguration,
        callbacks: RenderCallbacks = RenderCallbacks()
    ) -> BuiltRenderDocument {
        var ctx = BuildContext(config: config, callbacks: callbacks)
        ctx.build(doc: doc)
        return BuiltRenderDocument(
            attributedString: ctx.output,
            headings: ctx.headings,
            images: ctx.images,
            palette: ctx.palette,
            prose: ctx.prose
        )
    }

    private struct InlineStyle {
        var family: RenderFontFamily
        var size: CGFloat
        var weight: Int
        var italic: Bool
        var strike: Bool
        var color: RenderRGBA
        var lineHeightMultiplier: CGFloat
        var isTaskDone: Bool
        var inLink: Bool
    }

    @MainActor
    private struct BuildContext {
        let config: RenderConfiguration
        let callbacks: RenderCallbacks
        let palette: RenderPalette
        let prose: RenderProseTokens
        let output = NSMutableAttributedString()
        var headings: [BuiltRenderDocument.HeadingAnchor] = []
        var images: [IvyImageAttachment] = []
        var nextCardGroupID = 1

        var baseSize: CGFloat { CGFloat(prose.base.size) }

        init(config: RenderConfiguration, callbacks: RenderCallbacks) {
            self.config = config
            self.callbacks = callbacks
            self.palette = config.palette
            self.prose = config.prose
        }

        func color(_ spec: RenderColorSpec) -> RenderRGBA {
            spec.resolve(in: palette)
        }

        /// Composites a translucent color over `palette.surface` so multi-fragment
        /// rounded cards (like `properties` at `code-bg/0.55`) never show alpha seams.
        func opaqueOverSurface(_ rgba: RenderRGBA) -> RenderRGBA {
            guard rgba.alpha < 0.999 else { return rgba }
            let bg = palette.surface
            let a = rgba.alpha
            return RenderRGBA(
                red: rgba.red * a + bg.red * (1 - a),
                green: rgba.green * a + bg.green * (1 - a),
                blue: rgba.blue * a + bg.blue * (1 - a),
                alpha: 1.0
            )
        }

        func len(_ length: RenderLength, fontSize: CGFloat? = nil) -> CGFloat {
            CGFloat(length.resolve(fontSize: Double(fontSize ?? baseSize), viewportHeight: config.viewportHeight))
        }

        func halfLeadingOffset(font: RenderPlatformFont, targetLineHeight: CGFloat) -> CGFloat {
            let natural = RenderFontResolver.naturalLineHeight(of: font)
            let extra = max(0, targetLineHeight - natural)
            return (extra * 0.35).rounded(.toNearestOrEven)
        }

        mutating func appendNewlineIfNeeded() {
            if output.length > 0 {
                output.append(NSAttributedString(string: "\n"))
            }
        }

        mutating func build(doc: RenderDoc) {
            let leaves = RenderLayoutPlanner.plan(
                doc: doc,
                prose: prose,
                resourceKind: callbacks.resourceKind
            )

            for (idx, leaf) in leaves.enumerated() {
                let prevQuotes = idx > 0 ? Set(leaves[idx - 1].quotes.map(\.id)) : Set<Int>()
                let nextQuotes = idx + 1 < leaves.count ? Set(leaves[idx + 1].quotes.map(\.id)) : Set<Int>()

                emitLeaf(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)
            }
        }

        private func makeQuoteDecoration(
            _ leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>,
            forcePrevContinue: Bool = false,
            forceNextContinue: Bool = false
        ) -> IvyQuoteDecoration? {
            guard !leaf.quotes.isEmpty else { return nil }
            let bars = leaf.quotes.map { q in
                IvyQuoteDecoration.Bar(
                    id: q.id,
                    barX: CGFloat(q.barX),
                    continuesFromPrevious: forcePrevContinue || prevQuotes.contains(q.id),
                    continuesToNext: forceNextContinue || nextQuotes.contains(q.id)
                )
            }
            return IvyQuoteDecoration(
                bars: bars,
                barWidth: CGFloat(prose.blockquote.bar),
                barColor: color(prose.blockquote.barColor)
            )
        }

        private func makeListMarkerDecoration(_ leaf: RenderLayoutPlanner.LeafBlock) -> IvyListMarkerDecoration? {
            guard let marker = leaf.marker else { return nil }
            let fontSize = baseSize
            switch marker {
            case .bullet(let depth):
                return IvyListMarkerDecoration(
                    kind: .bullet(depth: depth),
                    markerOriginX: CGFloat(leaf.markerOriginX),
                    contentIndent: CGFloat(leaf.contentIndent),
                    markerColor: color(prose.list.marker),
                    fontSize: fontSize
                )
            case .ordered(let number):
                return IvyListMarkerDecoration(
                    kind: .ordered("\(number)."),
                    markerOriginX: CGFloat(leaf.markerOriginX),
                    contentIndent: CGFloat(leaf.contentIndent),
                    markerColor: color(prose.list.marker),
                    fontSize: fontSize
                )
            case .task(let checked, let index):
                return IvyListMarkerDecoration(
                    kind: .task(checked: checked, index: index),
                    markerOriginX: CGFloat(leaf.markerOriginX),
                    contentIndent: CGFloat(leaf.contentIndent),
                    markerColor: color(prose.list.marker),
                    fontSize: fontSize,
                    taskBoxSize: len(prose.task.box, fontSize: fontSize),
                    taskBoxTop: len(prose.task.boxTop, fontSize: fontSize),
                    taskRadius: len(prose.task.radius, fontSize: fontSize),
                    taskBorderWidth: CGFloat(prose.task.border),
                    taskBorderColor: color(prose.task.borderColor),
                    taskCheckedColor: color(prose.task.checked),
                    taskCheckColor: color(prose.task.check),
                    taskSurfaceColor: RenderRGBA(rgb: palette.surface, alpha: 1.0),
                    interactive: config.interactiveTasks
                )
            }
        }

        mutating func emitLeaf(
            _ leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            switch leaf.kind {
            case .properties(let props):
                emitProperties(props, leaf: leaf)

            case .lockedNotice:
                emitNotice("🔒 \(config.strings.lockedNoteNotice)", leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .queryNotice:
                emitNotice(config.strings.queryNoteNotice, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .heading(let level, let slug, let children):
                emitHeading(level: level, slug: slug, children: children, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .paragraph(let children, let isTaskDone):
                emitParagraph(children: children, isTaskDone: isTaskDone, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .codeBlock(_, let text):
                emitCodeBlock(text: text, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .table(let align, let head, let rows):
                emitTable(align: align, head: head, rows: rows, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .rule:
                emitRule(leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .htmlBlock(let text):
                emitHTMLBlock(text: text, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .image(let src, let alt, let title, let res):
                emitImage(src: src, alt: alt, title: title, res: res, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)

            case .fileCard(let name, let resID, let href):
                emitStandaloneFileCard(name: name, resID: resID, href: href, leaf: leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes)
            }
        }

        // MARK: - Properties Card

        private mutating func emitProperties(_ props: [RenderProperty], leaf: RenderLayoutPlanner.LeafBlock) {
            let pr = prose.properties
            let fontSize = len(pr.size, fontSize: baseSize)
            let font = RenderFontResolver.shared.font(family: prose.base.font, size: fontSize, weight: 400)
            let keyColor = color(pr.keyColor)
            let valColor = color(prose.base.color)
            let bgColor = opaqueOverSurface(color(pr.background))
            let padX = CGFloat(pr.padX)
            let padY = CGFloat(pr.padY)
            let rowGap = CGFloat(pr.rowGap)
            let keyMinW = len(pr.keyMinWidth, fontSize: fontSize)
            let keyGap = CGFloat(pr.keyGap)
            let lineH = fontSize * CGFloat(prose.base.lineHeight)
            let baseOffset = halfLeadingOffset(font: font, targetLineHeight: lineH)

            // Measure widest key so tab stop aligns cleanly
            var keyColWidth = keyMinW
            for p in props {
                let w = ceil((p.key as NSString).size(withAttributes: [.font: font]).width)
                keyColWidth = max(keyColWidth, w)
            }
            let valueX = CGFloat(leaf.contentIndent) + padX + keyColWidth + keyGap
            let groupID = nextCardGroupID
            nextCardGroupID += 1

            for (i, prop) in props.enumerated() {
                appendNewlineIfNeeded()
                let role: IvyCardDecoration.Role
                if props.count == 1 { role = .single }
                else if i == 0 { role = .first }
                else if i == props.count - 1 { role = .last }
                else { role = .middle }

                let pStyle = NSMutableParagraphStyle()
                pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent) + padX
                pStyle.headIndent = valueX
                pStyle.tailIndent = -padX
                pStyle.minimumLineHeight = lineH
                pStyle.maximumLineHeight = lineH
                pStyle.tabStops = [NSTextTab(textAlignment: .left, location: valueX)]
                pStyle.paragraphSpacingBefore = (i == 0) ? (CGFloat(leaf.spaceBefore) + padY) : rowGap
                pStyle.paragraphSpacing = (i == props.count - 1) ? padY : 0

                let card = IvyCardDecoration(
                    groupID: groupID,
                    role: role,
                    leftIndent: CGFloat(leaf.contentIndent),
                    spaceBefore: (i == 0) ? CGFloat(leaf.spaceBefore) : 0,
                    padX: padX,
                    padY: padY,
                    cornerRadius: CGFloat(pr.radius),
                    backgroundColor: bgColor
                )

                let row = NSMutableAttributedString()
                row.append(NSAttributedString(string: prop.key, attributes: [
                    .font: font,
                    .foregroundColor: keyColor.platformColor,
                    .baselineOffset: baseOffset,
                ]))
                row.append(NSAttributedString(string: "\t", attributes: [
                    .font: font,
                    .foregroundColor: valColor.platformColor,
                ]))
                row.append(NSAttributedString(string: prop.value, attributes: [
                    .font: font,
                    .foregroundColor: valColor.platformColor,
                    .baselineOffset: baseOffset,
                ]))
                let full = NSRange(location: 0, length: row.length)
                row.addAttribute(.paragraphStyle, value: pStyle, range: full)
                row.addAttribute(.ivyCardDecoration, value: card, range: full)
                output.append(row)
            }
        }

        // MARK: - Notice (Locked / Query Fallback)

        private mutating func emitNotice(
            _ text: String,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let fontSize = len(prose.notice.size, fontSize: baseSize)
            let font = RenderFontResolver.shared.font(family: prose.base.font, size: fontSize, weight: 400)
            let lineH = fontSize * CGFloat(prose.base.lineHeight)
            let pStyle = makeParagraphStyle(
                indent: CGFloat(leaf.contentIndent),
                spaceBefore: CGFloat(leaf.spaceBefore),
                spaceAfter: 0,
                lineHeight: lineH
            )
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color(prose.notice.color).platformColor,
                .paragraphStyle: pStyle,
                .baselineOffset: halfLeadingOffset(font: font, targetLineHeight: lineH),
            ]
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                attrs[.ivyQuoteDecoration] = q
            }
            if let m = makeListMarkerDecoration(leaf) {
                attrs[.ivyListMarkerDecoration] = m
            }
            // Keep multi-line raw HTML together inside one paragraph so spaceBefore applies only once.
            let singleBlockText = text.replacingOccurrences(of: "\n", with: "\u{2028}")
            output.append(NSAttributedString(string: singleBlockText, attributes: attrs))
        }

        // MARK: - Heading

        private mutating func emitHeading(
            level: Int,
            slug: String,
            children: [RenderInline],
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let h = prose.heading(level)
            let family = h.font ?? prose.base.font
            let size = h.size.map { len($0, fontSize: baseSize) } ?? baseSize
            let lhMult = CGFloat(h.lineHeight ?? prose.base.lineHeight)
            let lineH = size * lhMult
            let defaultColor = leaf.inBlockquote ? color(prose.blockquote.color) : color(prose.base.color)

            let style = InlineStyle(
                family: family,
                size: size,
                weight: h.weight,
                italic: false,
                strike: false,
                color: defaultColor,
                lineHeightMultiplier: lhMult,
                isTaskDone: false,
                inLink: false
            )

            let startLocation = output.length
            let run = renderInlines(children, style: style)
            if run.length == 0 {
                run.append(NSAttributedString(string: "\u{200B}", attributes: [
                    .font: RenderFontResolver.shared.font(family: family, size: size, weight: h.weight),
                ]))
            }

            let pStyle = makeParagraphStyle(
                indent: CGFloat(leaf.contentIndent),
                spaceBefore: CGFloat(leaf.spaceBefore),
                spaceAfter: 0,
                lineHeight: lineH
            )
            let full = NSRange(location: 0, length: run.length)
            run.addAttribute(.paragraphStyle, value: pStyle, range: full)
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                run.addAttribute(.ivyQuoteDecoration, value: q, range: full)
            }
            if let m = makeListMarkerDecoration(leaf) {
                run.addAttribute(.ivyListMarkerDecoration, value: m, range: full)
            }

            let title = RenderAST.plainText(children)
            let meta = IvyHeadingMetadata(level: level, slug: slug, title: title)
            run.addAttribute(.ivyHeadingMetadata, value: meta, range: full)
            #if os(iOS)
            run.addAttribute(.accessibilityTextHeadingLevel, value: NSNumber(value: level), range: full)
            #endif

            output.append(run)
            headings.append(BuiltRenderDocument.HeadingAnchor(
                level: level,
                slug: slug,
                title: title,
                range: NSRange(location: startLocation, length: run.length)
            ))
        }

        // MARK: - Paragraph

        private mutating func emitParagraph(
            children: [RenderInline],
            isTaskDone: Bool,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let family = leaf.inBlockquote ? prose.blockquote.font : prose.base.font
            let size = baseSize
            let lhMult = CGFloat(prose.base.lineHeight)
            let lineH = size * lhMult
            let baseColor: RenderRGBA
            if isTaskDone {
                baseColor = color(prose.task.doneColor)
            } else if leaf.inBlockquote {
                baseColor = color(prose.blockquote.color)
            } else {
                baseColor = color(prose.base.color)
            }

            let style = InlineStyle(
                family: family,
                size: size,
                weight: 400,
                italic: false,
                strike: isTaskDone && prose.task.doneStrike,
                color: baseColor,
                lineHeightMultiplier: lhMult,
                isTaskDone: isTaskDone,
                inLink: false
            )

            let run = renderInlines(children, style: style)
            if run.length == 0 {
                let font = RenderFontResolver.shared.font(family: family, size: size, weight: 400)
                run.append(NSAttributedString(string: "\u{200B}", attributes: [.font: font]))
            }

            let pStyle = makeParagraphStyle(
                indent: CGFloat(leaf.contentIndent),
                spaceBefore: CGFloat(leaf.spaceBefore),
                spaceAfter: 0,
                lineHeight: lineH
            )
            let full = NSRange(location: 0, length: run.length)
            run.addAttribute(.paragraphStyle, value: pStyle, range: full)
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                run.addAttribute(.ivyQuoteDecoration, value: q, range: full)
            }
            if let m = makeListMarkerDecoration(leaf) {
                run.addAttribute(.ivyListMarkerDecoration, value: m, range: full)
            }
            output.append(run)
        }

        // MARK: - Code Block

        private mutating func emitCodeBlock(
            text: String,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            let cb = prose.codeBlock
            // Fixed size per spec §5.5 (does NOT scale with user base font size)
            let size = CGFloat(cb.size)
            let font = RenderFontResolver.shared.font(family: cb.font, size: size, weight: 400)
            let lineH = size * CGFloat(cb.lineHeight)
            let baseOffset = halfLeadingOffset(font: font, targetLineHeight: lineH)
            let padX = CGFloat(cb.padX)
            let padY = CGFloat(cb.padY)
            let bgColor = opaqueOverSurface(color(cb.background))
            let textColor = color(prose.base.color)

            let codeLines = text.isEmpty ? [""] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let groupID = nextCardGroupID
            nextCardGroupID += 1

            for (i, line) in codeLines.enumerated() {
                appendNewlineIfNeeded()
                let role: IvyCardDecoration.Role
                if codeLines.count == 1 { role = .single }
                else if i == 0 { role = .first }
                else if i == codeLines.count - 1 { role = .last }
                else { role = .middle }

                let pStyle = NSMutableParagraphStyle()
                pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent) + padX
                pStyle.headIndent = CGFloat(leaf.contentIndent) + padX
                pStyle.tailIndent = -padX
                pStyle.minimumLineHeight = lineH
                pStyle.maximumLineHeight = lineH
                pStyle.lineBreakMode = .byWordWrapping
                pStyle.paragraphSpacingBefore = (i == 0) ? (CGFloat(leaf.spaceBefore) + padY) : 0
                pStyle.paragraphSpacing = (i == codeLines.count - 1) ? padY : 0

                let card = IvyCardDecoration(
                    groupID: groupID,
                    role: role,
                    leftIndent: CGFloat(leaf.contentIndent),
                    spaceBefore: (i == 0) ? CGFloat(leaf.spaceBefore) : 0,
                    padX: padX,
                    padY: padY,
                    cornerRadius: CGFloat(cb.radius),
                    backgroundColor: bgColor
                )

                var attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: textColor.platformColor,
                    .paragraphStyle: pStyle,
                    .baselineOffset: baseOffset,
                    .ivyCardDecoration: card,
                ]
                if let q = makeQuoteDecoration(
                    leaf,
                    prevQuotes: prevQuotes,
                    nextQuotes: nextQuotes,
                    forcePrevContinue: i > 0,
                    forceNextContinue: i < codeLines.count - 1
                ) {
                    attrs[.ivyQuoteDecoration] = q
                }
                if i == 0, let m = makeListMarkerDecoration(leaf) {
                    attrs[.ivyListMarkerDecoration] = m
                }

                // Preserve empty lines inside code blocks with a zero-width space so TextKit 2 draws them
                let content = line.isEmpty ? "\u{200B}" : line
                output.append(NSAttributedString(string: content, attributes: attrs))
            }
        }

        // MARK: - Table

        private mutating func emitTable(
            align: [RenderTableAlign?],
            head: [[RenderInline]],
            rows: [[[RenderInline]]],
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            let tb = prose.table
            let size = len(tb.size, fontSize: baseSize)
            let lhMult = CGFloat(tb.lineHeight)
            let lineH = size * lhMult
            let colCount = max(head.count, rows.map(\.count).max() ?? 0)
            guard colCount > 0 else { return }

            func textAlignment(_ col: Int) -> NSTextAlignment {
                guard col < align.count, let a = align[col] else { return .left }
                switch a {
                case .left: return .left
                case .center: return .center
                case .right: return .right
                }
            }

            func buildCellAttributed(_ inlines: [RenderInline], isHeader: Bool, col: Int) -> NSMutableAttributedString {
                let cellStyle = InlineStyle(
                    family: prose.base.font,
                    size: size,
                    weight: isHeader ? tb.headWeight : 400,
                    italic: false,
                    strike: false,
                    color: isHeader ? color(tb.headColor) : color(prose.base.color),
                    lineHeightMultiplier: lhMult,
                    isTaskDone: false,
                    inLink: false
                )
                let attr = renderInlines(inlines, style: cellStyle, useLineSeparatorForBreak: true, useSpacersForInlineCode: false)
                if attr.length == 0 {
                    let f = RenderFontResolver.shared.font(family: prose.base.font, size: size, weight: isHeader ? tb.headWeight : 400)
                    attr.append(NSAttributedString(string: "\u{200B}", attributes: [.font: f]))
                }
                let p = NSMutableParagraphStyle()
                p.alignment = textAlignment(col)
                p.minimumLineHeight = lineH
                p.maximumLineHeight = lineH
                attr.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: attr.length))
                return attr
            }

            // Native TextKit 2 table grid attachment (macOS TextKit 2 does not render NSTextTable)
            appendNewlineIfNeeded()
            var gridRows: [[IvyTableAttachment.Cell]] = []
            if !head.isEmpty {
                var headerCells: [IvyTableAttachment.Cell] = []
                for c in 0..<colCount {
                    let cellInlines = c < head.count ? head[c] : []
                    headerCells.append(IvyTableAttachment.Cell(
                        attributed: buildCellAttributed(cellInlines, isHeader: true, col: c),
                        alignment: textAlignment(c),
                        isHeader: true
                    ))
                }
                gridRows.append(headerCells)
            }
            for row in rows {
                var bodyCells: [IvyTableAttachment.Cell] = []
                for c in 0..<colCount {
                    let cellInlines = c < row.count ? row[c] : []
                    bodyCells.append(IvyTableAttachment.Cell(
                        attributed: buildCellAttributed(cellInlines, isHeader: false, col: c),
                        alignment: textAlignment(c),
                        isHeader: false
                    ))
                }
                gridRows.append(bodyCells)
            }

            let availableW = max(80, CGFloat(config.columnWidth - leaf.contentIndent))
            let attachment = IvyTableAttachment(
                rows: gridRows,
                padX: CGFloat(tb.padX),
                padY: CGFloat(tb.padY),
                borderWidth: CGFloat(tb.border),
                borderColor: color(tb.borderColor),
                headBackground: opaqueOverSurface(color(tb.headBackground)),
                maxWidth: availableW,
                onActivateLink: { [callbacks] action in
                    switch action {
                    case .url(let url): callbacks.onOpenURL?(url)
                    case .note(let id, let heading): callbacks.onOpenNote?(id, heading)
                    case .wiki(let target, let noteID, let heading): callbacks.onOpenWiki?(target, noteID, heading)
                    case .resource(let id, let name): callbacks.onOpenResource?(id, name)
                    case .fragment, .none: break
                    }
                }
            )
            let pStyle = NSMutableParagraphStyle()
            pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent)
            pStyle.headIndent = CGFloat(leaf.contentIndent)
            pStyle.paragraphSpacingBefore = CGFloat(leaf.spaceBefore)
            let str = NSMutableAttributedString(attachment: attachment)
            let full = NSRange(location: 0, length: str.length)
            str.addAttribute(.paragraphStyle, value: pStyle, range: full)
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                str.addAttribute(.ivyQuoteDecoration, value: q, range: full)
            }
            output.append(str)
        }

        // MARK: - Horizontal Rule

        private mutating func emitRule(
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let h = max(1, CGFloat(prose.rule.height))
            let pStyle = NSMutableParagraphStyle()
            pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent)
            pStyle.headIndent = CGFloat(leaf.contentIndent)
            pStyle.paragraphSpacingBefore = CGFloat(leaf.spaceBefore)
            pStyle.minimumLineHeight = h
            pStyle.maximumLineHeight = h

            let font = RenderFontResolver.shared.font(family: .sans, size: 1, weight: 400)
            let rule = IvyRuleDecoration(
                leftIndent: CGFloat(leaf.contentIndent),
                spaceBefore: CGFloat(leaf.spaceBefore),
                height: h,
                color: color(prose.rule.color)
            )
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .paragraphStyle: pStyle,
                .ivyRuleDecoration: rule,
            ]
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                attrs[.ivyQuoteDecoration] = q
            }
            output.append(NSAttributedString(string: "\u{200B}", attributes: attrs))
        }

        // MARK: - Raw HTML Block (L0 Fallback)

        private mutating func emitHTMLBlock(
            text: String,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let size = baseSize
            let font = RenderFontResolver.shared.font(family: prose.base.font, size: size, weight: 400)
            let lineH = size * CGFloat(prose.base.lineHeight)
            let pStyle = makeParagraphStyle(
                indent: CGFloat(leaf.contentIndent),
                spaceBefore: CGFloat(leaf.spaceBefore),
                spaceAfter: 0,
                lineHeight: lineH
            )
            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: RenderRGBA(rgb: palette.muted, alpha: 1.0).platformColor,
                .paragraphStyle: pStyle,
                .baselineOffset: halfLeadingOffset(font: font, targetLineHeight: lineH),
            ]
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                attrs[.ivyQuoteDecoration] = q
            }
            if let m = makeListMarkerDecoration(leaf) {
                attrs[.ivyListMarkerDecoration] = m
            }
            // Keep multi-line raw HTML together inside one paragraph so spaceBefore applies only once.
            let singleBlockText = text.replacingOccurrences(of: "\n", with: "\u{2028}")
            output.append(NSAttributedString(string: singleBlockText, attributes: attrs))
        }

        // MARK: - Block Image

        private mutating func emitImage(
            src: String,
            alt: String,
            title: String?,
            res: String?,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let im = prose.image
            let availableW = max(80, CGFloat(config.columnWidth - leaf.contentIndent))
            let maxH = len(im.maxHeight)
            let initial = callbacks.cachedImage?(src, res)
            let attachment = IvyImageAttachment(
                src: src,
                alt: alt,
                title: title,
                resID: res,
                maxWidth: availableW,
                maxHeight: maxH,
                cornerRadius: CGFloat(im.radius),
                placeholderColor: color(im.placeholder),
                placeholderHeight: CGFloat(im.placeholderHeight),
                mutedColor: RenderRGBA(rgb: palette.muted, alpha: 1.0),
                failedText: config.strings.imageLoadFailed,
                retryText: config.strings.imageTapToRetry,
                initialImage: initial
            )

            let startLocation = output.length
            let str = NSMutableAttributedString(attachment: attachment)
            let pStyle = NSMutableParagraphStyle()
            pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent)
            pStyle.headIndent = CGFloat(leaf.contentIndent)
            pStyle.paragraphSpacingBefore = CGFloat(leaf.spaceBefore)
            let full = NSRange(location: 0, length: str.length)
            str.addAttribute(.paragraphStyle, value: pStyle, range: full)
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                str.addAttribute(.ivyQuoteDecoration, value: q, range: full)
            }
            if let m = makeListMarkerDecoration(leaf) {
                str.addAttribute(.ivyListMarkerDecoration, value: m, range: full)
            }
            output.append(str)
            attachment.documentRange = NSRange(location: startLocation, length: str.length)
            images.append(attachment)
        }

        // MARK: - Standalone File Card Block

        private mutating func emitStandaloneFileCard(
            name: String,
            resID: String?,
            href: String,
            leaf: RenderLayoutPlanner.LeafBlock,
            prevQuotes: Set<Int>,
            nextQuotes: Set<Int>
        ) {
            appendNewlineIfNeeded()
            let displayName = name.isEmpty ? config.strings.attachmentFallbackName : name
            let parentFont = RenderFontResolver.shared.font(family: prose.base.font, size: baseSize, weight: 400)
            let action: IvyLinkDecoration.Action = resID.map { .resource(id: $0, name: displayName) }
                ?? URL(string: href).map { .url($0) }
                ?? .none
            let pill = makeFileCardAttachment(label: displayName, action: action, parentFont: parentFont)
            let str = NSMutableAttributedString(attachment: pill)
            let pStyle = NSMutableParagraphStyle()
            pStyle.firstLineHeadIndent = CGFloat(leaf.contentIndent)
            pStyle.headIndent = CGFloat(leaf.contentIndent)
            pStyle.paragraphSpacingBefore = CGFloat(leaf.spaceBefore)
            let full = NSRange(location: 0, length: str.length)
            str.addAttribute(.paragraphStyle, value: pStyle, range: full)
            if let q = makeQuoteDecoration(leaf, prevQuotes: prevQuotes, nextQuotes: nextQuotes) {
                str.addAttribute(.ivyQuoteDecoration, value: q, range: full)
            }
            if let m = makeListMarkerDecoration(leaf) {
                str.addAttribute(.ivyListMarkerDecoration, value: m, range: full)
            }
            output.append(str)
        }

        // MARK: - Inline Rendering

        private func renderInlines(
            _ inlines: [RenderInline],
            style: InlineStyle,
            useLineSeparatorForBreak: Bool = false,
            useSpacersForInlineCode: Bool = true
        ) -> NSMutableAttributedString {
            let result = NSMutableAttributedString()
            let parentFont = RenderFontResolver.shared.font(
                family: style.family,
                size: style.size,
                weight: style.weight,
                italic: style.italic
            )
            let parentLineH = style.size * style.lineHeightMultiplier
            let baseOffset = halfLeadingOffset(font: parentFont, targetLineHeight: parentLineH)

            for (idx, node) in inlines.enumerated() {
                switch node {
                case .text(let s):
                    // Spec §2.4 rule 2: soft breaks (\n inside text) render as spaces
                    let display = s.replacingOccurrences(of: "\n", with: " ")
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: parentFont,
                        .foregroundColor: style.color.platformColor,
                        .baselineOffset: baseOffset,
                    ]
                    let nextIsDue: Bool = {
                        guard idx + 1 < inlines.count else { return false }
                        if case .due = inlines[idx + 1] { return true }
                        return false
                    }()
                    if style.strike && nextIsDue {
                        // Avoid striking through trailing whitespace right before a due chip
                        let trimmedEnd = display.reversed().drop(while: { $0 == " " })
                        let core = String(trimmedEnd.reversed())
                        let trailing = String(display.dropFirst(core.count))
                        if !core.isEmpty {
                            var struckAttrs = attrs
                            struckAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                            struckAttrs[.strikethroughColor] = style.color.platformColor
                            result.append(NSAttributedString(string: core, attributes: struckAttrs))
                        }
                        if !trailing.isEmpty {
                            result.append(NSAttributedString(string: trailing, attributes: attrs))
                        }
                    } else {
                        if style.strike {
                            attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                            attrs[.strikethroughColor] = style.color.platformColor
                        }
                        result.append(NSAttributedString(string: display, attributes: attrs))
                    }

                case .strong(let children):
                    var next = style
                    next.weight = prose.strong.weight
                    result.append(renderInlines(children, style: next, useLineSeparatorForBreak: useLineSeparatorForBreak, useSpacersForInlineCode: useSpacersForInlineCode))

                case .em(let children):
                    var next = style
                    next.italic = true
                    result.append(renderInlines(children, style: next, useLineSeparatorForBreak: useLineSeparatorForBreak, useSpacersForInlineCode: useSpacersForInlineCode))

                case .del(let children):
                    var next = style
                    next.strike = true
                    result.append(renderInlines(children, style: next, useLineSeparatorForBreak: useLineSeparatorForBreak, useSpacersForInlineCode: useSpacersForInlineCode))

                case .mark(let s):
                    let mk = prose.mark
                    let box = IvyInlineBoxDecoration(
                        backgroundColor: color(mk.background),
                        cornerRadius: CGFloat(mk.radius),
                        expandX: CGFloat(mk.padX),
                        padY: 1.5
                    )
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: parentFont,
                        .foregroundColor: style.color.platformColor,
                        .baselineOffset: baseOffset,
                        .ivyInlineBoxDecoration: box,
                    ]
                    if style.strike {
                        attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                        attrs[.strikethroughColor] = style.color.platformColor
                    }
                    result.append(NSAttributedString(string: s, attributes: attrs))

                case .code(let s):
                    let ic = prose.inlineCode
                    let codeSize = len(ic.size, fontSize: style.size)
                    let codeFont = RenderFontResolver.shared.font(family: ic.font, size: codeSize, weight: style.weight)
                    let padX = CGFloat(ic.padX)
                    let box = IvyInlineBoxDecoration(
                        backgroundColor: color(ic.background),
                        cornerRadius: CGFloat(ic.radius),
                        expandX: useSpacersForInlineCode ? 0 : padX,
                        padY: CGFloat(ic.padY)
                    )
                    var codeAttrs: [NSAttributedString.Key: Any] = [
                        .font: codeFont,
                        .foregroundColor: style.color.platformColor,
                        .baselineOffset: baseOffset,
                        .ivyInlineBoxDecoration: box,
                    ]
                    if style.strike {
                        codeAttrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                        codeAttrs[.strikethroughColor] = style.color.platformColor
                    }
                    if useSpacersForInlineCode {
                        // Use Word Joiners (\u{2060}) so line wrapping never strands a spacer
                        // on a different line from its inline code text.
                        let joinAttrs: [NSAttributedString.Key: Any] = [
                            .font: codeFont,
                            .baselineOffset: baseOffset,
                            .ivyInlineBoxDecoration: box,
                        ]
                        let leftSpacer = NSMutableAttributedString(attachment: IvySpacerAttachment(width: padX))
                        leftSpacer.addAttributes(joinAttrs, range: NSRange(location: 0, length: leftSpacer.length))
                        leftSpacer.append(NSAttributedString(string: "\u{2060}", attributes: joinAttrs))

                        let rightSpacer = NSMutableAttributedString(string: "\u{2060}", attributes: joinAttrs)
                        let rightAtt = NSMutableAttributedString(attachment: IvySpacerAttachment(width: padX))
                        rightAtt.addAttributes(joinAttrs, range: NSRange(location: 0, length: rightAtt.length))
                        rightSpacer.append(rightAtt)

                        result.append(leftSpacer)
                        result.append(NSAttributedString(string: s, attributes: codeAttrs))
                        result.append(rightSpacer)
                    } else {
                        result.append(NSAttributedString(string: s, attributes: codeAttrs))
                    }

                case .break:
                    result.append(NSAttributedString(string: "\u{2028}", attributes: [.font: parentFont]))

                case .html(let raw):
                    if RenderAST.isLineBreakHTML(raw) {
                        result.append(NSAttributedString(string: "\u{2028}", attributes: [.font: parentFont]))
                    } else {
                        // Spec §6 L0 fallback: literal raw HTML in muted color
                        let attrs: [NSAttributedString.Key: Any] = [
                            .font: parentFont,
                            .foregroundColor: RenderRGBA(rgb: palette.muted, alpha: 1.0).platformColor,
                            .baselineOffset: baseOffset,
                        ]
                        result.append(NSAttributedString(string: raw, attributes: attrs))
                    }

                case .link(let kind, let href, let id, _, let children):
                    switch kind {
                    case .res:
                        // Spec §5.8: link.kind == res renders as inline file card pill
                        let label = RenderAST.plainText(children)
                        let displayName = label.isEmpty ? config.strings.attachmentFallbackName : label
                        let action: IvyLinkDecoration.Action = id.map { .resource(id: $0, name: displayName) } ?? .none
                        let pill = makeFileCardAttachment(label: displayName, action: action, parentFont: parentFont)
                        let pillStr = NSMutableAttributedString(attachment: pill)
                        pillStr.addAttribute(.baselineOffset, value: baseOffset, range: NSRange(location: 0, length: pillStr.length))
                        result.append(pillStr)

                    case .unsafe:
                        // Spec §2.3: unsafe protocol draws plain text, not tappable
                        result.append(renderInlines(children, style: style, useLineSeparatorForBreak: useLineSeparatorForBreak))

                    case .url, .note, .other:
                        let lk = prose.link
                        var next = style
                        next.color = color(lk.color)
                        next.inLink = true
                        let inner = renderInlines(children, style: next, useLineSeparatorForBreak: useLineSeparatorForBreak)
                        let action: IvyLinkDecoration.Action
                        switch kind {
                        case .url:
                            action = URL(string: href).map { .url($0) } ?? .none
                        case .note:
                            action = id.map { .note(id: $0, heading: nil) } ?? .none
                        case .other:
                            if href.hasPrefix("#") {
                                action = .fragment(slug: String(href.dropFirst()))
                            } else {
                                action = .none
                            }
                        default:
                            action = .none
                        }
                        let deco = IvyLinkDecoration(
                            action: action,
                            underlineColor: color(lk.underline),
                            hoverUnderlineColor: color(lk.hoverUnderline),
                            thickness: CGFloat(lk.thickness),
                            offset: CGFloat(lk.offset),
                            dashed: false
                        )
                        inner.addAttribute(.ivyLinkDecoration, value: deco, range: NSRange(location: 0, length: inner.length))
                        result.append(inner)
                    }

                case .wiki(let target, let heading, let alias):
                    let label = (alias?.isEmpty == false) ? alias! : target
                    let resolvedID = callbacks.resolveWikiTitle?(target)
                    let exists = (resolvedID?.isEmpty == false)
                    let lk = prose.link
                    let wm = prose.wikiMissing
                    let linkColor = exists ? color(lk.color) : color(wm.color)
                    let underlineColor = exists ? color(lk.underline) : color(wm.color)
                    let hoverColor = exists ? color(lk.hoverUnderline) : color(wm.color)
                    let deco = IvyLinkDecoration(
                        action: .wiki(target: target, noteID: exists ? resolvedID : nil, heading: heading),
                        underlineColor: underlineColor,
                        hoverUnderlineColor: hoverColor,
                        thickness: CGFloat(lk.thickness),
                        offset: CGFloat(lk.offset),
                        dashed: !exists && wm.style == .dashed
                    )
                    var attrs: [NSAttributedString.Key: Any] = [
                        .font: parentFont,
                        .foregroundColor: linkColor.platformColor,
                        .baselineOffset: baseOffset,
                        .ivyLinkDecoration: deco,
                    ]
                    if style.strike {
                        attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                        attrs[.strikethroughColor] = linkColor.platformColor
                    }
                    result.append(NSAttributedString(string: label, attributes: attrs))

                case .image(let src, let alt, _, _):
                    // Inline fallback when an image somehow wasn't lifted to block
                    let label = alt.isEmpty ? src : alt
                    result.append(NSAttributedString(string: label, attributes: [
                        .font: parentFont,
                        .foregroundColor: style.color.platformColor,
                        .baselineOffset: baseOffset,
                    ]))

                case .due(let kind, let date, let time, let rule):
                    let pill = makeDueChipAttachment(
                        kind: kind,
                        date: date,
                        time: time,
                        rule: rule,
                        isTaskDone: style.isTaskDone,
                        parentFont: parentFont,
                        parentSize: style.size
                    )
                    let pillStr = NSMutableAttributedString(attachment: pill)
                    pillStr.addAttribute(.baselineOffset, value: baseOffset, range: NSRange(location: 0, length: pillStr.length))
                    result.append(pillStr)
                }
            }

            return result
        }

        private func makeFileCardAttachment(
            label: String,
            action: IvyLinkDecoration.Action,
            parentFont: RenderPlatformFont
        ) -> IvyPillAttachment {
            let fc = prose.fileCard
            let font = RenderFontResolver.shared.font(family: prose.base.font, size: CGFloat(fc.size), weight: 400)
            return IvyPillAttachment(
                text: "📎 \(label)",
                font: font,
                textColor: color(fc.color),
                backgroundColor: color(fc.background),
                cornerRadius: CGFloat(fc.radius),
                padX: CGFloat(fc.padX),
                padY: CGFloat(fc.padY),
                marginLeft: 0,
                targetLineHeight: nil,
                baselineNudge: 0,
                parentFont: parentFont,
                action: action
            )
        }

        private func makeDueChipAttachment(
            kind: RenderDueKind,
            date: String?,
            time: String?,
            rule: String?,
            isTaskDone: Bool,
            parentFont: RenderPlatformFont,
            parentSize: CGFloat
        ) -> IvyPillAttachment {
            let d = prose.due
            let chipSize = len(d.size, fontSize: parentSize)
            let chipFont = RenderFontResolver.shared.font(family: prose.base.font, size: chipSize, weight: 400)
            let targetH = chipSize * CGFloat(d.lineHeight)

            let stateTokens: RenderDueStateTokens
            let labelText: String

            switch kind {
            case .date:
                let parsed = date.flatMap { Tasks.parseDue(date: $0, time: time) }
                let desc = parsed.map { config.strings.describeDue($0, today: config.today) } ?? (date ?? "")
                labelText = "📅 \(desc)"
                if isTaskDone {
                    stateTokens = d.done
                } else if let date {
                    let todayText = config.today.dateText
                    if date < todayText {
                        stateTokens = d.over
                    } else if date == todayText {
                        stateTokens = d.today
                    } else {
                        stateTokens = d.normal
                    }
                } else {
                    stateTokens = d.normal
                }

            case .repeat:
                let parsed = rule.flatMap { Tasks.parseRepeat($0) }
                let desc = parsed.map { config.strings.describeRepeat($0) } ?? (rule ?? "")
                labelText = "🔁 \(desc)"
                stateTokens = d.repeat

            case .done:
                let parsed = date.flatMap { Tasks.parseDue(date: $0, time: nil) }
                let desc = parsed.map { config.strings.describeDue($0, today: config.today) } ?? (date ?? "")
                labelText = "✅ \(desc)"
                stateTokens = d.done
            }

            return IvyPillAttachment(
                text: labelText,
                font: chipFont,
                textColor: color(stateTokens.color),
                backgroundColor: color(stateTokens.background),
                cornerRadius: CGFloat(d.radius),
                padX: CGFloat(d.padX),
                padY: 0,
                marginLeft: CGFloat(d.marginLeft),
                targetLineHeight: targetH,
                baselineNudge: parentSize * 0.04,
                parentFont: parentFont,
                action: nil
            )
        }

        private func makeParagraphStyle(
            indent: CGFloat,
            spaceBefore: CGFloat,
            spaceAfter: CGFloat,
            lineHeight: CGFloat
        ) -> NSMutableParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = indent
            p.headIndent = indent
            p.paragraphSpacingBefore = spaceBefore
            p.paragraphSpacing = spaceAfter
            p.minimumLineHeight = lineHeight
            p.maximumLineHeight = lineHeight
            p.lineBreakMode = .byWordWrapping
            return p
        }
    }
}
