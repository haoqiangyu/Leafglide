import AppKit
import ReaderCore

extension Desk {
    enum EditorPurpose {
        case open(URL)
        case preference
    }

    func editor(choose: Bool = false) {
        guard let window, let file = active.url, editorRequest == nil, window.attachedSheet == nil else { return }
        if !choose, let saved = library.editor {
            launchEditor(.saved(saved), for: file)
            return
        }
        chooseEditor(for: .open(file))
    }

    static func editorPanel(for purpose: EditorPurpose) -> (NSOpenPanel, NSButton?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        switch purpose {
        case .preference:
            panel.prompt = L("设为编辑器", "Choose editor")
            panel.message = L("选择在 Leafglide 中按 ⇧⌘E 时使用的编辑器。不会打开文档或更改系统默认应用。",
                              "Choose the editor for ⇧⌘E in Leafglide. This won’t open a file or change the system default.")
            return (panel, nil)
        case .open(let file):
            panel.prompt = L("用此应用打开", "Open in app")
            panel.message = L(
                "选择用于编辑「\(file.lastPathComponent)」的应用。", "Choose an editor for “\(file.lastPathComponent)”.")
            let remember = NSButton(
                checkboxWithTitle: L("在 Leafglide 中记住此编辑器", "Remember this editor in Leafglide"),
                target: nil, action: nil)
            if !Library.shared.canSavePreferences {
                remember.title = L("设置文件只读，仅打开本次", "Settings are read-only. Open once.")
                remember.isEnabled = false
            }
            remember.sizeToFit()
            panel.accessoryView = remember
            panel.isAccessoryViewDisclosed = true
            return (panel, remember)
        }
    }

