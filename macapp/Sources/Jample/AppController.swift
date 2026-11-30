import AppKit
import WebKit

/// Owns the window and the stack's lifecycle: check Docker, start the compose stack, wait for the
/// server, show the web UI; pick the music and kept-slices folders; import; stop the stack on quit.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    enum Phase { case idle, starting, running, stopping }

    private var window: NSWindow!
    private var statusView: StatusView!
    private var webView: WKWebView!

    private var stack: Stack?
    private var phase: Phase = .idle
    private var startTask: Task<Void, Never>?
    private var dockerPoll: Task<Void, Never>?
    /// Set once we've run `compose up`, so quitting knows to run `compose down`.
    private var stackStarted = false

    private var importCommand: Command?
    private var importCancelled = false
    private var importedCount = 0

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = buildMenu()
        buildWindow()
        #if DEBUG
        DebugHooks.install(window: window, webView: webView) { [weak self] in self?.setMusicFolder($0) }
        #endif
        boot()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return true
    }

    private func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Jample"
        window.minSize = NSSize(width: 720, height: 480)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("JampleMainWindow")

        let container = NSView(frame: window.contentLayoutRect)
        container.autoresizingMask = [.width, .height]

        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled") // right-click > Inspect Element
        webView = WKWebView(frame: container.bounds, configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false
        webView.isHidden = true
        container.addSubview(webView)

        statusView = StatusView(frame: container.bounds)
        statusView.autoresizingMask = [.width, .height]
        container.addSubview(statusView)

        window.contentView = container
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Starting

    /// Checks Docker and settings, then starts the stack. Safe to call again (Try Again).
    private func boot(importAfter: Bool = false) {
        dockerPoll?.cancel()
        guard phase != .stopping else { return }
        showWeb(false)

        guard let cli = Docker.findCLI() else {
            stack = nil
            status("Jample needs Docker Desktop",
                   detail: "Jample runs its server in Docker. Install Docker Desktop for Mac (Apple Silicon), open it once, then come back here.",
                   actions: [.init(title: "Download Docker Desktop", isPrimary: true) { NSWorkspace.shared.open(Docker.downloadURL) },
                             .init(title: "Try Again", isPrimary: false) { [weak self] in self?.boot() }])
            return
        }
        let stack = Stack(cli: cli)
        self.stack = stack
        phase = .starting
        status("Starting Jample…", detail: "Checking Docker…", busy: true)

        startTask = Task {
            guard await stack.daemonIsRunning() else {
                phase = .idle
                waitForDocker()
                return
            }
            let config = StackConfig.load()
            guard config.musicDirIsValid else {
                phase = .idle
                askForMusicFolder(missing: config.musicDir)
                return
            }
            await start(stack, config: config, importAfter: importAfter)
        }
    }

    private func waitForDocker() {
        let canOpen = Docker.desktopAppURL != nil
        status("Docker Desktop isn't running",
               detail: canOpen ? "Jample will start as soon as Docker Desktop is up." : "Start Docker, and Jample will continue on its own.",
               busy: true,
               actions: canOpen ? [.init(title: "Open Docker Desktop", isPrimary: true) { Self.openDockerDesktop() }] : [])
        dockerPoll = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let stack, await stack.daemonIsRunning() {
                    if !Task.isCancelled { boot() }
                    return
                }
            }
        }
    }

    private static func openDockerDesktop() {
        guard let url = Docker.desktopAppURL else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func askForMusicFolder(missing: String?) {
        let detail: String
        if let missing {
            detail = "Jample can't find your music folder at \(missing). Choose where your music is. Jample only reads it and never changes it."
        } else {
            detail = "Choose the folder that holds your music. Jample reads the MP3s in it and never changes them."
        }
        status(missing == nil ? "Welcome to Jample" : "Where is your music?", detail: detail,
               actions: [.init(title: "Choose Music Folder…", isPrimary: true) { [weak self] in self?.chooseMusicFolder(nil) }])
    }

    private func start(_ stack: Stack, config: StackConfig, importAfter: Bool) async {
        phase = .starting
        for dir in config.writableDirs {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        guard Paths.composeFile != nil else {
            return fail("Jample is incomplete", detail: "compose.yml is missing from the app. Rebuild it with macapp/build.sh.")
        }

        let haveImage = await stack.imageExists(config.image)
        if config.image.contains("/") {
            // A published image (registry/owner/name). Pull on every start so a new release reaches
            // people who already have `latest`. With an image already here the check is capped at a
            // minute, and a failure (offline, registry down) just starts the copy we have.
            status("Starting Jample…",
                   detail: haveImage ? "Checking for updates…" : "Downloading the Jample server. This happens once and can take a few minutes.",
                   busy: true)
            let pull = await stack.pull(config: config, timeout: haveImage ? 60 : nil)
            if Task.isCancelled { return }
            if !pull.ok && !haveImage {
                let (title, detail) = friendlyComposeError(pull.output, port: config.port)
                return fail(title, detail: detail, log: pull.output)
            }
        } else if !haveImage {
            return fail("The Jample server isn't installed",
                        detail: "Docker has no image named \(config.image). Developers can build it with bin/build-release in the Jample repository.")
        }
        status("Starting Jample…", detail: "Starting the server…", busy: true)

        stackStarted = true
        let up = await stack.compose(["up", "-d", "--remove-orphans"], config: config).run()
        if Task.isCancelled { return }
        guard up.ok else {
            let (title, detail) = friendlyComposeError(up.output, port: config.port)
            return fail(title, detail: detail, log: up.output)
        }

        status("Starting Jample…", detail: "Waiting for the server to answer…", busy: true)
        guard await stack.waitForServer(config.url, timeout: 180) else {
            if Task.isCancelled { return }
            let logs = await stack.compose(["logs", "--tail", "40", "web"], config: config).run()
            return fail("The Jample server didn't start", detail: "It didn't answer on port \(config.port) within three minutes.", log: logs.output)
        }
        if Task.isCancelled { return }

        phase = .running
        status("Starting Jample…", detail: "Loading…", busy: true)
        webView.load(URLRequest(url: config.url))
        if importAfter { startImport() }
    }

    private func fail(_ title: String, detail: String, log: String? = nil) {
        phase = .idle
        showWeb(false)
        status(title, detail: detail,
               actions: [.init(title: "Try Again", isPrimary: true) { [weak self] in self?.boot() },
                         .init(title: "Choose Music Folder…", isPrimary: false) { [weak self] in self?.chooseMusicFolder(nil) }],
               log: log)
    }

    // MARK: - Music folder and import

    @objc func chooseMusicFolder(_ sender: Any?) {
        guard phase != .starting, phase != .stopping else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Your Music Folder"
        panel.message = "Jample reads the MP3s in this folder and its subfolders. It never changes them."
        panel.prompt = "Use This Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        if let current = StackConfig.load().musicDir {
            panel.directoryURL = URL(fileURLWithPath: current)
        } else {
            panel.directoryURL = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setMusicFolder(url.path)
        }
    }

    /// Writes JAMPLE_MUSIC_DIR, restarts the stack with it, then imports.
    private func setMusicFolder(_ path: String) {
        do {
            try EnvFile(url: Paths.envFile).set("JAMPLE_MUSIC_DIR", to: path)
        } catch {
            return fail("Couldn't save your settings", detail: error.localizedDescription)
        }
        stopImport()
        boot(importAfter: true)
    }

    // MARK: - Kept slices folder

    @objc func chooseKeepFolder(_ sender: Any?) {
        guard phase != .starting, phase != .stopping else { return }
        let panel = NSOpenPanel()
        panel.title = "Choose Kept Slices Folder"
        panel.message = "When you press Keep, Jample saves the slice as a WAV file in this folder."
        panel.prompt = "Use This Folder"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        let current = StackConfig.load().keepDir
        try? FileManager.default.createDirectory(atPath: current, withIntermediateDirectories: true)
        panel.directoryURL = URL(fileURLWithPath: current)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setKeepFolder(url.path)
        }
    }

    /// Writes JAMPLE_KEEP_DIR and restarts the stack so the new folder is mounted at /keep.
    private func setKeepFolder(_ path: String) {
        guard path != StackConfig.load().keepDir else { return }
        do {
            try EnvFile(url: Paths.envFile).set("JAMPLE_KEEP_DIR", to: path)
        } catch {
            return fail("Couldn't save your settings", detail: error.localizedDescription)
        }
        stopImport()
        boot()
    }

    @objc func revealKeepFolder(_ sender: Any?) {
        let dir = StackConfig.load().keepDir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true))
    }

    @objc func importMusic(_ sender: Any?) { startImport() }

    private func startImport() {
        guard phase == .running, importCommand == nil, let stack else { return }
        // $stdout.sync so progress lines arrive as they're printed, not when the import ends.
        let cmd = stack.compose(["exec", "-T", "web", "bin/rails", "runner", "$stdout.sync = true; Track.import_tracks"])
        importCommand = cmd
        importCancelled = false
        importedCount = 0
        window.subtitle = "Importing music…"
        Task {
            let result = await cmd.run { [weak self] line in
                guard let self else { return }
                if line.hasPrefix("track_path:") || line.hasPrefix("re-attaching:") {
                    self.importedCount += 1
                    self.window.subtitle = "Importing music… \(self.importedCount) new tracks"
                } else if line.hasSuffix("tracks to check") {
                    self.window.subtitle = "Importing music… checking \(line.split(separator: " ").first ?? "") files"
                }
            }
            importCommand = nil
            if importCancelled { window.subtitle = ""; return }
            if result.ok {
                window.subtitle = importedCount == 0 ? "Your library is up to date" : "Import finished: \(importedCount) new tracks"
            } else {
                window.subtitle = "Import stopped. File > Show Server Log has details."
                try? result.output.write(to: Paths.appDir.appendingPathComponent("import.log"), atomically: true, encoding: .utf8)
            }
        }
    }

    private func stopImport() {
        guard let cmd = importCommand else { return }
        importCancelled = true
        cmd.terminate()
        importCommand = nil
        window.subtitle = ""
    }

    // MARK: - Other menu commands

    @objc func reload(_ sender: Any?) {
        if phase == .running { webView.reload() } else { boot() }
    }

    @objc func openInBrowser(_ sender: Any?) {
        NSWorkspace.shared.open(StackConfig.load().url)
    }

    @objc func showServerLog(_ sender: Any?) {
        guard let stack else { return }
        Task {
            let logs = await stack.compose(["logs", "--no-color", "--tail", "500", "web"]).run()
            try? FileManager.default.createDirectory(at: Paths.appDir, withIntermediateDirectories: true)
            try? logs.output.write(to: Paths.serverLog, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(Paths.serverLog)
        }
    }

    @objc func revealSettings(_ sender: Any?) {
        if FileManager.default.fileExists(atPath: Paths.envFile.path) {
            NSWorkspace.shared.activateFileViewerSelecting([Paths.envFile])
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(chooseMusicFolder(_:)), #selector(chooseKeepFolder(_:)):
            return phase != .starting && phase != .stopping
        case #selector(importMusic(_:)): return phase == .running && importCommand == nil
        case #selector(openInBrowser(_:)): return phase == .running
        case #selector(showServerLog(_:)): return stack != nil && stackStarted
        case #selector(revealSettings(_:)): return FileManager.default.fileExists(atPath: Paths.envFile.path)
        default: return true
        }
    }

    // MARK: - Quitting: stop the stack

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if phase == .stopping { return .terminateLater }
        if importCommand != nil {
            let alert = NSAlert()
            alert.messageText = "Stop importing and quit?"
            alert.informativeText = "Tracks imported so far are kept. The next import picks up where this one stopped."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        guard let stack, stackStarted else { return .terminateNow }

        startTask?.cancel()
        dockerPoll?.cancel()
        stopImport()
        phase = .stopping
        showWeb(false)
        window.subtitle = ""
        status("Stopping Jample…", detail: "Your library and patches are kept.", busy: true)
        Task {
            let down = stack.compose(["down"])
            let timeout = Task { try? await Task.sleep(nanoseconds: 60_000_000_000); down.terminate() }
            _ = await down.run()
            timeout.cancel()
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // MARK: - Helpers

    private func status(_ title: String, detail: String = "", busy: Bool = false,
                        actions: [StatusView.Action] = [], log: String? = nil) {
        statusView.show(title: title, detail: detail, busy: busy, actions: actions, log: log)
    }

    private func showWeb(_ visible: Bool) {
        webView.isHidden = !visible
        statusView.isHidden = visible
    }

    private func buildMenu() -> NSMenu {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Jample", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Jample", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Jample", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenu: appMenu, title: "Jample")

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Choose Music Folder…", action: #selector(chooseMusicFolder(_:)), keyEquivalent: "o")
        file.addItem(withTitle: "Import New Music", action: #selector(importMusic(_:)), keyEquivalent: "i")
        file.addItem(.separator())
        file.addItem(withTitle: "Choose Kept Slices Folder…", action: #selector(chooseKeepFolder(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Show Kept Slices in Finder", action: #selector(revealKeepFolder(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Open in Browser", action: #selector(openInBrowser(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Show Server Log", action: #selector(showServerLog(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Show Settings File in Finder", action: #selector(revealSettings(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenu: file, title: "File")

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenu: edit, title: "Edit")

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Reload", action: #selector(reload(_:)), keyEquivalent: "r")
        main.addItem(submenu: view, title: "View")

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        main.addItem(submenu: windowMenu, title: "Window")
        NSApp.windowsMenu = windowMenu

        return main
    }
}

private extension NSMenu {
    func addItem(submenu: NSMenu, title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        addItem(item)
    }
}

// MARK: - Web view

extension AppController: WKNavigationDelegate, WKUIDelegate {
    private func isLocal(_ url: URL?) -> Bool {
        guard let host = url?.host else { return true }
        return host == "127.0.0.1" || host == "localhost"
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if phase == .running { showWeb(true) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard phase == .running else { return }
        fail("Lost contact with the Jample server", detail: error.localizedDescription)
    }

    /// Links to other sites open in the default browser, not inside Jample.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, !isLocal(url), action.targetFrame?.isMainFrame ?? true {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
        } else {
            decisionHandler(.allow)
        }
    }

    /// target="_blank" and window.open: open in the default browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { NSWorkspace.shared.open(url) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void) {
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    /// <input type="file">.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }
}
