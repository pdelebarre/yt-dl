using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Input;
using GuitarDownloader.Core;

namespace GuitarDownloader.ViewModels;

public sealed class MainViewModel : ObservableObject
{
    private string _input = "";
    private string _rejected = "";
    private bool _isRunning;
    private bool _showOptions = true;
    private bool _stopRequested;
    private Process? _current;

    public MainViewModel()
    {
        Options = DownloadOptions.Load();
        Options.PropertyChanged += (_, e) =>
        {
            Options.Save();
            if (e.PropertyName == nameof(DownloadOptions.OutputFolder)) OnPropertyChanged(nameof(FolderDisplay));
        };
        Jobs.CollectionChanged += (_, _) => RefreshSummary();

        AddCommand = new RelayCommand(AddInput, () => Input.Trim().Length > 0);
        PasteCommand = new RelayCommand(Paste);
        DownloadCommand = new RelayCommand(Start, () => !IsRunning && HasPendingJobs && Tools.Missing.Count == 0);
        StopCommand = new RelayCommand(Stop, () => IsRunning);
        ClearFinishedCommand = new RelayCommand(ClearFinished, () => !IsRunning && Jobs.Any(j => j.Status == JobStatus.Done));
        OpenFolderCommand = new RelayCommand(OpenFolder);
        ChooseFolderCommand = new RelayCommand(ChooseFolder);
        ToggleOptionsCommand = new RelayCommand(() => ShowOptions = !ShowOptions);
        RemoveCommand = new RelayCommand(p => { if (p is JobViewModel j && !j.IsActive) Jobs.Remove(j); });
        RetryCommand = new RelayCommand(p => { if (p is JobViewModel j) Retry(j); });
        ShowInFolderCommand = new RelayCommand(p => { if (p is JobViewModel j) ShowInFolder(j); });
        OpenOnYouTubeCommand = new RelayCommand(p => { if (p is JobViewModel j) OpenUrl(j.Link.Url); });
        CopyLinkCommand = new RelayCommand(p => { if (p is JobViewModel j) Clipboard.SetText(j.Link.Url); });
    }

    public DownloadOptions Options { get; }
    public ToolsViewModel Tools { get; } = new();
    public ObservableCollection<JobViewModel> Jobs { get; } = [];

    public IReadOnlyList<Choice<Quality>> Qualities => DownloadOptions.Qualities;
    public IReadOnlyList<Choice<Browser>> Browsers => DownloadOptions.Browsers;

    public ICommand AddCommand { get; }
    public ICommand PasteCommand { get; }
    public ICommand DownloadCommand { get; }
    public ICommand StopCommand { get; }
    public ICommand ClearFinishedCommand { get; }
    public ICommand OpenFolderCommand { get; }
    public ICommand ChooseFolderCommand { get; }
    public ICommand ToggleOptionsCommand { get; }
    public ICommand RemoveCommand { get; }
    public ICommand RetryCommand { get; }
    public ICommand ShowInFolderCommand { get; }
    public ICommand OpenOnYouTubeCommand { get; }
    public ICommand CopyLinkCommand { get; }

    /// <summary>Raised when the taskbar progress should change (value 0–1, or null for none).</summary>
    public event Action<double?>? TaskbarProgressChanged;

    public string Input
    {
        get => _input;
        set { if (Set(ref _input, value)) OnPropertyChanged(nameof(Detected)); }
    }

