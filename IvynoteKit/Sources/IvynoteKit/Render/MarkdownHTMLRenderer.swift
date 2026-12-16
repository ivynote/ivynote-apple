import Foundation

/// Renders a `RenderDoc` AST to clean, self-contained HTML for rich-text clipboard
/// copy (`ShareView`), without needing WKWebView.
public enum MarkdownHTMLRenderer {
    public struct Options: Sendable {
        public var strings: any Strings
        public var today: Tasks.Due
        public var resolveTitle: (@Sendable (String) -> String?)?
        public var resourceKind: (@Sendable (String) -> String?)?

        public init(
            strings: any Strings = L10n.s,
            today: Tasks.Due = Tasks.Due(date: Date()),
            resolveTitle: (@Sendable (String) -> String?)? = nil,
            resourceKind: (@Sendable (String) -> String?)? = nil
        ) {
            self.strings = strings
            self.today = today
            self.resolveTitle = resolveTitle
            self.resourceKind = resourceKind
        }
    }

    public static func render(markdown: String, options: Options = Options()) -> String {
        render(doc: MarkdownParser.parse(markdown), options: options)
    }

    public static func render(doc: RenderDoc, options: Options = Options()) -> String {
        if doc.locked {
            return "<p>🔒 \(escape(options.strings.lockedNoteNotice))</p>"
        }
        var out = ""
        if let props = doc.properties, !props.isEmpty {
            out += "<dl>"
            for p in props {
                out += "<div><dt>\(escape(p.key))</dt><dd>\(escape(p.value))</dd></div>"
            }
            out += "</dl>\n"
        }
        out += renderBlocks(doc.children, options: options, isTaskDone: false)
        return out
    }

    private static func renderBlocks(_ blocks: [RenderBlock], options: Options, isTaskDone: Bool) -> String {
        var out = ""
        for block in blocks {
            switch block {
            case .heading(let level, let slug, let children):
                out += "<h\(level) id=\"\(escape(slug))\">\(renderInlines(children, options: options, isTaskDone: false))</h\(level)>\n"

            case .paragraph(let children):
                out += "<p>\(renderInlines(children, options: options, isTaskDone: isTaskDone))</p>\n"

            case .blockquote(let children):
                out += "<blockquote>\n\(renderBlocks(children, options: options, isTaskDone: false))</blockquote>\n"

            case .list(let ordered, let start, let tight, let items):
                let tag = ordered ? "ol" : "ul"
                let startAttr = (ordered && (start ?? 1) != 1) ? " start=\"\(start!)\"" : ""
                out += "<\(tag)\(startAttr)>\n"
                for item in items {
                    out += "<li>"
                    if let task = item.task {
                        out += "<input type=\"checkbox\"\(task.checked ? " checked" : "") disabled> "
                    }
                    if tight, item.children.count == 1, case .paragraph(let inlines) = item.children[0] {
                        let html = renderInlines(inlines, options: options, isTaskDone: item.task?.checked == true)
                        out += item.task?.checked == true ? "<del>\(html)</del>" : html
                    } else {
                        for child in item.children {
                            let childIsList: Bool
                            if case .list = child { childIsList = true } else { childIsList = false }
                            out += renderBlocks([child], options: options, isTaskDone: childIsList ? false : (item.task?.checked == true))
                        }
                    }
                    out += "</li>\n"
                }
                out += "</\(tag)>\n"

            case .code(let lang, let text):
                if lang.lowercased() == "ivy-query" {
                    out += "<p>\(escape(options.strings.queryNoteNotice))</p>\n"
                } else {
                    let cls = lang.isEmpty ? "" : " class=\"language-\(escape(lang))\""
                    out += "<pre><code\(cls)>\(escape(text))</code></pre>\n"
                }

            case .table(let align, let head, let rows):
                out += "<table><thead><tr>"
                for (i, cell) in head.enumerated() {
                    let a = i < align.count ? align[i] : nil
                    let attr = a.map { " align=\"\($0.rawValue)\"" } ?? ""
                    out += "<th\(attr)>\(renderInlines(cell, options: options, isTaskDone: false))</th>"
                }
                out += "</tr></thead><tbody>"
                for row in rows {
                    out += "<tr>"
                    for (i, cell) in row.enumerated() {
                        let a = i < align.count ? align[i] : nil
                        let attr = a.map { " align=\"\($0.rawValue)\"" } ?? ""
                        out += "<td\(attr)>\(renderInlines(cell, options: options, isTaskDone: false))</td>"
                    }
                    out += "</tr>"
                }
                out += "</tbody></table>\n"

            case .rule:
                out += "<hr>\n"

            case .html(let text):
                out += "<p>\(escape(text))</p>\n"
            }
        }
        return out
    }

    private static func renderInlines(_ inlines: [RenderInline], options: Options, isTaskDone: Bool) -> String {
        var out = ""
        for node in inlines {
            switch node {
            case .text(let s):
                out += escape(s.replacingOccurrences(of: "\n", with: " "))
            case .strong(let c):
                out += "<strong>\(renderInlines(c, options: options, isTaskDone: isTaskDone))</strong>"
            case .em(let c):
                out += "<em>\(renderInlines(c, options: options, isTaskDone: isTaskDone))</em>"
            case .del(let c):
                out += "<del>\(renderInlines(c, options: options, isTaskDone: isTaskDone))</del>"
            case .mark(let s):
                out += "<mark>\(escape(s))</mark>"
            case .code(let s):
                out += "<code>\(escape(s))</code>"
            case .break:
                out += "<br>"
            case .html(let s):
                if RenderAST.isLineBreakHTML(s) {
                    out += "<br>"
                } else {
                    out += escape(s)
                }
            case .link(let kind, let href, _, let title, let children):
                let inner = renderInlines(children, options: options, isTaskDone: isTaskDone)
                let titleAttr = title.map { " title=\"\(escape($0))\"" } ?? ""
                switch kind {
                case .unsafe:
                    out += inner
                case .res:
                    out += "<a href=\"\(escape(href))\"\(titleAttr)>📎 \(inner)</a>"
                case .url, .note, .other:
                    out += "<a href=\"\(escape(href))\"\(titleAttr)>\(inner)</a>"
                }
            case .wiki(let target, _, let alias):
                let label = (alias?.isEmpty == false) ? alias! : target
                out += escape(label)
            case .image(let src, let alt, let title, let res):
                if let res, let k = options.resourceKind?(res), k == "file" || k == "video" || k == "audio" {
                    let name = alt.isEmpty ? options.strings.attachmentFallbackName : alt
                    out += "<span>📎 \(escape(name))</span>"
                } else {
                    let titleAttr = title.map { " title=\"\(escape($0))\"" } ?? ""
                    out += "<img src=\"\(escape(src))\" alt=\"\(escape(alt))\"\(titleAttr)>"
                }
            case .due(let kind, let date, let time, let rule):
                switch kind {
                case .date:
                    let label = date.flatMap { Tasks.parseDue(date: $0, time: time) }
                        .map { options.strings.describeDue($0, today: options.today) } ?? (date ?? "")
                    out += "<span>📅 \(escape(label))</span>"
                case .repeat:
                    let label = rule.flatMap { Tasks.parseRepeat($0) }
                        .map { options.strings.describeRepeat($0) } ?? (rule ?? "")
                    out += "<span>🔁 \(escape(label))</span>"
                case .done:
                    let label = date.flatMap { Tasks.parseDue(date: $0, time: nil) }
                        .map { options.strings.describeDue($0, today: options.today) } ?? (date ?? "")
                    out += "<span>✅ \(escape(label))</span>"
                }
            }
        }
        return out
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }
}
