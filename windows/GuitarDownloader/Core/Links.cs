using System.IO;
namespace GuitarDownloader.Core;

public enum LinkKind { Video, Playlist, Channel }

public static class LinkKindInfo
{
    public static string Label(this LinkKind kind) => kind switch
    {
        LinkKind.Video => "Video",
        LinkKind.Playlist => "Playlist",
        _ => "Channel",
    };

    /// <summary>Segoe Fluent Icons glyph.</summary>
    public static string Glyph(this LinkKind kind) => kind switch
    {
        LinkKind.Video => "",    // Video
        LinkKind.Playlist => "", // BulletedList
        _ => "",                 // Contact
    };
}

public sealed record ClassifiedLink(LinkKind Kind, string Url)
{
    /// <summary>YouTube video id when the link points at a single video.</summary>
    public string? VideoId
    {
        get
        {
            if (Kind != LinkKind.Video || !Uri.TryCreate(Url, UriKind.Absolute, out var uri)) return null;
            var q = LinkClassifier.ParseQuery(uri.Query);
            if (q.TryGetValue("v", out var v) && v.Length > 0) return v;
            var parts = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length >= 2 && parts[0] is "shorts" or "live" or "embed") return parts[1];
            return null;
        }
    }

    /// <summary>A readable name before yt-dlp has told us the real one.</summary>
    public string ShortName
    {
        get
        {
            if (!Uri.TryCreate(Url, UriKind.Absolute, out var uri)) return Url;
            if (Kind == LinkKind.Playlist && uri.AbsolutePath == "/playlist") return "Playlist";
            var parts = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
            var handle = parts.FirstOrDefault(p => p.StartsWith('@'));
            if (handle != null) return Uri.UnescapeDataString(handle);
            if (Kind == LinkKind.Channel && parts.Length >= 2) return parts[1];
            return Url;
        }
    }
}

/// <summary>Turns whatever the user pasted into a URL for yt-dlp.</summary>
public static class LinkClassifier
{
    public static ClassifiedLink? Classify(string raw, bool wholePlaylist)
    {
        var s = raw.Trim();
        if (s.Length == 0) return null;
        if (s.StartsWith('@')) s = "https://www.youtube.com/" + s;
        else if (!s.StartsWith("http://", StringComparison.OrdinalIgnoreCase) &&
                 !s.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) s = "https://" + s;

        if (!Uri.TryCreate(s, UriKind.Absolute, out var uri) || !uri.Host.Contains('.')) return null;
        var host = uri.Host.ToLowerInvariant();
        var isShort = host.EndsWith("youtu.be");
        var isYouTube = isShort || host.EndsWith("youtube.com") || host.EndsWith("youtube-nocookie.com");
        if (!isYouTube) return new ClassifiedLink(LinkKind.Video, s); // other yt-dlp sites: pass through

        var path = uri.AbsolutePath;
        while (path.Length > 1 && path.EndsWith('/')) path = path[..^1];
        var query = ParseQuery(uri.Query);
        query.TryGetValue("list", out var list);

        if (isShort)
        {
            if (wholePlaylist && !string.IsNullOrEmpty(list)) return new(LinkKind.Playlist, PlaylistUrl(list));
            var id = path.Trim('/');
            return id.Length == 0 ? null : new(LinkKind.Video, "https://www.youtube.com/watch?v=" + id);
        }

        if (path == "/playlist")
            return string.IsNullOrEmpty(list) ? null : new(LinkKind.Playlist, PlaylistUrl(list));

        if (path == "/watch" || path.StartsWith("/shorts/") || path.StartsWith("/live/") || path.StartsWith("/embed/"))
        {
            if (wholePlaylist && !string.IsNullOrEmpty(list)) return new(LinkKind.Playlist, PlaylistUrl(list));
            if (path == "/watch")
                return query.TryGetValue("v", out var v) && v.Length > 0
                    ? new(LinkKind.Video, "https://www.youtube.com/watch?v=" + v)
                    : null;
            return new(LinkKind.Video, "https://www.youtube.com" + path);
        }

        if (path.StartsWith("/@") || path.StartsWith("/channel/") || path.StartsWith("/c/") || path.StartsWith("/user/"))
        {
            var parts = path.Split('/', StringSplitOptions.RemoveEmptyEntries);
            var baseCount = path.StartsWith("/@") ? 1 : 2;
            if (parts.Length < baseCount) return null;
            var basePath = "/" + string.Join('/', parts.Take(baseCount));
            var tab = parts.Length > baseCount ? parts[baseCount] : "";
            if (tab == "playlists") return new(LinkKind.Playlist, "https://www.youtube.com" + basePath + "/playlists");
            // Default to the Videos tab: no Shorts, no live streams.
            var chosen = tab is "videos" or "shorts" or "streams" ? tab : "videos";
            return new(LinkKind.Channel, "https://www.youtube.com" + basePath + "/" + chosen);
        }
        return null;
    }

    public static string PlaylistUrl(string id) =>
        "https://www.youtube.com/playlist?list=" + Uri.EscapeDataString(id);

    internal static Dictionary<string, string> ParseQuery(string query)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var i = pair.IndexOf('=');
            var key = Uri.UnescapeDataString(i < 0 ? pair : pair[..i]);
            var value = i < 0 ? "" : Uri.UnescapeDataString(pair[(i + 1)..].Replace('+', ' '));
            result.TryAdd(key, value);
        }
        return result;
    }
}
