using System.IO;
using System.Globalization;

namespace GuitarDownloader.Core;

/// <summary>Builds yt-dlp's command line. Same rules as the Mac app.</summary>
public static class CommandBuilder
{
    public const string ArchiveName = ".downloaded.txt";
    private const string ChannelName = "%(channel,uploader,playlist_uploader|Unknown channel)s";

    public static string OutputTemplate(LinkKind kind) => kind switch
    {
        LinkKind.Video => ChannelName + "/%(title)s [%(id)s].%(ext)s",
        LinkKind.Playlist => ChannelName + "/%(playlist_title|Playlist)s/%(playlist_index|0)03d - %(title)s [%(id)s].%(ext)s",
        _ => ChannelName + "/All videos/%(upload_date>%Y-%m-%d|0000-00-00)s - %(title)s [%(id)s].%(ext)s",
    };

    public static List<string> Arguments(ClassifiedLink link, DownloadOptions o, bool preview,
                                         string? ffmpegDir = null, string? denoPath = null)
    {
        var a = new List<string>
        {
            "--paths", o.OutputPath,
            "--output", OutputTemplate(link.Kind),
            "--download-archive", Path.Combine(o.OutputPath, ArchiveName),
            // YouTube needs a JavaScript runtime (deno) and a small solver script since late 2025.
            "--remote-components", "ejs:github",
        };
        if (ffmpegDir != null) a.AddRange(["--ffmpeg-location", ffmpegDir]);
        if (denoPath != null) a.AddRange(["--js-runtimes", "deno:" + denoPath]);

        if (o.AudioOnly)
        {
            a.AddRange(["--extract-audio", "--audio-format", "m4a", "--audio-quality", "0"]);
        }
        else
        {
            // H.264 + AAC plays in the Windows Media Player / Films & TV app and everywhere else.
            var res = o.Quality == Quality.Best ? "res" : "res:" + Height(o.Quality);
            a.AddRange(["--format", "bv*+ba/b", "--format-sort", res + ",vcodec:h264,acodec:aac",
                        "--merge-output-format", "mp4"]);
        }

        a.AddRange(["--embed-metadata", "--embed-chapters", "--embed-thumbnail"]);
        if (o.SaveDescription) a.Add("--write-description");
        if (o.Subtitles)
            a.AddRange(["--write-subs", "--write-auto-subs", "--sub-langs", "en.*,fr.*",
                        "--embed-subs", "--convert-subs", "srt"]);

        var filters = new List<string> { "!is_live" };
        var pattern = o.TitleFilter.Trim();
        if (pattern.Length > 0) filters.Add("title~='(?i)" + pattern.Replace("'", "\\'") + "'");
        if (o.MinMinutes > 0) filters.Add("duration>=?" + (o.MinMinutes * 60).ToString(CultureInfo.InvariantCulture));
        a.AddRange(["--match-filters", string.Join(" & ", filters)]);
        if (o.UseDateFilter) a.AddRange(["--dateafter", o.UploadedAfter.ToString("yyyyMMdd", CultureInfo.InvariantCulture)]);
        if (o.MaxNewVideos > 0 && !preview) a.AddRange(["--max-downloads", o.MaxNewVideos.ToString(CultureInfo.InvariantCulture)]);
        if (link.Kind == LinkKind.Video) a.Add("--no-playlist");

        a.AddRange(["--ignore-errors", "--no-overwrites", "--continue", "--concurrent-fragments", "4",
                    "--windows-filenames"]);
        if (link.Kind != LinkKind.Video)
            a.AddRange(["--sleep-requests", "1", "--sleep-interval", "2", "--max-sleep-interval", "6"]);
        if (o.Browser != Browser.None) a.AddRange(["--cookies-from-browser", o.Browser.ToString().ToLowerInvariant()]);

        if (preview)
        {
            a.AddRange(["--simulate", "--flat-playlist", "--no-download-archive",
                        "--print", "@@ENTRY %(id)s\t%(duration|0)s\t%(title)s"]);
        }
        else
        {
            // Machine-readable lines for the app; --no-quiet keeps the normal log too.
            a.AddRange(["--no-quiet", "--newline", "--color", "never",
                        "--progress-template",
                        "download:@@P %(progress._percent_str)s\t%(progress._speed_str)s\t%(progress._eta_str)s",
                        "--print",
                        "before_dl:@@ITEM %(id)s\t%(playlist_autonumber|0)s\t%(n_entries|0)s\t%(channel,uploader|)s\t%(playlist_title|)s\t%(title)s",
                        "--print", "after_move:@@DONE %(filepath)s"]);
        }
        a.AddRange(["--", link.Url]);
        return a;
    }

