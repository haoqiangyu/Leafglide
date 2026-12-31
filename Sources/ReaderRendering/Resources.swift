import AppKit
import CryptoKit
import ImageIO
import ReaderCore
import SwiftMath
import WebKit
import os

final class Bitmap: NSObject {
    let image: NSImage
    let descent: CGFloat
    let decodedBytes: Int?
    let originalPixels: NSSize?
    let usesStandardRGB: Bool
    init(_ image: NSImage, _ descent: CGFloat = 0, decodedBytes: Int? = nil, originalPixels: NSSize? = nil, usesStandardRGB: Bool = false) {
        self.usesStandardRGB = usesStandardRGB
        self.decodedBytes = decodedBytes
        self.originalPixels = originalPixels
        self.image = image
        self.descent = descent
    }
    // Inspect the decoded pixels before AppKit picks a display representation.
    // No second image conversion, including on a cache hit.
    convenience init(_ pixels: CGImage, width: Int, original: NSSize? = nil) {
        let ratio = min(1, Double(width) / Double(pixels.width))
        let size = NSSize(width: Double(pixels.width) * ratio, height: Double(pixels.height) * ratio)
        self.init(NSImage(cgImage: pixels, size: size), decodedBytes: pixels.bytesPerRow * pixels.height,
                  originalPixels: original ?? NSSize(width: pixels.width, height: pixels.height), usesStandardRGB: pixels.bitsPerComponent == 8 && pixels.colorSpace?.name == CGColorSpace.sRGB)
    }
}
final class Resources: NSObject {
    static let shared = Resources()
    static let formulaLimit = 4096
    static func excessiveGroups(_ tex: String) -> Bool {
        tex.utf8.lazy.filter { $0 == 123 }.prefix(160).count >= 160
    }
    // Use byte identity for non-ASCII input. Swift String equality merges
    // distinct Unicode encodings, which can name different HTTP resources.
    static func keyPart(_ value: String) -> String {
        if value.utf8.count <= 192 && value.utf8.allSatisfy({ $0 < 128 }) { return "=" + value }
        return "#" + Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }
    // TextKit labels, tooltips and accessibility summaries should never
    // expand a one-character attachment into a multi-megabyte layout.
    static func formulaText(_ source: String, limit: Int = formulaLimit) -> String {
        guard source.utf8.count >= limit else { return source }
        let excerpt = source.unicodeScalars.prefix(min(240, limit - 1)).split(
            maxSplits: 8, omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r" })
        return excerpt.prefix(8).map { String($0) }.joined(separator: "\n") + "…"
    }
    // Small images can also retain an AppKit drawing representation.
    // Limit their number independently of the decoded pixel budget.
    let pictures = BitmapCache(limit: RenderLimits.pictures, count: 96)
    private let diagrams = BitmapCache(limit: RenderLimits.diagrams, count: 128)
    private let math = BitmapCache(limit: RenderLimits.formulas, count: 512)
    let jobs = WorkLane(limit: 3, qos: .userInitiated)
    private static let largeDecode = DispatchSemaphore(value: 1)
    private final class Pending {
        var listeners = [UUID: (Result<Bitmap, MediaIssue>) -> Void]()
        var diagramFiles = [UUID: Data]()
        var cancel: (() -> Void)?
    }
    final class Subscription {
        private let stop: () -> Void
        init(_ stop: @escaping () -> Void) { self.stop = stop }
        func cancel() { stop() }
    }
    private var waiting = [String: Pending]()
    private var rebuilding = 0
    private var detachedGraphs = Set<String>()
    // A replacement snapshot detaches the old tiles before constructing new
    // ones. Keep only diagram jobs eligible for synchronous resubscription.
    func beginRebuild() { rebuilding += 1 }
    func endRebuild() {
        rebuilding -= 1
        if rebuilding == 0 && !detachedGraphs.isEmpty {
            for key in detachedGraphs where waiting[key]?.listeners.isEmpty == true {
                waiting.removeValue(forKey: key)?.cancel?()
            }
            detachedGraphs.removeAll(keepingCapacity: true)
        }
    }
    private func makeRoom() {
        guard waiting.count >= 40 else { return }
        if let key = detachedGraphs.first(where: { waiting[$0]?.listeners.isEmpty == true }) {
            detachedGraphs.remove(key)
            waiting.removeValue(forKey: key)?.cancel?()
        }
    }
    #if LEAF_BENCH
        static var beforeImageDelivery: ((URL, Bool) -> Void)?
        var pendingCount: Int { waiting.count + probes.count }
    #endif
    var networkConfiguration: () -> URLSessionConfiguration = { .ephemeral }
    private var failures = [String: MediaIssue]()
    private let pressure = DispatchSource.makeMemoryPressureSource(
        eventMask: [.normal, .warning, .critical], queue: .main)
    override init() {
        super.init()
        pressure.setEventHandler { [weak self] in
            guard let self else { return }
            self.applyPressure(self.pressure.data)
        }
        pressure.resume()
    }
    func applyPressure(_ event: DispatchSource.MemoryPressureEvent) {
        let suspended = !event.intersection([.warning, .critical]).isEmpty
        for cache in [pictures, diagrams, math] { cache.suspended = suspended }
        RunView.poolSuspended = suspended
        Mermaid.shared.suspended = suspended
        if suspended { clear() }
    }
    static let purgeNotification = Notification.Name("Leafglide.PurgeRenderingCache")
    func clear() {
        NotificationCenter.default.post(name: Self.purgeNotification, object: nil)
        ReadingAction.purgeIcons()
        RunView.purge()
        Syntax.clear()
        clearMedia()
    }
    #if LEAF_BENCH
        var cachedBytes: Int { pictures.cost + diagrams.cost + math.cost }
    #endif
    private var hasRaster = false
    @discardableResult func clearMedia() -> Bool {
        let heavy = hasRaster || math.cost >= 1 << 20
        defer { hasRaster = false }
        pictures.removeAllObjects()
        diagrams.removeAllObjects()
        math.removeAllObjects()
        failures.removeAll()
        return heavy
    }
    func formula(_ tex: String, _ style: ReadingStyle, _ display: Bool) -> Bitmap? {
        #if LEAF_BENCH
            if MediaProbe.coreOnly { return nil }
        #endif
        guard tex.utf8.count < Self.formulaLimit, !Self.excessiveGroups(tex) else { return nil }
        let key = "\(style.dark)-\(style.size)-\(display)-\(Self.keyPart(tex))"
        if let cached = math[key] {
            if cached.image.cacheMode == .never { cached.image.cacheMode = .default }
            return cached
        }
        var render = MathImage(
            latex: tex.trimmingCharacters(in: .whitespacesAndNewlines),
            fontSize: style.size * (display ? 1.25 : 1.05), textColor: style.ink,
            labelMode: display ? .display : .text)
        // The distribution contains this font and its matching math table.
        render.font = .latinModernFont
        let (error, image, info) = render.asImage()
        guard error == nil, let image, image.size.width > 0, image.size.height > 0, image.size.width < 12000,
            image.size.height < 4000
        else { return nil }
        // Use the vector drawing directly for one-off inline expressions.
        // Repeated formulas can use AppKit's normal backing store on reuse.
        if !display { image.cacheMode = .never }
        let bitmap = Bitmap(image, info?.descent ?? 0)
        math.insert(bitmap, key: key, bytes: max(2048, Int(image.size.width * image.size.height * 16)))
        return bitmap
    }
    @discardableResult func request(
        _ value: String, document: Snapshot, style: ReadingStyle, width: CGFloat, diagram: Bool,
        scale: CGFloat = 1,
        retry: Bool = false, completion: @escaping (Bitmap?) -> Void
    ) -> Subscription? {
        requestResult(value, document: document, style: style, width: width, diagram: diagram,
                      scale: scale, retry: retry) { completion(try? $0.get()) }
    }

    @discardableResult func requestResult(
        _ value: String, document: Snapshot, style: ReadingStyle, width: CGFloat, diagram: Bool,
        scale: CGFloat = 1, retry: Bool = false, completion: @escaping (Result<Bitmap, MediaIssue>) -> Void
    ) -> Subscription? {
        // Policy is checked before consulting positive, negative, or in-flight
        // caches. Refusing an unapproved URL is not a failed download.
        let resolved: URL?
        if diagram {
            guard value.utf8.count <= Mermaid.byteLimit else {
                completion(.failure(.diagram(.limit)))
                return nil
            }
            resolved = nil
        } else {
            guard value.utf8.count <= 16384,
                let url = Paths.resolve(value, relativeTo: document.source.url)
            else {
                completion(.failure(.invalid))
                return nil
            }
            if !url.isFileURL {
                guard let site = RemoteImageSite(url) else {
                    completion(.failure(.invalid))
                    return nil
                }
                guard style.allowsImage(site) else {
                    completion(.failure(.remoteOff))
                    return nil
                }
            }
            resolved = url
        }
        let size = min(2400, max(240, Int(width.rounded(.up))))
        if let url = resolved, url.isFileURL {
            return local(
                url, revision: document.revision, style: style, size: size, retry: retry, completion: completion)
        }
        let key =
            diagram ? Mermaid.cacheKey(value, style, size, scale) : "\(document.revision):image:\(size):" + Self.keyPart(value)
        return subscribe(
            key, value: value, resolved: resolved, style: style, size: size,
            version: nil, retry: retry, diagramURL: diagram ? document.source.url : nil, completion: completion
        )
    }

    // Do not touch the filesystem on the scrolling thread. A revision only
    // coalesces probes. After validating read access, different documents may
    // share the same file version, in-flight decoder and pixel buffer.
    private let checks = WorkLane(limit: 2)
    private final class Probe {
        var listeners = [UUID: (Result<Bitmap, MediaIssue>) -> Void]()
        var cancel: (() -> Void)?
    }
    private var probes = [String: Probe]()
    private func local(
        _ url: URL, revision: UUID, style: ReadingStyle, size: Int, retry: Bool,
        completion: @escaping (Result<Bitmap, MediaIssue>) -> Void
    ) -> Subscription? {
        let path = Data(SHA256.hash(data: Data(url.path.utf8))).base64EncodedString()
        let key = "\(revision):\(size):\(retry):\(path)"
        let existing = probes[key]
        guard existing != nil || probes.count < 40 else {
            completion(.failure(.busy))
            return nil
        }
        let group = existing ?? Probe()
        let id = UUID()
        group.listeners[id] = completion
        let token = Subscription { [weak self, weak group] in
            guard let self, let group else { return }
            group.listeners.removeValue(forKey: id)
            if group.listeners.isEmpty {
                if self.probes[key] === group { self.probes.removeValue(forKey: key) }
                group.cancel?()
            }
        }
        if existing != nil { return token }
        probes[key] = group
        let op = BlockOperation()
        group.cancel = { op.cancel() }
        op.addExecutionBlock { [weak self, weak op, weak group] in
            guard let op, !op.isCancelled else { return }
            let info = RasterService.inspect(url)
            DispatchQueue.main.async { [weak self, weak group] in
                guard let self, let group, self.probes[key] === group else { return }
                self.probes.removeValue(forKey: key)
                let version: (stamp: Stamp, key: String)
                switch info {
                case .failure(let reason):
                    for listener in group.listeners.values { listener(.failure(.local(reason))) }
                    return
                case .success(let value): version = value
                }
                let resource = "local:\(size):\(path):\(version.key)"
                let downstream = self.subscribe(
                    resource, value: "", resolved: url, style: style,
                    size: size, version: version.stamp, retry: retry
                ) { result in
                    for listener in group.listeners.values { listener(result) }
                }
                group.cancel = { downstream?.cancel() }
            }
        }
        checks.submit(op)
        return token
    }

    private func subscribe(
        _ key: String, value: String, resolved: URL?, style: ReadingStyle,
        size: Int, version: Stamp?, retry: Bool, diagramURL: URL? = nil,
        completion: @escaping (Result<Bitmap, MediaIssue>) -> Void
    ) -> Subscription? {

        let file = diagramURL.map(Mermaid.fileKey)
        if let file, retry { Mermaid.shared.retry(file) }
        let cache = file == nil ? pictures : diagrams
        if let cached = cache[key] {
            completion(.success(cached))
            return nil
        }
        let failureKey = file.map { key + $0.base64EncodedString() } ?? key
        if retry { failures.removeValue(forKey: failureKey) }
        if let previous = failures[failureKey] {
            completion(.failure(previous))
            return nil
        }
        let existing = waiting[key]
        if existing == nil { makeRoom() }
        guard existing != nil || waiting.count < 40 else {
            completion(.failure(file == nil ? .busy : .diagram(.busy)))
            return nil
        }
        let pending = existing ?? Pending()
        let id = UUID()
        pending.listeners[id] = completion
        pending.diagramFiles[id] = file
        let token = Subscription { [weak self, weak pending] in
            guard let self, let pending, self.waiting[key] === pending else { return }
            pending.listeners.removeValue(forKey: id)
            pending.diagramFiles.removeValue(forKey: id)
            if pending.listeners.isEmpty {
                if file != nil && self.rebuilding > 0 {
                    self.detachedGraphs.insert(key)
                    return
                }
                self.waiting.removeValue(forKey: key)
                pending.cancel?()
            }
        }
        if existing != nil { return token }
        waiting[key] = pending
        let finish: (Result<Bitmap, MediaIssue>) -> Void = { [weak self, weak pending] result in
            guard let self, let pending, self.waiting[key] === pending else { return }
            self.waiting.removeValue(forKey: key)
            switch result {
            case .success(let bitmap):
                self.hasRaster = true
                self.failures.removeValue(forKey: failureKey)
                let sz = bitmap.image.size
                cache.insert(bitmap, key: key, bytes: bitmap.decodedBytes ?? Int(sz.width * sz.height * 16))
            case .failure(let issue):
                // A paused worker says nothing about the graph's validity.
                if !cache.suspended && issue != .diagram(.paused) {
                    if self.failures.count >= 128 { self.failures.removeAll() }
                    self.failures[failureKey] = issue
                }
            }
            for listener in pending.listeners.values { listener(result) }
        }
        if file != nil {
            let job = UUID()
            pending.cancel = { Mermaid.shared.discard(job) }
            Mermaid.shared.enqueue(
                job, value, style, size,
                { [weak pending] in
                    guard let pending else { return [] }
                    return Set(pending.diagramFiles.values)
                }, finish)
            return token
        }
        guard let url = resolved else {
            finish(.failure(.invalid))
            return nil
        }
        let op = BlockOperation()
        let download = ImageDownload()
        let config = networkConfiguration
        pending.cancel = {
            op.cancel()
            download.cancel()
        }
        op.addExecutionBlock { [weak op] in
            guard let op, !op.isCancelled else { return }
            let bitmap: Bitmap? = autoreleasepool {
                var source: CGImageSource?
                var downloaded: Data?
                var fileSize: Int?
                let opts = [kCGImageSourceShouldCache: false] as CFDictionary
                if url.isFileURL {
                    guard ["png", "jpeg", "jpg", "webp", "gif"].contains(url.pathExtension.lowercased()),
                        let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                        info.isRegularFile == true,
                        let count = info.fileSize, count > 0, count < 64 << 20
                    else { return nil }
                    fileSize = count
                    source = CGImageSourceCreateWithURL(url as CFURL, opts)
                } else if let bytes = download.fetch(url, configuration: config()) {
                    downloaded = bytes
                    source = CGImageSourceCreateWithData(bytes as CFData, opts)
                }
                guard !op.isCancelled, let source, let (w, h) = RasterService.dimensions(source) else {
                    return nil
                }
                let cg: CGImage
                if w * h >= 262_144, let worker = ParserService.bundledWorker {
                    // Serialise large decodes, including the transfer of their pixels.
                    Self.largeDecode.wait()
                    defer { Self.largeDecode.signal() }
                    guard !op.isCancelled else { return nil }
                    if let fileSize {
                        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
                        defer { try? handle.close() }
                        downloaded = try? handle.read(upToCount: fileSize + 1)
                        guard downloaded?.count == fileSize else { return nil }
                    }
                    guard let bytes = downloaded,
                        let image = try? RasterService.decode(
                            bytes, size: size, executable: worker, cancelled: { op.isCancelled })
                    else { return nil }
                    cg = image
                } else {
                    guard let image = RasterService.thumbnail(source, size: size) else { return nil }
                    cg = image
                }
                if let version, Stamp(url) != version { return nil }
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
                let rotated = (properties?[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
                let original = rotated ? NSSize(width: h, height: w) : NSSize(width: w, height: h)
                return Bitmap(cg, width: size, original: original)
            }
            #if LEAF_BENCH
                Self.beforeImageDelivery?(url, bitmap != nil)
            #endif
            if !op.isCancelled {
                DispatchQueue.main.async {
                    finish(bitmap.map { .success($0) } ?? .failure(url.isFileURL ? .decode : .remoteFailed))
                }
            }
        }
        jobs.submit(op)
        return token
    }
}

final class Mermaid: NSObject, WKNavigationDelegate {
    static let shared = Mermaid()
    struct Job {
        let id: UUID
        let files: () -> Set<Data>
        let source: String, style: ReadingStyle, width: Int, done: (Result<Bitmap, MediaIssue>) -> Void
    }
    var queue = [Job](), current: Job?
    private var web: WKWebView?
    #if LEAF_BENCH
        public static var graphServiceLive: Bool { shared.web != nil }
    #endif
    private var timeout: DispatchWorkItem?, idle: DispatchWorkItem?
    var suspended = false {
        didSet {
            if suspended && current == nil && queue.isEmpty {
                dispose()
            }
        }
    }
    private var failures = DiagramFailures()
    private var abandoned: UUID?
    static func fileKey(_ url: URL) -> Data {
        Data(SHA256.hash(data: Data(Paths.displayPath(url).utf8)))
    }
    func forget(_ closed: some Sequence<URL>, keeping open: some Sequence<URL>) {
        failures.forgetClosed(closed, keeping: open)
    }
    func retry(_ file: Data) { failures.retry(file) }
    func detachedReader(releaseIdle: Bool) {
        // Cancellation happens only after the final subscriber leaves. Never
        // tear down a live job still serving another window.
        if let job = current, abandoned == job.id {
            timeout?.cancel()
            timeout = nil
            current = nil
            abandoned = nil
            #if LEAF_BENCH
                MediaProbe.finish(job.id, success: false)
            #endif
            dispose()
            if !queue.isEmpty { next() }
        } else if releaseIdle, current == nil, queue.isEmpty {
            // Adjacent opens may reuse the engine without retaining the document.
            releaseAfter(0.5)
        }
    }

    private func releaseAfter(_ seconds: Double) {
        guard let web else { return }
        idle?.cancel()
        let item = DispatchWorkItem { [weak self, weak web] in
            guard let self, let web, self.web === web, self.current == nil, self.queue.isEmpty else { return }
            self.dispose()
        }
        idle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func dispose() {
        idle?.cancel()
        idle = nil
        let previous = web
        web = nil
        previous?.navigationDelegate = nil
        previous?.stopLoading()
    }
    func discard(_ id: UUID) {
        // The active WebKit request has a hard timeout. Its completion is
        // revision-checked, queued diagrams can be dropped immediately.
        #if LEAF_BENCH
            MediaProbe.discard(id)
        #endif
        if current?.id == id { abandoned = id }
        queue.removeAll { $0.id == id }
    }
    // Mermaid has no external inputs. The same graph is safe to reuse after
    // an unrelated paragraph edit. Remote pictures stay revision-scoped.
    static func cacheKey(_ code: String, _ style: ReadingStyle, _ width: Int, _ scale: CGFloat) -> String {
        let digest = Data(SHA256.hash(data: Data(code.utf8))).base64EncodedString()
        return "mermaid@11.15.0:\(width):\(scale):\(style.dark):\(style.size):\(digest):\(Resources.keyPart(style.font))"
    }
    static let byteLimit = 65536
    static func rejection(_ source: String, _ style: ReadingStyle) -> String? {
        issue(source)?.title(style)
    }
    static func issue(_ source: String) -> DiagramIssue? {
        guard source.utf8.count <= byteLimit, source.utf8.lazy.filter({ $0 == 10 }).prefix(900).count < 900 else {
            return .limit
        }
        // URLs and words like "click" in messages are plain text. Match
        // commands at statement boundaries and active markup at its tag.
        if let match = source.range(
            of: #"(?im)%%\{|(?:^|;)[\t ]*click(?=\s)|<\s*(?:script|img|iframe)\b|<(?:a|link|image)\b(?=[^<>]*\bhref\s*=)"#,
            options: .regularExpression
        ) {
            let line = 1 + source[..<match.lowerBound].utf8.lazy.filter { $0 == 10 }.count
            let token = source[match].filter { !$0.isWhitespace && $0 != ";" }
            return .restricted(line: line, token: String(token))
        }
        let line =
            source.split(separator: "\n").lazy.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !$0.hasPrefix("%%") } ?? ""
        let kind = line.prefix { !$0.isWhitespace && $0 != ";" }
        guard
            [
                "graph", "flowchart", "sequenceDiagram", "classDiagram", "stateDiagram-v2", "erDiagram", "gantt",
                "pie", "mindmap",
            ].contains(String(kind))
        else {
            return .unsupported
        }
        return nil
    }
    func enqueue(
        _ id: UUID, _ source: String, _ style: ReadingStyle, _ width: Int,
        _ files: @escaping () -> Set<Data>, _ done: @escaping (Result<Bitmap, MediaIssue>) -> Void
    ) {
        if let issue = Self.issue(source) {
            done(.failure(.diagram(issue)))
            return
        }
        #if LEAF_BENCH
            MediaProbe.submit(id)
        #endif
        queue.append(Job(id: id, files: files, source: source, style: style, width: width, done: done))
        next()
    }
    private func next() {
        guard current == nil else { return }
        idle?.cancel()
        idle = nil
        guard !queue.isEmpty else {
            if suspended { dispose() } else { releaseAfter(30) }
            return
        }
        let job = queue.removeFirst()
        #if LEAF_BENCH
            MediaProbe.start(job.id, isCold: web == nil)
        #endif
        current = job
        if job.files().allSatisfy({ failures.paused($0) }) {
            finish(job.id, nil, reason: .paused)
            return
        }
        let id = job.id
        let item = DispatchWorkItem { [weak self] in self?.finish(id, nil, reason: .timeout, reset: true) }
        timeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: item)
        if let web {
            render(job, web)
            return
        }
        guard let url = Bundle.main.url(forResource: "mermaid.min", withExtension: "js"),
            let script = try? String(contentsOf: url, encoding: .utf8)
        else {
            finish(job.id, nil)
            return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        #if LEAF_BENCH
            if ProcessInfo.processInfo.environment["LEAF_CONTINUOUS"] == "1" {
                config.preferences.inactiveSchedulingPolicy = .none
            }
        #endif
        config.userContentController.addUserScript(
            WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: job.width, height: 600), configuration: config)
        view.navigationDelegate = self
        web = view
        view.loadHTMLString(
            """
            <!doctype html><meta http-equiv="x-dns-prefetch-control" content="off">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; img-src 'none'; font-src 'none'; frame-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
            <style>*{margin:0}body{overflow:hidden}svg{display:block}</style><body></body>
            """, baseURL: nil)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let job = current, webView === web { render(job, webView) }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === web else { return }
        web = nil
        if let job = current { finish(job.id, nil, reset: true) }
    }
    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
    }
    private func render(_ job: Job, _ view: WKWebView) {
        #if LEAF_BENCH
            if MediaProbe.delayNext {
                MediaProbe.delayNext = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self, weak view] in
                    guard let self, let view, self.current?.id == job.id, self.web === view else { return }
                    self.render(job, view)
                }
                return
            }
            if MediaProbe.stallNext {
                MediaProbe.stallNext = false
                let id = job.id
                view.callAsyncJavaScript(
                    "await new Promise(resolve => setTimeout(resolve, 3800)); return 0",
                    arguments: [:], in: nil, in: .page
                ) { [weak self] _ in self?.finish(id, nil) }
                return
            }
        #endif
        view.setFrameSize(NSSize(width: job.width, height: 600))
        view.callAsyncJavaScript(
            """
            const start = performance.now();
            document.body.replaceChildren();
            document.body.style.backgroundColor = dark ? '#1d1d1d' : '#ffffff';
            const palette = ['#60d8b2','#87b4fc','#fac875','#ee95a6','#bbabf9','#85d9ec',
                '#d1df73','#ffae91','#8fdfc8','#b2a3ed','#e3beef','#e6dd92'];
            const themeVariables = {pieSectionTextColor:'#122522',pieOpacity:0.95,
                pieStrokeColor:dark?'#1d1d1d':'#ffffff',pieOuterStrokeColor:dark?'#819692':'#698780'};
            palette.forEach((color,i) => {
                themeVariables['pie'+(i+1)]=color;
                themeVariables['cScale'+i]=color;
                themeVariables['cScaleLabel'+i]='#142a26';
            });
            const family = (face ? CSS.escape(face)+',' : '')+'-apple-system, sans-serif';
            mermaid.initialize({startOnLoad:false,securityLevel:'strict',theme:dark?'dark':'neutral',
              maxTextSize:65536,maxEdges:500,fontSize:font,fontFamily:family,themeVariables,
              gantt:{fontSize:font,barHeight:Math.max(24,font+8),barGap:8},
              flowchart:{htmlLabels:false}});
            const {svg} = await mermaid.render('figure',code);
            document.body.innerHTML = svg;
            const el = document.querySelector('svg');
            const ticks = Array.from(el.querySelectorAll('.grid .tick text'));
            const v = el.viewBox.baseVal;
            if (ticks.length) {
                // Measure after setting type sizes. External task labels can
                // extend beyond the bounds calculated by the chart library.
                for (const tick of ticks) tick.style.fontSize = Math.max(12,font-2)+'px';
                // The timeline can have off-canvas geometry (today's line
                // outside the date range). Only include visible text labels.
                let left=v.x, top=v.y, right=v.x+v.width, bottom=v.y+v.height;
                const transform = el.getScreenCTM().inverse();
                for (const text of el.querySelectorAll('text')) {
                    const r = text.getBoundingClientRect();
                    if (!r.width || !r.height) continue;
                    const a = new DOMPoint(r.left,r.top).matrixTransform(transform);
                    const b = new DOMPoint(r.right,r.bottom).matrixTransform(transform);
                    if (b.x < v.x || a.x > v.x+v.width || b.y < v.y || a.y > v.y+v.height) continue;
                    left=Math.min(left,a.x-6); top=Math.min(top,a.y-6);
                    right=Math.max(right,b.x+6); bottom=Math.max(bottom,b.y+6);
                }
                el.setAttribute('viewBox', [left,top,right-left,bottom-top].join(' '));
            }
            const scale = Math.min(width/v.width,1600/v.height,2);
            el.style.maxWidth = 'none'; el.style.width = Math.ceil(v.width*scale)+'px';
            el.style.height = Math.ceil(v.height*scale)+'px';
            if (ticks.length) {
                // Read geometry as a group. Preserve the grid and endpoints.
                const labels = ticks.map(t => t.getBoundingClientRect());
                const end = ticks.length-1;
                let right = labels[0].right, previous = ticks[0].textContent;
                for (let i=1; i<end; ++i) {
                    const label = ticks[i].textContent, rect = labels[i];
                    if (label === previous || rect.left < right+6 || rect.right+6 > labels[end].left) {
                        ticks[i].style.visibility = 'hidden';
                    } else {
                        previous = label;
                        right = rect.right;
                    }
                }
            }
            return [Math.ceil(v.width*scale), Math.ceil(v.height*scale), Math.round(performance.now()-start)];
            """,
            arguments: [
                "dark": job.style.dark, "code": job.source, "width": job.width, "font": job.style.size,
                "face": job.style.font,
            ],
            in: nil, in: .page
        ) { [weak self, weak view] result in
            guard let self, let view, self.current?.id == job.id else { return }
            guard case .success(let raw) = result, let rect = raw as? [Int], rect.count == 3, rect[0] > 0,
                rect[1] > 0, rect[0] <= 2401, rect[1] <= 1601
            else {
                self.finish(job.id, nil, reason: .render)
                return
            }
            #if LEAF_BENCH
                MediaProbe.rendered(job.id, duration: rect[2])
            #endif
            view.setFrameSize(NSSize(width: rect[0], height: rect[1]))
            view.takeSnapshot(with: nil) { [weak self] image, _ in self?.finish(job.id, image.map { Bitmap($0) })
            }
        }
    }
    private func finish(_ id: UUID, _ bitmap: Bitmap?, reason: DiagramIssue = .service, reset: Bool = false) {
        guard let job = current, job.id == id else { return }
        #if LEAF_BENCH
            MediaProbe.finish(id, success: bitmap != nil)
        #endif
        timeout?.cancel()
        timeout = nil
        current = nil
        let cancelled = abandoned == id
        abandoned = nil
        if reset { dispose() }
        if reason != .paused && !cancelled {
            failures.record(job.files(), success: bitmap != nil, reset: reset)
        }
        if !cancelled { job.done(bitmap.map { .success($0) } ?? .failure(.diagram(reason))) }
        next()
    }
}