    /// <summary>"Video", "Playlist" or "Channel" for what's typed so far, or empty.</summary>
    public string Detected
    {
        get
        {
            var first = Input.Split((char[])[' ', '\n', '\r', '\t'], StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
            return first == null ? "" : LinkClassifier.Classify(first, Options.WholePlaylist)?.Kind.Label() ?? "";
        }
    }

    public string Rejected { get => _rejected; private set => Set(ref _rejected, value); }

    public bool IsRunning
    {
        get => _isRunning;
        private set { if (Set(ref _isRunning, value)) { OnPropertyChanged(nameof(IsIdle)); RefreshSummary(); } }
    }
    public bool IsIdle => !IsRunning;

    public bool ShowOptions { get => _showOptions; set => Set(ref _showOptions, value); }

    public bool HasJobs => Jobs.Count > 0;
    public bool HasPendingJobs => Jobs.Any(j => j.Status is JobStatus.Waiting or JobStatus.Stopped or JobStatus.Failed);
    public string FolderDisplay => Options.OutputPath;

    public string Subtitle
    {
        get
        {
            if (IsRunning)
            {
                var active = Jobs.FirstOrDefault(j => j.IsActive);
                return active == null ? "Downloading…" : "Downloading · " + active.Name;
            }
            var n = Jobs.Sum(j => j.Downloaded);
            return n > 0 ? $"{n} new lesson{(n == 1 ? "" : "s")} downloaded" : "Ready";
        }
    }

    private void RefreshSummary()
    {
        OnPropertyChanged(nameof(HasJobs));
        OnPropertyChanged(nameof(Subtitle));
        CommandManager.InvalidateRequerySuggested();
    }

    // ---- adding links

    /// <summary>Adds every link found in the text; remembers the ones that weren't understood.</summary>
    public void AddText(string text)
    {
        var rejected = new List<string>();
        foreach (var piece in text.Split((char[])[' ', '\n', '\r', '\t', ','], StringSplitOptions.RemoveEmptyEntries))
        {
            var link = LinkClassifier.Classify(piece, Options.WholePlaylist);
            if (link == null) { rejected.Add(piece); continue; }
            if (Jobs.Any(j => j.Link == link && j.Status != JobStatus.Done)) continue;
            Jobs.Add(new JobViewModel(link));
        }
        Rejected = rejected.Count == 0 ? "" : "Not a YouTube video, playlist or channel: " + string.Join(", ", rejected);
        RefreshSummary();
    }

    private void AddInput()
    {
        AddText(Input);
        if (Rejected.Length == 0) Input = "";
    }

    private void Paste()
    {
        try { if (Clipboard.ContainsText()) AddText(Clipboard.GetText()); }
        catch { /* clipboard busy */ }
    }

    private void ClearFinished()
    {
        foreach (var job in Jobs.Where(j => j.Status == JobStatus.Done).ToList()) Jobs.Remove(job);
    }

    // ---- downloading

    private void Retry(JobViewModel job)
    {
        if (job.IsActive) return;
        job.MarkWaiting();
        if (!IsRunning) Start();
    }

    private void Start()
    {
        if (IsRunning) return;
        var queue = Jobs.Where(j => j.Status is JobStatus.Waiting or JobStatus.Stopped or JobStatus.Failed).ToList();
        if (queue.Count == 0) return;
        foreach (var j in queue) j.MarkWaiting();
        _ = RunAsync(queue);
    }

    private void Stop()
    {
        if (!IsRunning) return;
        _stopRequested = true;
        if (_current != null) ProcessRegistry.Stop(_current); // partial files are kept and resumed next time
    }

    private async Task RunAsync(List<JobViewModel> queue)
    {
        IsRunning = true;
        _stopRequested = false;
        try
        {
            var ytdlp = Core.Tools.Find("yt-dlp");
            if (ytdlp == null)
            {
                foreach (var j in queue) j.Finish(JobStatus.Failed, "yt-dlp is missing from this copy of the app.");
                return;
            }
            Directory.CreateDirectory(Options.OutputPath);
            var ffmpeg = Core.Tools.Find("ffmpeg");
            var ffmpegDir = ffmpeg == null ? null : Path.GetDirectoryName(ffmpeg);
            var deno = Core.Tools.Find("deno");

            for (var i = 0; i < queue.Count; i++)
            {
                var job = queue[i];
                if (_stopRequested) break;
                if (!Jobs.Contains(job)) continue; // removed meanwhile
                job.PrepareForRun();
                RefreshSummary();
                TaskbarProgressChanged?.Invoke((double)i / queue.Count);
                var args = CommandBuilder.Arguments(job.Link, Options, preview: false, ffmpegDir, deno);
                var code = await ProcessRunner.RunAsync(ytdlp, args, job.Handle, p => _current = p);
                _current = null;
                if (_stopRequested) job.Finish(JobStatus.Stopped);
                else if (code is 0 or 101 || job.Downloaded > 0 || job.Skipped > 0) job.Finish(JobStatus.Done); // 101 = max reached
                else job.Finish(JobStatus.Failed, $"yt-dlp stopped with code {code}. See the log.");
            }
        }
        finally
        {
            IsRunning = false;
            TaskbarProgressChanged?.Invoke(null);
            RefreshSummary();
        }
    }

    public async Task<(List<PreviewEntry> Entries, string? Error)> PreviewAsync(JobViewModel job)
    {
        var ytdlp = Core.Tools.Find("yt-dlp");
        if (ytdlp == null) return ([], "yt-dlp is missing from this copy of the app.");
        var entries = new List<PreviewEntry>();
        string? error = null;
        var deno = Core.Tools.Find("deno");
        var args = CommandBuilder.Arguments(job.Link, Options, preview: true, null, deno);
        await ProcessRunner.RunAsync(ytdlp, args, line =>
        {
            switch (OutputParser.Parse(line))
            {
                case EntryEvent e: entries.Add(new PreviewEntry(entries.Count + 1, e.Id, e.Title, e.Seconds)); break;
                case ErrorEvent e: error = e.Message; break;
            }
        });
        return (entries, entries.Count == 0 ? error : null);
    }

    // ---- files and folders

    private void OpenFolder()
    {
        Directory.CreateDirectory(Options.OutputPath);
        Process.Start(new ProcessStartInfo("explorer.exe", $"\"{Options.OutputPath}\"") { UseShellExecute = true });
    }

    private void ChooseFolder()
    {
        var dialog = new Microsoft.Win32.OpenFolderDialog
        {
            Title = "Where should guitar lessons be saved?",
            InitialDirectory = Directory.Exists(Options.OutputPath) ? Options.OutputPath : "",
        };
        if (dialog.ShowDialog() == true) Options.OutputFolder = dialog.FolderName;
    }

    private void ShowInFolder(JobViewModel job)
    {
        if (job.LastFile != null && File.Exists(job.LastFile))
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{job.LastFile}\"") { UseShellExecute = true });
        else
            OpenFolder();
    }

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }

    public void StopAll() => ProcessRegistry.StopAll();
}

