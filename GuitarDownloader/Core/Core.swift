import Foundation

// MARK: - Link kinds

enum LinkKind: String, Codable, Sendable {
    case video, playlist, channel

    var label: String {
        switch self {
        case .video: return "Video"
        case .playlist: return "Playlist"
        case .channel: return "Channel"
        }
    }

    var symbol: String {
        switch self {
        case .video: return "play.rectangle.fill"
        case .playlist: return "list.bullet.rectangle.fill"
        case .channel: return "person.crop.rectangle.stack.fill"
        }
    }
}

struct ClassifiedLink: Equatable, Sendable {
    let kind: LinkKind
    let url: String

    /// YouTube video id when the link points at a single video.
    var videoID: String? {
        guard kind == .video, let comps = URLComponents(string: url) else { return nil }
        if let v = comps.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        let parts = comps.path.split(separator: "/").map(String.init)
        if parts.count >= 2, ["shorts", "live", "embed"].contains(parts[0]) { return parts[1] }
        return nil
    }

    /// A readable name before yt-dlp has told us the real one.
    var shortName: String {
        guard let comps = URLComponents(string: url) else { return url }
        if kind == .playlist, comps.path == "/playlist" { return "Playlist" }
        let parts = comps.path.split(separator: "/").map(String.init)
        if let handle = parts.first(where: { $0.hasPrefix("@") }) { return handle }
        if kind == .channel, parts.count >= 2 { return parts[1] }
        return url
    }
}

// MARK: - Turning whatever the user pasted into a yt-dlp URL

enum LinkClassifier {
    static func classify(_ raw: String, wholePlaylist: Bool) -> ClassifiedLink? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("@") {
            s = "https://www.youtube.com/" + s
        } else if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        guard let comps = URLComponents(string: s), let rawHost = comps.host?.lowercased(), rawHost.contains(".") else {
            return nil
        }
        let isShort = rawHost.hasSuffix("youtu.be")
        let isYouTube = isShort || rawHost.hasSuffix("youtube.com") || rawHost.hasSuffix("youtube-nocookie.com")
        guard isYouTube else {
            // Other sites supported by yt-dlp: hand the link over unchanged.
            return ClassifiedLink(kind: .video, url: s)
        }

        var path = comps.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        var query: [String: String] = [:]
        for item in comps.queryItems ?? [] where query[item.name] == nil {
            if let value = item.value { query[item.name] = value }
        }
        let list = query["list"]

        if isShort {
            if wholePlaylist, let list = list { return ClassifiedLink(kind: .playlist, url: playlistURL(list)) }
            let id = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !id.isEmpty else { return nil }
            return ClassifiedLink(kind: .video, url: "https://www.youtube.com/watch?v=" + id)
        }

        if path == "/playlist" {
            guard let list = list else { return nil }
            return ClassifiedLink(kind: .playlist, url: playlistURL(list))
        }

        if path == "/watch" || path.hasPrefix("/shorts/") || path.hasPrefix("/live/") || path.hasPrefix("/embed/") {
            if wholePlaylist, let list = list { return ClassifiedLink(kind: .playlist, url: playlistURL(list)) }
            if path == "/watch" {
                guard let v = query["v"], !v.isEmpty else { return nil }
                return ClassifiedLink(kind: .video, url: "https://www.youtube.com/watch?v=" + v)
            }
            return ClassifiedLink(kind: .video, url: "https://www.youtube.com" + path)
        }

        if ["/@", "/channel/", "/c/", "/user/"].contains(where: { path.hasPrefix($0) }) {
            let parts = path.split(separator: "/").map(String.init)
            let baseCount = path.hasPrefix("/@") ? 1 : 2
            guard parts.count >= baseCount else { return nil }
            let base = "/" + parts.prefix(baseCount).joined(separator: "/")
            let tab = parts.count > baseCount ? parts[baseCount] : ""
            if tab == "playlists" {
                return ClassifiedLink(kind: .playlist, url: "https://www.youtube.com" + base + "/playlists")
            }
            // Default to the Videos tab: no Shorts, no live streams.
            let chosen = ["videos", "shorts", "streams"].contains(tab) ? tab : "videos"
            return ClassifiedLink(kind: .channel, url: "https://www.youtube.com" + base + "/" + chosen)
        }
        return nil
    }

    static func playlistURL(_ id: String) -> String {
        var c = URLComponents()
        c.scheme = "https"
        c.host = "www.youtube.com"
        c.path = "/playlist"
        c.queryItems = [URLQueryItem(name: "list", value: id)]
        return c.string ?? "https://www.youtube.com/playlist?list=" + id
    }
}

