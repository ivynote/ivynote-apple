import Foundation

/// Note properties (YAML front matter subset, matching `packages/core/src/markdown/properties.ts`).
public enum Frontmatter {
    public enum Value: Equatable, Sendable {
        case string(String)
        case number(String)
        case bool(Bool)
        case list([String])

        public var text: String {
            switch self {
            case .string(let s): return s
            case .number(let s): return s
            case .bool(let b): return b ? "true" : "false"
            case .list(let items): return items.joined(separator: ", ")
            }
        }
    }

    public struct Parsed: Equatable, Sendable {
        public let properties: [RenderProperty]
        public let bodyStart: String.Index
        public let endLine: Int
    }

    private static var openFence: Regex<Substring> { /^---[ \t]*\r?\n/ }
    private static var closeFence: Regex<Substring> { /^(?:---|\.\.\.)[ \t]*\r?$/ }
    private static var numberPattern: Regex<Substring> { /^[-+]?\d+(?:\.\d+)?$/ }
    private static var listItemPattern: Regex<(Substring, Substring)> { /^\s*-\s+(.*)$/ }
    private static var kvPattern: Regex<(Substring, Substring, Substring?)> { /^([^\s:#][^:]*?)\s*:(?:\s+(.*))?$/ }

    private static func scalar(_ raw: String) -> Value {
        var v = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.count >= 2,
           (v.hasPrefix("\"") && v.hasSuffix("\"")) || (v.hasPrefix("'") && v.hasSuffix("'")) {
            return .string(String(v.dropFirst().dropLast()))
        }
        if v == "true" || v == "false" {
            return .bool(v == "true")
        }
        if v.wholeMatch(of: numberPattern) != nil, v.count < 16 {
            // Normalize number string the way JS Number -> String does
            if let d = Double(v) {
                if d.rounded() == d, abs(d) < Double(Int64.max) {
                    return .number(String(Int64(d)))
                }
                return .number(String(d))
            }
        }
        // Strip trailing inline comment (` #...`)
        v = v.replacing(/\s+#.*$/, with: "")
        return .string(v)
    }

    private static func parseInlineList(_ raw: String) -> [String] {
        let inner = raw.dropFirst().dropLast()
        return inner.split(separator: ",", omittingEmptySubsequences: false)
            .map { scalar(String($0)).text }
            .filter { !$0.isEmpty }
    }

    /// Parses front matter from the top of `src`; returns `nil` if absent.
    public static func parse(_ src: String) -> Parsed? {
        guard src.firstMatch(of: openFence) != nil else { return nil }
        let lines = src.split(separator: "\n", omittingEmptySubsequences: false)
        var end = -1
        let limit = min(lines.count, 300)
        for i in 1..<limit {
            if lines[i].wholeMatch(of: closeFence) != nil {
                end = i
                break
            }
        }
        guard end >= 0 else { return nil }

        var values: [String: Value] = [:]
        var keys: [String] = []
        var current = ""

        for i in 1..<end {
            let lineSub = lines[i].hasSuffix("\r") ? lines[i].dropLast() : lines[i]
            let line = String(lineSub)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            if !current.isEmpty, let item = line.wholeMatch(of: listItemPattern) {
                var arr: [String]
                switch values[current] {
                case .list(let existing):
                    arr = existing
                case .string(let s) where s.isEmpty:
                    arr = []
                case .some(let prev):
                    arr = [prev.text]
                case .none:
                    arr = []
                }
                arr.append(scalar(String(item.1)).text)
                values[current] = .list(arr)
                continue
            }

            guard let kv = line.wholeMatch(of: kvPattern) else { continue }
            current = String(kv.1).trimmingCharacters(in: .whitespaces)
            let raw = kv.2.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            if values[current] == nil {
                keys.append(current)
            }
            if raw.hasPrefix("[") && raw.hasSuffix("]") {
                values[current] = .list(parseInlineList(raw))
            } else if raw.isEmpty {
                values[current] = .string("")
            } else {
                values[current] = scalar(raw)
            }
        }

        // Compute character index right after the closing fence line (including its '\n' if any).
        var bodyStart = src.startIndex
        for i in 0...end {
            bodyStart = lines[i].endIndex
            if bodyStart < src.endIndex, src[bodyStart] == "\n" {
                bodyStart = src.index(after: bodyStart)
            }
        }

        let props = keys.map { RenderProperty(key: $0, value: values[$0]?.text ?? "") }
        return Parsed(properties: props, bodyStart: bodyStart, endLine: end)
    }
}
