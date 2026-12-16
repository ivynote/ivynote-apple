import Foundation
import IvynoteKit
import SwiftUI

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

// MARK: - SwiftUI Entry Point

/// Native TextKit 2 Markdown view shared across reading mode, history previews,
/// and future extensions (widgets, Quick Look). Uses zero WKWebView.
public struct NativeMarkdownView: View {
    public var markdown: String
    public var variant: RenderVariant
    public var baseFontSize: Double?
    public var interactiveTasks: Bool
    public var maxColumnWidth: CGFloat
    public var horizontalPadding: CGFloat
    public var verticalPadding: CGFloat
    public var strings: any Strings
    public var today: Tasks.Due
    public var callbacks: RenderCallbacks
    /// Optional heading slug to scroll to when changed (e.g. outline jump or `#fragment`).
    public var scrollToHeadingSlug: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var parsedSource: String = ""
    @State private var parsedDoc: RenderDoc = RenderDoc(children: [])
    @State private var parseTask: Task<Void, Never>?

    /// Threshold above which parsing moves off the main actor.
    private static let asyncParseCharThreshold = 12_000

    public init(
        markdown: String,
        variant: RenderVariant = .standard,
        baseFontSize: Double? = nil,
        interactiveTasks: Bool = false,
        maxColumnWidth: CGFloat = 680,
        horizontalPadding: CGFloat = 24,
        verticalPadding: CGFloat = 24,
        strings: any Strings = L10n.s,
        today: Tasks.Due = Tasks.Due(date: Date()),
        callbacks: RenderCallbacks = RenderCallbacks(),
        scrollToHeadingSlug: String? = nil
    ) {
        self.markdown = markdown
        self.variant = variant
        self.baseFontSize = baseFontSize
        self.interactiveTasks = interactiveTasks
        self.maxColumnWidth = maxColumnWidth
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.strings = strings
        self.today = today
        self.callbacks = callbacks
        self.scrollToHeadingSlug = scrollToHeadingSlug
    }

    private var theme: RenderTheme {
        colorScheme == .dark ? .dark : .light
    }

    public var body: some View {
        let effectiveDoc = resolvedDocForRender()
        let surfaceColor = RenderTokens.palette(for: theme).surface.platformColor

        NativeMarkdownPlatformView(
            doc: effectiveDoc,
            theme: theme,
            variant: variant,
            baseFontSize: baseFontSize,
            interactiveTasks: interactiveTasks,
            maxColumnWidth: maxColumnWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            strings: strings,
            today: today,
            callbacks: callbacks,
            scrollToHeadingSlug: scrollToHeadingSlug
        )
        .background(Color(surfaceColor))
        .onAppear {
            syncParseIfNeeded(markdown)
        }
        .onChange(of: markdown) { _, newValue in
            syncParseIfNeeded(newValue)
        }
    }

    private func resolvedDocForRender() -> RenderDoc {
        if parsedSource == markdown {
            return parsedDoc
        }
        if markdown.count < Self.asyncParseCharThreshold {
            return MarkdownParser.parse(markdown)
        }
        return parsedDoc
    }

    private func syncParseIfNeeded(_ source: String) {
        guard source != parsedSource else { return }
        parseTask?.cancel()
        if source.count < Self.asyncParseCharThreshold {
            parsedDoc = MarkdownParser.parse(source)
            parsedSource = source
            return
        }
        parseTask = Task {
            let doc = await Task.detached(priority: .userInitiated) {
                MarkdownParser.parse(source)
            }.value
            guard !Task.isCancelled else { return }
            parsedDoc = doc
            parsedSource = source
        }
    }
}

// MARK: - Platform Representable

#if os(macOS)
private struct NativeMarkdownPlatformView: NSViewRepresentable {
    let doc: RenderDoc
    let theme: RenderTheme
    let variant: RenderVariant
    let baseFontSize: Double?
    let interactiveTasks: Bool
    let maxColumnWidth: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let strings: any Strings
    let today: Tasks.Due
    let callbacks: RenderCallbacks
    let scrollToHeadingSlug: String?

    func makeCoordinator() -> IvyMacMarkdownCoordinator {
        IvyMacMarkdownCoordinator()
    }

    func makeNSView(context: Context) -> IvyMacMarkdownScrollView {
        let scroll = IvyMacMarkdownScrollView()
        context.coordinator.attach(to: scroll)
        updateNSView(scroll, context: context)
        return scroll
    }

    func updateNSView(_ scroll: IvyMacMarkdownScrollView, context: Context) {
        context.coordinator.update(
            scrollView: scroll,
            doc: doc,
            theme: theme,
            variant: variant,
            baseFontSize: baseFontSize,
            interactiveTasks: interactiveTasks,
            maxColumnWidth: maxColumnWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            strings: strings,
            today: today,
            callbacks: callbacks,
            scrollToHeadingSlug: scrollToHeadingSlug
        )
    }
}

