import Foundation

/// Platform-independent layout planner for `RenderDoc`:
/// resolves token lengths against the effective base font size, flattens block
/// containers while preserving nesting metadata (blockquote bars, list indents,
/// markers, checkboxes), and computes exact CSS-style collapsed vertical spacing
/// per `spec/render/README.md` §5.1.
public enum RenderLayoutPlanner {
    public struct QuoteFrame: Equatable, Hashable, Sendable {
        public let id: Int
        /// Left x-offset (in points from the text column start) where this quote's bar is drawn.
        public let barX: Double
    }

    public enum ListMarker: Equatable, Hashable, Sendable {
        case bullet(depth: Int)
        case ordered(number: Int)
        case task(checked: Bool, index: Int)
    }

    public enum LeafKind: Equatable, Sendable {
        case properties([RenderProperty])
        case lockedNotice
        case queryNotice
        case heading(level: Int, slug: String, children: [RenderInline])
        case paragraph(children: [RenderInline], isTaskDone: Bool)
        case codeBlock(lang: String, text: String)
        case table(align: [RenderTableAlign?], head: [[RenderInline]], rows: [[[RenderInline]]])
        case rule
        case htmlBlock(text: String)
        case image(src: String, alt: String, title: String?, res: String?)
        case fileCard(name: String, resID: String?, href: String)
    }

    public struct LeafBlock: Equatable, Sendable {
        public let kind: LeafKind
        /// Exact collapsed vertical spacing above this block in points (0 for the first block).
        public let spaceBefore: Double
        /// Left indentation of the text content in points (sum of enclosing blockquotes & lists).
        public let contentIndent: Double
        /// Active ancestor blockquotes wrapping this block (outermost first).
        public let quotes: [QuoteFrame]
        /// Optional list marker or task checkbox positioned to the left of this block's first line.
        public let marker: ListMarker?
        /// X-offset from the text column start for the marker/checkbox zone.
        public let markerOriginX: Double
        /// Whether this block is inside at least one blockquote (affects font & default ink color).
        public var inBlockquote: Bool { !quotes.isEmpty }
    }

    /// Resolves a `RenderDoc` into an ordered list of leaf blocks with exact spacing and geometry.
    public static func plan(
        doc: RenderDoc,
        prose: RenderProseTokens,
        resourceKind: ((String) -> String?)? = nil
    ) -> [LeafBlock] {
        var builder = Builder(prose: prose, resourceKind: resourceKind)
        builder.build(doc: doc)
        return builder.leaves
    }

    private struct Builder {
        let prose: RenderProseTokens
        let resourceKind: ((String) -> String?)?
        var leaves: [LeafBlock] = []
        var pendingAfter: Double? = nil
        var nextQuoteID = 1

        var baseSize: Double { prose.base.size }

        func px(_ length: RenderLength, fontSize: Double? = nil) -> Double {
            length.resolve(fontSize: fontSize ?? baseSize)
        }

        mutating func build(doc: RenderDoc) {
            if doc.locked {
                emit(
                    kind: .lockedNotice,
                    before: 0,
                    after: 0,
                    indent: 0,
                    quotes: [],
                    marker: nil,
                    markerOriginX: 0
                )
                return
            }

            if let props = doc.properties, !props.isEmpty {
                emit(
                    kind: .properties(props),
                    before: 0,
                    after: 0,
                    indent: 0,
                    quotes: [],
                    marker: nil,
                    markerOriginX: 0
                )
            }

            visitBlocks(
                doc.children,
                indent: 0,
                quotes: [],
                listDepth: 0,
                tightList: false,
                isTaskDone: false,
                pendingMarker: nil,
                markerOriginX: 0
            )
        }

        mutating func enterTransparent(before: Double) {
            if let prev = pendingAfter {
                pendingAfter = max(prev, before)
            }
        }

        mutating func exitTransparent(after: Double) {
            if let prev = pendingAfter {
                pendingAfter = max(prev, after)
            }
        }

        mutating func emit(
            kind: LeafKind,
            before: Double,
            after: Double,
            indent: Double,
            quotes: [QuoteFrame],
            marker: ListMarker?,
            markerOriginX: Double
        ) {
            let spaceBefore: Double
            if let prev = pendingAfter {
                spaceBefore = max(prev, before)
            } else {
                spaceBefore = 0
            }
            leaves.append(LeafBlock(
                kind: kind,
                spaceBefore: spaceBefore,
                contentIndent: indent,
                quotes: quotes,
                marker: marker,
                markerOriginX: markerOriginX
            ))
            pendingAfter = after
        }