    private static string Height(Quality q) => q switch
    {
        Quality.P480 => "480",
        Quality.P720 => "720",
        Quality.P1440 => "1440",
        Quality.P2160 => "2160",
        _ => "1080",
    };
}

// ---- reading yt-dlp's output

public abstract record OutputEvent;
public sealed record ItemEvent(string Id, int Index, int Total, string Channel, string Playlist, string Title) : OutputEvent;
public sealed record ProgressEvent(double? Percent, string Speed, string Eta) : OutputEvent;
public sealed record DoneEvent(string Path) : OutputEvent;
public sealed record CounterEvent(int Index, int Total) : OutputEvent;
public sealed record SkippedEvent : OutputEvent;
public sealed record ErrorEvent(string Message) : OutputEvent;
public sealed record FinishingEvent : OutputEvent;
public sealed record EntryEvent(string Id, int Seconds, string Title) : OutputEvent;
public sealed record OtherEvent : OutputEvent;

public static class OutputParser
{
    private static readonly string[] SkipMarkers =
    [
        "has already been recorded in the archive", "does not pass filter", "has already been downloaded",
    ];

    private static readonly string[] FinishPrefixes =
    [
        "[Merger]", "[EmbedThumbnail]", "[Metadata]", "[ExtractAudio]", "[EmbedSubtitle]",
        "[FixupM4a]", "[VideoConvertor]", "[SubtitlesConvertor]",
    ];

    public static OutputEvent Parse(string line)
    {
        if (line.StartsWith("@@P "))
        {
            var f = Fields(line, 4, 3);
            var digits = new string(f[0].Where(c => char.IsDigit(c) || c == '.').ToArray());
            double? pct = double.TryParse(digits, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) ? d : null;
            return new ProgressEvent(pct, Clean(f[1]), Clean(f[2]));
        }
        if (line.StartsWith("@@ITEM "))
        {
            var f = Fields(line, 7, 6);
            return new ItemEvent(f[0], Int(f[1]), Int(f[2]), f[3], f[4], f[5]);
        }
        if (line.StartsWith("@@DONE ")) return new DoneEvent(line[7..]);
        if (line.StartsWith("@@ENTRY "))
        {
            var f = Fields(line, 8, 3);
            var secs = double.TryParse(f[1], NumberStyles.Float, CultureInfo.InvariantCulture, out var s) ? (int)s : 0;
            return new EntryEvent(f[0], secs, f[2]);
        }
        if (line.StartsWith("ERROR:"))
        {
            var msg = line[6..].Trim();
            // "[youtube] abc123: Video unavailable" -> "Video unavailable"
            var colon = msg.IndexOf(": ", StringComparison.Ordinal);
            if (msg.StartsWith('[') && colon >= 0) msg = msg[(colon + 2)..];
            return new ErrorEvent(msg);
        }
        if (SkipMarkers.Any(line.Contains)) return new SkippedEvent();
        if (FinishPrefixes.Any(p => line.StartsWith(p, StringComparison.Ordinal))) return new FinishingEvent();
        const string item = "[download] Downloading item ";
        if (line.StartsWith(item))
        {
            var nums = line[item.Length..].Split(' ');
            if (nums.Length >= 3 && int.TryParse(nums[0], out var i) && int.TryParse(nums[2], out var n))
                return new CounterEvent(i, n);
        }
        return new OtherEvent();
    }

    private static string[] Fields(string line, int drop, int count)
    {
        var parts = line[drop..].Split('\t', count).Select(p => p.Trim()).ToList();
        while (parts.Count < count) parts.Add("");
        return [.. parts];
    }

    private static int Int(string s) => int.TryParse(s, out var i) ? i : 0;
    private static string Clean(string s) => s == "NA" || s.StartsWith("Unknown") ? "" : s;

    public static string FormatDuration(int seconds)
    {
        if (seconds <= 0) return "";
        var t = TimeSpan.FromSeconds(seconds);
        return t.Hours > 0 ? $"{t.Hours}:{t.Minutes:00}:{t.Seconds:00}" : $"{t.Minutes}:{t.Seconds:00}";
    }
}
