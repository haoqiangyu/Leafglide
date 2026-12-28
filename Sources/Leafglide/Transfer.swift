import AppKit
import ReaderCore
import ReaderPreview
import ReaderRendering

/// Only one pending large copy may target the system pasteboard. The source
/// closure owns its immutable snapshot until serialization finishes.
final class Transfer {
    static let shared = Transfer()
    #if LEAF_BENCH
        let pasteboard = NSPasteboard.withUniqueName()
        var pendingCount: Int { queue.count }
        var metrics = [String: Double]()
    #else
        var pasteboard: NSPasteboard { .general }
    #endif
    private let queue = WorkLane(limit: 1)
    private weak var owner: Desk?
    private var job: BlockOperation?
    func cancel(for desk: Desk? = nil) {
        if let desk, owner !== desk { return }
        job?.cancel()
        job = nil
        let previous = owner
        owner = nil
        previous?.finishCopy()
    }
    func start(_ desk: Desk, kind: ReadingView.CopyKind = .text, _ prepare: @escaping () -> String) {
        startBytes(desk, kind: kind) { cancelled in
            let text = prepare()
            return cancelled() ? nil : Data(text.utf8)
        }
    }
    func startBytes(_ desk: Desk, kind: ReadingView.CopyKind = .text, _ prepare: @escaping (_ cancelled: () -> Bool) -> Data?) {
        cancel()
        let change = pasteboard.changeCount
        let op = BlockOperation()
        owner = desk
        job = op
        desk.copying = true
        op.addExecutionBlock { [weak self, weak desk, weak op] in
            guard let op, !op.isCancelled else { return }
            #if LEAF_BENCH
                let start = CACurrentMediaTime()
            #endif
            guard let bytes = prepare({ op.isCancelled }) else { return }
            #if LEAF_BENCH
                let prepared = CACurrentMediaTime()
                let cost = Bench.memory()
                let peak = Bench.memory(peak: true)
            #endif
            guard !op.isCancelled else { return }
            DispatchQueue.main.async { [weak self, weak desk] in
                guard let self, let desk, !op.isCancelled, self.job === op else { return }
                self.owner = nil
                self.job = nil
                if self.pasteboard.changeCount == change {
                    #if LEAF_BENCH
                        let write = CACurrentMediaTime()
                    #endif
                    self.pasteboard.clearContents()
                    let ok = self.pasteboard.setData(bytes, forType: .string)
                    #if LEAF_BENCH
                        self.metrics = [
                            "writeMs": (CACurrentMediaTime() - write) * 1000,
                            "encodeMs": (prepared - start) * 1000,
                            "prepared": cost, "encodePeak": peak,
                        ]
                    #endif
                    desk.copied(ok, kind: kind)
                } else {
                    desk.notify(L("剪贴板已更改，已取消复制", "Clipboard changed. Copy cancelled."), tone: .warning)
                }
                desk.finishCopy()
            }
        }
        queue.submit(op)
    }
}

extension Desk {
    func selectDocument() {
        if let stream {
            if let viewer = stream.viewer { viewer.selectDocument() }
            else { stream.pendingSelection = true }
        } else {
            reader.selectAll(true)
        }
    }

    func copyOriginal() {
        if let doc { copy(doc.source.text, kind: .source) }
        else { copyStream(raw: true) }
    }

    func copyStream(raw: Bool) {
        guard let stream else { return }
        if stream.page.totalBytes > 512 << 20, let window {
            let alert = NSAlert()
            alert.messageText = L("复制整篇文档可能占用大量内存。", "Copying the entire document may use a lot of memory.")
            alert.informativeText = ByteCountFormatter.string(fromByteCount: Int64(stream.page.totalBytes), countStyle: .file)
            alert.addButton(withTitle: L("另存为…", "Save As…"))
            alert.addButton(withTitle: L("复制", "Copy"))
            alert.addButton(withTitle: L("取消", "Cancel"))
            alert.beginSheetModal(for: window) { [weak self] choice in
                guard let self, self.stream === stream else { return }
                if choice == .alertFirstButtonReturn { self.saveStream(raw: raw) }
                if choice == .alertSecondButtonReturn { Transfer.shared.startStream(self, raw: raw) }
            }
        } else {
            Transfer.shared.startStream(self, raw: raw)
        }
    }

    func saveStream(raw: Bool) {
        guard let stream, let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = stream.url.deletingPathExtension().lastPathComponent + (raw ? " copy.md" : ".txt")
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url, self.stream === stream else { return }
            guard !Paths.same(stream.url, url), Stamp(url) != stream.page.stamp else {
                self.notify(L("无法复制", "Copy failed"), tone: .warning)
                return
            }
            Transfer.shared.startStream(self, raw: raw, destination: url)
        }
    }
}


extension Transfer {
    func startStream(_ desk: Desk, raw: Bool, destination: URL? = nil) {
        cancel()
        guard let stream = desk.stream, let stamp = stream.page.stamp else { return }
        let input = StreamText(url: stream.url, stamp: stamp, language: stream.language, raw: raw)
        let op = BlockOperation()
        let change = pasteboard.changeCount
        owner = desk
        job = op
        desk.copying = true
        desk.streamCopyPercent = 0
        op.addExecutionBlock { [weak self, weak desk, weak op, lease = desk.active.lease] in
            guard let op else { return }
            defer { withExtendedLifetime(lease) {} }
            let result = Result<Data?, Error> {
                func progress(_ percent: Int) {
                    DispatchQueue.main.async { [weak self, weak desk] in
                        if self?.job === op { desk?.streamCopyPercent = percent }
                    }
                }
                if let destination {
                    try input.save(to: destination, op: op, progress: progress)
                    return nil
                }
                var data = Data()
                try input.write(op: op, progress: progress) { data.append($0) }
                return data
            }
            DispatchQueue.main.async { [weak self, weak desk] in
                guard let self, let desk, self.job === op, !op.isCancelled else { return }
                self.job = nil
                self.owner = nil
                defer { desk.finishCopy() }
                switch result {
                case .success(.none):
                    desk.notify(L("已保存副本", "Copy saved"), tone: .success)
                case .success(.some(let data)):
                    guard self.pasteboard.changeCount == change else {
                        desk.notify(L("剪贴板已更改，已取消复制", "Clipboard changed. Copy cancelled."), tone: .warning)
                        return
                    }
                    guard Stamp(input.url) == stamp, desk.stream?.page.stamp == stamp else {
                        desk.notify(L("文件正在更新", "File is changing"), tone: .warning)
                        return
                    }
                    self.pasteboard.clearContents()
                    desk.copied(self.pasteboard.setData(data, forType: .string), kind: raw ? .source : .text)
                case .failure(let error):
                    if let window = desk.window { NSAlert(error: error).beginSheetModal(for: window) }
                    else { desk.notify(L("无法复制", "Copy failed"), tone: .warning) }
                }
            }
        }
        queue.submit(op)
    }
}
