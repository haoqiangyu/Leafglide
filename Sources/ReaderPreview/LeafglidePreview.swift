import AppKit
import ReaderCore
import ReaderRendering
import os

private final class PreviewPanel: NSView {
    weak var text: PreviewTextView?
    override func layout() {
        super.layout()
        text?.fitNotice()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

open class LeafglidePreview: NSViewController {
    private let text = PreviewTextView(usingTextLayoutManager: true)
    let previewFile = PreviewFile(language: ReaderLanguage.system)
    private var finderPreview = false
    private var retryURL: URL?
    private let scroll = PreviewScrollView()
    private(set) var stream: PreviewStream?
    private var pendingRead: BlockOperation?
    private var operation: BlockOperation?
    private var reply: Reply?

    /// Quick Look can create multiple controllers in one process. One slow
    /// document must not block the first page of a newly selected small file.
    /// Classify off the UI thread. Read file contents only when a lane starts.
    private nonisolated static let classify = DispatchQueue(
        label: "app.leafglide.preview.size", qos: .userInitiated)
    private nonisolated static let small = lane()
    private nonisolated static let regular = lane()
    private nonisolated static func lane() -> OperationQueue {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInitiated
        return q
    }

    @MainActor private final class Reply {
        private var handler: ((Error?) -> Void)?
        init(_ handler: @escaping (Error?) -> Void) { self.handler = handler }
        func finish() {
            let callback = handler
            handler = nil
            callback?(nil)
        }
    }

    private func cancel() {
        stream?.stop()
        pendingRead?.cancel()
        pendingRead = nil
        retryURL = nil
        previewFile.present(nil)
        operation?.cancel()
        operation = nil
        if let reply {
            self.reply = nil
            DispatchQueue.main.async { reply.finish() }
        }
    }
    private func configure(_ text: PreviewTextView) {
        text.isEditable = false
        text.isSelectable = true
        text.enabledTextCheckingTypes = 0
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.textContainerInset = NSSize(width: 26, height: 20)
        text.autoresizingMask = .width
        text.textContainer?.widthTracksTextView = true
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
    }
    public override func loadView() {
        let initialSize = NSSize(width: 1060, height: 820)
        scroll.frame = NSRect(origin: .zero, size: initialSize)
        configure(text)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = text
        let panel = PreviewPanel(frame: scroll.bounds)
        panel.text = text
        panel.autoresizingMask = [.width, .height]
        scroll.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(scroll)
        previewFile.onRetry = { [weak self] in
            guard let self, let url = self.retryURL else { return }
            self.preparePreviewOfFile(at: url) { _ in }
        }
        NSLayoutConstraint.activate([
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: panel.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
        ])
        view = panel
        if Bundle.main.bundleURL.pathExtension == "appex" {
            preferredContentSize = initialSize
        }
    }
    public override func viewDidLayout() {
        super.viewDidLayout()
        // SwiftUI can attach the prepared controller before proposing its
        // final size. A resize need not change the clip's scroll origin.
        stream?.changed()
    }

    public override func viewWillDisappear() {
        cancel()
        super.viewWillDisappear()
    }
    public override func viewDidDisappear() {
        super.viewDidDisappear()
        // The host can keep this controller alive after the transition or
        // start another preview during it. Only clear the retired document.
        if operation == nil { resetDocument() }
    }
    package struct Prepared {
        var index = 0
        var progress = 0.0
        package var rawMode = false
        let layout: PreviewLayout
        package var stamp: Stamp?
        var count = 0
        package var totalBytes = 0
        var measured: NSSize?
        var source = false
        var notice: PreviewNotice?
        var failure: Failure?
    }

    // Prepare the requested viewport on the app's normal read lane before
    // replacing any live document. Subsequent requests pin the same revision.
    package nonisolated static func prepareStream(
        _ url: URL, bytes: Int, progress: Double, source: Bool, language: ReaderLanguage, op: BlockOperation,
        width: CGFloat
    ) throws -> Prepared {
        let fraction = min(1, max(0, progress))
        let index = min(PreviewSlice.sliceCount(bytes: bytes) - 1,
                        Int(fraction * Double(bytes) / Double(PreviewSlice.strideBytes)))
        var page = try prepare(url, page: index, matching: nil, language: language, op: op, width: width, raw: source)
        guard page.totalBytes == bytes else { throw Failure.unstable }
        page.progress = fraction
        page.index = index
        page.rawMode = source
        page.measured = page.layout.measure(contentWidth: width)
        return page
    }

    package var onProgress: ((Double) -> Void)?
    package var onFailure: ((Failure) -> Void)?

    package func display(_ page: Prepared, url: URL, language: ReaderLanguage) {
        _ = view
        finderPreview = false
        present(page, url: url, language: language)
    }

    private nonisolated static func prepare(
        _ url: URL, page: Int?, matching: Stamp?, language: ReaderLanguage, op: BlockOperation, width: CGFloat,
        raw: Bool = false, previewDark: Bool? = nil
    ) throws -> Prepared {
        func check() -> Bool { op.isCancelled }
        let media = previewDark.map { PreviewMedia(dark: $0) }
        if page == nil {
            do {
                guard
                    let source = try FileReader.readRevision(
                        url, limit: 1 << 20, matching: nil, cancelled: check
                    ).source
                else { throw Failure.unstable }
                guard source.lineOffsets.count <= 32_000 else { throw Failure.complexity }
                let doc = try MarkdownAdapter.preview(source, cancelled: check)
                return try Prepared(layout: format(doc, language, op, width: width, media: media))
            } catch Failure.tooLarge {
                // Keep the single-document memory budget. Fetch one section.
            } catch Failure.complexity {
                // Retry locally before falling back to the original text.
            }
        }
        let slice = try PreviewSlice.read(url, index: page ?? 0, matching: matching, cancelled: check)
        do {
            guard !raw else { throw Failure.complexity }
            let doc = try StreamText.parse(slice, url: url, cancelled: check)
            var layout = try format(doc, language, op, width: width, indexRows: page != nil && media == nil, media: media)
            layout.map.base = slice.range.lowerBound + slice.bytes.count - doc.source.text.utf8.count
            return Prepared(layout: layout, stamp: slice.stamp, count: slice.count, totalBytes: slice.totalBytes)
        } catch Failure.complexity {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.lineBreakMode = .byCharWrapping
            let string = NSAttributedString(
                string: slice.raw,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
                ])
            var layout = try PreviewLayout(string, cancelled: check)
            layout.map.base = slice.range.lowerBound + slice.bytes.count - slice.raw.utf8.count
            layout.map.raw = slice.raw
            return Prepared(
                layout: layout, stamp: slice.stamp,
                count: slice.count, totalBytes: slice.totalBytes, source: true)
        }
    }

    @objc(preparePreviewOfFileAtURL:completionHandler:)
    public func preparePreviewOfFile(at url: URL, completionHandler handler: @escaping (Error?) -> Void) {
        _ = view
        finderPreview = true
        cancel()
        resetDocument()
        load(url, completion: handler)
    }

    private func resetDocument() {
        if let stream {
            stream.clear()
            self.stream = nil
            configure(text)
            scroll.documentView = text
        }
        text.reset()
    }

    private func fetch(_ index: Int?, url: URL, stamp: Stamp, language: ReaderLanguage, raw: Bool) {
        pendingRead?.cancel()
        pendingRead = nil
        guard let index, let stream else { return }
        let op = BlockOperation()
        pendingRead = op
        let width = max(1, scroll.contentSize.width - 62)
        let dark = finderAppearance
        op.addExecutionBlock { [weak self, weak op, weak stream] in
            guard let op, !op.isCancelled else { return }
            let result = Self.result(url, page: index, matching: stamp, language: language, op: op, width: width, raw: raw, previewDark: dark)
            DispatchQueue.main.async { [weak self, weak stream] in
                guard let self, let stream, self.stream === stream, self.pendingRead === op, !op.isCancelled
                else { return }
                self.pendingRead = nil
                if let failure = result.failure, let report = self.onFailure {
                    stream.stop()
                    report(failure)
                } else if result.notice != nil {
                    self.resetDocument()
                    self.present(result, url: url, language: language)
                } else {
                    stream.insert(result.layout, at: index, measured: result.measured) {
                        let next = PreviewTextView(usingTextLayoutManager: true)
                        self.configure(next)
                        return next
                    }
                }
            }
        }
        Self.regular.addOperation(op)
    }

    private nonisolated static func result(
        _ url: URL, page: Int?, matching: Stamp?, language: ReaderLanguage, op: BlockOperation, width: CGFloat,
        raw: Bool = false, previewDark: Bool? = nil
    ) -> Prepared {
        do {
            var result = try prepare(url, page: page, matching: matching, language: language, op: op, width: width, raw: raw, previewDark: previewDark)
            if result.count > 1, !op.isCancelled {
                result.measured = autoreleasepool { result.layout.measure(contentWidth: width) }
            }
            return result
        } catch {
            let reason = PreviewNotice(error, language: language)
            return Prepared(layout: PreviewLayout(message: reason.display), notice: reason, failure: error as? Failure ?? .unreadable)
        }
    }

    private func present(_ result: Prepared, url: URL, language: ReaderLanguage) {
        retryURL = result.notice?.action == .retry ? url : nil
        previewFile.present(
            url, action: result.notice?.action ?? .reader, count: result.count, source: result.source)
        view.layoutSubtreeIfNeeded()
        if let stamp = result.stamp, result.count > 1 {
            let flow = PreviewStream(scroll: scroll, count: result.count, totalBytes: result.totalBytes)
            stream = flow
            flow.onProgress = onProgress
            flow.request = { [weak self, raw = result.rawMode] in
                self?.fetch($0, url: url, stamp: stamp, language: language, raw: raw)
            }
            flow.insert(result.layout, at: result.index, measured: result.measured, initialProgress: result.progress) { text }
        } else {
            text.present(result.layout, notice: result.notice, retry: previewFile.retry)
            text.textLayoutManager?.ensureLayout(for: text.visibleRect)
        }
    }

    // The in-app segmented reader uses exact text offsets for search.
    // Only Finder requests replace source spans with attachments.
    private var finderAppearance: Bool? {
        guard finderPreview else { return nil }
        return view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func load(_ url: URL, completion handler: @escaping (Error?) -> Void) {
        let started = CACurrentMediaTime()
        let token = OSSignpostID(log: trace)
        os_signpost(.event, log: trace, name: "preview_requested", signpostID: token)
        let reply = Reply(handler)
        self.reply = reply
        let op = BlockOperation()
        operation = op
        view.layoutSubtreeIfNeeded()
        let dark = finderAppearance
        let width = text.contentWidth
        let language = ReaderLanguage.system
        op.completionBlock = { DispatchQueue.main.async { reply.finish() } }
        op.addExecutionBlock { [weak self, weak op] in
            guard let op, !op.isCancelled else { return }
            let result = Self.result(url, page: nil, matching: nil, language: language, op: op, width: width, previewDark: dark)
            DispatchQueue.main.async { [weak self] in
                guard let self, !op.isCancelled, self.operation === op else { return }
                self.present(result, url: url, language: language)
                let ms = (CACurrentMediaTime() - started) * 1000
                os_signpost(
                    .event, log: trace, name: "preview_ready", signpostID: token,
                    "ms=%{public}.3f fallback=%{public}d stream=%{public}d", ms,
                    result.notice == nil ? 0 : 1, self.stream == nil ? 0 : 1)
            }
        }
        Self.classify.async {
            let size = op.isCancelled ? nil : try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
            let lane = (size ?? Int.max) <= 128 << 10 ? Self.small : Self.regular
            lane.addOperation(op)
        }
    }
    nonisolated static func format(
        _ doc: Snapshot, _ language: ReaderLanguage, _ op: BlockOperation, width: CGFloat, indexRows: Bool = false, media: PreviewMedia? = nil
    ) throws -> PreviewLayout {
        var map = StreamMap()
        let out = NSMutableAttributedString()
        var tables = [PreviewTable]()
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        p.paragraphSpacing = 8
        let accent = PreviewInk.accent
        let codeStyle = p.mutableCopy() as! NSMutableParagraphStyle
        codeStyle.lineSpacing = 2
        codeStyle.paragraphSpacing = 2
        codeStyle.firstLineHeadIndent = 10
        codeStyle.headIndent = 10
        let codeTint = PreviewInk.code
        var images = PreviewImages(document: doc.source.url)
        var thumbnails = [PreviewThumbnail]()
        func attachment(_ code: String, diagram: Bool, display: Bool) -> NSAttributedString? {
            guard let image = media?.render(code, document: doc, diagram: diagram, display: display,
                width: width, op: op) else { return nil }
            let item = PreviewThumbnail()
            item.image = image
            let ratio = min(1, max(1, width) / max(1, image.size.width), 780 / max(1, image.size.height))
            item.bounds = NSRect(x: 0, y: display ? 0 : -3,
                width: image.size.width * ratio, height: image.size.height * ratio)
            thumbnails.append(item)
            return NSAttributedString(attachment: item)
        }
        var lists = PreviewLists()
        let script = NSFont.systemFont(ofSize: 11.5)
        let quote = p.mutableCopy() as! NSMutableParagraphStyle
        quote.firstLineHeadIndent = 12
        quote.headIndent = 12
        quote.paragraphSpacingBefore = 6
        let warning = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 1, green: 0.74, blue: 0.43, alpha: 1)
                : NSColor(srgbRed: 0.62, green: 0.26, blue: 0.05, alpha: 1)
        }
        // Optional accent runs cost two storage attributes per marker. Dense
        // outlines keep their hierarchy and use one font run per paragraph.
        let decorateMarkers = doc.blocks.count <= 1024
        for b in doc.blocks {
            if op.isCancelled { throw CancellationError() }
            var font = NSFont.systemFont(ofSize: 15)
            var color = NSColor.labelColor
            var paragraph: NSParagraphStyle = p
            if media != nil {
                let figure: NSAttributedString?
                switch b.kind {
                case .diagram(let code): figure = attachment(code, diagram: true, display: true)
                case .formula(let code): figure = attachment(code, diagram: false, display: true)
                default: figure = nil
                }
                if let figure {
                    out.append(figure)
                    out.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: p]))
                    continue
                }
            }
            let str = StreamText.row(b, in: doc, language: language)
            if indexRows {
                var byte = b.source.lowerBound
                if case .heading = b.kind {
                    let lines = doc.source.lineBytes
                    byte = lines[lines.floorIndex(byte)]
                }
                map.rows.append((byte, out.length))
            }
            switch b.kind {
            case .heading(let level):
                font = .systemFont(ofSize: max(16, CGFloat(30 - level * 3)), weight: .semibold)
                let heading = p.mutableCopy() as! NSMutableParagraphStyle
                heading.paragraphSpacingBefore = out.length == 0 ? 0 : (level <= 2 ? 12 : 6)
                heading.paragraphSpacing = 7
                paragraph = heading
            case .code:
                font = .monospacedSystemFont(ofSize: 13, weight: .regular)
                paragraph = codeStyle
            case .table, .formula, .diagram:
                font = .monospacedSystemFont(ofSize: 13, weight: .regular)
            case .rule: break
            case .quote(let label):
                color = label == "WARNING" || label == "CAUTION" ? warning : accent
                paragraph = quote
            case .list(let depth):
                var marker: String?
                if let first = b.spans.first, case .marker = first.style {
                    marker = doc.body.substring(with: first.range)
                }
                paragraph = lists.style(depth, marker: marker)
                if !decorateMarkers { font = lists.markerFont }
            case .summary:
                font = .systemFont(ofSize: 15, weight: .semibold)
                color = accent
            default: break
            }
            var table: PreviewTable?
            var wrapped: (text: String, style: NSParagraphStyle)?
            if case .table(let grid) = b.kind {
                var plan = PreviewTable(grid, range: NSRange(location: out.length, length: b.range.length + 1))
                wrapped = plan.prepareWrapped(str, grid: grid, spans: b.spans, width: width)
                table = plan
            }
            let row = NSMutableAttributedString(
                string: wrapped?.text ?? (str + "\n"),
                attributes: [.font: font, .foregroundColor: color, .paragraphStyle: wrapped?.style ?? paragraph])
            if case .table(let grid) = b.kind, !grid.rows.isEmpty, let first = grid.rows.bounds(of: 0) {
                let header = NSRange(location: first.location - b.range.location, length: first.length)
                if header.location >= 0, NSMaxRange(header) <= row.length {
                    row.addAttributes(
                        [
                            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold),
                            .backgroundColor: PreviewInk.table,
                        ], range: header)
                }
            } else if case .code = b.kind {
                row.addAttribute(
                    .backgroundColor, value: codeTint, range: NSRange(location: 0, length: row.length - 1))
            }
            if case .list = b.kind, paragraph.headIndent != paragraph.firstLineHeadIndent,
                let next = str.utf8.firstIndex(of: 10)
            {
                let start = str[..<next].utf16.count + 1
                if start < row.length {
                    let continuation = lists.paragraph(first: paragraph.headIndent, body: paragraph.headIndent)
                    row.addAttribute(
                        .paragraphStyle, value: continuation,
                        range: NSRange(location: start, length: row.length - start))
                }
            }
            var replacements = [(Span, PreviewImages.Item?)]()
            for (number, span) in b.spans.enumerated() {
                if number.isMultiple(of: 256) && op.isCancelled { throw CancellationError() }
                var r = span.range
                r.location -= b.range.location
                guard r.location >= 0, NSMaxRange(r) <= row.length else { continue }
                switch span.style {
                case .math: replacements.append((span, nil))
                case .image(let path):
                    if op.isCancelled { throw CancellationError() }
                    replacements.append((span, images.item(path)))
                case .marker:
                    if decorateMarkers {
                        row.addAttributes([.foregroundColor: accent, .font: lists.markerFont], range: r)
                    }
                case .superscript, .subscriptText:
                    let offset: CGFloat
                    if case .superscript = span.style { offset = 5 } else { offset = -3 }
                    row.addAttributes([.font: script, .baselineOffset: offset], range: r)
                case .strong:
                    row.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: font.pointSize), range: r)
                case .italic: row.addAttribute(.obliqueness, value: 0.15, range: r)
                case .footnote(_, let definition):
                    row.addAttribute(.foregroundColor, value: NSColor.linkColor, range: r)
                    if !definition {
                        row.addAttribute(.baselineOffset, value: font.pointSize * 0.35, range: r)
                        row.addAttribute(.font, value: NSFont.systemFont(ofSize: font.pointSize * 0.75), range: r)
                    }
                case .link:
                    row.addAttribute(.foregroundColor, value: accent, range: r)
                case .strike: row.addAttribute(.strikethroughStyle, value: 1, range: r)
                case .mono:
                    row.addAttribute(.backgroundColor, value: codeTint, range: r)
                    row.addAttribute(
                        .font, value: NSFont.monospacedSystemFont(ofSize: 14, weight: .regular), range: r)
                }
            }
            if indexRows {
                let rowStart = out.length - map.delta
                var mathDelta = 0
                for (span, item) in replacements {
                    if case .math(let code) = span.style {
                        mathDelta += code.utf16.count + 2 - span.range.length
                    } else if let item {
                        let start = rowStart + span.range.location - b.range.location + mathDelta
                        let width: Int
                        if case .thumbnail = item { width = 1 }
                        else { width = item.placeholder(language).utf16.count + 3 + span.range.length }
                        map.images.append((start, span.range.length, width))
                        map.delta += width - span.range.length
                    }
                }
            }
            for (number, entry) in replacements.reversed().enumerated() {
                let (span, image) = entry
                if number.isMultiple(of: 256) && op.isCancelled { throw CancellationError() }
                var r = span.range
                r.location -= b.range.location
                guard NSMaxRange(r) <= row.length else { continue }
                switch span.style {
                case .math(let code):
                    if case .formula = b.kind { continue }
                    if let math = attachment(code, diagram: false, display: false) {
                        row.replaceCharacters(in: r, with: math)
                    } else {
                        row.replaceCharacters(in: r, with: "$" + code + "$")
                    }
                case .image:
                    guard let item = image else { continue }
                    if case .thumbnail(let thumb) = item {
                        let a = PreviewThumbnail()
                        a.image = NSImage(cgImage: thumb, size: .zero)
                        thumbnails.append(a)
                        let scale = min(1, 540 / CGFloat(thumb.width))
                        a.bounds = NSRect(
                            x: 0, y: 0, width: CGFloat(thumb.width) * scale, height: CGFloat(thumb.height) * scale
                        )
                        row.replaceCharacters(in: r, with: NSAttributedString(attachment: a))
                    } else {
                        row.replaceCharacters(
                            in: r, with: "[" + item.placeholder(language) + "] " + doc.body.substring(with: span.range)
                        )
                    }
                default: break
                }
            }
            if var table {
                table.range.length = row.length
                tables.append(table)
            }
            out.append(row)
        }
        if out.length == 0 { out.append(NSAttributedString(string: language.text("此文档为空", "Empty document"))) }
        var layout = try PreviewLayout(out, cancelled: { op.isCancelled })
        layout.map = map
        layout.thumbnails = thumbnails
        try layout.format(tables: tables, width: width, cancelled: { op.isCancelled })
        return layout
    }
}
