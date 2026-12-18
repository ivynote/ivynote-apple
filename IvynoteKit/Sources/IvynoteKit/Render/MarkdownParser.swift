import Foundation
import Markdown

/// Parses Ivynote Markdown into AST v1 (`RenderDoc`), applying every
/// normalization rule in `spec/render/README.md` §2.4.
public enum MarkdownParser {
    nonisolated(unsafe) private static let wikiPattern = /\[\[([^\[\]\n]+?)\]\]/
    nonisolated(unsafe) private static let highlightPattern = /==([^=\n]+)==/
    nonisolated(unsafe) private static let duePattern = /📅\u{FE0F}?\s*(\d{4}-\d{2}-\d{2})(?:[ T](\d{1,2}:\d{2}))?|🔁\u{FE0F}?\s*((?i:every(?:\s+\d{1,3})?\s+(?:weekday|day|week|month|year)s?))|✅\u{FE0F}?\s*(\d{4}-\d{2}-\d{2})/
    nonisolated(unsafe) private static let bareURLPattern = #/https?://[^\s<>()]+/#

    /// Parses a note body into `RenderDoc`. Pure, thread-safe, suitable for
    /// background parsing of large notes.
    public static func parse(_ src: String) -> RenderDoc {
        if NoteLock.isEncrypted(src) {
            return RenderDoc(version: RenderAST.version, locked: true, properties: nil, children: [])
        }

        let fm = Frontmatter.parse(src)
        let rawBody = fm.map { String(src[$0.bodyStart...]) } ?? src
        let normalized = rawBody
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let sourceLines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let document = Document(parsing: normalized, options: [.disableSmartOpts])
        var ctx = Context(lines: sourceLines)
        let blocks = convertBlocks(document.blockChildren, ctx: &ctx)
        let properties = (fm?.properties.isEmpty == false) ? fm?.properties : nil
        return RenderDoc(version: RenderAST.version, locked: false, properties: properties, children: blocks)
    }

    /// The 0-based source line of each task, in `index` order (spec §2.4.7).
    /// Lines count from the top of the whole note, front matter included, so a
    /// toggle by index edits the line the AST numbered and not the n-th line
    /// that merely looks like a task (in an HTML block, a nested fence or a
    /// paragraph).
    public static func taskLines(_ src: String) -> [Int] {
        if NoteLock.isEncrypted(src) { return [] }
        let text = src
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let fm = Frontmatter.parse(text)
        let offset = fm.map { parsed in text[..<parsed.bodyStart].filter { $0 == "\n" }.count } ?? 0
        let body = fm.map { String(text[$0.bodyStart...]) } ?? text
        var out: [Int] = []
        // Pre-order, as convertListItems numbers a task before its subtasks.
        func walk(_ markup: Markup, inQuote: Bool) {
            for child in markup.children {
                if let item = child as? ListItem, isTask(item, inQuote: inQuote) {
                    out.append(item.range.map { offset + $0.lowerBound.line - 1 } ?? -1)
                }
                walk(child, inQuote: inQuote || child is BlockQuote)
            }
        }
        walk(Document(parsing: body, options: [.disableSmartOpts]), inQuote: false)
        return out
    }

    private struct Context {
        let lines: [String]
        var taskIndex: Int = 0
        var quoteDepth: Int = 0
    }

    /// cmark-gfm leaves the task marker of a list item inside a block quote
    /// (`> - [ ] x`) as text, where marked and commonmark-java read a task.
    /// Returns whether such an item's first paragraph starts with a marker
    /// (`[ ] `, `[x] `, `[X] `), and if so whether it is checked.
    private static func quotedTaskMark(_ item: ListItem) -> Bool? {
        guard let p = item.child(at: 0) as? Paragraph else { return nil }
        var lead = ""
        for child in p.inlineChildren {
            guard let t = child as? Markdown.Text else { break }
            lead += t.string
            if lead.count >= 4 { break }
        }
        guard lead.count >= 4, lead.first == "[" else { return nil }
        let chars = Array(lead.prefix(4))
        guard chars[2] == "]", chars[3] == " " || chars[3] == "\t" else { return nil }
        switch chars[1] {
        case " ": return false
        case "x", "X": return true
        default: return nil
        }
    }

    private static func isTask(_ item: ListItem, inQuote: Bool) -> Bool {
        item.checkbox != nil || (inQuote && quotedTaskMark(item) != nil)
    }

    // MARK: - Block conversion

