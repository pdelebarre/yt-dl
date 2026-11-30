using System.IO;
using System.Net.Http;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using GuitarDownloader.Core;

namespace GuitarDownloader.ViewModels;

public enum JobStatus { Waiting, Starting, Downloading, Finishing, Done, Failed, Stopped }

/// <summary>One link in the queue, and its live download state.</summary>
public sealed class JobViewModel : ObservableObject
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(15) };
    private bool _learnedName;
    private string? _thumbnailFor;

    public JobViewModel(ClassifiedLink link)
    {
        Link = link;
        Name = link.ShortName;
        CurrentVideoId = link.VideoId;
        _ = LoadThumbnailAsync();
    }

    public ClassifiedLink Link { get; }
    public JobStatus Status { get; private set; } = JobStatus.Waiting;
    public string Name { get; private set; }
    public string CurrentTitle { get; private set; } = "";
    public string? CurrentVideoId { get; private set; }
    public ImageSource? Thumbnail { get; private set; }
    public int Index { get; private set; }
    public int Total { get; private set; }
    public double Percent { get; private set; }
    public string Speed { get; private set; } = "";
    public string Eta { get; private set; } = "";
    public int Downloaded { get; private set; }
    public int Skipped { get; private set; }
    public int Failed { get; private set; }
    public string? LastError { get; private set; }
    public string? LastFile { get; private set; }
    public List<string> Log { get; } = [];

    // ---- display helpers (bound from XAML)

    public string KindLabel => Link.Kind.Label();
    public string KindGlyph => Link.Kind.Glyph();
    public bool IsActive => Status is JobStatus.Starting or JobStatus.Downloading or JobStatus.Finishing;
    public bool IsIdle => !IsActive;
    public bool IsIndeterminate => Status == JobStatus.Starting && CurrentTitle.Length == 0;
    public bool IsVideo => Link.Kind == LinkKind.Video;
    public bool CanRetry => Status is JobStatus.Done or JobStatus.Failed or JobStatus.Stopped;
    public bool HasError => !IsActive && LastError != null && Status != JobStatus.Done;

    public string ActiveTitle => CurrentTitle.Length == 0 ? "Looking up videos…" : CurrentTitle;

    public string ProgressLine
    {
        get
        {
            if (Status == JobStatus.Finishing) return "Adding chapters and artwork…";
            var bits = new List<string> { $"{Percent:0}%" };
            if (Speed.Length > 0) bits.Add(Speed);
            if (Eta.Length > 0) bits.Add(Eta + " left");
            return string.Join("  ·  ", bits);
        }
    }

    public string CountLine
    {
        get
        {
            var bits = new List<string>();
            if (Total > 1) bits.Add($"Video {Index} of {Total}");
            if (Downloaded > 0 || Skipped > 0) bits.Add($"{Downloaded} new, {Skipped} skipped");
            return string.Join("  ·  ", bits);
        }
    }

    public string IdleLine => Status switch
    {
        JobStatus.Done => Summary,
        JobStatus.Failed or JobStatus.Stopped => LastError ?? (Downloaded > 0 ? Summary : "Stopped"),
        _ => Link.Kind switch
        {
            LinkKind.Video => "Ready to download",
            LinkKind.Playlist => "Every video of the playlist, in order",
            _ => "All videos you don't have yet",
        },
    };

    public string Summary
    {
        get
        {
            var parts = new List<string>();
            if (Downloaded > 0) parts.Add($"{Downloaded} downloaded");
            if (Skipped > 0) parts.Add($"{Skipped} skipped");
            if (Failed > 0) parts.Add($"{Failed} failed");
            return parts.Count == 0 ? "Nothing new" : string.Join(" · ", parts);
        }
    }

    public string StatusText => Status switch
    {
        JobStatus.Waiting => "Waiting",
        JobStatus.Starting => "Looking up",
        JobStatus.Downloading => "Downloading",
        JobStatus.Finishing => "Finishing",
        JobStatus.Done => Failed > 0 ? $"Done, {Failed} failed" : "Done",
        JobStatus.Failed => "Failed",
        _ => "Stopped",
    };

    public string StatusGlyph => Status switch
    {
        JobStatus.Waiting => "",     // Clock
        JobStatus.Starting => "",    // Search
        JobStatus.Downloading => "", // Download
        JobStatus.Finishing => "",   // LightningBolt
        JobStatus.Done => Failed > 0 ? "" : "", // Warning / CheckMark
        JobStatus.Failed => "",      // Error
        _ => "",                     // Pause
    };

    public Brush StatusBrush => Status switch
    {
        JobStatus.Starting or JobStatus.Downloading or JobStatus.Finishing => Brushes.DodgerBlue,
        JobStatus.Done => Failed > 0 ? Brushes.DarkOrange : Brushes.SeaGreen,
        JobStatus.Failed => Brushes.IndianRed,
        _ => Brushes.Gray,
    };

    // ---- state changes

    public void MarkWaiting() { Status = JobStatus.Waiting; RefreshAll(); }

    public void PrepareForRun()
    {
        Status = JobStatus.Starting;
        Percent = 0; Speed = ""; Eta = ""; Index = 0; Total = 0;
        Downloaded = 0; Skipped = 0; Failed = 0; LastError = null;
        Log.Clear();
        RefreshAll();
    }

    public void Finish(JobStatus status, string? error = null)
    {
        Status = status;
        if (error != null && LastError == null) LastError = error;
        Speed = ""; Eta = "";
        RefreshAll();
    }

    public void Handle(string line)
    {
        Log.Add(line);
        if (Log.Count > 4000) Log.RemoveRange(0, Log.Count - 3000);

        switch (OutputParser.Parse(line))
        {
            case ItemEvent e:
                CurrentVideoId = e.Id;
                CurrentTitle = e.Title;
                if (e.Index > 0) Index = e.Index;
                if (e.Total > 0) Total = e.Total;
                Percent = 0; Speed = ""; Eta = "";
                Status = JobStatus.Downloading;
                if (!_learnedName)
                {
                    var learned = Link.Kind switch
                    {
                        LinkKind.Video => e.Title,
                        LinkKind.Playlist => e.Playlist,
                        _ => e.Channel,
                    };
                    if (learned.Length > 0) { Name = learned; _learnedName = true; }
                }
                _ = LoadThumbnailAsync();
                break;
            case ProgressEvent e:
                if (e.Percent is { } p) Percent = Math.Clamp(p, 0, 100);
                Speed = e.Speed; Eta = e.Eta;
                Status = JobStatus.Downloading;
                break;
            case DoneEvent e:
                Downloaded++;
                LastFile = e.Path;
                Percent = 100;
                break;
            case CounterEvent e:
                Index = e.Index;
                if (e.Total > 0) Total = e.Total;
                break;
            case SkippedEvent:
                Skipped++;
                break;
            case ErrorEvent e:
                Failed++;
                LastError = e.Message;
                break;
            case FinishingEvent:
                Status = JobStatus.Finishing;
                Percent = 100;
                break;
            default:
                return; // nothing visible changed
        }
        RefreshAll();
    }

    private async Task LoadThumbnailAsync()
    {
        var id = CurrentVideoId;
        if (id == null || id == _thumbnailFor) return;
        _thumbnailFor = id;
        try
        {
            var bytes = await Http.GetByteArrayAsync($"https://i.ytimg.com/vi/{Uri.EscapeDataString(id)}/mqdefault.jpg");
            if (_thumbnailFor != id) return;
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.StreamSource = new MemoryStream(bytes);
            image.EndInit();
            image.Freeze();
            Thumbnail = image;
            OnPropertyChanged(nameof(Thumbnail));
        }
        catch { /* no thumbnail, the placeholder stays */ }
    }
}

public sealed record PreviewEntry(int Number, string Id, string Title, int Seconds)
{
    public string Length => OutputParser.FormatDuration(Seconds);
}
