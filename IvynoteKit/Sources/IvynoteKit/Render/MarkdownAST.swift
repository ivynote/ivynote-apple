import Foundation

/// Ivynote Markdown AST v1 (see `spec/render/README.md` §2).
/// Pure data model with zero UI dependencies so it can be shared across the
/// app, widgets, Quick Look, and future native editor.
public enum RenderAST {
    public static let version = 1

    private static var resPattern: Regex<(Substring, Substring)> { /^ivy:\/\/res\/([A-Za-z0-9_-]{8,64})$/ }
    private static var notePattern: Regex<(Substring, Substring)> { /^ivy:\/\/note\/([A-Za-z0-9_-]{8,64})$/ }
    private static var urlSchemePattern: Regex<Substring> { /^(?i:https?:|mailto:|tel:)/ }
    private static var anySchemePattern: Regex<Substring> { /^(?i:[a-z][a-z0-9+.-]*:)/ }

    /// Classifies a link href per spec §2.3.
    public static func linkKind(_ href: String) -> (kind: RenderLinkKind, id: String?) {
        if let m = href.wholeMatch(of: notePattern) {
            return (.note, String(m.1))
        }
        if let m = href.wholeMatch(of: resPattern) {
            return (.res, String(m.1))
        }
        if href.firstMatch(of: urlSchemePattern) != nil {
            return (.url, nil)
        }
        if href.firstMatch(of: anySchemePattern) != nil {
            return (.unsafe, nil)
        }
        return (.other, nil)
    }

    /// Plain text of inline nodes: used as the heading slug source and image alt text.
    public static func plainText(_ nodes: [RenderInline]) -> String {
        var out = ""
        for node in nodes {
            switch node {
            case .text(let s), .code(let s), .mark(let s):
                out += s
            case .strong(let c), .em(let c), .del(let c):
                out += plainText(c)
            case .link(_, _, _, _, let c):
                out += plainText(c)
            case .wiki(let target, _, let alias):
                out += (alias?.isEmpty == false ? alias! : target)
            case .image(_, let alt, _, _):
                out += alt
            case .break:
                out += "\n"
            case .html, .due:
                break
            }
        }
        return out
    }

    /// Heading anchor slug per spec §2.4 rule 9.
    public static func slug(_ text: String) -> String {
        var s = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip HTML tags
        s = s.replacing(/<[^>]+>/, with: "")
        // Keep only Unicode letters (\p{L}), numbers (\p{N}), whitespace (\s), and '-'
        var filtered = ""
        filtered.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            let cat = scalar.properties.generalCategory
            let isLetter = cat == .uppercaseLetter || cat == .lowercaseLetter || cat == .titlecaseLetter || cat == .modifierLetter || cat == .otherLetter
            let isNumber = cat == .decimalNumber || cat == .letterNumber || cat == .otherNumber
            let isSpace = scalar.properties.isWhitespace
            if isLetter || isNumber || isSpace || scalar == "-" {
                filtered.unicodeScalars.append(scalar)
            }
        }
        // Collapse runs of whitespace to '-'
        return filtered.replacing(/\s+/, with: "-")
    }

    /// Checks whether an inline HTML tag is a `<br>` line break per spec §5.4.
    public static func isLineBreakHTML(_ html: String) -> Bool {
        html.trimmingCharacters(in: .whitespacesAndNewlines)
            .wholeMatch(of: /^(?i:<br\s*\/?>)$/) != nil
    }
}

public enum RenderLinkKind: String, Codable, Equatable, Hashable, Sendable {
    case url
    case note
    case res
    case other
    case unsafe
}

public enum RenderTableAlign: String, Codable, Equatable, Hashable, Sendable {
    case left
    case center
    case right
}

public enum RenderDueKind: String, Codable, Equatable, Hashable, Sendable {
    case date
    case `repeat`
    case done
}

public struct RenderProperty: Equatable, Hashable, Sendable, Encodable {
    public let key: String
    public let value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }
}

public struct RenderTaskInfo: Equatable, Hashable, Sendable, Encodable {
    public let checked: Bool
    public let index: Int

    public init(checked: Bool, index: Int) {
        self.checked = checked
        self.index = index
    }
}

public struct RenderListItem: Equatable, Hashable, Sendable, Encodable {
    public let task: RenderTaskInfo?
    public let children: [RenderBlock]

    public init(task: RenderTaskInfo? = nil, children: [RenderBlock]) {
        self.task = task
        self.children = children
    }

    private enum CodingKeys: String, CodingKey {
        case type, task, children
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("item", forKey: .type)
        try c.encodeIfPresent(task, forKey: .task)
        try c.encode(children, forKey: .children)
    }
}