// MARK: - Options

enum Quality: String, Codable, CaseIterable, Identifiable, Sendable {
    case p480 = "480", p720 = "720", p1080 = "1080", p1440 = "1440", p2160 = "2160", best = "best"
    var id: String { rawValue }
    var label: String {
        switch self {
        case .best: return "Best"
        case .p2160: return "4K"
        default: return rawValue + "p"
        }
    }
}

enum Browser: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, safari, chrome, firefox, brave, edge
    var id: String { rawValue }
    var label: String { self == .none ? "None" : rawValue.capitalized }
}

struct DownloadOptions: Codable, Equatable, Sendable {
    var outputFolder: String = "~/Movies/Guitar Tutorials"
    var quality: Quality = .p1080
    var audioOnly = false
    var subtitles = false
    var saveDescription = true
    var wholePlaylist = false
    var titleFilter = ""
    var minMinutes = 0
    var useDateFilter = false
    var uploadedAfter = Date(timeIntervalSinceNow: -365 * 24 * 3600)
    var maxNewVideos = 0
    var browser: Browser = .none

    var outputPath: String { (outputFolder as NSString).expandingTildeInPath }

    private static let key = "downloadOptions"

    static func load() -> DownloadOptions {
        guard let data = UserDefaults.standard.data(forKey: key),
              let options = try? JSONDecoder().decode(DownloadOptions.self, from: data) else {
            return DownloadOptions()
        }
        return options
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: DownloadOptions.key)
        }
    }
}

// MARK: - yt-dlp command line

enum CommandBuilder {
    static let archiveName = ".downloaded.txt"
    private static let channelName = "%(channel,uploader,playlist_uploader|Unknown channel)s"

    static func outputTemplate(for kind: LinkKind) -> String {
        switch kind {
        case .video:
            return channelName + "/%(title)s [%(id)s].%(ext)s"
        case .playlist:
            return channelName + "/%(playlist_title|Playlist)s/%(playlist_index|0)03d - %(title)s [%(id)s].%(ext)s"
        case .channel:
            return channelName + "/All videos/%(upload_date>%Y-%m-%d|0000-00-00)s - %(title)s [%(id)s].%(ext)s"
        }
    }

    static func arguments(for link: ClassifiedLink, options o: DownloadOptions, preview: Bool) -> [String] {
        var a: [String] = []
        a += ["--paths", o.outputPath, "--output", outputTemplate(for: link.kind)]
        a += ["--download-archive", (o.outputPath as NSString).appendingPathComponent(archiveName)]
        // YouTube needs a JavaScript runtime (deno) and a small solver script since late 2025.
        // The official yt-dlp build carries the script; other installs may fetch it.
        a += ["--remote-components", "ejs:github"]
        if let ffmpeg = Tools.find("ffmpeg") {
            a += ["--ffmpeg-location", ffmpeg.deletingLastPathComponent().path]
        }
        if let deno = Tools.find("deno") {
            a += ["--js-runtimes", "deno:" + deno.path]
        }

        if o.audioOnly {
            a += ["--extract-audio", "--audio-format", "m4a", "--audio-quality", "0"]
        } else {
            // Prefer H.264 + AAC so files play in QuickTime and on iPhone/iPad.
            let res = o.quality == .best ? "res" : "res:" + o.quality.rawValue
            a += ["--format", "bv*+ba/b", "--format-sort", res + ",vcodec:h264,acodec:aac",
                  "--merge-output-format", "mp4"]
        }

        a += ["--embed-metadata", "--embed-chapters", "--embed-thumbnail"]
        if o.saveDescription { a += ["--write-description"] }
        if o.subtitles {
            a += ["--write-subs", "--write-auto-subs", "--sub-langs", "en.*,fr.*",
                  "--embed-subs", "--convert-subs", "srt"]
        }

        var filters = ["!is_live"]
        let pattern = o.titleFilter.trimmingCharacters(in: .whitespaces)
        if !pattern.isEmpty {
            filters.append("title~='(?i)" + pattern.replacingOccurrences(of: "'", with: "\\'") + "'")
        }
        if o.minMinutes > 0 { filters.append("duration>=?\(o.minMinutes * 60)") }
        a += ["--match-filters", filters.joined(separator: " & ")]
        if o.useDateFilter { a += ["--dateafter", dateString(o.uploadedAfter)] }
        if o.maxNewVideos > 0 && !preview { a += ["--max-downloads", String(o.maxNewVideos)] }
        if link.kind == .video { a += ["--no-playlist"] }

        a += ["--ignore-errors", "--no-overwrites", "--continue", "--concurrent-fragments", "4"]
        if link.kind != .video {
            a += ["--sleep-requests", "1", "--sleep-interval", "2", "--max-sleep-interval", "6"]
        }
        if o.browser != .none { a += ["--cookies-from-browser", o.browser.rawValue] }

        if preview {
            a += ["--simulate", "--flat-playlist", "--no-download-archive",
                  "--print", "@@ENTRY %(id)s\t%(duration|0)s\t%(title)s"]
        } else {
            // Machine-readable lines for the app; --no-quiet keeps the normal log too.
            a += ["--no-quiet", "--newline", "--color", "never",
                  "--progress-template",
                  "download:@@P %(progress._percent_str)s\t%(progress._speed_str)s\t%(progress._eta_str)s",
                  "--print",
                  "before_dl:@@ITEM %(id)s\t%(playlist_autonumber|0)s\t%(n_entries|0)s\t%(channel,uploader|)s\t%(playlist_title|)s\t%(title)s",
                  "--print", "after_move:@@DONE %(filepath)s"]
        }
        a += ["--", link.url]
        return a
    }

