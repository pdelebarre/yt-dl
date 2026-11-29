import AppKit
import Foundation
import Observation

// MARK: - One link in the queue

@MainActor
@Observable
final class Job: Identifiable {
    enum Status: Equatable {
        case waiting, starting, downloading, finishing, done, failed, stopped

        var isActive: Bool { self == .starting || self == .downloading || self == .finishing }
    }

    let id = UUID()
    let link: ClassifiedLink
    var status: Status = .waiting
    var name: String
    var currentTitle = ""
    var currentVideoID: String?
    var index = 0
    var total = 0
    var percent: Double = 0
    var speed = ""
    var eta = ""
    var downloaded = 0
    var skipped = 0
    var failed = 0
    var lastError: String?
    var lastFile: URL?
    var log: [String] = []
    private var learnedName = false

    init(link: ClassifiedLink) {
        self.link = link
        self.name = link.shortName
        self.currentVideoID = link.videoID
    }

    var thumbnailID: String? { currentVideoID ?? link.videoID }

    func prepareForRun() {
        status = .starting
        percent = 0
        speed = ""
        eta = ""
        index = 0
        total = 0
        downloaded = 0
        skipped = 0
        failed = 0
        lastError = nil
        log.removeAll()
    }

    func handle(_ line: String) {
        log.append(line)
        if log.count > 4000 { log.removeFirst(log.count - 3000) }

        switch OutputParser.parse(line) {
        case let .item(id, index, total, channel, playlist, title):
            currentVideoID = id
            currentTitle = title
            if index > 0 { self.index = index }
            if total > 0 { self.total = total }
            percent = 0
            speed = ""
            eta = ""
            status = .downloading
            if !learnedName {
                switch link.kind {
                case .video: if !title.isEmpty { name = title; learnedName = true }
                case .playlist: if !playlist.isEmpty { name = playlist; learnedName = true }
                case .channel: if !channel.isEmpty { name = channel; learnedName = true }
                }
            }
        case let .progress(value, speed, eta):
            if let value = value { percent = min(max(value, 0), 100) }
            self.speed = speed
            self.eta = eta
            status = .downloading
        case let .done(path):
            downloaded += 1
            lastFile = URL(fileURLWithPath: path)
            percent = 100
        case let .counter(index, total):
            self.index = index
            if total > 0 { self.total = total }
        case .skipped:
            skipped += 1
        case let .error(message):
            failed += 1
            lastError = message
        case .finishing:
            status = .finishing
            percent = 100
        case .entry, .other:
            break
        }
    }

    var summary: String {
        var parts: [String] = []
        if downloaded > 0 { parts.append("\(downloaded) downloaded") }
        if skipped > 0 { parts.append("\(skipped) skipped") }
        if failed > 0 { parts.append("\(failed) failed") }
        return parts.isEmpty ? "Nothing new" : parts.joined(separator: " · ")
    }
}

struct PreviewEntry: Identifiable, Hashable {
    let number: Int
    let videoID: String
    let title: String
    let seconds: Int
    var id: Int { number }
}

// MARK: - The download queue

@MainActor
@Observable
final class DownloadManager {
    var jobs: [Job] = []
    var options = DownloadOptions.load()
    private(set) var isRunning = false
    private var currentProcess: Process?
    private var stopRequested = false

    var hasPendingJobs: Bool {
        jobs.contains { $0.status == .waiting || $0.status == .stopped || $0.status == .failed }
    }
    var totalDownloaded: Int { jobs.reduce(0) { $0 + $1.downloaded } }