/// TextKit 2 NSTextView subclass with clean copy, interactive task checkboxes,
/// link/file-card clicking, hover underlines, retryable images, and VoiceOver heading rotors.
@MainActor
public final class IvyMacTextView: NSTextView {
    public let layoutDelegate = IvyTextLayoutManagerDelegate()
    public var callbacks = RenderCallbacks()
    public var builtDocument: BuiltRenderDocument?
    public var onRetryImage: ((IvyImageAttachment) -> Void)?
    public var onScrollToSlug: ((String) -> Void)?
    public var onOptimisticTaskToggle: ((Int) -> Void)?

    private var trackingArea: NSTrackingArea?

    public static func makeTextKit2View() -> IvyMacTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 680, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container

        let tv = IvyMacTextView(frame: CGRect(x: 0, y: 0, width: 680, height: 400), textContainer: container)
        layoutManager.delegate = tv.layoutDelegate
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.allowsUndo = false
        tv.drawsBackground = true
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.textContainerInset = .zero
        return tv
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func containerPoint(from event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x - textContainerOrigin.x, y: local.y - textContainerOrigin.y)
    }

    public override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let pt = containerPoint(from: event)

        if hitTestCheckbox(at: pt) != nil {
            clearHover()
            NSCursor.pointingHand.set()
            return
        }
        if let (range, link) = hitTestLink(at: pt), link.action != .none {
            setHoveredRange(range)
            NSCursor.pointingHand.set()
            return
        }
        if let pill = hitTestPill(at: pt), let action = pill.action, action != .none {
            clearHover()
            NSCursor.pointingHand.set()
            return
        }
        if let img = hitTestImage(at: pt), case .failed = img.loadState {
            clearHover()
            NSCursor.pointingHand.set()
            return
        }
        clearHover()
        NSCursor.iBeam.set()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        clearHover()
    }

    public override func mouseDown(with event: NSEvent) {
        let pt = containerPoint(from: event)
        if let index = hitTestCheckbox(at: pt) {
            onOptimisticTaskToggle?(index)
            callbacks.onToggleTask?(index)
            return
        }
        if let pill = hitTestPill(at: pt), let action = pill.action, action != .none {
            dispatchAction(action)
            return
        }
        if let img = hitTestImage(at: pt), case .failed = img.loadState {
            onRetryImage?(img)
            return
        }
        if let action = hitTestTableLink(at: pt) {
            dispatchAction(action)
            return
        }
        if event.clickCount == 1, let (_, link) = hitTestLink(at: pt), link.action != .none {
            dispatchAction(link.action)
            return
        }
        super.mouseDown(with: event)
    }

    private func dispatchAction(_ action: IvyLinkDecoration.Action) {
        switch action {
        case .url(let url):
            if let handler = callbacks.onOpenURL {
                handler(url)
            } else {
                NSWorkspace.shared.open(url)
            }
        case .note(let id, let heading):
            callbacks.onOpenNote?(id, heading)
        case .wiki(let target, let noteID, let heading):
            callbacks.onOpenWiki?(target, noteID, heading)
        case .resource(let id, let name):
            callbacks.onOpenResource?(id, name)
        case .fragment(let slug):
            onScrollToSlug?(slug)
        case .none:
            break
        }
    }

    private func setHoveredRange(_ range: NSRange) {
        guard layoutDelegate.hoveredLinkRange != range else { return }
        layoutDelegate.hoveredLinkRange = range
        needsDisplay = true
    }

    private func clearHover() {
        guard layoutDelegate.hoveredLinkRange != nil else { return }
        layoutDelegate.hoveredLinkRange = nil
        needsDisplay = true
    }

    private func hitTestCheckbox(at containerPt: CGPoint) -> Int? {
        guard let tlm = textLayoutManager,
              let frag = tlm.textLayoutFragment(for: containerPt) as? IvyTextLayoutFragment,
              let info = frag.taskCheckboxHitInfo else {
            return nil
        }
        guard let attr = (frag.textElement as? NSTextParagraph)?.attributedString,
              attr.length > 0,
              let deco = attr.attribute(.ivyListMarkerDecoration, at: 0, effectiveRange: nil) as? IvyListMarkerDecoration,
              deco.interactive else {
            return nil
        }
        let localPt = CGPoint(x: containerPt.x - frag.layoutFragmentFrame.minX, y: containerPt.y - frag.layoutFragmentFrame.minY)
        return info.rectInFragment.insetBy(dx: -4, dy: -4).contains(localPt) ? info.index : nil
    }

    private func characterIndex(at containerPt: CGPoint) -> Int? {
        guard let tlm = textLayoutManager,
              let tcm = tlm.textContentManager,
              let frag = tlm.textLayoutFragment(for: containerPt),
              let elemRange = frag.textElement?.elementRange else {
            return nil
        }
        let localPt = CGPoint(x: containerPt.x - frag.layoutFragmentFrame.minX, y: containerPt.y - frag.layoutFragmentFrame.minY)
        for line in frag.textLineFragments where line.typographicBounds.contains(localPt) {
            let localIdx = line.characterIndex(for: localPt)
            let base = tcm.offset(from: tcm.documentRange.location, to: elemRange.location)
            let docIdx = base + localIdx
            if docIdx >= 0, docIdx < (textStorage?.length ?? 0) {
                return docIdx
            }
        }
        return nil
    }

    private func hitTestLink(at containerPt: CGPoint) -> (NSRange, IvyLinkDecoration)? {
        guard let idx = characterIndex(at: containerPt), let storage = textStorage, idx < storage.length else { return nil }
        var effective = NSRange()
        if let link = storage.attribute(.ivyLinkDecoration, at: idx, effectiveRange: &effective) as? IvyLinkDecoration {
            return (effective, link)
        }
        return nil
    }

    private func hitTestPill(at containerPt: CGPoint) -> IvyPillAttachment? {
        guard let idx = characterIndex(at: containerPt), let storage = textStorage, idx < storage.length else { return nil }
        return storage.attribute(.attachment, at: idx, effectiveRange: nil) as? IvyPillAttachment
    }

    private func hitTestImage(at containerPt: CGPoint) -> IvyImageAttachment? {
        guard let idx = characterIndex(at: containerPt), let storage = textStorage, idx < storage.length else { return nil }
        return storage.attribute(.attachment, at: idx, effectiveRange: nil) as? IvyImageAttachment
    }

    private func hitTestTableLink(at containerPt: CGPoint) -> IvyLinkDecoration.Action? {
        guard let tlm = textLayoutManager,
              let frag = tlm.textLayoutFragment(for: containerPt),
              let attr = (frag.textElement as? NSTextParagraph)?.attributedString,
              attr.length > 0,
              let table = attr.attribute(.attachment, at: 0, effectiveRange: nil) as? IvyTableAttachment,
              let firstLine = frag.textLineFragments.first else {
            return nil
        }
        let tableOrigin = CGPoint(
            x: frag.layoutFragmentFrame.minX + firstLine.typographicBounds.minX,
            y: frag.layoutFragmentFrame.minY + firstLine.typographicBounds.minY
        )
        let localPt = CGPoint(x: containerPt.x - tableOrigin.x, y: containerPt.y - tableOrigin.y)
        for (rect, action) in table.linkHitRects where rect.contains(localPt) {
            return action
        }
        return nil
    }

    public override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let storage = textStorage else { return super.writeSelection(to: pboard, types: types) }
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= storage.length else {
            return super.writeSelection(to: pboard, types: types)
        }
        let sub = storage.attributedSubstring(from: range)
        let clean = RenderPlainTextExtractor.plainText(from: sub)
        pboard.clearContents()
        pboard.setString(clean, forType: .string)
        return true
    }

    public override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        var rotors = super.accessibilityCustomRotors()
        if let headings = builtDocument?.headings, !headings.isEmpty {
            let rotor = NSAccessibilityCustomRotor(rotorType: .heading, itemSearchDelegate: self)
            rotors.append(rotor)
        }
        return rotors
    }
}

