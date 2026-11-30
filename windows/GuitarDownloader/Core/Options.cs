using System.IO;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace GuitarDownloader.Core;

public enum Quality { P480, P720, P1080, P1440, P2160, Best }
public enum Browser { None, Chrome, Edge, Firefox, Brave }

public sealed record Choice<T>(T Value, string Label);

/// <summary>Download options, saved to %APPDATA%\Guitar Downloader\settings.json.</summary>
public sealed class DownloadOptions : INotifyPropertyChanged
{
    public static readonly IReadOnlyList<Choice<Quality>> Qualities =
    [
        new(Quality.P480, "480p"), new(Quality.P720, "720p"), new(Quality.P1080, "1080p"),
        new(Quality.P1440, "1440p"), new(Quality.P2160, "4K"), new(Quality.Best, "Best"),
    ];

    public static readonly IReadOnlyList<Choice<Browser>> Browsers =
    [
        new(Browser.None, "None"), new(Browser.Chrome, "Chrome"), new(Browser.Edge, "Edge"),
        new(Browser.Firefox, "Firefox"), new(Browser.Brave, "Brave"),
    ];

    private string _outputFolder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.MyVideos), "Guitar Tutorials");
    private Quality _quality = Quality.P1080;
    private bool _audioOnly, _subtitles, _wholePlaylist, _useDateFilter;
    private bool _saveDescription = true;
    private string _titleFilter = "";
    private int _minMinutes, _maxNewVideos;
    private DateTime _uploadedAfter = DateTime.Today.AddYears(-1);
    private Browser _browser = Browser.None;

    public string OutputFolder { get => _outputFolder; set => Set(ref _outputFolder, value); }
    public Quality Quality { get => _quality; set => Set(ref _quality, value); }
    public bool AudioOnly { get => _audioOnly; set => Set(ref _audioOnly, value); }
    public bool Subtitles { get => _subtitles; set => Set(ref _subtitles, value); }
    public bool SaveDescription { get => _saveDescription; set => Set(ref _saveDescription, value); }
    public bool WholePlaylist { get => _wholePlaylist; set => Set(ref _wholePlaylist, value); }
    public string TitleFilter { get => _titleFilter; set => Set(ref _titleFilter, value ?? ""); }
    public int MinMinutes { get => _minMinutes; set => Set(ref _minMinutes, Math.Clamp(value, 0, 600)); }
    public bool UseDateFilter { get => _useDateFilter; set => Set(ref _useDateFilter, value); }
    public DateTime UploadedAfter { get => _uploadedAfter; set => Set(ref _uploadedAfter, value); }
    public int MaxNewVideos { get => _maxNewVideos; set => Set(ref _maxNewVideos, Math.Clamp(value, 0, 100000)); }
    public Browser Browser { get => _browser; set => Set(ref _browser, value); }

    [JsonIgnore]
    public string OutputPath => Environment.ExpandEnvironmentVariables(OutputFolder);

    // ---- persistence

    private static string SettingsFile => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Guitar Downloader", "settings.json");

    private static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static DownloadOptions Load()
    {
        try
        {
            if (File.Exists(SettingsFile))
                return JsonSerializer.Deserialize<DownloadOptions>(File.ReadAllText(SettingsFile), Json) ?? new();
        }
        catch { /* corrupt settings: start fresh */ }
        return new();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(SettingsFile)!);
            File.WriteAllText(SettingsFile, JsonSerializer.Serialize(this, Json));
        }
        catch { /* not fatal */ }
    }

    // ---- change notification

    public event PropertyChangedEventHandler? PropertyChanged;

    private void Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}
