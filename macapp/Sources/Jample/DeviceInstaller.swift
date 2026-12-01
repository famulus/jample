import AppKit

/// Installs the JampleLive Max for Live device (bundled at Contents/Resources/MaxDevice by build.sh)
/// into Ableton Live's User Library, so it shows up in Live's browser under Max Instrument.
/// The .amxd and jample_reveal.js always go together: the device's node.script loads the .js from
/// the device's own folder.
@MainActor
enum DeviceInstaller {
    static let files = ["JampleLive.amxd", "jample_reveal.js"]

    /// Names the device had before. An install into a folder that still has one of these offers
    /// to move it to the Trash, so Live's browser doesn't list the old and the new device side by
    /// side. jample_reveal.js isn't listed: the new device uses it too.
    static let oldFiles = ["JampleThin.amxd"]

    /// The bundled copies, or nil if the app was built without them.
    static var bundledFiles: [URL]? {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("MaxDevice") else { return nil }
        let urls = files.map { dir.appendingPathComponent($0) }
        return urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) } ? urls : nil
    }

    /// Live's default User Library. $JAMPLE_ABLETON_USER_LIBRARY overrides it (for testing).
    static var userLibrary: URL {
        if let custom = ProcessInfo.processInfo.environment["JAMPLE_ABLETON_USER_LIBRARY"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Music/Ableton/User Library", isDirectory: true)
    }

    static var defaultTarget: URL {
        userLibrary.appendingPathComponent("Presets/Instruments/Max Instrument", isDirectory: true)
    }

    enum State { case missing, same, different }

    /// Whether the files in `folder` are absent, identical to the bundled ones, or different.
    static func state(in folder: URL, bundled: [URL]) -> State {
        let fm = FileManager.default
        let installed = bundled.map { folder.appendingPathComponent($0.lastPathComponent) }
        if !installed.contains(where: { fm.fileExists(atPath: $0.path) }) { return .missing }
        let same = zip(bundled, installed).allSatisfy { fm.contentsEqual(atPath: $0.path, andPath: $1.path) }
        return same ? .same : .different
    }

    /// Copies the bundled files into `folder` (created if needed), replacing what's there.
    static func copy(_ bundled: [URL], into folder: URL) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return try bundled.map { source in
            let target = folder.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.copyItem(at: source, to: target)
            return target
        }
    }

    // MARK: - The menu command

    /// File > Install Ableton Device…: into the default folder if Live's User Library exists,
    /// otherwise into a folder the user picks. Asks before replacing a different version.
    static func run(window: NSWindow) {
        guard let bundled = bundledFiles else {
            return alert(window, "The Ableton device is missing from the app",
                         "Rebuild Jample.app with macapp/build.sh.")
        }
        if FileManager.default.fileExists(atPath: userLibrary.path) {
            install(bundled, into: defaultTarget, window: window)
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Where to Put the Ableton Device"
        panel.message = "Jample couldn't find Ableton Live's User Library. Choose a folder for JampleLive.amxd; "
            + "you can drag it into Live from there."
        panel.prompt = "Install Here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let folder = panel.url else { return }
            install(bundled, into: folder, window: window)
        }
    }

    private static func install(_ bundled: [URL], into folder: URL, window: NSWindow) {
        switch state(in: folder, bundled: bundled) {
        case .same:
            reveal(bundled.map { folder.appendingPathComponent($0.lastPathComponent) })
            offerToTrashOldDevice(in: folder, window: window)
        case .missing:
            finishInstall(bundled, into: folder, window: window)
        case .different:
            confirmReplace(in: folder, window: window) { replace in
                if replace { finishInstall(bundled, into: folder, window: window) }
            }
        }
    }

    private static func finishInstall(_ bundled: [URL], into folder: URL, window: NSWindow) {
        do {
            reveal(try copy(bundled, into: folder))
        } catch {
            return alert(window, "Couldn't install the Ableton device", error.localizedDescription)
        }
        offerToTrashOldDevice(in: folder, window: window)
    }

    /// The device files from before the rename that are in `folder`.
    static func oldDevices(in folder: URL) -> [URL] {
        oldFiles.map { folder.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// The device used to be called JampleThin. Its file is left alone unless the user says so:
    /// Live sets saved with it load it from that file, and would show it as missing without it.
    /// Moved to the Trash rather than deleted, so it can be put back.
    private static func offerToTrashOldDevice(in folder: URL, window: NSWindow) {
        let old = oldDevices(in: folder)
        guard !old.isEmpty else { return }
        confirmTrash(old, window: window) { trash in
            guard trash else { return }
            do {
                for url in old { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
                #if DEBUG
                _ = DebugHooks.record("trashed", old.map(\.path).joined(separator: "\n"))
                #endif
            } catch {
                alert(window, "Couldn't move the old device to the Trash", error.localizedDescription)
            }
        }
    }

    private static func confirmTrash(_ old: [URL], window: NSWindow, then: @escaping (Bool) -> Void) {
        #if DEBUG
        if let answer = DebugHooks.answer("old_device") { return then(answer == "trash") }
        #endif
        let alert = NSAlert()
        alert.messageText = "Move the old JampleThin device to the Trash?"
        alert.informativeText = "JampleThin is now called JampleLive. The old "
            + old.map(\.lastPathComponent).joined(separator: ", ")
            + " is still in this folder, so Live's browser shows both. Live sets that use JampleThin "
            + "load it from that file: keep it until you've swapped JampleLive into those sets."
        alert.addButton(withTitle: "Keep It")
        alert.addButton(withTitle: "Move to Trash")
        alert.beginSheetModal(for: window) { then($0 == .alertSecondButtonReturn) }
    }

    private static func confirmReplace(in folder: URL, window: NSWindow, then: @escaping (Bool) -> Void) {
        #if DEBUG
        if let answer = DebugHooks.answer("replace_device") { return then(answer == "replace") }
        #endif
        let alert = NSAlert()
        alert.messageText = "Replace the Jample device in this folder?"
        alert.informativeText = "\(folder.path) already has a different JampleLive.amxd. Replacing it installs the one "
            + "that comes with this version of Jample. Live sets that use the device keep working."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { then($0 == .alertFirstButtonReturn) }
    }

    private static func reveal(_ urls: [URL]) {
        #if DEBUG
        if DebugHooks.record("revealed", urls.map(\.path).joined(separator: "\n")) { return }
        #endif
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    private static func alert(_ window: NSWindow, _ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
    }
}
