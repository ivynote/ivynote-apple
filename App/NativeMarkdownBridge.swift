import IvynoteKit
import IvynoteRender
import QuickLook
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Thin app-level bridge connecting `IvynoteRender.NativeMarkdownView` to the
/// app's `SyncEngine`, authenticated `MediaLoader`, link navigation, Quick Look
/// attachment previews, and localized `Strings`.
struct NoteMarkdownReader: View {
    @Environment(SyncEngine.self) private var engine
    @Environment(Library.self) private var library
    @Environment(EditorHost.self) private var editor: EditorHost?
    @Environment(\.openURL) private var openURL

    let markdown: String
    var variant: RenderVariant = .standard
    var interactiveTasks: Bool = false
    var scrollToHeadingSlug: String? = nil
    var onToggleTask: ((Int) -> Void)? = nil

    @AppStorage("ivy.fontSize") private var storedFontSize: Double = 0
    @State private var mediaLoader: MediaLoader?
    @State private var quickLookURL: URL?

    private var effectiveFontSize: Double? {
        if storedFontSize >= 13 && storedFontSize <= 22 {
            return storedFontSize
        }
        return nil
    }

    var body: some View {
        let loader = mediaLoader ?? MediaLoader(api: library.api, engine: engine)
        NativeMarkdownView(
            markdown: markdown,
            variant: variant,
            baseFontSize: effectiveFontSize,
            interactiveTasks: interactiveTasks,
            maxColumnWidth: 680,
            horizontalPadding: horizontalPad,
            verticalPadding: verticalPad,
            strings: L,
            callbacks: makeCallbacks(loader: loader),
            scrollToHeadingSlug: scrollToHeadingSlug
        )
        .onAppear {
            if mediaLoader == nil {
                mediaLoader = MediaLoader(api: library.api, engine: engine)
            }
        }
        .quickLookPreview($quickLookURL)
    }

    private var horizontalPad: CGFloat {
        #if os(iOS)
        return 20
        #else
        return 32
        #endif
    }

    private var verticalPad: CGFloat {
        #if os(iOS)
        return 20
        #else
        return 28
        #endif
    }

    private func makeCallbacks(loader: MediaLoader) -> RenderCallbacks {
        let notesSnapshot = engine.liveNotes
        let attachmentsSnapshot = engine.attachments
        let uploadsSnapshot = engine.uploads
        let openNote = editor?.onOpenNote

        return RenderCallbacks(
            resolveWikiTitle: { title in
                let key = Links.normalizeTitle(title)
                guard !key.isEmpty else { return nil }
                return notesSnapshot
                    .filter { Links.normalizeTitle($0.title) == key }
                    .max { a, b in a.updatedAt != b.updatedAt ? a.updatedAt < b.updatedAt : a.id > b.id }?
                    .id
            },
            resourceKind: { id in
                attachmentsSnapshot[id]?.kind ?? uploadsSnapshot[id]?.kind
            },
            loadImage: { src, resID in
                if let resID {
                    return await loader.image(resID, thumb: false)
                }
                guard let url = URL(string: src), url.scheme?.lowercased() == "https" else {
                    return nil
                }
                guard let (data, _) = try? await URLSession.shared.data(from: url) else {
                    return nil
                }
                return PlatformImage(data: data)
            },
            onOpenURL: { url in
                openURL(url)
            },
            onOpenNote: { id, _ in
                openNote?(id, "")
            },
            onOpenWiki: { target, noteID, _ in
                openNote?(noteID ?? "", target)
            },
            onOpenResource: { id, name in
                let resolvedName = name.isEmpty ? (attachmentsSnapshot[id]?.name ?? id) : name
                Task {
                    if let fileURL = try? await loader.file(id, name: resolvedName) {
                        #if os(macOS)
                        NSWorkspace.shared.open(fileURL)
                        #else
                        quickLookURL = fileURL
                        #endif
                    }
                }
            },
            onToggleTask: onToggleTask
        )
    }
}

#if DEBUG
/// Debug-only standalone fixture viewer invoked via `-ivyRenderFixture <path>`
/// (and optional `-ivyRenderTheme dark|light`) for capturing iOS Simulator snapshots.
struct DebugRenderFixtureView: View {
    let markdown: String
    let theme: RenderTheme

    var body: some View {
        NativeMarkdownView(
            markdown: markdown,
            variant: .standard,
            interactiveTasks: true,
            maxColumnWidth: 680,
            horizontalPadding: 20,
            verticalPadding: 20,
            strings: ZhStrings(),
            today: Tasks.Due(year: 2026, month: 12, day: 14),
            callbacks: Self.fixtureCallbacks()
        )
        .preferredColorScheme(theme == .dark ? .dark : .light)
        .ignoresSafeArea(edges: .bottom)
    }

    private static func fixtureCallbacks() -> RenderCallbacks {
        let sample = makeSampleImage()
        return RenderCallbacks(
            resolveWikiTitle: { title in
                (title == "附件存储方案" || title == "Wiki") ? "note00001" : nil
            },
            resourceKind: { id in
                id.hasPrefix("file") ? "file" : "image"
            },
            cachedImage: { src, resID in
                (resID != nil || src == "https://example.com/a.png") ? sample : nil
            }
        )
    }

    private static func makeSampleImage() -> PlatformImage {
        let size = CGSize(width: 480, height: 240)
        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2.0
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor(red: 0x9e / 255.0, green: 0xc9 / 255.0, blue: 0xb0 / 255.0, alpha: 1).setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            UIColor(red: 0x28 / 255.0, green: 0x7a / 255.0, blue: 0x52 / 255.0, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 60, y: 60, width: 120, height: 120)).fill()
        }
        #else
        return RenderSnapshotter.makeReferenceSampleImage()
        #endif
    }
}
#endif
