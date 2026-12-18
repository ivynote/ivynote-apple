import CryptoKit
import Foundation
import XCTest
@testable import IvynoteKit

final class RenderASTTests: XCTestCase {
    private static var repoRoot: URL {
        // IvynoteKit/Tests/IvynoteKitTests/RenderASTTests.swift -> repo root is 4 levels up
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var specDir: URL {
        repoRoot.appendingPathComponent("spec/render", isDirectory: true)
    }

    // MARK: - Golden AST Conformance

    func testAllFixturesMatchGoldenAST() throws {
        let fixturesDir = Self.specDir.appendingPathComponent("fixtures", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: fixturesDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        XCTAssertFalse(files.isEmpty, "No fixture .md files found in \(fixturesDir.path)")

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        for mdURL in files {
            let name = mdURL.deletingPathExtension().lastPathComponent
            let astURL = fixturesDir.appendingPathComponent("\(name).ast.json")
            let markdown = try String(contentsOf: mdURL, encoding: .utf8)
            let expectedData = try Data(contentsOf: astURL)

            let doc = MarkdownParser.parse(markdown)
            let actualData = try encoder.encode(doc)

            let actualJSON = try JSONSerialization.jsonObject(with: actualData, options: [.fragmentsAllowed])
            let expectedJSON = try JSONSerialization.jsonObject(with: expectedData, options: [.fragmentsAllowed])

            if let diff = firstJSONDifference(actual: actualJSON, expected: expectedJSON, path: "") {
                XCTFail("Fixture \(name) diverged at \(diff.path):\n  actual:   \(diff.actual)\n  expected: \(diff.expected)")
            }
        }
    }

    // MARK: - Token Staleness & Semantics

    func testCoreVersionMatchesSpecStamp() throws {
        let stamp = try String(contentsOf: Self.specDir.appendingPathComponent("VERSION"), encoding: .utf8)
        func value(_ key: String) -> String? {
            stamp.split(separator: "\n").first { $0.hasPrefix("\(key)=") }.map { String($0.dropFirst(key.count + 1)) }
        }
        XCTAssertEqual(RenderTokens.coreDescribe, value("describe"), "RenderTokens.swift is stale relative to spec/render/VERSION — run `make tokens`")
        XCTAssertEqual(RenderTokens.coreCommit, value("commit"))
        XCTAssertNotEqual(RenderTokens.coreDescribe, "unknown")
    }

    func testRenderTokensMatchSpecJSON() throws {
        let tokensURL = Self.specDir.appendingPathComponent("tokens.json")
        let data = try Data(contentsOf: tokensURL)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            RenderTokens.sourceSHA256,
            digest,
            "RenderTokens.swift is stale relative to spec/render/tokens.json — run `make tokens`"
        )

        // Check em scaling and variant overrides
        let standard = RenderTokens.prose(variant: .standard)
        XCTAssertEqual(standard.base.size, 16.0)
        XCTAssertEqual(standard.base.lineHeight, 1.85)
        XCTAssertEqual(standard.h1.size?.resolve(fontSize: standard.base.size), 25.6)

        let custom = RenderTokens.prose(variant: .standard, baseFontSize: 20.0)
        XCTAssertEqual(custom.base.size, 20.0)
        XCTAssertEqual(custom.h1.size?.resolve(fontSize: custom.base.size), 32.0)

        let reading = RenderTokens.prose(variant: .reading)
        XCTAssertEqual(reading.base.lineHeight, 1.9)
        XCTAssertEqual(reading.h1.before.resolve(fontSize: reading.base.size), 48.0)
        XCTAssertEqual(reading.paragraph.before.resolve(fontSize: 20.0), 22.0, accuracy: 0.001)

        let compact = RenderTokens.prose(variant: .compact)
        XCTAssertEqual(compact.base.size, 15.0)
        XCTAssertEqual(compact.base.lineHeight, 1.8)

        // Check color alpha resolution
        let ivy35 = RenderTokens.prose.blockquote.barColor.resolve(in: RenderTokens.lightPalette)
        XCTAssertEqual(ivy35.alpha, 0.35, accuracy: 0.001)
        XCTAssertEqual(ivy35.red, Double(0x28) / 255.0, accuracy: 0.001)
    }

    // MARK: - Layout Spacing Collapse & Container Merging

    func testSpacingCollapseAndContainerMerging() {
        let md = """
        # Title

        First paragraph.

        > Outer quote.
        >
        > > Inner quote.

        ---

        ```js
        code
        ```
        """
        let doc = MarkdownParser.parse(md)
        let leaves = RenderLayoutPlanner.plan(doc: doc, prose: RenderTokens.prose)

        XCTAssertEqual(leaves.count, 6)
        // First block has 0 spaceBefore
        XCTAssertEqual(leaves[0].spaceBefore, 0)
        // H1 (after=12) -> P (before=16) => max(12, 16) = 16
        XCTAssertEqual(leaves[1].spaceBefore, 16)
        // P (after=16) -> Blockquote (before=20) wrapping P (before=16) => max(16, 20, 16) = 20
        XCTAssertEqual(leaves[2].spaceBefore, 20)
        XCTAssertEqual(leaves[2].quotes.count, 1)
        XCTAssertEqual(leaves[2].contentIndent, 20)
        // Outer P (after=16) -> Inner Blockquote (before=20) wrapping P (before=16) => 20
        XCTAssertEqual(leaves[3].spaceBefore, 20)
        XCTAssertEqual(leaves[3].quotes.count, 2)
        XCTAssertEqual(leaves[3].contentIndent, 40)
        // Outer Blockquote (after=20) -> Rule (before=36) => max(20, 36) = 36
        XCTAssertEqual(leaves[4].spaceBefore, 36)
        // Rule (after=36) -> CodeBlock (before=20) => max(36, 20) = 36
        XCTAssertEqual(leaves[5].spaceBefore, 36)
    }

    func testTightAndLooseListSpacing() {
        let md = """
        - one
        - two
          - nested a

        A paragraph.

        - loose 1

        - loose 2

          second para
        """
        let doc = MarkdownParser.parse(md)
        let leaves = RenderLayoutPlanner.plan(doc: doc, prose: RenderTokens.prose)
        // 0: one, 1: two, 2: nested a, 3: A paragraph, 4: loose 1, 5: loose 2, 6: second para
        XCTAssertEqual(leaves.count, 7)
        XCTAssertEqual(leaves[0].spaceBefore, 0)
        XCTAssertEqual(leaves[1].spaceBefore, 6)
        XCTAssertEqual(leaves[2].spaceBefore, 6)
        // List (after=16) -> P (before=16)
        XCTAssertEqual(leaves[3].spaceBefore, 16)
        // P (after=16) -> Loose list (before=16)
        XCTAssertEqual(leaves[4].spaceBefore, 16)
        XCTAssertEqual(leaves[5].spaceBefore, 6)
        XCTAssertEqual(leaves[6].spaceBefore, 6)
    }

    // MARK: - Task Helpers & Due Wording

    func testToggleByIndexSkipsCodeBlocks() {
        let md = """
        ```md
        - [ ] not a task
        ```
        - [ ] first
        - [x] second
          - [ ] nested
        """
        let toggled0 = Tasks.toggleByIndex(md, index: 0)
        XCTAssertTrue(toggled0.contains("- [ ] not a task"))
        XCTAssertTrue(toggled0.contains("- [x] first"))

        let toggled2 = Tasks.toggleByIndex(md, index: 2)
        XCTAssertTrue(toggled2.contains("  - [x] nested"))
    }

    /// Each task's checked state, in `index` order.
    private func checks(_ doc: RenderDoc) -> [Bool] {
        var out: [Int: Bool] = [:]
        func walk(_ blocks: [RenderBlock]) {
            for b in blocks {
                switch b {
                case .list(_, _, _, let items):
                    for item in items {
                        if let t = item.task { out[t.index] = t.checked }
                        walk(item.children)
                    }
                case .blockquote(let children):
                    walk(children)
                default:
                    break
                }
            }
        }
        walk(doc.children)
        return out.keys.sorted().map { out[$0]! }
    }

    /// Spec §3: toggling task i and parsing again flips task i and no other.
    func testToggleByIndexFlipsOnlyThatTaskInEveryFixture() throws {
        let fixturesDir = Self.specDir.appendingPathComponent("fixtures", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(at: fixturesDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertTrue(files.contains { $0.lastPathComponent == "09-task-index.md" })
        for url in files {
            let name = url.lastPathComponent
            let src = try String(contentsOf: url, encoding: .utf8)
            let before = checks(MarkdownParser.parse(src))
            XCTAssertEqual(MarkdownParser.taskLines(src).count, before.count, "\(name): task lines")
            for (i, done) in before.enumerated() {
                let toggled = Tasks.toggleByIndex(src, index: i)
                // Checking a repeating task adds its next occurrence, open, above it.
                let repeated = toggled.filter { $0 == "\n" }.count > src.filter { $0 == "\n" }.count
                let want = Array(before[..<i]) + (repeated ? [false, true] : [!done]) + Array(before[(i + 1)...])
                XCTAssertEqual(checks(MarkdownParser.parse(toggled)), want, "\(name): toggling task \(i)")
            }
        }
    }

    func testTaskLinesFollowTheAST() throws {
        let src = try String(contentsOf: Self.specDir.appendingPathComponent("fixtures/09-task-index.md"), encoding: .utf8)
        let lines = src.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(MarkdownParser.taskLines(src).map { lines[$0] }, [
            "- [ ] first",
            "  - [x] child of first",
            "> - [ ] in a quote",
            "> - [x] also in the quote",
            "1. [ ] ordered",
            "   > - [ ] in a quote inside an item",
            "- [ ] last",
        ])
        XCTAssertEqual(MarkdownParser.taskLines("---\nt: 1\n---\n- [ ] a\n- [x] b"), [3, 4])
        XCTAssertEqual(Tasks.toggleByIndex("- [ ] a", index: 1), "- [ ] a")
    }

    func testDueAndRepeatDescriptions() {
        let today = Tasks.Due(year: 2026, month: 11, day: 14)
        let tomorrow = Tasks.Due(year: 2026, month: 11, day: 15, hour: 9, minute: 0)
        let zh = ZhStrings()
        let en = EnStrings()

        XCTAssertEqual(zh.describeDue(today, today: today), "今天")
        XCTAssertEqual(zh.describeDue(tomorrow, today: today), "明天 09:00")
        XCTAssertEqual(en.describeDue(today, today: today), "Today")
        XCTAssertEqual(en.describeDue(tomorrow, today: today), "Tomorrow 09:00")

        let monthly = Tasks.parseRepeat("every month")!
        let twoWeeks = Tasks.parseRepeat("every 2 weeks")!
        XCTAssertEqual(zh.describeRepeat(monthly), "每月")
        XCTAssertEqual(zh.describeRepeat(twoWeeks), "每 2 周")
        XCTAssertEqual(en.describeRepeat(monthly), "Every month")
        XCTAssertEqual(en.describeRepeat(twoWeeks), "Every 2 weeks")
    }

    // MARK: - Native HTML Export

    func testMarkdownHTMLRenderer() {
        let md = """
        # Hello

        **Bold** and ==mark== and [bad](javascript:alert(1)).

        ```ivy-query
        from: #work
        ```
        """
        let html = MarkdownHTMLRenderer.render(markdown: md, options: .init(strings: EnStrings()))
        XCTAssertTrue(html.contains("<h1 id=\"hello\">Hello</h1>"))
        XCTAssertTrue(html.contains("<strong>Bold</strong>"))
        XCTAssertTrue(html.contains("<mark>mark</mark>"))
        XCTAssertFalse(html.contains("javascript:"))
        XCTAssertTrue(html.contains("Note query: open it in ivyNote to see its results."))
    }

    // MARK: - JSON Deep Diff Helper

    private struct JSONDiff {
        let path: String
        let actual: String
        let expected: String
    }

    private func firstJSONDifference(actual: Any, expected: Any, path: String) -> JSONDiff? {
        let displayPath = path.isEmpty ? "<root>" : path

        // NSNull
        if actual is NSNull && expected is NSNull { return nil }
        if actual is NSNull || expected is NSNull {
            return JSONDiff(path: displayPath, actual: describe(actual), expected: describe(expected))
        }

        // Bool vs Number (NSNumber wraps both in Obj-C JSONSerialization)
        if let aNum = actual as? NSNumber, let eNum = expected as? NSNumber {
            let aIsBool = CFGetTypeID(aNum) == CFBooleanGetTypeID()
            let eIsBool = CFGetTypeID(eNum) == CFBooleanGetTypeID()
            if aIsBool != eIsBool || aNum != eNum {
                return JSONDiff(path: displayPath, actual: describe(actual), expected: describe(expected))
            }
            return nil
        }

        if let aStr = actual as? String, let eStr = expected as? String {
            if aStr != eStr {
                return JSONDiff(path: displayPath, actual: describe(actual), expected: describe(expected))
            }
            return nil
        }

        if let aArr = actual as? [Any], let eArr = expected as? [Any] {
            let count = min(aArr.count, eArr.count)
            for i in 0..<count {
                if let diff = firstJSONDifference(actual: aArr[i], expected: eArr[i], path: "\(path)[\(i)]") {
                    return diff
                }
            }
            if aArr.count != eArr.count {
                return JSONDiff(
                    path: "\(displayPath).count",
                    actual: "\(aArr.count)",
                    expected: "\(eArr.count)"
                )
            }
            return nil
        }

        if let aDict = actual as? [String: Any], let eDict = expected as? [String: Any] {
            let allKeys = Set(aDict.keys).union(eDict.keys).sorted()
            for key in allKeys {
                let childPath = path.isEmpty ? key : "\(path).\(key)"
                switch (aDict[key], eDict[key]) {
                case (nil, let e?):
                    return JSONDiff(path: childPath, actual: "<missing>", expected: describe(e))
                case (let a?, nil):
                    return JSONDiff(path: childPath, actual: describe(a), expected: "<missing>")
                case (let a?, let e?):
                    if let diff = firstJSONDifference(actual: a, expected: e, path: childPath) {
                        return diff
                    }
                case (nil, nil):
                    break
                }
            }
            return nil
        }

        return JSONDiff(path: displayPath, actual: describe(actual), expected: describe(expected))
    }

    private func describe(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        if let s = value as? String { return "\(s.debugDescription)" }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return String(describing: value)
    }
}
