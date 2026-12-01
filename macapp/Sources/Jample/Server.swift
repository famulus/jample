import Darwin
import Foundation

/// The native server runtime for this Mac's architecture, bundled at
/// Contents/Resources/runtime-arm64 or runtime-x86_64 (built by macapp/build-runtime.sh, copied in
/// by build.sh). The app is universal, so this is decided by the slice that's running.
enum Runtime {
    /// $JAMPLE_RUNTIME_DIR points a build at another runtime folder (e.g. macapp/build/runtime).
    static var dir: URL? {
        if let custom = ProcessInfo.processInfo.environment["JAMPLE_RUNTIME_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return Bundle.main.url(forResource: "runtime-\(arch)", withExtension: nil)
    }

    #if arch(x86_64)
    static let arch = "x86_64"
    #else
    static let arch = "arm64"
    #endif

    /// bin/jample-server: `serve` (the default) or `import`.
    static var launcher: URL? {
        guard let url = dir?.appendingPathComponent("bin/jample-server"),
              FileManager.default.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }
}

/// The Jample server as a child process: bin/jample-server, which prepares the database and runs
/// puma on 127.0.0.1. Its output goes to server.log in the app's folder.
@MainActor
final class ServerProcess {
    let launcher: URL
    let config: ServerConfig
    /// Called if the server exits on its own, with its exit status. Not called after stop().
    var onUnexpectedExit: ((Int32) -> Void)?

    private var process: Process?
    private var stopping = false

    init(launcher: URL, config: ServerConfig) {
        self.launcher = launcher
        self.config = config
    }

    var isRunning: Bool { process?.isRunning ?? false }

    /// What jample-server needs, and nothing else from the app's environment.
    var environment: [String: String] {
        let ours = ProcessInfo.processInfo.environment
        var env: [String: String] = [:]
        for key in ["HOME", "USER", "LOGNAME", "TMPDIR"] { env[key] = ours[key] }
        env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        // Apps opened from Finder get no LANG, and Ruby would then read file names as ASCII.
        let lang = ours["LANG"] ?? ""
        env["LANG"] = lang.uppercased().contains("UTF-8") ? lang : "en_US.UTF-8"
        env["MUSIC_DIR"] = config.musicDir
        env["KEEP_DIR"] = config.keepDir
        env["SLICE_DIR"] = config.slicesDir
        env["JAMPLE_PORT"] = String(config.port)
        env["JAMPLE_STATE_DIR"] = Paths.appDir.path
        return env
    }

    /// Starts the server. The previous run's log is kept as server.previous.log.
    func start() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.appDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: Paths.serverLog.path) {
            try? fm.removeItem(at: Paths.previousServerLog)
            try? fm.moveItem(at: Paths.serverLog, to: Paths.previousServerLog)
        }
        fm.createFile(atPath: Paths.serverLog.path, contents: nil)
        let log = try FileHandle(forWritingTo: Paths.serverLog)

        let process = Process()
        process.executableURL = launcher
        process.arguments = ["serve"]
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = log
        process.standardError = log
        process.terminationHandler = { [weak self] proc in
            try? log.close()
            let status = proc.terminationStatus
            Task { @MainActor in
                guard let self, !self.stopping else { return }
                self.onUnexpectedExit?(status)
            }
        }
        stopping = false
        try process.run()
        self.process = process
    }

    /// Asks the server to stop (SIGTERM, which puma handles gracefully), and kills it if it's
    /// still running after `grace` seconds.
    func stop(grace: TimeInterval = 5) async {
        stopping = true
        guard let process, process.isRunning else { return }
        process.terminate()
        let deadline = Date().addingTimeInterval(grace)
        while process.isRunning && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
        }
        // puma removes its pid file on a clean stop; after SIGKILL it's left behind.
        try? FileManager.default.removeItem(at: Paths.serverPid)
    }

    /// Polls until the server answers with anything but a server error. Gives up early if the
    /// process exits.
    func waitUntilReady(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var request = URLRequest(url: config.url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        while Date() < deadline {
            if Task.isCancelled || !isRunning { return false }
            if let (_, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode < 500 {
                return true
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    /// `jample-server import`, run beside the server with the same settings.
    func importCommand() -> Command {
        Command(launcher.path, ["import"], environment: environment)
    }

    // MARK: - Before starting

    /// A server.pid left by a run that didn't stop cleanly (the app crashed or was killed). If that
    /// process is still running from this runtime it's an orphan holding the port: stop it.
    /// Otherwise the file is just stale. Returns true if it stopped an orphan.
    static func clearStalePid(runtime: URL) async -> Bool {
        let pidFile = Paths.serverPid
        defer { try? FileManager.default.removeItem(at: pidFile) }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0,
              kill(pid, 0) == 0,
              let path = executablePath(of: pid),
              path.hasPrefix(runtime.resolvingSymlinksInPath().path + "/") else { return false }
        kill(pid, SIGTERM)
        for _ in 0..<50 where kill(pid, 0) == 0 {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        return true
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return URL(fileURLWithPath: String(cString: buffer)).resolvingSymlinksInPath().path
    }

    /// True if something already accepts connections on the port (the dev stack, another copy).
    static func portInUse(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    /// The last lines of server.log, for error screens.
    static func logTail(lines: Int = 40) -> String {
        guard let text = try? String(contentsOf: Paths.serverLog, encoding: .utf8) else { return "" }
        return text.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }
}