    private static func convertBlocks(_ children: some Sequence<BlockMarkup>, ctx: inout Context) -> [RenderBlock] {
        var out: [RenderBlock] = []
        for child in children {
            switch child {
            case let h as Markdown.Heading:
                let inlines = convertInlines(h.inlineChildren)
                let slug = RenderAST.slug(RenderAST.plainText(inlines))
                out.append(.heading(level: min(max(h.level, 1), 6), slug: slug, children: inlines))

            case let p as Paragraph:
                out.append(.paragraph(children: convertInlines(p.inlineChildren)))

            case let q as BlockQuote:
                ctx.quoteDepth += 1
                let children = convertBlocks(q.blockChildren, ctx: &ctx)
                ctx.quoteDepth -= 1
                out.append(.blockquote(children: children))

            case let ul as UnorderedList:
                let items = Array(ul.listItems)
                let tight = isListTight(items: items, lines: ctx.lines)
                let converted = convertListItems(items, ctx: &ctx)
                out.append(.list(ordered: false, start: nil, tight: tight, children: converted))

            case let ol as OrderedList:
                let items = Array(ol.listItems)
                let tight = isListTight(items: items, lines: ctx.lines)
                let converted = convertListItems(items, ctx: &ctx)
                out.append(.list(ordered: true, start: Int(ol.startIndex), tight: tight, children: converted))

            case let c as CodeBlock:
                let rawLang = (c.language ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let lang = rawLang.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                var text = c.code
                while text.hasSuffix("\n") { text.removeLast() }
                out.append(.code(lang: lang, text: text))

            case let t as Table:
                let align: [RenderTableAlign?] = t.columnAlignments.map { a in
                    switch a {
                    case .left: return .left
                    case .center: return .center
                    case .right: return .right
                    case nil: return nil
                    }
                }
                let head: [[RenderInline]] = Array(t.head.cells).map { convertInlines($0.inlineChildren) }
                let rows: [[[RenderInline]]] = Array(t.body.rows).map { row in
                    Array(row.cells).map { convertInlines($0.inlineChildren) }
                }
                out.append(.table(align: align, head: head, rows: rows))

            case is ThematicBreak:
                out.append(.rule)

            case let html as HTMLBlock:
                var text = html.rawHTML
                while text.hasSuffix("\n") { text.removeLast() }
                out.append(.html(text: text))

            default:
                break
            }
        }
        return out
    }

    private static func convertListItems(_ items: [ListItem], ctx: inout Context) -> [RenderListItem] {
        items.map { item in
            let taskInfo: RenderTaskInfo?
            let quoted = item.checkbox == nil && ctx.quoteDepth > 0 ? quotedTaskMark(item) : nil
            if let checkbox = item.checkbox {
                let idx = ctx.taskIndex
                ctx.taskIndex += 1
                taskInfo = RenderTaskInfo(checked: checkbox == .checked, index: idx)
            } else if let checked = quoted {
                let idx = ctx.taskIndex
                ctx.taskIndex += 1
                taskInfo = RenderTaskInfo(checked: checked, index: idx)
            } else {
                taskInfo = nil
            }
            var children = convertBlocks(item.blockChildren, ctx: &ctx)
            if quoted != nil { children = dropTaskMark(children) }
            if taskInfo != nil {
                children = children.map { block in
                    if case .paragraph(let inlines) = block {
                        return .paragraph(children: extractDues(inlines))
                    }
                    return block
                }
            }
            return RenderListItem(task: taskInfo, children: children)
        }
    }

    /// Removes the marker `quotedTaskMark` found from the first paragraph's text.
    private static func dropTaskMark(_ blocks: [RenderBlock]) -> [RenderBlock] {
        guard case .paragraph(var inlines)? = blocks.first, case .text(let text)? = inlines.first else { return blocks }
        let rest = text.dropFirst(3).drop(while: { $0 == " " || $0 == "\t" })
        if rest.isEmpty { inlines.removeFirst() } else { inlines[0] = .text(String(rest)) }
        var out = blocks
        out[0] = .paragraph(children: inlines)
        return out
    }

    /// CommonMark §5.3 tight/loose detection using cmark-gfm source line ranges.
    private static func isListTight(items: [ListItem], lines: [String]) -> Bool {
        func isBlankLine(_ oneBasedLine: Int) -> Bool {
            let idx = oneBasedLine - 1
            guard idx >= 0, idx < lines.count else { return false }
            // Strip leading blockquote markers and whitespace
            for ch in lines[idx] {
                if ch != " " && ch != "\t" && ch != ">" {
                    return false
                }
            }
            return true
        }

        // 1. Blank line directly between consecutive list items?
        for i in 0..<(max(0, items.count - 1)) {
            guard let endLine = lastContentLine(of: items[i], lines: lines),
                  let nextStart = items[i + 1].range?.lowerBound.line else { continue }
            if nextStart > endLine + 1 {
                for lineNo in (endLine + 1)..<nextStart {
                    if isBlankLine(lineNo) { return false }
                }
            }
        }

        // 2. Any item directly contains two block elements separated by a blank line?
        for item in items {
            let blocks = Array(item.blockChildren)
            for j in 0..<(max(0, blocks.count - 1)) {
                guard let endLine = lastContentLine(of: blocks[j], lines: lines),
                      let nextStart = blocks[j + 1].range?.lowerBound.line else { continue }
                if nextStart > endLine + 1 {
                    for lineNo in (endLine + 1)..<nextStart {
                        if isBlankLine(lineNo) { return false }
                    }
                }
            }
        }

        return true
    }

    private static func lastContentLine(of markup: Markup, lines: [String]) -> Int? {
        guard let r = markup.range else { return nil }
        var line = r.upperBound.line
        let start = r.lowerBound.line
        while line >= start {
            let idx = line - 1
            if idx >= 0, idx < lines.count {
                let hasContent = lines[idx].contains { $0 != " " && $0 != "\t" && $0 != ">" }
                if hasContent { return line }
            }
            line -= 1
        }
        return start
    }

    // MARK: - Inline conversion

    private static func convertInlines(_ children: some Sequence<InlineMarkup>, insideLink: Bool = false) -> [RenderInline] {
        var out: [RenderInline] = []
        for child in children {
            switch child {
            case let t as Markdown.Text:
                out.append(contentsOf: expandCustomInlines(t.string, expandBareURLs: !insideLink))

            case is SoftBreak:
                out.append(.text("\n"))

            case is LineBreak:
                out.append(.break)

            case let strong as Strong:
                out.append(.strong(convertInlines(strong.inlineChildren, insideLink: insideLink)))

            case let em as Emphasis:
                out.append(.em(convertInlines(em.inlineChildren, insideLink: insideLink)))

            case let del as Strikethrough:
                out.append(.del(convertInlines(del.inlineChildren, insideLink: insideLink)))

            case let code as InlineCode:
                out.append(.code(code.code))

            case let html as InlineHTML:
                out.append(.html(html.rawHTML))

            case let link as Markdown.Link:
                let href = link.destination ?? ""
                let kindInfo = RenderAST.linkKind(href)
                let title = (link.title?.isEmpty == false) ? link.title : nil
                let kids = convertInlines(link.inlineChildren, insideLink: true)
                out.append(.link(kind: kindInfo.kind, href: href, id: kindInfo.id, title: title, children: kids))

            case let img as Markdown.Image:
                let src = img.source ?? ""
                let kindInfo = RenderAST.linkKind(src)
                let alt = RenderAST.plainText(convertInlines(img.inlineChildren, insideLink: true))
                let title = (img.title?.isEmpty == false) ? img.title : nil
                let res = kindInfo.kind == .res ? kindInfo.id : nil
                out.append(.image(src: src, alt: alt, title: title, res: res))

            default:
                break
            }
        }
        return mergeAdjacentText(out)
    }

    /// Splits `[[wiki]]`, `==mark==`, and GFM extended bare URL autolinks out of
    /// plain text nodes, preserving order and leaving code spans untouched.
    private static func expandCustomInlines(_ text: String, expandBareURLs: Bool) -> [RenderInline] {
        guard !text.isEmpty else { return [] }
        // Fast path: skip regex work when no markers are present.
        let hasWiki = text.contains("[[")
        let hasMark = text.contains("==")
        let hasURL = expandBareURLs && (text.contains("http://") || text.contains("https://"))
        if !hasWiki && !hasMark && !hasURL {
            return [.text(text)]
        }

        var out: [RenderInline] = []
        var cursor = text.startIndex

        while cursor < text.endIndex {
            let slice = text[cursor...]

            var bestStart: String.Index?
            var bestKind = 0 // 1 = wiki, 2 = mark, 3 = bare url
            var bestRange: Range<String.Index>?
            var bestCapture: String = ""

            if hasWiki, let m = slice.firstMatch(of: wikiPattern) {
                bestStart = m.range.lowerBound
                bestKind = 1
                bestRange = m.range
                bestCapture = String(m.1)
            }
            if hasMark, let m = slice.firstMatch(of: highlightPattern) {
                if bestStart == nil || m.range.lowerBound < bestStart! {
                    bestStart = m.range.lowerBound
                    bestKind = 2
                    bestRange = m.range
                    bestCapture = String(m.1)
                }
            }
            if hasURL, let m = slice.firstMatch(of: bareURLPattern) {
                let validBoundary: Bool
                if m.range.lowerBound == text.startIndex {
                    validBoundary = true
                } else {
                    let prev = text[text.index(before: m.range.lowerBound)]
                    validBoundary = prev.isWhitespace || "([{\"'*_<".contains(prev)
                }
                if validBoundary, bestStart == nil || m.range.lowerBound < bestStart! {
                    let trimmed = trimTrailingURLPunctuation(text[m.range])
                    if !trimmed.isEmpty {
                        bestStart = trimmed.startIndex
                        bestKind = 3
                        bestRange = trimmed.startIndex..<trimmed.endIndex
                        bestCapture = String(trimmed)
                    }
                }
            }

            guard let range = bestRange else {
                out.append(.text(String(slice)))
                break
            }

            if range.lowerBound > cursor {
                out.append(.text(String(text[cursor..<range.lowerBound])))
            }

            switch bestKind {
            case 1:
                let parsed = Links.parseWiki(bestCapture)
                let heading = parsed.heading?.isEmpty == false ? parsed.heading : nil
                let alias = parsed.alias?.isEmpty == false ? parsed.alias : nil
                out.append(.wiki(target: parsed.target, heading: heading, alias: alias))
            case 2:
                out.append(.mark(bestCapture))
            case 3:
                let kindInfo = RenderAST.linkKind(bestCapture)
                out.append(.link(kind: kindInfo.kind, href: bestCapture, id: kindInfo.id, title: nil, children: [.text(bestCapture)]))
            default:
                break
            }

            cursor = range.upperBound
        }

        return out
    }

    /// GFM §6.9 extended autolink trailing punctuation trimming (`?!.,:*_~`).
    private static func trimTrailingURLPunctuation(_ sub: Substring) -> Substring {
        var end = sub.endIndex
        while end > sub.startIndex {
            let prev = sub.index(before: end)
            let ch = sub[prev]
            if "?!.,:*_~".contains(ch) {
                end = prev
            } else {
                break
            }
        }
        return sub[sub.startIndex..<end]
    }

    private static func mergeAdjacentText(_ nodes: [RenderInline]) -> [RenderInline] {
        var out: [RenderInline] = []
        out.reserveCapacity(nodes.count)
        for node in nodes {
            if case .text(let s) = node {
                if s.isEmpty { continue }
                if case .text(let prev) = out.last {
                    out[out.count - 1] = .text(prev + s)
                } else {
                    out.append(node)
                }
            } else {
                out.append(node)
            }
        }
        return out
    }

    /// Extracts task due/repeat/done markers from direct paragraph text of task items (spec §2.4 rule 8).
    private static func extractDues(_ nodes: [RenderInline]) -> [RenderInline] {
        var out: [RenderInline] = []
        for node in nodes {
            guard case .text(let text) = node else {
                out.append(node)
                continue
            }
            if !text.contains("📅") && !text.contains("🔁") && !text.contains("✅") {
                out.append(node)
                continue
            }
            var cursor = text.startIndex
            for m in text.matches(of: duePattern) {
                if m.range.lowerBound > cursor {
                    out.append(.text(String(text[cursor..<m.range.lowerBound])))
                }
                if let date = m.1 {
                    let time = m.2.map(String.init)
                    out.append(.due(kind: .date, date: String(date), time: time, rule: nil))
                } else if let rule = m.3 {
                    let normalizedRule = String(rule).lowercased().replacing(/\s+/, with: " ")
                    out.append(.due(kind: .repeat, date: nil, time: nil, rule: normalizedRule))
                } else if let doneDate = m.4 {
                    out.append(.due(kind: .done, date: String(doneDate), time: nil, rule: nil))
                }
                cursor = m.range.upperBound
            }
            if cursor < text.endIndex {
                out.append(.text(String(text[cursor..<text.endIndex])))
            }
        }
        return mergeAdjacentText(out)
    }
}
