import Foundation

/// Where the app keeps its settings and the server's state (database, secret key, logs).
enum Paths {
    /// ~/Library/Application Support/Jample, or $JAMPLE_APP_DIR (for testing beside a real install).
    static let appDir: URL = {
        if let custom = ProcessInfo.processInfo.environment["JAMPLE_APP_DIR"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Jample", isDirectory: true)
    }()

    static var envFile: URL { appDir.appendingPathComponent("jample.env") }
    static var serverLog: URL { appDir.appendingPathComponent("server.log") }
    static var previousServerLog: URL { appDir.appendingPathComponent("server.previous.log") }
    static var importLog: URL { appDir.appendingPathComponent("import.log") }
    /// Written by puma (bin/jample-server sets PIDFILE), removed on a clean stop.
    static var serverPid: URL { appDir.appendingPathComponent("server.pid") }
}

/// The app's settings file, in the same KEY=value format as release/jample.env.example (the
/// Docker release's settings). The app reads JAMPLE_MUSIC_DIR, JAMPLE_KEEP_DIR, JAMPLE_SLICES_DIR
/// and JAMPLE_PORT and writes the first two; other keys are left as the user set them.
struct EnvFile {
    let url: URL

    func read() -> [String: String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        var values: [String: String] = [:]
        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line.removeFirst("export ".count) }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            values[key] = Self.unquote(value)
        }
        return values
    }

    /// Sets one key, replacing its line if present and appending it otherwise.
    func set(_ key: String, to value: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var lines: [String]
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
        } else {
            lines = ["# Jample settings, written by Jample.app. Keys are listed in release/jample.env.example."]
        }
        let newLine = "\(key)=\(Self.quote(value))"
        if let i = lines.firstIndex(where: { Self.keyOf($0) == key }) {
            lines[i] = newLine
        } else {
            lines.append(newLine)
        }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func keyOf(_ line: String) -> String? {
        var l = line.trimmingCharacters(in: .whitespaces)
        if l.hasPrefix("#") { return nil }
        if l.hasPrefix("export ") { l.removeFirst("export ".count) }
        guard let eq = l.firstIndex(of: "=") else { return nil }
        return l[..<eq].trimmingCharacters(in: .whitespaces)
    }

    /// Single quotes are literal. A path containing one gets double quotes, where `\` and `"` are
    /// escaped and `$` is doubled (compose's rules, kept so the file stays readable by both).
    static func quote(_ value: String) -> String {
        if !value.contains("'") { return "'\(value)'" }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "$$")
        return "\"\(escaped)\""
    }

    static func unquote(_ value: String) -> String {
        if value.count >= 2, value.hasPrefix("'"), value.hasSuffix("'") {
            return String(value.dropFirst().dropLast())
        }
        if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
            return String(value.dropFirst().dropLast())
                .replacingOccurrences(of: "$$", with: "$")
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        // Unquoted: an inline comment starts at " #".
        if let hash = value.range(of: " #") { return value[..<hash.lowerBound].trimmingCharacters(in: .whitespaces) }
        return value
    }
}

/// The settings the app needs, read fresh from the env file each time.
struct ServerConfig {
    let values: [String: String]

    static func load() -> ServerConfig { ServerConfig(values: EnvFile(url: Paths.envFile).read()) }

    private func value(_ key: String) -> String? {
        guard let v = values[key], !v.isEmpty else { return nil }
        return (v as NSString).expandingTildeInPath
    }

    var musicDir: String? { value("JAMPLE_MUSIC_DIR") }
    var musicDirIsValid: Bool {
        var isDir: ObjCBool = false
        guard let dir = musicDir else { return false }
        return FileManager.default.fileExists(atPath: dir, isDirectory: &isDir) && isDir.boolValue
    }
    var port: Int { Int(values["JAMPLE_PORT"] ?? "") ?? 3000 }
    /// Where Keep saves slices. Same default as release/compose.yml.
    var keepDir: String { value("JAMPLE_KEEP_DIR") ?? "\(NSHomeDirectory())/Music/jample_slices" }
    /// Where the server renders slices for the Max device. Same default as release/compose.yml.
    var slicesDir: String { value("JAMPLE_SLICES_DIR") ?? "\(NSHomeDirectory())/Music/Jample/slices" }
    /// Folders the server writes to; created up front.
    var writableDirs: [String] { [slicesDir, keepDir] }
    var url: URL { URL(string: "http://127.0.0.1:\(port)/")! }
}