        mutating func visitBlocks(
            _ blocks: [RenderBlock],
            indent: Double,
            quotes: [QuoteFrame],
            listDepth: Int,
            tightList: Bool,
            isTaskDone: Bool,
            pendingMarker: ListMarker?,
            markerOriginX: Double
        ) {
            var nextMarker = pendingMarker

            for block in blocks {
                switch block {
                case .heading(let level, let slug, let children):
                    let h = prose.heading(level)
                    let hSize = h.size.map { $0.resolve(fontSize: baseSize) } ?? baseSize
                    let m = nextMarker; nextMarker = nil
                    emit(
                        kind: .heading(level: level, slug: slug, children: children),
                        before: px(h.before, fontSize: hSize),
                        after: px(h.after, fontSize: hSize),
                        indent: indent,
                        quotes: quotes,
                        marker: m,
                        markerOriginX: markerOriginX
                    )

                case .paragraph(let children):
                    let pBefore = listDepth > 0
                        ? (tightList ? 0 : prose.list.itemGap)
                        : px(prose.paragraph.before)
                    let pAfter = listDepth > 0
                        ? (tightList ? 0 : prose.list.itemGap)
                        : px(prose.paragraph.after)

                    // Split paragraph around standalone block images / res-file images so
                    // each image gets its own block with image.before/after margins (matching CSS `img { display: block }`).
                    let segments = splitParagraphImages(children)
                    for seg in segments {
                        let m = nextMarker; nextMarker = nil
                        switch seg {
                        case .inlines(let runs):
                            emit(
                                kind: .paragraph(children: runs, isTaskDone: isTaskDone),
                                before: pBefore,
                                after: pAfter,
                                indent: indent,
                                quotes: quotes,
                                marker: m,
                                markerOriginX: markerOriginX
                            )
                        case .image(let src, let alt, let title, let res):
                            if let res, let kind = resourceKind?(res), kind == "file" || kind == "video" || kind == "audio" {
                                emit(
                                    kind: .fileCard(name: alt, resID: res, href: src),
                                    before: px(prose.fileCard.before),
                                    after: px(prose.fileCard.after),
                                    indent: indent,
                                    quotes: quotes,
                                    marker: m,
                                    markerOriginX: markerOriginX
                                )
                            } else if isSupportedImageSrc(src, res: res) {
                                emit(
                                    kind: .image(src: src, alt: alt, title: title, res: res),
                                    before: px(prose.image.before),
                                    after: px(prose.image.after),
                                    indent: indent,
                                    quotes: quotes,
                                    marker: m,
                                    markerOriginX: markerOriginX
                                )
                            } else {
                                // Spec §5.8: non-ivy://res / non-https images display as links
                                let k = RenderAST.linkKind(src)
                                let label = alt.isEmpty ? src : alt
                                emit(
                                    kind: .paragraph(
                                        children: [.link(kind: k.kind, href: src, id: k.id, title: title, children: [.text(label)])],
                                        isTaskDone: isTaskDone
                                    ),
                                    before: pBefore,
                                    after: pAfter,
                                    indent: indent,
                                    quotes: quotes,
                                    marker: m,
                                    markerOriginX: markerOriginX
                                )
                            }
                        }
                    }

                case .blockquote(let children):
                    guard !children.isEmpty else { continue }
                    let qBefore = px(prose.blockquote.before)
                    let qAfter = px(prose.blockquote.after)
                    let frame = QuoteFrame(id: nextQuoteID, barX: indent)
                    nextQuoteID += 1
                    enterTransparent(before: qBefore)
                    let m = nextMarker; nextMarker = nil
                    visitBlocks(
                        children,
                        indent: indent + prose.blockquote.padLeft,
                        quotes: quotes + [frame],
                        listDepth: 0,
                        tightList: false,
                        isTaskDone: false,
                        pendingMarker: m,
                        markerOriginX: markerOriginX
                    )
                    exitTransparent(after: qAfter)

                case .list(let ordered, let start, let tight, let items):
                    guard !items.isEmpty else { continue }
                    let lBefore = listDepth > 0 ? prose.list.nestedBefore : px(prose.list.before)
                    let lAfter = listDepth > 0 ? prose.list.nestedAfter : px(prose.list.after)
                    enterTransparent(before: lBefore)

                    let taskBox = px(prose.task.box)
                    let taskTextOffset = taskBox + prose.task.gap
                    var number = start ?? 1

                    for item in items {
                        enterTransparent(before: prose.list.itemGap)
                        let marker: ListMarker
                        let itemTextIndent: Double
                        let itemMarkerX: Double
                        let itemIsTaskDone: Bool

                        if let task = item.task {
                            // Spec §5.3: checkbox sits at the list's start edge (indent), text starts at indent + box + gap.
                            marker = .task(checked: task.checked, index: task.index)
                            itemMarkerX = indent
                            itemTextIndent = indent + taskTextOffset
                            itemIsTaskDone = task.checked
                        } else if ordered {
                            marker = .ordered(number: number)
                            itemMarkerX = indent
                            itemTextIndent = indent + prose.list.indent
                            itemIsTaskDone = false
                        } else {
                            marker = .bullet(depth: listDepth)
                            itemMarkerX = indent
                            itemTextIndent = indent + prose.list.indent
                            itemIsTaskDone = false
                        }
                        if ordered { number += 1 }

                        // Spec §5.3: a done task's own paragraph gets doneColor + strike,
                        // while nested lists do NOT inherit done styling and align with the task text.
                        if !item.children.isEmpty {
                            var firstBlock = true
                            for child in item.children {
                                let childIsList: Bool
                                if case .list = child { childIsList = true } else { childIsList = false }
                                visitBlocks(
                                    [child],
                                    indent: itemTextIndent,
                                    quotes: quotes,
                                    listDepth: listDepth + 1,
                                    tightList: tight,
                                    isTaskDone: childIsList ? false : itemIsTaskDone,
                                    pendingMarker: firstBlock ? marker : nil,
                                    markerOriginX: itemMarkerX
                                )
                                firstBlock = false
                            }
                        } else {
                            emit(
                                kind: .paragraph(children: [], isTaskDone: itemIsTaskDone),
                                before: 0,
                                after: 0,
                                indent: itemTextIndent,
                                quotes: quotes,
                                marker: marker,
                                markerOriginX: itemMarkerX
                            )
                        }

                        exitTransparent(after: prose.list.itemGap)
                    }

                    exitTransparent(after: lAfter)

                case .code(let lang, let text):
                    let m = nextMarker; nextMarker = nil
                    if lang.lowercased() == "ivy-query" {
                        // Spec §6 L1 fallback: notice text
                        emit(
                            kind: .queryNotice,
                            before: px(prose.paragraph.before),
                            after: px(prose.paragraph.after),
                            indent: indent,
                            quotes: quotes,
                            marker: m,
                            markerOriginX: markerOriginX
                        )
                    } else {
                        // Spec §6: mermaid and other languages render as plain code blocks
                        emit(
                            kind: .codeBlock(lang: lang, text: text),
                            before: px(prose.codeBlock.before),
                            after: px(prose.codeBlock.after),
                            indent: indent,
                            quotes: quotes,
                            marker: m,
                            markerOriginX: markerOriginX
                        )
                    }

                case .table(let align, let head, let rows):
                    let m = nextMarker; nextMarker = nil
                    emit(
                        kind: .table(align: align, head: head, rows: rows),
                        before: px(prose.table.before),
                        after: px(prose.table.after),
                        indent: indent,
                        quotes: quotes,
                        marker: m,
                        markerOriginX: markerOriginX
                    )

                case .rule:
                    let m = nextMarker; nextMarker = nil
                    emit(
                        kind: .rule,
                        before: px(prose.rule.before),
                        after: px(prose.rule.after),
                        indent: indent,
                        quotes: quotes,
                        marker: m,
                        markerOriginX: markerOriginX
                    )

                case .html(let text):
                    let m = nextMarker; nextMarker = nil
                    emit(
                        kind: .htmlBlock(text: text),
                        before: px(prose.paragraph.before),
                        after: px(prose.paragraph.after),
                        indent: indent,
                        quotes: quotes,
                        marker: m,
                        markerOriginX: markerOriginX
                    )
                }
            }
        }

        private enum ParagraphSegment {
            case inlines([RenderInline])
            case image(src: String, alt: String, title: String?, res: String?)
        }

        private func splitParagraphImages(_ inlines: [RenderInline]) -> [ParagraphSegment] {
            guard inlines.contains(where: { if case .image = $0 { return true } else { return false } }) else {
                return [.inlines(inlines)]
            }
            var out: [ParagraphSegment] = []
            var buffer: [RenderInline] = []

            func flushBuffer() {
                let hasNonWhitespace = buffer.contains { node in
                    if case .text(let s) = node {
                        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }
                    return true
                }
                if hasNonWhitespace {
                    out.append(.inlines(buffer))
                }
                buffer = []
            }

            for node in inlines {
                if case .image(let src, let alt, let title, let res) = node {
                    flushBuffer()
                    out.append(.image(src: src, alt: alt, title: title, res: res))
                } else {
                    buffer.append(node)
                }
            }
            flushBuffer()
            return out.isEmpty ? [.inlines([])] : out
        }

        private func isSupportedImageSrc(_ src: String, res: String?) -> Bool {
            if res != nil { return true }
            let lower = src.lowercased()
            return lower.hasPrefix("https://")
        }
    }
}
