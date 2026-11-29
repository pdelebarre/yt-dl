import Foundation

/// Where the command-line tools live.
///
/// The app carries its own yt-dlp, deno, ffmpeg and ffprobe in Contents/Resources/bin.
/// yt-dlp is copied once to ~/Library/Application Support/Guitar Downloader/bin so it can
/// update itself (YouTube changes often) without touching the signed app.
/// Homebrew copies are used only as a fallback.
enum Tools {
    static let names = ["yt-dlp", "ffmpeg", "deno"]
    static let homebrewPaths = ["/opt/homebrew/bin", "/usr/local/bin"]
    static let systemPaths = ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]

    static var bundledBin: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("bin", isDirectory: true)
    }

    static var userBin: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Guitar Downloader/bin", isDirectory: true)
    }

    static var searchPaths: [String] {
        var dirs = [userBin.path]
        if let b = bundledBin?.path { dirs.append(b) }
        return dirs + homebrewPaths + systemPaths
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let existing = env["PATH"] ?? ""
        env["PATH"] = (searchPaths + [existing]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["DENO_NO_UPDATE_CHECK"] = "1"
        return env
    }

    static func find(_ name: String) -> URL? {
        for dir in searchPaths {
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }

    static var missing: [String] { names.filter { find($0) == nil } }

    /// "Built in", "Updated copy" or "Homebrew", for Settings.
    static func source(of name: String) -> String? {
        guard let url = find(name) else { return nil }
        let dir = url.deletingLastPathComponent().path
        if dir == userBin.path { return "self-updating copy" }
        if dir == bundledBin?.path { return "built in" }
        if homebrewPaths.contains(dir) { return "Homebrew" }
        return dir
    }

    /// Whether yt-dlp can update itself (our own copy) rather than through Homebrew.
    static var canSelfUpdateYtDlp: Bool {
        find("yt-dlp")?.deletingLastPathComponent().path == userBin.path
    }

    /// Copies the built-in yt-dlp to Application Support the first time, and again
    /// whenever the app was rebuilt with a different yt-dlp.
    static func prepare() {
        guard let bundled = bundledBin?.appendingPathComponent("yt-dlp"),
              FileManager.default.isExecutableFile(atPath: bundled.path) else { return }
        let fm = FileManager.default
        let target = userBin.appendingPathComponent("yt-dlp")
        let marker = userBin.appendingPathComponent(".bundled-yt-dlp")
        let attrs = try? fm.attributesOfItem(atPath: bundled.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let date = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let stamp = "\(size)-\(Int(date))"
        let previous = try? String(contentsOf: marker, encoding: .utf8)
        if fm.isExecutableFile(atPath: target.path) && previous == stamp { return }
        do {
            try fm.createDirectory(at: userBin, withIntermediateDirectories: true)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.copyItem(at: bundled, to: target)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
            try stamp.write(to: marker, atomically: true, encoding: .utf8)
        } catch {
            // Not fatal: the built-in copy is used directly.
        }
    }
}

/// Splits a byte stream into lines (on \n or \r), decoding each line as UTF-8.
final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()

    func feed(_ data: Data) -> [String] {
        buffer.append(data)
        var lines: [String] = []
        while let idx = buffer.firstIndex(where: { $0 == 10 || $0 == 13 }) {
            let lineData = buffer[buffer.startIndex..<idx]
            buffer.removeSubrange(buffer.startIndex...idx)
            if !lineData.isEmpty { lines.append(String(decoding: lineData, as: UTF8.self)) }
        }
        return lines
    }

    func finish() -> [String] {
        defer { buffer.removeAll() }
        return buffer.isEmpty ? [] : [String(decoding: buffer, as: UTF8.self)]
    }
}

/// Keeps track of running child processes so they can be stopped when the app quits.
final class ProcessRegistry: @unchecked Sendable {
    static let shared = ProcessRegistry()
    private var processes: [ObjectIdentifier: Process] = [:]
    private let lock = NSLock()

    func add(_ p: Process) { lock.lock(); processes[ObjectIdentifier(p)] = p; lock.unlock() }
    func remove(_ p: Process) { lock.lock(); processes[ObjectIdentifier(p)] = nil; lock.unlock() }

    func stopAll() {
        lock.lock(); let all = Array(processes.values); lock.unlock()
        for p in all where p.isRunning { p.interrupt() }
        Thread.sleep(forTimeInterval: 0.5)
        for p in all where p.isRunning { p.terminate() }
    }
}

enum ProcessRunner {
    /// Runs a tool, calling `onLine` on the main actor for every line of output (stdout + stderr).
    /// Returns the exit status, or -1 if the tool could not be started.
    @MainActor
    static func run(_ executable: URL,
                    _ arguments: [String],
                    onLine: (String) -> Void,
                    onStart: (Process) -> Void = { _ in }) async -> Int32 {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = Tools.environment
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let lines = AsyncStream<String> { continuation in
            let splitter = LineSplitter()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    for line in splitter.finish() { continuation.yield(line) }
                    continuation.finish()
                } else {
                    for line in splitter.feed(data) { continuation.yield(line) }
                }
            }
        }

        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            onLine("ERROR: Could not start \(executable.lastPathComponent): \(error.localizedDescription)")
            return -1
        }
        ProcessRegistry.shared.add(process)
        onStart(process)

        for await line in lines {
            onLine(line)
        }

        let status: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
        ProcessRegistry.shared.remove(process)
        return status
    }

    /// First line of a tool's version output, e.g. "2026.11.23".
    @MainActor
    static func version(of tool: String) async -> String? {
        guard let url = Tools.find(tool) else { return nil }
        let flag = tool == "ffmpeg" ? "-version" : "--version"
        var first: String?
        _ = await run(url, [flag], onLine: { line in
            if first == nil { first = line }
        })
        guard var v = first else { return nil }
        if tool == "ffmpeg" {
            // "ffmpeg version 7.1.1 Copyright ..." -> "7.1.1"
            let parts = v.split(separator: " ")
            if parts.count >= 3 { v = String(parts[2]) }
        } else if tool == "deno" {
            v = v.replacingOccurrences(of: "deno ", with: "")
            if let paren = v.firstIndex(of: "(") { v = String(v[..<paren]).trimmingCharacters(in: .whitespaces) }
        }
        return v
    }
}