    /// Adds every link found in `text`. Returns the pieces that were not understood.
    @discardableResult
    func add(text: String) -> [String] {
        var rejected: [String] = []
        let pieces = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "," }).map(String.init)
        for piece in pieces {
            guard let link = LinkClassifier.classify(piece, wholePlaylist: options.wholePlaylist) else {
                rejected.append(piece)
                continue
            }
            if jobs.contains(where: { $0.link == link && !$0.status.isActive && $0.status != .done }) { continue }
            jobs.append(Job(link: link))
        }
        return rejected
    }

    func remove(_ job: Job) {
        guard !job.status.isActive else { return }
        jobs.removeAll { $0.id == job.id }
    }

    func clearFinished() {
        jobs.removeAll { $0.status == .done }
    }

    func retry(_ job: Job) {
        guard !job.status.isActive else { return }
        job.status = .waiting
        if !isRunning { start() }
    }

    func start() {
        guard !isRunning else { return }
        let queue = jobs.filter { $0.status == .waiting || $0.status == .stopped || $0.status == .failed }
        guard !queue.isEmpty else { return }
        isRunning = true
        stopRequested = false
        for job in queue { job.status = .waiting }
        Task { await self.run(queue) }
    }

    func stop() {
        guard isRunning else { return }
        stopRequested = true
        guard let process = currentProcess, process.isRunning else { return }
        process.interrupt()  // like Ctrl-C: yt-dlp cleans up and keeps partial files to resume
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if process.isRunning { process.terminate() }
        }
    }

    private func run(_ queue: [Job]) async {
        defer { isRunning = false; currentProcess = nil }
        guard let ytdlp = Tools.find("yt-dlp") else {
            for job in queue {
                job.status = .failed
                job.lastError = "yt-dlp is not installed. Use “Install with Homebrew”."
            }
            return
        }
        try? FileManager.default.createDirectory(atPath: options.outputPath, withIntermediateDirectories: true)

        for job in queue {
            if stopRequested { break }
            guard jobs.contains(where: { $0.id == job.id }) else { continue }  // removed meanwhile
            job.prepareForRun()
            let args = CommandBuilder.arguments(for: job.link, options: options, preview: false)
            let code = await ProcessRunner.run(ytdlp, args,
                                               onLine: { job.handle($0) },
                                               onStart: { self.currentProcess = $0 })
            currentProcess = nil
            if stopRequested {
                job.status = .stopped
            } else if (code == 0 || code == 101) || job.downloaded > 0 || job.skipped > 0 {
                job.status = .done  // 101 = "max new videos" reached
            } else {
                job.status = .failed
                if job.lastError == nil { job.lastError = "yt-dlp stopped with code \(code). See the log." }
            }
            job.speed = ""
            job.eta = ""
        }
        if !stopRequested {
            NSApp.requestUserAttention(.informationalRequest)
        }
    }

    func preview(_ job: Job) async -> (entries: [PreviewEntry], error: String?) {
        guard let ytdlp = Tools.find("yt-dlp") else { return ([], "yt-dlp is not installed.") }
        var entries: [PreviewEntry] = []
        var lastError: String?
        let args = CommandBuilder.arguments(for: job.link, options: options, preview: true)
        _ = await ProcessRunner.run(ytdlp, args, onLine: { line in
            switch OutputParser.parse(line) {
            case let .entry(id, seconds, title):
                entries.append(PreviewEntry(number: entries.count + 1, videoID: id, title: title, seconds: seconds))
            case let .error(message):
                lastError = message
            default:
                break
            }
        })
        return (entries, entries.isEmpty ? lastError : nil)
    }

    func folderURL(for job: Job) -> URL {
        if let file = job.lastFile { return file }
        return URL(fileURLWithPath: options.outputPath)
    }
}

// MARK: - yt-dlp / ffmpeg / deno housekeeping

@MainActor
@Observable
final class ToolsModel {
    var missing: [String] = Tools.missing
    var versions: [String: String] = [:]
    var sources: [String: String] = [:]
    var busy = false
    var output: [String] = []
    var message: String?

    var hasBrew: Bool { Tools.find("brew") != nil }

    func refresh() async {
        missing = Tools.missing
        for name in Tools.names {
            versions[name] = await ProcessRunner.version(of: name)
            sources[name] = Tools.source(of: name)
        }
    }

    func installMissing() async {
        let toInstall = Tools.missing
        guard !toInstall.isEmpty else { message = "Everything is installed."; return }
        await brew(["install"] + toInstall, success: "Installed " + toInstall.joined(separator: ", ") + ".")
    }

    func updateAll() async {
        if Tools.canSelfUpdateYtDlp, let ytdlp = Tools.find("yt-dlp") {
            // Our own copy: yt-dlp updates itself to the newest release.
            await run(ytdlp, ["--update-to", "stable"], title: "yt-dlp --update-to stable",
                      success: "yt-dlp is up to date.")
            // Apple Silicon only runs signed programs: sign the new copy locally if needed.
            let codesign = URL(fileURLWithPath: "/usr/bin/codesign")
            let valid = await ProcessRunner.run(codesign, ["-v", ytdlp.path], onLine: { _ in })
            if valid != 0 {
                _ = await ProcessRunner.run(codesign, ["--force", "-s", "-", ytdlp.path], onLine: { _ in })
            }
        } else {
            await brew(["upgrade"] + Tools.names, success: "yt-dlp, ffmpeg and deno are up to date.")
        }
    }

    private func brew(_ args: [String], success: String) async {
        guard let brew = Tools.find("brew") else {
            message = "Homebrew is not installed. Get it from brew.sh first."
            return
        }
        await run(brew, args, title: "brew " + args.joined(separator: " "), success: success)
    }

    private func run(_ tool: URL, _ args: [String], title: String, success: String) async {
        guard !busy else { return }
        busy = true
        message = nil
        output = ["$ " + title]
        let code = await ProcessRunner.run(tool, args, onLine: { line in
            self.output.append(line)
        })
        busy = false
        message = code == 0 ? success : "Something went wrong (code \(code)). See the output below."
        await refresh()
    }
}
