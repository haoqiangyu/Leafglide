import Foundation

/// Invalid input pauses only the affected file. Consecutive service crashes
/// and timeouts still stop automatic worker restarts across the whole app.
struct DiagramFailures {
    private var byFile = [Data: Int]()
    private var order = [Data]()
    private var resets = 0
    private static let threshold = 3

    var isEmpty: Bool { byFile.isEmpty }
    func paused(_ file: Data) -> Bool {
        resets >= Self.threshold || byFile[file, default: 0] >= Self.threshold
    }

    mutating func record(_ files: Set<Data>, success: Bool, reset: Bool) {
        resets = reset ? min(Self.threshold, resets + 1) : 0
        for file in files { recordFile(file, success: success) }
    }
    private mutating func recordFile(_ file: Data, success: Bool) {
        if success {
            forget(file)
            return
        }
        if byFile[file] == nil {
            if order.count == 128 { forget(order[0]) }
            order.append(file)
        }
        byFile[file] = min(Self.threshold, byFile[file, default: 0] + 1)
    }

    mutating func forget(_ file: Data) {
        if byFile.removeValue(forKey: file) != nil { order.removeAll { $0 == file } }
    }
    // Inputs are lazy. Most documents never fail, so avoid walking other
    // windows at all. Only the at most 128 recorded keys can be candidates.
    mutating func forgetClosed(_ closed: some Sequence<URL>, keeping open: some Sequence<URL>) {
        guard !byFile.isEmpty else { return }
        var candidates = Set<Data>()
        for url in closed {
            let key = Mermaid.fileKey(url)
            if byFile[key] != nil { candidates.insert(key) }
            if candidates.count == byFile.count { break }
        }
        guard !candidates.isEmpty else { return }
        for url in open {
            candidates.remove(Mermaid.fileKey(url))
            if candidates.isEmpty { return }
        }
        for key in candidates { forget(key) }
    }

    mutating func retry(_ file: Data) {
        resets = 0
        forget(file)
    }
}

extension ReadingView {
    public static func detachedReader(releaseIdle: Bool) {
        Mermaid.shared.detachedReader(releaseIdle: releaseIdle)
    }
    public static func forgetDiagramFailures(_ closed: some Sequence<URL>, keeping open: some Sequence<URL>) {
        Mermaid.shared.forget(closed, keeping: open)
    }
}