    func chooseEditor(for purpose: EditorPurpose) {
        guard let window, editorRequest == nil, window.attachedSheet == nil else { return }
        let (panel, remember) = Self.editorPanel(for: purpose)
        let tab = active.id
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self, let url = panel.url, self.active.id == tab,
                app.desks.contains(where: { $0 === self })
            else { return }
            switch purpose {
            case .preference: self.setPreferredEditor(url)
            case .open(let file):
                self.launchEditor(.picked(url, remember: remember?.state == .on), for: file)
            }
        }
    }

    enum EditorInput {
        case saved(ExternalEditor)
        case picked(URL, remember: Bool)

        func prepare() throws -> (ExternalEditor, Scope) {
            switch self {
            case .saved(var item):
                let lease = try item.resolve()
                return (item, lease)
            case .picked(let url, _):
                let lease = Scope(url)
                return (try ExternalEditor(choosing: url), lease)
            }
        }
    }

    final class EditorRequest {
        let id = UUID()
        var job: BlockOperation?
        var handedOff = false
    }
    private static let editorQueue = WorkLane(limit: 2)

    func cancelEditorRequest() {
        guard let request = editorRequest else { return }
        if library.editorChoice == request.id { library.editorChoice = nil }
        request.job?.cancel()
        editorRequest = nil
        editorWait = nil
    }

    func setPreferredEditor(_ url: URL) {
        prepareEditor(.picked(url, remember: true), for: .preference)
    }

    func launchEditor(_ input: EditorInput, for file: URL) {
        guard active.url == file else { return }
        prepareEditor(input, for: .open(file))
    }

    private func prepareEditor(_ input: EditorInput, for purpose: EditorPurpose) {
        guard editorRequest == nil else { return }
        let request = EditorRequest()
        editorRequest = request
        if notice?.editorAction != nil { notice = nil }
        let tab = active.id
        let version = library.editorVersion
        if case .picked(_, true) = input { library.editorChoice = request.id }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(450)) { [weak self, weak request] in
            guard let self, let request, self.editorRequest === request else { return }
            self.showEditorWait(request)
        }
        // Resolving an application on an external volume can block. Keep the
        // work bounded and recheck the tab before asking macOS to open a file.
        let job = BlockOperation()
        request.job = job
        job.addExecutionBlock { [weak self, weak job, weak request] in
            guard job?.isCancelled == false else { return }
            let result = Result { try input.prepare() }
            DispatchQueue.main.async { [weak self, weak request] in
                guard let self, let request, self.editorRequest === request else { return }
                request.job = nil
                guard self.active.id == tab else { self.cancelEditorRequest(); return }
                if case .open(let file) = purpose, self.active.url != file { self.cancelEditorRequest(); return }
                if case .saved = input, self.library.editorVersion != version { self.cancelEditorRequest(); return }
                switch result {
                case .failure(let error):
                    self.cancelEditorRequest()
                    if case .saved = input, self.library.editorChoice == nil { self.library.editor = nil }
                    let message = (error as? ExternalEditor.Issue) == .reader
                        ? L("请选择 Leafglide 以外的编辑器", "Choose an editor other than Leafglide")
                        : L("编辑器不可用", "Editor unavailable")
                    self.notify(message, tone: .warning, editorAction: .choose(purpose))
                case .success(let (item, lease)):
                    switch purpose {
                    case .preference:
                        let latest = self.library.editorChoice == request.id
                        self.cancelEditorRequest()
                        guard latest else { return }
                        self.library.editor = item
                        guard self.library.canSavePreferences else {
                            self.notify(L("设置文件只读，本次使用 \(item.name)", "Settings are read-only. Using \(item.name) this session."), tone: .warning)
                            return
                        }
                        self.notify(L("已选择 \(item.name) · ⇧⌘E", "Selected \(item.name) · ⇧⌘E"), tone: .success)
                    case .open(let file):
                        self.openEditor(item, lease: lease, file: file, input: input, request: request, version: version)
                    }
                }
            }
        }
        Self.editorQueue.submit(job)
    }

    private func showEditorWait(_ request: EditorRequest) {
        let label = request.handedOff
            ? L("正在打开编辑器…", "Opening editor…")
            : L("正在查找编辑器…", "Locating editor…")
        editorWait = Notice(text: label, tone: .info, editorAction: .stop(request.id, sent: request.handedOff))
    }

    private func openEditor(
        _ item: ExternalEditor, lease: Scope, file: URL, input: EditorInput, request: EditorRequest, version: UUID
    ) {
        request.handedOff = true
        if editorWait != nil { showEditorWait(request) }
        NSWorkspace.shared.open([file], withApplicationAt: lease.url, configuration: .init()) {
            [weak self, weak request, fileLease = active.lease] application, error in
            defer { withExtendedLifetime((lease, fileLease)) {} }
            let success = error == nil && application != nil
            DispatchQueue.main.async { [weak self, weak request] in
                guard let self, let request, self.editorRequest === request else { return }
                let latest = self.library.editorChoice == request.id
                self.cancelEditorRequest()
                guard self.active.url == file else { return }
                guard success else {
                    self.notify(L("无法用 \(item.name) 打开文件", "Could not open the file in \(item.name)"),
                                tone: .warning, editorAction: .choose(.open(file)))
                    return
                }
                // Explicit choices across windows follow the user's order,
                // even when the OS finishes launching the older request first.
                switch input {
                case .picked(_, true) where latest: self.library.editor = item
                case .saved where self.library.editorVersion == version && self.library.editorChoice == nil:
                    if self.library.editor?.application.bookmark != item.application.bookmark
                        || self.library.editor?.application.url != item.application.url {
                        self.library.editor = item
                    }
                default: break
                }
            }
        }
    }
}

extension Desk {
    func performEditorAction(_ message: Notice) {
        guard let action = message.editorAction, (editorWait ?? notice)?.id == message.id else { return }
        switch action {
        case .choose(let purpose):
            guard window?.attachedSheet == nil, editorRequest == nil else { return }
            notice = nil
            if case .open(let url) = purpose, url != active.url { return }
            chooseEditor(for: purpose)
        case .stop(let id, let sent):
            guard let request = editorRequest, request.id == id, request.handedOff == sent else { return }
            cancelEditorRequest()
        }
    }
}