public indirect enum RenderInline: Equatable, Hashable, Sendable, Encodable {
    case text(String)
    case strong([RenderInline])
    case em([RenderInline])
    case del([RenderInline])
    case mark(String)
    case code(String)
    case `break`
    case html(String)
    case link(kind: RenderLinkKind, href: String, id: String?, title: String?, children: [RenderInline])
    case wiki(target: String, heading: String?, alias: String?)
    case image(src: String, alt: String, title: String?, res: String?)
    case due(kind: RenderDueKind, date: String?, time: String?, rule: String?)

    private enum CodingKeys: String, CodingKey {
        case type, text, children, kind, href, id, title, target, heading, alias, src, alt, res, date, time, rule
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let s):
            try c.encode("text", forKey: .type)
            try c.encode(s, forKey: .text)
        case .strong(let children):
            try c.encode("strong", forKey: .type)
            try c.encode(children, forKey: .children)
        case .em(let children):
            try c.encode("em", forKey: .type)
            try c.encode(children, forKey: .children)
        case .del(let children):
            try c.encode("del", forKey: .type)
            try c.encode(children, forKey: .children)
        case .mark(let s):
            try c.encode("mark", forKey: .type)
            try c.encode(s, forKey: .text)
        case .code(let s):
            try c.encode("code", forKey: .type)
            try c.encode(s, forKey: .text)
        case .break:
            try c.encode("break", forKey: .type)
        case .html(let s):
            try c.encode("html", forKey: .type)
            try c.encode(s, forKey: .text)
        case .link(let kind, let href, let id, let title, let children):
            try c.encode("link", forKey: .type)
            try c.encode(kind, forKey: .kind)
            try c.encode(href, forKey: .href)
            try c.encodeIfPresent(id, forKey: .id)
            try c.encodeIfPresent(title, forKey: .title)
            try c.encode(children, forKey: .children)
        case .wiki(let target, let heading, let alias):
            try c.encode("wiki", forKey: .type)
            try c.encode(target, forKey: .target)
            try c.encodeIfPresent(heading, forKey: .heading)
            try c.encodeIfPresent(alias, forKey: .alias)
        case .image(let src, let alt, let title, let res):
            try c.encode("image", forKey: .type)
            try c.encode(src, forKey: .src)
            try c.encode(alt, forKey: .alt)
            try c.encodeIfPresent(title, forKey: .title)
            try c.encodeIfPresent(res, forKey: .res)
        case .due(let kind, let date, let time, let rule):
            try c.encode("due", forKey: .type)
            try c.encode(kind, forKey: .kind)
            try c.encodeIfPresent(date, forKey: .date)
            try c.encodeIfPresent(time, forKey: .time)
            try c.encodeIfPresent(rule, forKey: .rule)
        }
    }
}

public indirect enum RenderBlock: Equatable, Hashable, Sendable, Encodable {
    case heading(level: Int, slug: String, children: [RenderInline])
    case paragraph(children: [RenderInline])
    case blockquote(children: [RenderBlock])
    case list(ordered: Bool, start: Int?, tight: Bool, children: [RenderListItem])
    case code(lang: String, text: String)
    case table(align: [RenderTableAlign?], head: [[RenderInline]], rows: [[[RenderInline]]])
    case rule
    case html(text: String)

    private enum CodingKeys: String, CodingKey {
        case type, level, slug, children, ordered, start, tight, lang, text, align, head, rows
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .heading(let level, let slug, let children):
            try c.encode("heading", forKey: .type)
            try c.encode(level, forKey: .level)
            try c.encode(slug, forKey: .slug)
            try c.encode(children, forKey: .children)
        case .paragraph(let children):
            try c.encode("paragraph", forKey: .type)
            try c.encode(children, forKey: .children)
        case .blockquote(let children):
            try c.encode("blockquote", forKey: .type)
            try c.encode(children, forKey: .children)
        case .list(let ordered, let start, let tight, let children):
            try c.encode("list", forKey: .type)
            try c.encode(ordered, forKey: .ordered)
            if ordered {
                try c.encode(start ?? 1, forKey: .start)
            }
            try c.encode(tight, forKey: .tight)
            try c.encode(children, forKey: .children)
        case .code(let lang, let text):
            try c.encode("code", forKey: .type)
            try c.encode(lang, forKey: .lang)
            try c.encode(text, forKey: .text)
        case .table(let align, let head, let rows):
            try c.encode("table", forKey: .type)
            try c.encode(align, forKey: .align)
            try c.encode(head, forKey: .head)
            try c.encode(rows, forKey: .rows)
        case .rule:
            try c.encode("rule", forKey: .type)
        case .html(let text):
            try c.encode("html", forKey: .type)
            try c.encode(text, forKey: .text)
        }
    }
}

public struct RenderDoc: Equatable, Hashable, Sendable, Encodable {
    public let version: Int
    public let locked: Bool
    public let properties: [RenderProperty]?
    public let children: [RenderBlock]

    public init(
        version: Int = RenderAST.version,
        locked: Bool = false,
        properties: [RenderProperty]? = nil,
        children: [RenderBlock]
    ) {
        self.version = version
        self.locked = locked
        self.properties = properties
        self.children = children
    }

    private enum CodingKeys: String, CodingKey {
        case type, version, locked, properties, children
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("doc", forKey: .type)
        try c.encode(version, forKey: .version)
        if locked {
            try c.encode(true, forKey: .locked)
        }
        if let properties, !properties.isEmpty {
            try c.encode(properties, forKey: .properties)
        }
        try c.encode(children, forKey: .children)
    }
}