extension IvyMacTextView: @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    public func rotor(
        _ rotor: NSAccessibilityCustomRotor,
        resultFor searchParameters: NSAccessibilityCustomRotor.SearchParameters
    ) -> NSAccessibilityCustomRotor.ItemResult? {
        guard let headings = builtDocument?.headings, !headings.isEmpty else { return nil }
        let currentLoc = searchParameters.currentItem?.targetRange.location ?? (searchParameters.searchDirection == .next ? -1 : Int.max)
        let match: BuiltRenderDocument.HeadingAnchor?
        if searchParameters.searchDirection == .next {
            match = headings.first { $0.range.location > currentLoc }
        } else {
            match = headings.last { $0.range.location < currentLoc }
        }
        guard let match else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: self)
        result.targetRange = match.range
        result.customLabel = match.title
        return result
    }
}

@MainActor
final class IvyMacMarkdownScrollView: NSScrollView {
    let textView: IvyMacTextView
    var onWidthChanged: ((CGFloat) -> Void)?
    private var lastWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        self.textView = IvyMacTextView.makeTextKit2View()
        super.init(frame: frameRect)
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        drawsBackground = true
        borderType = .noBorder
        documentView = textView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let w = contentView.bounds.width
        if abs(w - lastWidth) >= 2.0, w > 40 {
            lastWidth = w
            onWidthChanged?(w)
        }
    }
}

@MainActor
final class IvyMacMarkdownCoordinator {
    private struct RenderSignature: Equatable {
        let doc: RenderDoc
        let theme: RenderTheme
        let variant: RenderVariant
        let baseFontSize: Double?
        let interactiveTasks: Bool
        let columnWidthBucket: Int
        let localeID: String
        let todayText: String
    }

    private weak var scrollView: IvyMacMarkdownScrollView?
    private var lastSignature: RenderSignature?
    private var lastSlug: String?
    private var imageTasks: [Task<Void, Never>] = []
    private var currentDoc: RenderDoc?
    private var currentTheme: RenderTheme = .light
    private var currentVariant: RenderVariant = .standard
    private var currentBaseFontSize: Double?
    private var currentInteractiveTasks = false
    private var currentMaxColumnWidth: CGFloat = 680
    private var currentHorizontalPadding: CGFloat = 24
    private var currentVerticalPadding: CGFloat = 24
    private var currentStrings: any Strings = L10n.s
    private var currentToday: Tasks.Due = Tasks.Due(date: Date())
    private var currentCallbacks = RenderCallbacks()

