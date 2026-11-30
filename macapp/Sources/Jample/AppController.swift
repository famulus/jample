import AppKit
import WebKit

/// Owns the window and the server's lifecycle: start the bundled server, wait for it, show the web
/// UI; pick the music and kept-slices folders; import; stop the server on quit.
@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    enum Phase { case idle, starting, running, stopping }

    private var window: NSWindow!
    private var statusView: StatusView!
    private var webView: WKWebView!

    private var server: ServerProcess?
    private var phase: Phase = .idle
    private var startTask: Task<Void, Never>?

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
        // We keep a strong reference, so AppKit mustn't also release the window when it closes.
        // (It does by default for windows made in code; quitting then touched a freed window.)
        window.isReleasedWhenClosed = false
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

    /// Checks the runtime and settings, then (re)starts the server. Safe to call again (Try Again,
    /// a new music or keep folder): a running server is stopped first.
    private func boot(importAfter: Bool = false) {
        guard phase != .stopping else { return }
        startTask?.cancel()
        showWeb(false)

        guard let launcher = Runtime.launcher, let runtime = Runtime.dir else {
            phase = .idle
            status("Jample is incomplete",
                   detail: "The Jample server is missing from the app. Developers: run macapp/build-runtime.sh, then macapp/build.sh.")
            return
        }
        phase = .starting
        status("Starting Jample…", detail: "Starting the server…", busy: true)

        startTask = Task {
            if let old = server {
                server = nil
                await old.stop()
            }
            if Task.isCancelled { return }
            let config = ServerConfig.load()
            guard config.musicDirIsValid else {
                phase = .idle
                askForMusicFolder(missing: config.musicDir)
                return
            }
            await start(launcher: launcher, runtime: runtime, config: config, importAfter: importAfter)
        }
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

    private func start(launcher: URL, runtime: URL, config: ServerConfig, importAfter: Bool) async {
        phase = .starting
        for dir in config.writableDirs {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        // A server left running by a crashed or killed copy of the app would hold the port.
        _ = await ServerProcess.clearStalePid(runtime: runtime)
        if Task.isCancelled { return }
        if ServerProcess.portInUse(config.port) {
            return fail("Port \(config.port) is already in use",
                        detail: "Another copy of Jample, or the Jample development stack, may be running. Stop it and click Try Again.")
        }

        let server = ServerProcess(launcher: launcher, config: config)
        server.onUnexpectedExit = { [weak self, weak server] code in
            guard let self, let server, self.server === server else { return }
            self.server = nil
            self.stopImport()
            self.fail(self.phase == .running ? "The Jample server stopped" : "The Jample server didn't start",
                      detail: "It exited with status \(code). File > Show Server Log has the details.",
                      log: ServerProcess.logTail())
        }
        do {
            try server.start()
        } catch {
            return fail("Jample couldn't start", detail: error.localizedDescription)
        }
        self.server = server

        status("Starting Jample…", detail: "Waiting for the server to answer…", busy: true)
        guard await server.waitUntilReady(timeout: 120) else {
            if Task.isCancelled || !server.isRunning { return } // cancelled, or onUnexpectedExit reported it
            self.server = nil
            await server.stop()
            return fail("The Jample server didn't start", detail: "It didn't answer on port \(config.port) within two minutes.",
                        log: ServerProcess.logTail())
        }
        if Task.isCancelled { return }

        phase = .running
        status("Starting Jample…", detail: "Loading…", busy: true)
        // Skip WebKit's disk cache for the page itself: Rails sends index.html without
        // Cache-Control, so WebKit may reuse a copy from an earlier build and keep loading that
        // build's UI. The hashed assets it points at stay cacheable.
        webView.load(URLRequest(url: config.url, cachePolicy: .reloadIgnoringLocalCacheData))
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
        if let current = ServerConfig.load().musicDir {
            panel.directoryURL = URL(fileURLWithPath: current)
        } else {
            panel.directoryURL = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setMusicFolder(url.path)
        }
    }

    /// Writes JAMPLE_MUSIC_DIR, restarts the server with it, then imports.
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
        let current = ServerConfig.load().keepDir
        try? FileManager.default.createDirectory(atPath: current, withIntermediateDirectories: true)
        panel.directoryURL = URL(fileURLWithPath: current)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.setKeepFolder(url.path)
        }
    }

    /// Writes JAMPLE_KEEP_DIR and restarts the server so Keep saves there.
    private func setKeepFolder(_ path: String) {
        guard path != ServerConfig.load().keepDir else { return }
        do {
            try EnvFile(url: Paths.envFile).set("JAMPLE_KEEP_DIR", to: path)
        } catch {
            return fail("Couldn't save your settings", detail: error.localizedDescription)
        }
        stopImport()
        boot()
    }

    @objc func revealKeepFolder(_ sender: Any?) {
        let dir = ServerConfig.load().keepDir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: dir, isDirectory: true))
    }

    @objc func importMusic(_ sender: Any?) { startImport() }

    @objc func installDevice(_ sender: Any?) { DeviceInstaller.run(window: window) }

    private func startImport() {
        guard phase == .running, importCommand == nil, let server else { return }
        let cmd = server.importCommand()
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
                window.subtitle = "Import stopped. Its output is in import.log next to the settings file."
                try? result.output.write(to: Paths.importLog, atomically: true, encoding: .utf8)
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
        NSWorkspace.shared.open(ServerConfig.load().url)
    }

    @objc func showServerLog(_ sender: Any?) {
        guard FileManager.default.fileExists(atPath: Paths.serverLog.path) else { return }
        NSWorkspace.shared.open(Paths.serverLog)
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
        case #selector(showServerLog(_:)): return FileManager.default.fileExists(atPath: Paths.serverLog.path)
        case #selector(installDevice(_:)): return DeviceInstaller.bundledFiles != nil
        case #selector(revealSettings(_:)): return FileManager.default.fileExists(atPath: Paths.envFile.path)
        default: return true
        }
    }

    // MARK: - Quitting: stop the server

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
        startTask?.cancel()
        stopImport()
        guard let server else { return .terminateNow }

        phase = .stopping
        showWeb(false)
        window.subtitle = ""
        status("Stopping Jample…", detail: "Your library and patches are kept.", busy: true)
        Task {
            await server.stop()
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
        file.addItem(withTitle: "Install Ableton Device…", action: #selector(installDevice(_:)), keyEquivalent: "")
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
