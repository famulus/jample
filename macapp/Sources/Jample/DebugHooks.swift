#if DEBUG
import AppKit
import WebKit

/// Debug builds only (CONFIG=debug ./build.sh): lets a script check the app without clicking.
///   kill -USR1 <pid>   writes a PNG of the window to $JAMPLE_DEBUG_DIR/window.png
///   kill -USR2 <pid>   sets the music folder to the path in $JAMPLE_DEBUG_DIR/music_dir,
///                      as if picked in the folder panel
///   kill -INT <pid>    quits as File > Quit does (stops the server first)
///   kill -ALRM <pid>   closes the window as its close button does (which also quits)
///   kill -HUP <pid>    runs File > Install Ableton Device…; the replace question is answered by
///                      $JAMPLE_DEBUG_DIR/replace_device ("replace" or "cancel") if that file
///                      exists, and the files it would show in Finder are written to
///                      $JAMPLE_DEBUG_DIR/revealed instead. If an old JampleThin.amxd is in the
///                      folder, $JAMPLE_DEBUG_DIR/old_device ("trash" or "keep") answers whether to
///                      trash it, and what was trashed is written to $JAMPLE_DEBUG_DIR/trashed
@MainActor
enum DebugHooks {
    private static var sources: [DispatchSourceSignal] = []

    static func install(window: NSWindow, webView: WKWebView, setMusicFolder: @escaping (String) -> Void) {
        guard let dir = ProcessInfo.processInfo.environment["JAMPLE_DEBUG_DIR"] else { return }
        let base = URL(fileURLWithPath: dir)
        // Weak, so these hooks don't keep the window alive longer than a release build would.
        on(SIGUSR1) { [weak window, weak webView] in
            guard let window, let webView else { return }
            snapshot(window: window, webView: webView, to: base.appendingPathComponent("window.png"))
        }
        // Not NSApp.terminate directly: inside this main-queue callback the main queue can't run the
        // task that answers .terminateLater, so quitting would hang. A run-loop perform is outside it.
        on(SIGINT) { RunLoop.main.perform { NSApp.terminate(nil) } }
        on(SIGALRM) { [weak window] in RunLoop.main.perform { window?.performClose(nil) } }
        on(SIGHUP) { [weak window] in if let window { DeviceInstaller.run(window: window) } }
        on(SIGUSR2) {
            if let path = try? String(contentsOf: base.appendingPathComponent("music_dir"), encoding: .utf8) {
                setMusicFolder(path.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    private static var dir: URL? {
        ProcessInfo.processInfo.environment["JAMPLE_DEBUG_DIR"].map { URL(fileURLWithPath: $0) }
    }

    /// A scripted answer from $JAMPLE_DEBUG_DIR/<name>, if that file exists.
    static func answer(_ name: String) -> String? {
        guard let url = dir?.appendingPathComponent(name) else { return nil }
        return (try? String(contentsOf: url, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Writes text to $JAMPLE_DEBUG_DIR/<name>. Returns false (doing nothing) outside a scripted run.
    static func record(_ name: String, _ text: String) -> Bool {
        guard let url = dir?.appendingPathComponent(name) else { return false }
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    private static func on(_ sig: Int32, _ handler: @escaping @MainActor () -> Void) {
        signal(sig, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { handler() } }
        source.resume()
        sources.append(source)
    }

    private static func snapshot(window: NSWindow, webView: WKWebView, to url: URL) {
        let write: (NSImage) -> Void = { image in
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return }
            try? png.write(to: url)
        }
        if !webView.isHidden {
            webView.takeSnapshot(with: nil) { image, _ in if let image { write(image) } }
        } else if let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            let image = NSImage(size: view.bounds.size)
            image.addRepresentation(rep)
            write(image)
        }
    }
}
#endif
