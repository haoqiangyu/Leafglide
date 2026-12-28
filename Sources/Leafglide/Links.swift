import AppKit
import ReaderCore
import ReaderRendering

extension Desk {
    func linkWarning(_ message: String, address: String) {
        notify(message, tone: .warning, linkAddress: address.isEmpty ? nil : address)
    }

    func revealLink(_ url: URL, address: String) {
        guard url.isFileURL else { return }
        // Finder can reveal a file outside the reader's sandbox. A failed
        // metadata lookup alone doesn't imply that the file is missing.
        var info = stat()
        let failure = lstat(url.path, &info) == 0 ? 0 : errno
        if failure == ENOENT || failure == ENOTDIR {
            linkWarning(L("找不到文件", "File not found"), address: address)
        } else if !NSWorkspace.shared.selectFile(url.path, inFileViewerRootedAtPath: "") {
            let denied = failure == EACCES || failure == EPERM
            linkWarning(denied ? L("需要文件访问权限", "Permission required") : L("无法打开链接", "Couldn’t open link"),
                        address: address)
        }
    }

    func openExternal(_ url: URL, address: String, confirm: Bool) {
        guard !url.isFileURL, let window, window.attachedSheet == nil, let revision = doc?.revision else { return }
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(toOpen: url), app != Bundle.main.bundleURL else {
            linkWarning(L("没有可打开此链接的应用", "No app can open this link"), address: address)
            return
        }
        let approval = LinkApproval(revision: revision, url: url, application: app)
        if !confirm || approval.map(active.linkApprovals.contains) == true {
            launchLink(url, address: address, app: app)
            return
        }

        let name = FileManager.default.displayName(atPath: app.path)
        let alert = LinkPrompt.make(url: url, appName: name, canRemember: approval != nil, language: library.language)
        alert.icon = workspace.icon(forFile: app.path)
        alert.beginSheetModal(for: window) { [weak self, weak window, weak tab = active] result in
            guard let self, let window, self.window === window, self.active === tab, self.doc?.revision == revision
            else { return }
            if result == .alertSecondButtonReturn {
                self.copy(address, kind: .link)
                return
            }
            guard result == .alertFirstButtonReturn else { return }
            let remember = alert.suppressionButton?.state == .on
            self.launchLink(url, address: address, app: app, remember: remember ? approval : nil)
        }
    }

    private func launchLink(_ url: URL, address: String, app: URL, remember: LinkApproval? = nil) {
        let revision = doc?.revision
        // Pin the handler that was shown, even if a default changes mid-sheet.
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init()) {
            [weak self, weak tab = active] application, error in
            let success = application != nil && error == nil
            DispatchQueue.main.async {
                guard let self, let tab, self.active === tab, self.doc?.revision == revision else { return }
                if !success {
                    self.linkWarning(L("无法打开链接", "Couldn’t open link"), address: address)
                } else if let remember {
                    tab.linkApprovals.insert(remember)
                }
            }
        }
    }
}
