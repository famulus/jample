#if DEBUG
import AppKit
import WebKit

/// Debug builds only (CONFIG=debug ./build.sh): lets a script check the app without clicking.
///   kill -USR1 <pid>   writes a PNG of the window to $JAMPLE_DEBUG_DIR/window.png
///   kill -USR2 <pid>   sets the music folder to the path in $JAMPLE_DEBUG_DIR/music_dir,
///                      as if picked in the folder panel
///   kill -INT <pid>    quits as File > Quit does (stops the server first)
@MainActor
enum DebugHooks {
    private static var sources: [DispatchSourceSignal] = []

    static func install(window: NSWindow, webView: WKWebView, setMusicFolder: @escaping (String) -> Void) {
        guard let dir = ProcessInfo.processInfo.environment["JAMPLE_DEBUG_DIR"] else { return }
        let base = URL(fileURLWithPath: dir)
        on(SIGUSR1) { snapshot(window: window, webView: webView, to: base.appendingPathComponent("window.png")) }
        // Not NSApp.terminate directly: inside this main-queue callback the main queue can't run the
        // task that answers .terminateLater, so quitting would hang. A run-loop perform is outside it.
        on(SIGINT) { RunLoop.main.perform { NSApp.terminate(nil) } }
        on(SIGUSR2) {
            if let path = try? String(contentsOf: base.appendingPathComponent("music_dir"), encoding: .utf8) {
                setMusicFolder(path.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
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
