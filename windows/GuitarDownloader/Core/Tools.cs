using System.IO;
using System.Diagnostics;
using System.Text;

namespace GuitarDownloader.Core;

/// <summary>
/// The app carries yt-dlp, deno, ffmpeg and ffprobe in a "tools" folder next to the exe.
/// yt-dlp is copied once to %LOCALAPPDATA%\Guitar Downloader\bin so it can update itself
/// (YouTube changes often) even when the app is installed in a read-only place.
/// Tools found on PATH (winget, scoop…) are only a fallback.
/// </summary>
public static class Tools
{
    public static readonly string[] Names = ["yt-dlp", "ffmpeg", "deno"];

    public static string BundledDir => Path.Combine(AppContext.BaseDirectory, "tools");

    public static string UserBin => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Guitar Downloader", "bin");

    private static string Exe(string name) => OperatingSystem.IsWindows() ? name + ".exe" : name;

    private static IEnumerable<string> SearchDirs()
    {
        yield return UserBin;
        yield return BundledDir;
        foreach (var d in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(Path.PathSeparator))
            if (d.Length > 0) yield return d;
    }

    public static string? Find(string name)
    {
        foreach (var dir in SearchDirs())
        {
            try
            {
                var path = Path.Combine(dir, Exe(name));
                if (File.Exists(path)) return path;
            }
            catch { /* odd PATH entries */ }
        }
        return null;
    }

    public static List<string> Missing => Names.Where(n => Find(n) == null).ToList();

    public static string PathVariable =>
        string.Join(Path.PathSeparator, new[] { UserBin, BundledDir, Environment.GetEnvironmentVariable("PATH") ?? "" });

    public static string? Source(string name)
    {
        var path = Find(name);
        if (path == null) return null;
        var dir = Path.GetDirectoryName(path) ?? "";
        if (SamePath(dir, UserBin)) return "self-updating copy";
        if (SamePath(dir, BundledDir)) return "built in";
        return dir;
    }

    public static bool CanSelfUpdateYtDlp =>
        Find("yt-dlp") is { } p && SamePath(Path.GetDirectoryName(p) ?? "", UserBin);

    private static bool SamePath(string a, string b) =>
        string.Equals(Path.GetFullPath(a).TrimEnd('\\', '/'), Path.GetFullPath(b).TrimEnd('\\', '/'),
                      StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// Copies the built-in yt-dlp to the user's folder the first time, and again whenever the
    /// app was rebuilt with a different yt-dlp.
    /// </summary>
    public static void Prepare()
    {
        try
        {
            var bundled = Path.Combine(BundledDir, Exe("yt-dlp"));
            if (!File.Exists(bundled)) return;
            var info = new FileInfo(bundled);
            var stamp = $"{info.Length}-{info.LastWriteTimeUtc.Ticks}";
            var target = Path.Combine(UserBin, Exe("yt-dlp"));
            var marker = Path.Combine(UserBin, ".bundled-yt-dlp");
            if (File.Exists(target) && File.Exists(marker) && File.ReadAllText(marker) == stamp) return;
            Directory.CreateDirectory(UserBin);
            File.Copy(bundled, target, overwrite: true);
            File.WriteAllText(marker, stamp);
        }
        catch { /* not fatal: the built-in copy is used directly */ }
    }
}

/// <summary>Keeps track of running tools so they can be stopped when the app closes.</summary>
public static class ProcessRegistry
{
    private static readonly HashSet<Process> Running = [];
    private static readonly Lock Gate = new();

    public static void Add(Process p) { lock (Gate) Running.Add(p); }
    public static void Remove(Process p) { lock (Gate) Running.Remove(p); }

    public static void StopAll()
    {
        Process[] all;
        lock (Gate) all = [.. Running];
        foreach (var p in all) Stop(p);
    }

    public static void Stop(Process p)
    {
        try { if (!p.HasExited) p.Kill(entireProcessTree: true); } catch { /* already gone */ }
    }
}

public static class ProcessRunner
{
    /// <summary>
    /// Runs a tool and calls <paramref name="onLine"/> for every line of stdout/stderr, on the
    /// caller's synchronization context (the UI thread). Returns the exit code, or -1 if the
    /// tool could not be started.
    /// </summary>
    public static async Task<int> RunAsync(string exe, IEnumerable<string> args, Action<string> onLine,
                                           Action<Process>? onStart = null)
    {
        var ctx = SynchronizationContext.Current;
        void Emit(string line)
        {
            if (ctx != null) ctx.Post(_ => onLine(line), null);
            else onLine(line);
        }

        var psi = new ProcessStartInfo(exe)
        {
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
        };
        foreach (var a in args) psi.ArgumentList.Add(a);
        psi.Environment["PATH"] = Tools.PathVariable;
        psi.Environment["PYTHONUTF8"] = "1";
        psi.Environment["PYTHONIOENCODING"] = "utf-8";
        psi.Environment["PYTHONUNBUFFERED"] = "1";
        psi.Environment["DENO_NO_UPDATE_CHECK"] = "1";

        using var process = new Process { StartInfo = psi };
        try
        {
            process.Start();
        }
        catch (Exception e)
        {
            onLine($"ERROR: Could not start {Path.GetFileName(exe)}: {e.Message}");
            return -1;
        }
        ProcessRegistry.Add(process);
        onStart?.Invoke(process);
        try
        {
            await Task.WhenAll(Pump(process.StandardOutput, Emit), Pump(process.StandardError, Emit))
                      .ConfigureAwait(false);
            await process.WaitForExitAsync().ConfigureAwait(false);
            return process.ExitCode;
        }
        finally
        {
            ProcessRegistry.Remove(process);
            // Let queued lines reach the UI before the caller continues.
            if (ctx != null)
            {
                var flushed = new TaskCompletionSource();
                ctx.Post(_ => flushed.SetResult(), null);
                await flushed.Task.ConfigureAwait(false);
            }
        }
    }

    private static async Task Pump(StreamReader reader, Action<string> emit)
    {
        string? line;
        while ((line = await reader.ReadLineAsync().ConfigureAwait(false)) != null)
            if (line.Length > 0) emit(line);
    }

    /// <summary>First line of a tool's version output, e.g. "2026.11.23".</summary>
    public static async Task<string?> VersionAsync(string tool)
    {
        var exe = Tools.Find(tool);
        if (exe == null) return null;
        string? first = null;
        await RunAsync(exe, [tool == "ffmpeg" ? "-version" : "--version"], line => first ??= line);
        if (first == null) return null;
        if (tool == "ffmpeg")
        {
            var parts = first.Split(' ');
            return parts.Length >= 3 ? parts[2] : first; // "ffmpeg version 7.1 ..." -> "7.1"
        }
        if (tool == "deno")
        {
            var v = first.Replace("deno ", "");
            var paren = v.IndexOf('(');
            return paren > 0 ? v[..paren].Trim() : v;
        }
        return first;
    }
}
