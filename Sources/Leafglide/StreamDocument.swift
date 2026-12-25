import ReaderCore
import ReaderPreview
import SwiftUI

/// Each activation owns its viewport. Never publish a slice as a whole
/// Snapshot (notably for search, recovery copies or revision comparisons).
struct StreamDocument: Identifiable {
    let id = UUID()
    let url: URL
    let page: LeafglidePreview.Prepared
    let language: ReaderLanguage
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
        viewer.display(document.page, url: document.url, language: document.language)
        return viewer
    }

    // The controller's Quick Look canvas starts at 1060 × 820. Let the
    // reader size it to the remaining space below the tab strip instead.
    func sizeThatFits(_ proposal: ProposedViewSize, nsViewController: LeafglidePreview, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 640, height: 480))
    }

    func updateNSViewController(_ viewer: LeafglidePreview, context: Context) {}
}
