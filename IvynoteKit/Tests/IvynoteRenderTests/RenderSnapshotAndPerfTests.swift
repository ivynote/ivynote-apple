import Foundation
import IvynoteKit
import IvynoteRender
import XCTest

#if os(macOS)
import AppKit

@MainActor
final class RenderSnapshotAndPerfTests: XCTestCase {
    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var fixturesDir: URL {
        repoRoot.appendingPathComponent("spec/render/fixtures", isDirectory: true)
    }

    private static var appleSnapshotsDir: URL {
        repoRoot.appendingPathComponent("spec/render/apple", isDirectory: true)
    }

    func testRenderAllFixturesToPNG() throws {
        let writeSnapshots = ProcessInfo.processInfo.environment["IVY_WRITE_SNAPSHOTS"] == "1"
        if writeSnapshots {
            try FileManager.default.createDirectory(at: Self.appleSnapshotsDir, withIntermediateDirectories: true)
        }

        let files = try FileManager.default.contentsOfDirectory(at: Self.fixturesDir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(files.isEmpty)

        // Match the reference capture date (2026-12-14) so due chip labels match the reference screenshots.
        let fixedToday = Tasks.Due(year: 2026, month: 12, day: 14)

        for mdURL in files {
            let name = mdURL.deletingPathExtension().lastPathComponent
            let markdown = try String(contentsOf: mdURL, encoding: .utf8)
            for theme in [RenderTheme.light, .dark] {
                guard let png = RenderSnapshotter.renderPNG(
                    markdown: markdown,
                    theme: theme,
                    strings: ZhStrings(),
                    today: fixedToday
                ) else {
                    XCTFail("Failed to render \(name).\(theme.rawValue)")
                    continue
                }
                XCTAssertGreaterThan(png.count, 500, "PNG unexpectedly small for \(name).\(theme.rawValue)")

                if let rep = NSBitmapImageRep(data: png) {
                    XCTAssertEqual(rep.pixelsWide, 1552, "Expected 776pt @2x = 1552px width for \(name)")
                    XCTAssertGreaterThan(rep.pixelsHigh, 100)
                }

                if writeSnapshots {
                    let outURL = Self.appleSnapshotsDir.appendingPathComponent("\(name).\(theme.rawValue).png")
                    try png.write(to: outURL, options: .atomic)
                }
            }
        }
    }

    func testImageFittedSizeNeverScalesUp() {
        // Smaller than container: keep natural size
        let small = IvyImageAttachment.fittedSize(natural: CGSize(width: 480, height: 240), maxWidth: 680, maxHeight: 560)
        XCTAssertEqual(small, CGSize(width: 480, height: 240))

        // Wider than container: scale down to fit width
        let wide = IvyImageAttachment.fittedSize(natural: CGSize(width: 1360, height: 680), maxWidth: 680, maxHeight: 560)
        XCTAssertEqual(wide, CGSize(width: 680, height: 340))

        // Taller than maxHeight: scale down to fit height
        let tall = IvyImageAttachment.fittedSize(natural: CGSize(width: 600, height: 1200), maxWidth: 680, maxHeight: 420)
        XCTAssertEqual(tall, CGSize(width: 210, height: 420))
    }

    func testPlainTextExtractionStripsSpacersAndKeepsPills() {
        let md = "Use `code` and [spec](ivy://res/file000001) with ==mark==."
        let doc = MarkdownParser.parse(md)
        let built = AttributedDocumentBuilder.build(doc: doc, config: RenderConfiguration())
        let plain = RenderPlainTextExtractor.plainText(from: built.attributedString)
        XCTAssertEqual(plain, "Use code and 📎 spec with mark.")
    }

    func testTenThousandLinePerformance() {
        var lines: [String] = []
        lines.reserveCapacity(10_000)
        for i in 1...1_000 {
            lines.append("## Section \(i)")
            lines.append("")
            lines.append("Paragraph \(i) with **bold**, *italic*, `inline code`, and [link](https://ivynote.app).")
            lines.append("")
            lines.append("- [ ] Task \(i) 📅 2026-12-20")
            lines.append("- [x] Done \(i) ✅ 2026-12-01")
            lines.append("> Quoted insight for section \(i).")
            lines.append("```swift")
            lines.append("let value\(i) = \(i)")
            lines.append("```")
        }
        let markdown = lines.joined(separator: "\n")
        XCTAssertEqual(lines.count, 10_000)

        let t0 = CFAbsoluteTimeGetCurrent()
        let doc = MarkdownParser.parse(markdown)
        let t1 = CFAbsoluteTimeGetCurrent()

        let config = RenderConfiguration(theme: .light, columnWidth: 680, interactiveTasks: true)
        let built = AttributedDocumentBuilder.build(doc: doc, config: config)
        let t2 = CFAbsoluteTimeGetCurrent()

        let tv = IvyMacTextView.makeTextKit2View()
        tv.textContainer?.size = CGSize(width: 680, height: CGFloat.greatestFiniteMagnitude)
        tv.textContentStorage?.performEditingTransaction {
            tv.textContentStorage?.attributedString = built.attributedString
        }
        // Lay out initial viewport (first 900pt) — TextKit 2 virtualizes the rest!
        if let tlm = tv.textLayoutManager {
            var y: CGFloat = 0
            tlm.enumerateTextLayoutFragments(from: tlm.documentRange.location, options: [.ensuresLayout]) { frag in
                y = frag.layoutFragmentFrame.maxY
                return y < 900
            }
        }
        let t3 = CFAbsoluteTimeGetCurrent()

        // Theme switch re-attribute without re-parsing
        let darkConfig = RenderConfiguration(theme: .dark, columnWidth: 680, interactiveTasks: true)
        _ = AttributedDocumentBuilder.build(doc: doc, config: darkConfig)
        let t4 = CFAbsoluteTimeGetCurrent()

        let parseMs = (t1 - t0) * 1000
        let buildMs = (t2 - t1) * 1000
        let viewportMs = (t3 - t2) * 1000
        let themeSwitchMs = (t4 - t3) * 1000
        print(String(
            format: "[Perf 10k lines] parse=%.1fms build=%.1fms viewportLayout=%.1fms themeSwitch=%.1fms",
            parseMs, buildMs, viewportMs, themeSwitchMs
        ))

        // Generous upper bounds for debug builds in CI
        XCTAssertLessThan(parseMs, 5_000)
        XCTAssertLessThan(buildMs, 5_000)
        XCTAssertLessThan(viewportMs, 1_000)
    }
}
#endif