    func attach(to scrollView: IvyMacMarkdownScrollView) {
        self.scrollView = scrollView
        scrollView.onWidthChanged = { [weak self] _ in
            self?.rebuildLayout()
        }
        scrollView.textView.onRetryImage = { [weak self] attachment in
            self?.loadImage(attachment)
        }
        scrollView.textView.onScrollToSlug = { [weak self] slug in
            self?.scrollToSlug(slug)
        }
        scrollView.textView.onOptimisticTaskToggle = { [weak self] idx in
            self?.optimisticallyToggleTask(index: idx)
        }
    }

    func update(
        scrollView: IvyMacMarkdownScrollView,
        doc: RenderDoc,
        theme: RenderTheme,
        variant: RenderVariant,
        baseFontSize: Double?,
        interactiveTasks: Bool,
        maxColumnWidth: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        strings: any Strings,
        today: Tasks.Due,
        callbacks: RenderCallbacks,
        scrollToHeadingSlug: String?
    ) {
        self.scrollView = scrollView
        self.currentDoc = doc
        self.currentTheme = theme
        self.currentVariant = variant
        self.currentBaseFontSize = baseFontSize
        self.currentInteractiveTasks = interactiveTasks
        self.currentMaxColumnWidth = maxColumnWidth
        self.currentHorizontalPadding = horizontalPadding
        self.currentVerticalPadding = verticalPadding
        self.currentStrings = strings
        self.currentToday = today
        self.currentCallbacks = callbacks
        scrollView.textView.callbacks = callbacks

        rebuildLayout()

        if let slug = scrollToHeadingSlug, slug != lastSlug {
            lastSlug = slug
            scrollToSlug(slug)
        }
    }

    private func rebuildLayout() {
        guard let scrollView, let doc = currentDoc else { return }
        let tv = scrollView.textView
        let viewportW = scrollView.contentView.bounds.width > 40 ? scrollView.contentView.bounds.width : (currentMaxColumnWidth + currentHorizontalPadding * 2)
        let viewportH = scrollView.contentView.bounds.height > 100 ? scrollView.contentView.bounds.height : 800
        let columnW = max(160, min(currentMaxColumnWidth, viewportW - currentHorizontalPadding * 2))
        let sideInset = max(currentHorizontalPadding, floor((viewportW - columnW) / 2))

        let sig = RenderSignature(
            doc: doc,
            theme: currentTheme,
            variant: currentVariant,
            baseFontSize: currentBaseFontSize,
            interactiveTasks: currentInteractiveTasks,
            columnWidthBucket: Int(columnW.rounded()),
            localeID: currentStrings.locale.identifier,
            todayText: currentToday.dateText
        )

        // Update container geometry & surface colors even if doc signature matches
        let surface = RenderTokens.palette(for: currentTheme).surface.platformColor
        scrollView.backgroundColor = surface
        tv.backgroundColor = surface
        tv.selectedTextAttributes = [
            .backgroundColor: RenderTokens.prose.selection.resolve(in: RenderTokens.palette(for: currentTheme)).platformColor,
        ]
        tv.textContainerInset = NSSize(width: sideInset, height: currentVerticalPadding)
        tv.textContainer?.size = CGSize(width: columnW, height: CGFloat.greatestFiniteMagnitude)
        tv.frame.size.width = viewportW

        guard sig != lastSignature else { return }
        lastSignature = sig

        // Preserve scroll position across content updates (zero flicker)
        let savedOrigin = scrollView.contentView.bounds.origin

        let config = RenderConfiguration(
            theme: currentTheme,
            variant: currentVariant,
            baseFontSize: currentBaseFontSize,
            columnWidth: Double(columnW),
            viewportHeight: Double(viewportH),
            interactiveTasks: currentInteractiveTasks,
            strings: currentStrings,
            today: currentToday
        )
        let built = AttributedDocumentBuilder.build(doc: doc, config: config, callbacks: currentCallbacks)
        tv.builtDocument = built

        if let contentStorage = tv.textContentStorage {
            contentStorage.performEditingTransaction {
                contentStorage.attributedString = built.attributedString
            }
        } else {
            tv.textStorage?.setAttributedString(built.attributedString)
        }

        // Size textView height cleanly: eager full layout for normal notes,
        // viewport-virtualized layout for very large notes so 10k-line notes open without stutter.
        if let tlm = tv.textLayoutManager {
            if built.attributedString.length < 30_000 {
                tlm.ensureLayout(for: tlm.documentRange)
                let usageH = tlm.usageBoundsForTextContainer.height
                let minH = scrollView.contentView.bounds.height
                tv.frame = CGRect(x: 0, y: 0, width: viewportW, height: max(minH, ceil(usageH) + currentVerticalPadding * 2))
            } else {
                tlm.textViewportLayoutController.layoutViewport()
                let usageH = tlm.usageBoundsForTextContainer.height
                let minH = scrollView.contentView.bounds.height
                tv.frame = CGRect(x: 0, y: 0, width: viewportW, height: max(minH, ceil(usageH) + currentVerticalPadding * 2))
            }
        }

        let maxY = max(0, tv.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: min(savedOrigin.y, maxY)))
        scrollView.reflectScrolledClipView(scrollView.contentView)

