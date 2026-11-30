import AppKit

/// Finds the docker CLI and runs `docker compose` against the bundled release compose file.
enum Docker {
    static let downloadURL = URL(string: "https://www.docker.com/products/docker-desktop/")!
    static let desktopBundleID = "com.docker.docker"

    static var desktopAppURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: desktopBundleID)
    }

    /// Apps started from Finder get a minimal PATH, so look in the usual install places.
    static func findCLI() -> String? {
        var candidates = ["/usr/local/bin/docker", "/opt/homebrew/bin/docker",
                          NSHomeDirectory() + "/.docker/bin/docker"]
        if let app = desktopAppURL {
            candidates.append(app.appendingPathComponent("Contents/Resources/bin/docker").path)
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The environment for docker: the user's, plus the folders that hold docker's helpers
    /// (docker-credential-desktop, the compose plugin).
    static func environment(cli: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        var dirs = [(cli as NSString).deletingLastPathComponent, "/usr/local/bin", "/opt/homebrew/bin"]
        if let app = desktopAppURL { dirs.append(app.appendingPathComponent("Contents/Resources/bin").path) }
        dirs.append(env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        env["PATH"] = dirs.joined(separator: ":")
        // Keep the app's own keys out of compose's interpolation.
        env.removeValue(forKey: "JAMPLE_APP_DIR")
        return env
    }
}

struct Stack {
    let cli: String
    var env: [String: String] { Docker.environment(cli: cli) }

    func docker(_ args: [String]) -> Command { Command(cli, args, environment: env) }

    func compose(_ args: [String], config: StackConfig = .load()) -> Command {
        var full = ["compose", "-p", config.project]
        if let file = Paths.composeFile { full += ["-f", file.path] }
        full += ["--env-file", Paths.envFile.path]
        return docker(full + args)
    }

    func daemonIsRunning() async -> Bool {
        await docker(["info", "--format", "{{.ServerVersion}}"]).run().ok
    }

    func imageExists(_ image: String) async -> Bool {
        await docker(["image", "inspect", "--format", "{{.Id}}", image]).run().ok
    }

    /// Pulls the stack's image from its registry. With a timeout, gives up after that many seconds
    /// and reports failure, so a slow network can't hold up a start that already has an image.
    func pull(config: StackConfig, timeout: TimeInterval?) async -> CommandResult {
        let command = compose(["pull", "--quiet"], config: config)
        guard let timeout else { return await command.run() }
        let timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled { command.terminate() }
        }
        let result = await command.run()
        timer.cancel()
        return result
    }

    /// Polls the web server until it answers with anything but a server error.
    func waitForServer(_ url: URL, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var request = URLRequest(url: url)
        request.timeoutInterval = 2
        request.cachePolicy = .reloadIgnoringLocalCacheData
        while Date() < deadline {
            if Task.isCancelled { return false }
            if let (_, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode < 500 {
                return true
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        return false
    }
}

/// Turns compose's error output into something a musician can act on.
func friendlyComposeError(_ output: String, port: Int) -> (String, String) {
    let lower = output.lowercased()
    if lower.contains("port is already allocated") || lower.contains("address already in use") {
        return ("Port \(port) is already in use",
                "Another copy of Jample, or the Jample development stack, may be running. Stop it and click Try Again.")
    }
    if lower.contains("no such host") || lower.contains("network is unreachable") || lower.contains("i/o timeout")
        || lower.contains("tls handshake timeout") {
        return ("Jample can't reach the internet",
                "The first start downloads the Jample server. Check your internet connection and click Try Again.")
    }
    if lower.contains("unauthorized") || lower.contains("denied: ") {
        return ("Docker was refused the Jample server",
                "The image named in your settings is private or misspelled. Check JAMPLE_IMAGE in the settings file.")
    }
    if lower.contains("pull access denied") || lower.contains("manifest unknown") || lower.contains("not found") && lower.contains("image") {
        return ("The Jample server image isn't available",
                "Docker couldn't find or download the image named in your settings.")
    }
    if lower.contains("mounts denied") || lower.contains("file sharing") {
        return ("Docker can't read your music folder",
                "In Docker Desktop, open Settings > Resources > File sharing and add the folder, then click Try Again.")
    }
    return ("Jample couldn't start", "Docker reported an error while starting the server.")
}
