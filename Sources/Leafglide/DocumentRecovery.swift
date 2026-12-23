import AppKit
import ReaderCore
import UniformTypeIdentifiers

// Different Markdown editors can register different UTIs for the same
// extension. Let the panel browse normally and filter on the filename.
final class DocumentPicker: NSObject, NSOpenSavePanelDelegate {
    static let shared = DocumentPicker()

    static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, !url.hasDirectoryPath else { return false }
        let ext = url.pathExtension.lowercased()
        return ext == "txt" || Paths.extensions.contains(ext)
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        Self.acceptsFileOrDirectory(url)
    }

    static func acceptsFileOrDirectory(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if url.hasDirectoryPath || accepts(url) { return true }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func configure(_ panel: NSOpenPanel, multiple: Bool, directories: Bool = false) {
        panel.canChooseDirectories = directories
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = multiple
        panel.allowedContentTypes = []
        panel.delegate = shared
    }
}

extension Desk {
    func copyLastReadable() {
        guard lastReadable, let doc else { return }
        copy(doc.source.text, kind: .source)
    }

    static let recoveryWrites = DispatchQueue(label: "app.leafglide.recovery", qos: .userInitiated)

    func saveLastReadable() {
        guard lastReadable, let source = doc?.source, let old = active.url,
            let window, window.attachedSheet == nil else { return }
        let tab = active.id
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: old.pathExtension) ?? .plainText]
        panel.nameFieldStringValue = old.lastPathComponent
        panel.canCreateDirectories = true
        // Keep the revision the user saw, even if the watcher reloads during the sheet.
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let destination = panel.url else { return }
            self?.saveRecoveryCopy(source, to: destination, replacing: old, tab: tab)
        }
    }

    func saveRecoveryCopy(_ source: Source, to destination: URL, replacing old: URL, tab: UUID) {
        Self.recoveryWrites.async { [weak self] in
            let result = Result { try source.writeRecoveryCopy(to: destination) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch result {
                case .success:
                    guard self.active.id == tab, self.active.url == old else { return }
                    self.notify(L("已保存副本", "Copy saved"), tone: .success)
                    guard self.doc?.revision == source.revision else { return }
                    self.reconnect(destination, replacing: old, tab: tab, savedDigest: source.digest)
                case .failure(let error):
                    if let window = self.window {
                        NSAlert(error: error).beginSheetModal(for: window)
                    }
                }
            }
        }
    }

    var canLocate: Bool {
        guard !error.isEmpty else { return false }
        switch accessIssue {
        case .missing, .permission, .unreadable: return true
        case nil: return doc == nil
        default: return false
        }
    }

    func locate() {
        guard let window, let old = active.url else { return }
        let panel = NSOpenPanel()
        DocumentPicker.configure(panel, multiple: false)
        panel.directoryURL = old.deletingLastPathComponent()
        panel.prompt = L("重新定位", "Locate")
        panel.message = L(
            "选择「\(old.lastPathComponent)」的新位置。成功读取后将在当前标签继续阅读。",
            "Choose the new location of “\(old.lastPathComponent)”. Reading will resume in this tab once the file loads."
        )
        let id = active.id
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.reconnect(url, replacing: old, tab: id)
        }
    }

    // The candidate gets an independent lease. The original tab, file
    // presenter, history and readable snapshot remain intact until commit.
    struct Replacement {
        let lease: Scope
        let savedDigest: Data?
    }

    func reconnect(_ url: URL, replacing old: URL, tab: UUID, savedDigest: Data? = nil) {
        guard active.id == tab, active.url == old, DocumentPicker.accepts(url)
        else { return }
        let scope = Scope(url)
        if tabs.contains(where: { $0 !== active && $0.url.map { Paths.same($0, url) } == true }) {
            notify(L("该文件已在其他标签打开", "File already open in another tab"))
            return
        }
        guard !copying else {
            notify(L("请在复制完成后重新定位", "Locate the file after copying finishes"))
            return
        }
        load(manual: true, replacement: Replacement(lease: scope, savedDigest: savedDigest))
    }

    func migrateLocation(_ old: URL, to ref: Reference, savedCopy: Bool = false) {
        if old != ref.url {
            // A resolved bookmark may spell the same path differently. Carry
            // the ranges forward, then validate their digests on restoration.
            if let saved = active.savedSelection?.relocated(from: old, to: ref.url) { active.savedSelection = saved }
            if let saved = active.headerSelection?.relocated(from: old, to: ref.url) { active.headerSelection = saved }
            if active.matchAnchor?.url == old { active.matchAnchor?.url = ref.url }
        }
        active.place?.ref = ref
        updateTabNames()
        for tab in tabs where !savedCopy || tab === active {
            for i in tab.back.indices where tab.back[i].ref.url == old { tab.back[i].ref = ref }
            for i in tab.forward.indices where tab.forward[i].ref.url == old { tab.forward[i].ref = ref }
        }
        SnapshotCache.shared.remove(old, for: active.id)
        if ref.url != old { SnapshotCache.shared.remove(ref.url, for: active.id) }
        if savedCopy && accessIssue != .missing {
            library.note(ref)
        } else {
            library.moved(old, to: ref)
        }
        window?.representedURL = ref.url
        window?.title = ref.url.lastPathComponent
        objectWillChange.send()
    }

    func allowFolder(_ folderURL: URL, for tab: UUID, document: URL?) {
        guard active.id == tab, active.url == document, let document else { return }
        library.allow(folderURL)
        // A watcher created without file or parent access has no descriptors.
        // Acquire a fresh scope and register the newly accessible file even
        // when the previous presenter's retries have already expired.
        if accessIssue == .permission || accessIssue == .missing || accessIssue == .unreadable {
            reconnect(document, replacing: document, tab: tab)
        } else {
            load(manual: true)
        }
    }
}