    static func dateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd"
        return f.string(from: date)
    }
}

// MARK: - Reading yt-dlp's output

enum OutputEvent: Equatable, Sendable {
    case item(id: String, index: Int, total: Int, channel: String, playlist: String, title: String)
    case progress(percent: Double?, speed: String, eta: String)
    case done(path: String)
    case counter(index: Int, total: Int)
    case skipped
    case error(String)
    case finishing
    case entry(id: String, seconds: Int, title: String)
    case other
}

enum OutputParser {
    private static let skipMarkers = ["has already been recorded in the archive",
                                      "does not pass filter",
                                      "has already been downloaded"]
    private static let finishPrefixes = ["[Merger]", "[EmbedThumbnail]", "[Metadata]", "[ExtractAudio]",
                                         "[EmbedSubtitle]", "[FixupM4a]", "[VideoConvertor]", "[SubtitlesConvertor]"]

    static func parse(_ line: String) -> OutputEvent {
        if line.hasPrefix("@@P ") {
            let f = fields(line, drop: 4, count: 3)
            let digits = f[0].filter { "0123456789.".contains($0) }
            return .progress(percent: Double(digits), speed: clean(f[1]), eta: clean(f[2]))
        }
        if line.hasPrefix("@@ITEM ") {
            let f = fields(line, drop: 7, count: 6)
            return .item(id: f[0], index: Int(f[1]) ?? 0, total: Int(f[2]) ?? 0,
                         channel: f[3], playlist: f[4], title: f[5])
        }
        if line.hasPrefix("@@DONE ") { return .done(path: String(line.dropFirst(7))) }
        if line.hasPrefix("@@ENTRY ") {
            let f = fields(line, drop: 8, count: 3)
            return .entry(id: f[0], seconds: Int(Double(f[1]) ?? 0), title: f[2])
        }
        if line.hasPrefix("ERROR:") {
            var msg = String(line.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            // "[youtube] abc123: Video unavailable" -> "Video unavailable"
            if msg.hasPrefix("["), let colon = msg.range(of: ": ") { msg = String(msg[colon.upperBound...]) }
            return .error(msg)
        }
        if skipMarkers.contains(where: { line.contains($0) }) { return .skipped }
        if finishPrefixes.contains(where: { line.hasPrefix($0) }) { return .finishing }
        if line.hasPrefix("[download] Downloading item "), let r = line.range(of: "Downloading item ") {
            let nums = line[r.upperBound...].split(separator: " ")
            if nums.count >= 3, let i = Int(nums[0]), let n = Int(nums[2]) { return .counter(index: i, total: n) }
        }
        return .other
    }

    private static func fields(_ line: String, drop: Int, count: Int) -> [String] {
        var parts = line.dropFirst(drop).split(separator: "\t", maxSplits: count - 1, omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
        while parts.count < count { parts.append("") }
        return parts
    }

    private static func clean(_ s: String) -> String {
        (s == "NA" || s.hasPrefix("Unknown")) ? "" : s
    }
}

func formatDuration(_ seconds: Int) -> String {
    guard seconds > 0 else { return "" }
    let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}