        startImageLoads(built.images)
    }

    private func startImageLoads(_ images: [IvyImageAttachment]) {
        for task in imageTasks { task.cancel() }
        imageTasks.removeAll(keepingCapacity: true)
        for img in images {
            if case .loading = img.loadState {
                loadImage(img)
            }
        }
    }

    private func loadImage(_ attachment: IvyImageAttachment) {
        let loader = currentCallbacks.loadImage
        let src = attachment.src
        let resID = attachment.resID
        attachment.updateState(.loading)
        invalidateAttachment(attachment)

        let task = Task { [weak self, weak attachment] in
            var loaded: RenderPlatformImage?
            if let loader {
                loaded = await loader(src, resID)
            } else if resID == nil, let url = URL(string: src), url.scheme?.lowercased() == "https" {
                if let (data, _) = try? await URLSession.shared.data(from: url) {
                    loaded = NSImage(data: data)
                }
            }
            guard !Task.isCancelled, let self, let attachment else { return }
            if let loaded {
                attachment.updateState(.loaded(loaded))
            } else {
                attachment.updateState(.failed)
            }
            self.invalidateAttachment(attachment)
        }
        imageTasks.append(task)
    }

    private func invalidateAttachment(_ attachment: IvyImageAttachment) {
        guard let scrollView else { return }
        let tv = scrollView.textView
        guard let tlm = tv.textLayoutManager,
              let tcm = tlm.textContentManager,
              attachment.documentRange.location != NSNotFound,
              let start = tcm.location(tcm.documentRange.location, offsetBy: attachment.documentRange.location),
              let end = tcm.location(start, offsetBy: attachment.documentRange.length),
              let textRange = NSTextRange(location: start, end: end) else {
            return
        }
        let savedOrigin = scrollView.contentView.bounds.origin
        tlm.invalidateLayout(for: textRange)
        tlm.ensureLayout(for: tlm.documentRange)
        let usageH = tlm.usageBoundsForTextContainer.height
        let minH = scrollView.contentView.bounds.height
        tv.frame.size.height = max(minH, ceil(usageH) + currentVerticalPadding * 2)
        tv.needsDisplay = true
        let maxY = max(0, tv.frame.height - scrollView.contentView.bounds.height)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: min(savedOrigin.y, maxY)))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func scrollToSlug(_ slug: String) {
        guard let scrollView,
              let headings = scrollView.textView.builtDocument?.headings,
              let match = headings.first(where: { $0.slug == slug }),
              let tlm = scrollView.textView.textLayoutManager,
              let tcm = tlm.textContentManager,
              let loc = tcm.location(tcm.documentRange.location, offsetBy: match.range.location) else {
            return
        }
        tlm.ensureLayout(for: NSTextRange(location: tcm.documentRange.location, end: loc) ?? tlm.documentRange)
        if let frag = tlm.textLayoutFragment(for: loc) {
            let y = max(0, frag.layoutFragmentFrame.minY + scrollView.textView.textContainerInset.height - 16)
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    private func optimisticallyToggleTask(index: Int) {
        guard let doc = currentDoc else { return }
        currentDoc = toggleTaskInDoc(doc, targetIndex: index)
        rebuildLayout()
    }
}

#elseif os(iOS)

private struct NativeMarkdownPlatformView: UIViewRepresentable {
    let doc: RenderDoc
    let theme: RenderTheme
    let variant: RenderVariant
    let baseFontSize: Double?
    let interactiveTasks: Bool
    let maxColumnWidth: CGFloat
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let strings: any Strings
    let today: Tasks.Due
    let callbacks: RenderCallbacks
    let scrollToHeadingSlug: String?

    func makeCoordinator() -> IvyIOSMarkdownCoordinator {
        IvyIOSMarkdownCoordinator()
    }

    func makeUIView(context: Context) -> IvyIOSTextView {
        let tv = IvyIOSTextView.makeTextKit2View()
        context.coordinator.attach(to: tv)
        updateUIView(tv, context: context)
        return tv
    }

    func updateUIView(_ tv: IvyIOSTextView, context: Context) {
        context.coordinator.update(
            textView: tv,
            doc: doc,
            theme: theme,
            variant: variant,
            baseFontSize: baseFontSize,
            interactiveTasks: interactiveTasks,
            maxColumnWidth: maxColumnWidth,
            horizontalPadding: horizontalPadding,
            verticalPadding: verticalPadding,
            strings: strings,
            today: today,
            callbacks: callbacks,
            scrollToHeadingSlug: scrollToHeadingSlug
        )
    }
}

/// TextKit 2 UITextView subclass with clean copy, interactive task checkboxes,
/// link/file-card tapping, retryable images, native Look Up / Translate / Writing Tools,
/// and VoiceOver heading rotors.
@MainActor
public final class IvyIOSTextView: UITextView {
    public let layoutDelegate = IvyTextLayoutManagerDelegate()
    public var callbacks = RenderCallbacks()
    public var builtDocument: BuiltRenderDocument?
    public var onRetryImage: ((IvyImageAttachment) -> Void)?
    public var onScrollToSlug: ((String) -> Void)?
    public var onOptimisticTaskToggle: ((Int) -> Void)?
    public var onBoundsWidthChanged: ((CGFloat) -> Void)?

    private var lastWidth: CGFloat = 0

    public static func makeTextKit2View() -> IvyIOSTextView {
        let contentStorage = NSTextContentStorage()
        let layoutManager = NSTextLayoutManager()
        contentStorage.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container

        let tv = IvyIOSTextView(frame: .zero, textContainer: container)
        layoutManager.delegate = tv.layoutDelegate
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.alwaysBounceVertical = true
        tv.dataDetectorTypes = []
        tv.backgroundColor = .clear
        tv.delaysContentTouches = false

        let tap = UITapGestureRecognizer(target: tv, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tv.addGestureRecognizer(tap)
        return tv
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if abs(bounds.width - lastWidth) >= 2.0, bounds.width > 40 {
            lastWidth = bounds.width
            onBoundsWidthChanged?(bounds.width)
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        let pt = gesture.location(in: self)
        let containerPt = CGPoint(x: pt.x - textContainerInset.left, y: pt.y - textContainerInset.top)

        if let index = hitTestCheckbox(at: containerPt) {
            onOptimisticTaskToggle?(index)
            callbacks.onToggleTask?(index)
            return
        }
        if let pill = hitTestPill(at: containerPt), let action = pill.action, action != .none {
            dispatchAction(action)
            return
        }
        if let img = hitTestImage(at: containerPt), case .failed = img.loadState {
            onRetryImage?(img)
            return
        }
        if let action = hitTestTableLink(at: containerPt) {
            dispatchAction(action)
            return
        }
        if let link = hitTestLink(at: containerPt), link.action != .none {
            dispatchAction(link.action)
            return
        }
    }

    private func dispatchAction(_ action: IvyLinkDecoration.Action) {
        switch action {
        case .url(let url):
            if let handler = callbacks.onOpenURL {
                handler(url)
            } else {
                UIApplication.shared.open(url)
            }
        case .note(let id, let heading):
            callbacks.onOpenNote?(id, heading)
        case .wiki(let target, let noteID, let heading):
            callbacks.onOpenWiki?(target, noteID, heading)
        case .resource(let id, let name):
            callbacks.onOpenResource?(id, name)
        case .fragment(let slug):
            onScrollToSlug?(slug)
        case .none:
            break
        }
    }

    private func hitTestCheckbox(at containerPt: CGPoint) -> Int? {
        guard let tlm = textLayoutManager,
              let frag = tlm.textLayoutFragment(for: containerPt) as? IvyTextLayoutFragment,
              let info = frag.taskCheckboxHitInfo else {
            return nil
        }
        guard let attr = (frag.textElement as? NSTextParagraph)?.attributedString,
              attr.length > 0,
              let deco = attr.attribute(.ivyListMarkerDecoration, at: 0, effectiveRange: nil) as? IvyListMarkerDecoration,
              deco.interactive else {
            return nil
        }
        let localPt = CGPoint(x: containerPt.x - frag.layoutFragmentFrame.minX, y: containerPt.y - frag.layoutFragmentFrame.minY)
        // Generous touch slop on iOS (44pt comfortable hit zone)
        return info.rectInFragment.insetBy(dx: -12, dy: -12).contains(localPt) ? info.index : nil
    }

    private func characterIndex(at containerPt: CGPoint) -> Int? {
        guard let tlm = textLayoutManager,
              let tcm = tlm.textContentManager,
              let frag = tlm.textLayoutFragment(for: containerPt),
              let elemRange = frag.textElement?.elementRange else {
            return nil
        }
        let localPt = CGPoint(x: containerPt.x - frag.layoutFragmentFrame.minX, y: containerPt.y - frag.layoutFragmentFrame.minY)
        for line in frag.textLineFragments where line.typographicBounds.contains(localPt) {
            let localIdx = line.characterIndex(for: localPt)
            let base = tcm.offset(from: tcm.documentRange.location, to: elemRange.location)
            let docIdx = base + localIdx
            if docIdx >= 0, docIdx < textStorage.length {
                return docIdx
            }
        }
        return nil
    }

    private func hitTestLink(at containerPt: CGPoint) -> IvyLinkDecoration? {
        guard let idx = characterIndex(at: containerPt), idx < textStorage.length else { return nil }
        return textStorage.attribute(.ivyLinkDecoration, at: idx, effectiveRange: nil) as? IvyLinkDecoration
    }

    private func hitTestPill(at containerPt: CGPoint) -> IvyPillAttachment? {
        guard let idx = characterIndex(at: containerPt), idx < textStorage.length else { return nil }
        return textStorage.attribute(.attachment, at: idx, effectiveRange: nil) as? IvyPillAttachment
    }

    private func hitTestImage(at containerPt: CGPoint) -> IvyImageAttachment? {
        guard let idx = characterIndex(at: containerPt), idx < textStorage.length else { return nil }
        return textStorage.attribute(.attachment, at: idx, effectiveRange: nil) as? IvyImageAttachment
    }

    private func hitTestTableLink(at containerPt: CGPoint) -> IvyLinkDecoration.Action? {
        guard let tlm = textLayoutManager,
              let frag = tlm.textLayoutFragment(for: containerPt),
              let attr = (frag.textElement as? NSTextParagraph)?.attributedString,
              attr.length > 0,
              let table = attr.attribute(.attachment, at: 0, effectiveRange: nil) as? IvyTableAttachment,
              let firstLine = frag.textLineFragments.first else {
            return nil
        }
        let tableOrigin = CGPoint(
            x: frag.layoutFragmentFrame.minX + firstLine.typographicBounds.minX,
            y: frag.layoutFragmentFrame.minY + firstLine.typographicBounds.minY
        )
        let localPt = CGPoint(x: containerPt.x - tableOrigin.x, y: containerPt.y - tableOrigin.y)
        for (rect, action) in table.linkHitRects where rect.contains(localPt) {
            return action
        }
        return nil
    }

    public override func copy(_ sender: Any?) {
        let range = selectedRange
        guard range.length > 0, NSMaxRange(range) <= textStorage.length else {
            super.copy(sender)
            return
        }
        let sub = textStorage.attributedSubstring(from: range)
        UIPasteboard.general.string = RenderPlainTextExtractor.plainText(from: sub)
    }
}

@MainActor
final class IvyIOSMarkdownCoordinator {
    private struct RenderSignature: Equatable {
        let doc: RenderDoc
        let theme: RenderTheme
        let variant: RenderVariant
        let baseFontSize: Double?
        let interactiveTasks: Bool
        let columnWidthBucket: Int
        let localeID: String
        let todayText: String
    }

    private weak var textView: IvyIOSTextView?
    private var lastSignature: RenderSignature?
    private var lastSlug: String?
    private var imageTasks: [Task<Void, Never>] = []
    private var currentDoc: RenderDoc?
    private var currentTheme: RenderTheme = .light
    private var currentVariant: RenderVariant = .standard
    private var currentBaseFontSize: Double?
    private var currentInteractiveTasks = false
    private var currentMaxColumnWidth: CGFloat = 680
    private var currentHorizontalPadding: CGFloat = 20
    private var currentVerticalPadding: CGFloat = 20
    private var currentStrings: any Strings = L10n.s
    private var currentToday: Tasks.Due = Tasks.Due(date: Date())
    private var currentCallbacks = RenderCallbacks()

    func attach(to tv: IvyIOSTextView) {
        self.textView = tv
        tv.onBoundsWidthChanged = { [weak self] _ in
            self?.rebuildLayout()
        }
        tv.onRetryImage = { [weak self] attachment in
            self?.loadImage(attachment)
        }
        tv.onScrollToSlug = { [weak self] slug in
            self?.scrollToSlug(slug)
        }
        tv.onOptimisticTaskToggle = { [weak self] idx in
            self?.optimisticallyToggleTask(index: idx)
        }
    }

    func update(
        textView: IvyIOSTextView,
        doc: RenderDoc,
        theme: RenderTheme,
        variant: RenderVariant,
        baseFontSize: Double?,
        interactiveTasks: Bool,
        maxColumnWidth: CGFloat,
        horizontalPadding: CGFloat,
        verticalPadding: CGFloat,
        strings: any Strings,
        today: Tasks.Due,
        callbacks: RenderCallbacks,
        scrollToHeadingSlug: String?
    ) {
        self.textView = textView
        self.currentDoc = doc
        self.currentTheme = theme
        self.currentVariant = variant
        self.currentBaseFontSize = baseFontSize
        self.currentInteractiveTasks = interactiveTasks
        self.currentMaxColumnWidth = maxColumnWidth
        self.currentHorizontalPadding = horizontalPadding
        self.currentVerticalPadding = verticalPadding
        self.currentStrings = strings
        self.currentToday = today
        self.currentCallbacks = callbacks
        textView.callbacks = callbacks

        rebuildLayout()

        if let slug = scrollToHeadingSlug, slug != lastSlug {
            lastSlug = slug
            scrollToSlug(slug)
        }
    }

    private func rebuildLayout() {
        guard let tv = textView, let doc = currentDoc else { return }
        let viewportW = tv.bounds.width > 40 ? tv.bounds.width : 390
        let viewportH = tv.bounds.height > 100 ? tv.bounds.height : 844
        let columnW = max(160, min(currentMaxColumnWidth, viewportW - currentHorizontalPadding * 2))
        let sideInset = max(currentHorizontalPadding, floor((viewportW - columnW) / 2))

        let sig = RenderSignature(
            doc: doc,
            theme: currentTheme,
            variant: currentVariant,
            baseFontSize: currentBaseFontSize,
            interactiveTasks: currentInteractiveTasks,
            columnWidthBucket: Int(columnW.rounded()),
            localeID: currentStrings.locale.identifier,
            todayText: currentToday.dateText
        )

        let palette = RenderTokens.palette(for: currentTheme)
        tv.backgroundColor = palette.surface.platformColor
        tv.tintColor = palette.ivy.platformColor
        tv.textContainerInset = UIEdgeInsets(top: currentVerticalPadding, left: sideInset, bottom: currentVerticalPadding, right: sideInset)

        guard sig != lastSignature else { return }
        lastSignature = sig

        let savedOffset = tv.contentOffset

        let config = RenderConfiguration(
            theme: currentTheme,
            variant: currentVariant,
            baseFontSize: currentBaseFontSize,
            columnWidth: Double(columnW),
            viewportHeight: Double(viewportH),
            interactiveTasks: currentInteractiveTasks,
            strings: currentStrings,
            today: currentToday
        )
        let built = AttributedDocumentBuilder.build(doc: doc, config: config, callbacks: currentCallbacks)
        tv.builtDocument = built

        if let contentStorage = tv.textLayoutManager?.textContentManager as? NSTextContentStorage {
            contentStorage.performEditingTransaction {
                contentStorage.attributedString = built.attributedString
            }
        } else {
            tv.attributedText = built.attributedString
        }

        tv.layoutIfNeeded()
        let maxY = max(-tv.adjustedContentInset.top, tv.contentSize.height - tv.bounds.height + tv.adjustedContentInset.bottom)
        let clampedY = min(max(-tv.adjustedContentInset.top, savedOffset.y), maxY)
        tv.setContentOffset(CGPoint(x: 0, y: clampedY), animated: false)

        startImageLoads(built.images)
    }

    private func startImageLoads(_ images: [IvyImageAttachment]) {
        for task in imageTasks { task.cancel() }
        imageTasks.removeAll(keepingCapacity: true)
        for img in images {
            if case .loading = img.loadState {
                loadImage(img)
            }
        }
    }

    private func loadImage(_ attachment: IvyImageAttachment) {
        let loader = currentCallbacks.loadImage
        let src = attachment.src
        let resID = attachment.resID
        attachment.updateState(.loading)
        invalidateAttachment(attachment)

        let task = Task { [weak self, weak attachment] in
            var loaded: RenderPlatformImage?
            if let loader {
                loaded = await loader(src, resID)
            } else if resID == nil, let url = URL(string: src), url.scheme?.lowercased() == "https" {
                if let (data, _) = try? await URLSession.shared.data(from: url) {
                    loaded = UIImage(data: data)
                }
            }
            guard !Task.isCancelled, let self, let attachment else { return }
            if let loaded {
                attachment.updateState(.loaded(loaded))
            } else {
                attachment.updateState(.failed)
            }
            self.invalidateAttachment(attachment)
        }
        imageTasks.append(task)
    }

    private func invalidateAttachment(_ attachment: IvyImageAttachment) {
        guard let tv = textView,
              let tlm = tv.textLayoutManager,
              let tcm = tlm.textContentManager,
              attachment.documentRange.location != NSNotFound,
              let start = tcm.location(tcm.documentRange.location, offsetBy: attachment.documentRange.location),
              let end = tcm.location(start, offsetBy: attachment.documentRange.length),
              let textRange = NSTextRange(location: start, end: end) else {
            return
        }
        let savedOffset = tv.contentOffset
        tlm.invalidateLayout(for: textRange)
        tv.setNeedsDisplay()
        tv.setContentOffset(savedOffset, animated: false)
    }

    private func scrollToSlug(_ slug: String) {
        guard let tv = textView,
              let headings = tv.builtDocument?.headings,
              let match = headings.first(where: { $0.slug == slug }),
              let tlm = tv.textLayoutManager,
              let tcm = tlm.textContentManager,
              let loc = tcm.location(tcm.documentRange.location, offsetBy: match.range.location) else {
            return
        }
        tlm.ensureLayout(for: NSTextRange(location: tcm.documentRange.location, end: loc) ?? tlm.documentRange)
        if let frag = tlm.textLayoutFragment(for: loc) {
            let y = max(-tv.adjustedContentInset.top, frag.layoutFragmentFrame.minY + tv.textContainerInset.top - 16)
            tv.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        }
    }

    private func optimisticallyToggleTask(index: Int) {
        guard let doc = currentDoc else { return }
        currentDoc = toggleTaskInDoc(doc, targetIndex: index)
        rebuildLayout()
    }
}
#endif

// MARK: - Optimistic Task Toggle Helper

private func toggleTaskInDoc(_ doc: RenderDoc, targetIndex: Int) -> RenderDoc {
    RenderDoc(
        version: doc.version,
        locked: doc.locked,
        properties: doc.properties,
        children: toggleTaskInBlocks(doc.children, targetIndex: targetIndex)
    )
}

private func toggleTaskInBlocks(_ blocks: [RenderBlock], targetIndex: Int) -> [RenderBlock] {
    blocks.map { block in
        switch block {
        case .blockquote(let children):
            return .blockquote(children: toggleTaskInBlocks(children, targetIndex: targetIndex))
        case .list(let ordered, let start, let tight, let items):
            let updated = items.map { item -> RenderListItem in
                let nextTask: RenderTaskInfo?
                if let t = item.task, t.index == targetIndex {
                    nextTask = RenderTaskInfo(checked: !t.checked, index: t.index)
                } else {
                    nextTask = item.task
                }
                return RenderListItem(task: nextTask, children: toggleTaskInBlocks(item.children, targetIndex: targetIndex))
            }
            return .list(ordered: ordered, start: start, tight: tight, children: updated)
        default:
            return block
        }
    }
}
