import ReaderCore
import ReaderPreview
import SwiftUI

/// Each activation owns its viewport. Never publish a slice as a whole
/// Snapshot (notably for search, recovery copies or revision comparisons).
final class StreamDocument: Identifiable {
    let id = UUID()
    let url: URL
    let page: LeafglidePreview.Prepared
    let language: ReaderLanguage
    weak var viewer: LeafglidePreview?
    var indexJob: BlockOperation?
    var index = StreamOutline()
    var matches = StreamMatches()
    var percent = 0
    var pendingSelection = false
    var preferredHit: (page: Int, offset: Int)?
    var restoredIndex: Int?
    let input: StreamText
    static var cacheDirectory: URL {
        URL.cachesDirectory.appendingPathComponent("Leafglide/StreamOutline", isDirectory: true)
    }

    init(url: URL, page: LeafglidePreview.Prepared, language: ReaderLanguage) throws {
        guard let stamp = page.stamp else { throw Failure.unstable }
        input = StreamText(url: url, stamp: stamp, language: language, raw: page.rawMode)
        self.url = url
        self.page = page
        self.language = language
    }

    deinit { indexJob?.cancel() }
}

struct StreamPage: NSViewControllerRepresentable {
    let document: StreamDocument
    let desk: Desk

    func makeNSViewController(context: Context) -> LeafglidePreview {
        let viewer = LeafglidePreview()
        viewer.onProgress = { [weak desk, id = document.id] fraction in
            desk?.streamPosition(fraction, id: id)
        }
        viewer.onFailure = { [weak desk, id = document.id] failure in
            desk?.streamFailed(failure, id: id)
        }
        document.viewer = viewer
        viewer.display(document.page, url: document.url, language: document.language)
        viewer.bindMarks(document.language) { [weak desk, id = document.id] action, view, rect in
            guard let desk, desk.stream?.id == id else { return }
            desk.marks.handle(action, in: view, at: rect)
        }
        viewer.setSelectionToolbarEnabled(desk.library.options.showSelectionToolbar)
        desk.marks.apply()
        viewer.bindCopy { [weak desk, id = document.id] in
            guard let desk, desk.stream?.id == id else { return }
            desk.copyStream(raw: desk.stream?.page.rawMode == true)
        }
        DispatchQueue.main.async { [weak viewer] in
            guard desk.stream === document else { return }
            desk.marks.followPending()
            if document.pendingSelection { viewer?.selectDocument(); document.pendingSelection = false }
            else if !desk.find && desk.jump == nil { viewer?.focusStream() }
        }
        return viewer
    }

    // The controller's Quick Look canvas starts at 1060 × 820. Let the
    // reader size it to the remaining space below the tab strip instead.
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: LeafglidePreview, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 480))
    }

    func updateNSViewController(_ viewer: LeafglidePreview, context: Context) {}
}
