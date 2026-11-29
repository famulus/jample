import Foundation

struct CommandResult {
    let status: Int32
    let output: String
    var ok: Bool { status == 0 }
}

/// Runs one external program, collecting stdout and stderr together. `onLine` is called on the
/// main queue for each complete output line, for progress display.
final class Command {
    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var output = Data()
    private var pending = Data()

    init(_ executable: String, _ arguments: [String], environment: [String: String]) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
    }

    func run(onLine: ((String) -> Void)? = nil) async -> CommandResult {
        await withCheckedContinuation { continuation in
            pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                if data.isEmpty { handle.readabilityHandler = nil; return }
                self?.append(data, onLine: onLine)
            }
            process.terminationHandler = { [weak self] proc in
                guard let self else { return }
                self.pipe.fileHandleForReading.readabilityHandler = nil
                let rest = self.pipe.fileHandleForReading.readDataToEndOfFile()
                if !rest.isEmpty { self.append(rest, onLine: onLine) }
                self.flush(onLine: onLine)
                self.lock.lock()
                let text = String(decoding: self.output, as: UTF8.self)
                self.lock.unlock()
                continuation.resume(returning: CommandResult(status: proc.terminationStatus, output: text))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                pipe.fileHandleForReading.readabilityHandler = nil
                continuation.resume(returning: CommandResult(status: -1, output: "\(error.localizedDescription)"))
            }
        }
    }

    func terminate() {
        if process.isRunning { process.terminate() }
    }

    private func append(_ data: Data, onLine: ((String) -> Void)?) {
        lock.lock()
        output.append(data)
        var lines: [String] = []
        if onLine != nil {
            pending.append(data)
            while let nl = pending.firstIndex(of: 0x0A) {
                lines.append(String(decoding: pending[pending.startIndex..<nl], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...nl)
            }
        }
        lock.unlock()
        if let onLine, !lines.isEmpty {
            DispatchQueue.main.async { lines.forEach(onLine) }
        }
    }

    private func flush(onLine: ((String) -> Void)?) {
        lock.lock()
        let last = pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        lock.unlock()
        if let onLine, let last { DispatchQueue.main.async { onLine(last) } }
    }
}