/// <summary>Versions of the built-in tools, and updating yt-dlp.</summary>
public sealed class ToolsViewModel : ObservableObject
{
    private bool _busy;
    private string _message = "";
    private string _output = "";

    public ToolsViewModel()
    {
        UpdateCommand = new RelayCommand(async () => await UpdateYtDlpAsync(), () => !Busy && Core.Tools.Find("yt-dlp") != null);
    }

    public ObservableCollection<ToolRow> Rows { get; } = [];
    public bool Busy { get => _busy; private set { Set(ref _busy, value); CommandManager.InvalidateRequerySuggested(); } }
    public string Message { get => _message; private set => Set(ref _message, value); }
    public string Output { get => _output; private set => Set(ref _output, value); }
    public ICommand UpdateCommand { get; }
    public List<string> Missing => Core.Tools.Missing;
    public bool HasMissing => Missing.Count > 0;
    public string MissingText => "This copy of the app is missing: " + string.Join(", ", Missing) +
                                 ". Download the latest version from GitHub.";

    public async Task RefreshAsync()
    {
        Rows.Clear();
        foreach (var name in Core.Tools.Names)
        {
            var version = await ProcessRunner.VersionAsync(name);
            Rows.Add(new ToolRow(name, version ?? "Not found", Core.Tools.Source(name) ?? "", version != null));
        }
        OnPropertyChanged(nameof(Missing));
        OnPropertyChanged(nameof(HasMissing));
        OnPropertyChanged(nameof(MissingText));
    }

    private async Task UpdateYtDlpAsync()
    {
        var ytdlp = Core.Tools.Find("yt-dlp");
        if (ytdlp == null || Busy) return;
        if (!Core.Tools.CanSelfUpdateYtDlp)
        {
            Message = "This yt-dlp isn't the app's own copy; update it the way you installed it.";
            return;
        }
        Busy = true;
        Message = "";
        var log = new System.Text.StringBuilder("> yt-dlp --update-to stable\n");
        Output = log.ToString();
        var code = await ProcessRunner.RunAsync(ytdlp, ["--update-to", "stable"], line =>
        {
            log.AppendLine(line);
            Output = log.ToString();
        });
        Busy = false;
        Message = code == 0 ? "yt-dlp is up to date." : $"Something went wrong (code {code}). See below.";
        await RefreshAsync();
    }
}

public sealed record ToolRow(string Name, string Version, string Source, bool Found);
