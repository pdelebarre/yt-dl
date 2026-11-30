using System.ComponentModel;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Shell;
using GuitarDownloader.ViewModels;
using GuitarDownloader.Views;

namespace GuitarDownloader;

public partial class MainWindow : Window
{
    private readonly MainViewModel _vm = new();

    public MainWindow()
    {
        InitializeComponent();
        DataContext = _vm;
        _vm.TaskbarProgressChanged += value =>
        {
            Taskbar.ProgressState = value == null ? TaskbarItemProgressState.None : TaskbarItemProgressState.Normal;
            Taskbar.ProgressValue = value ?? 0;
        };
        Loaded += async (_, _) =>
        {
            LinkBox.Focus();
            await _vm.Tools.RefreshAsync();
        };
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        if (_vm.IsRunning &&
            MessageBox.Show(this, "A download is running. Stop it and quit?\n(It carries on next time you press Download.)",
                            "Guitar Downloader", MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes)
        {
            e.Cancel = true;
            return;
        }
        _vm.StopAll();
        base.OnClosing(e);
    }

    // ---- drag and drop links from a browser

    private static string? DroppedText(DragEventArgs e)
    {
        foreach (var format in new[] { DataFormats.UnicodeText, DataFormats.Text, "UniformResourceLocatorW" })
        {
            if (!e.Data.GetDataPresent(format)) continue;
            var data = e.Data.GetData(format);
            if (data is string s) return s;
            if (data is System.IO.MemoryStream ms) return System.Text.Encoding.Unicode.GetString(ms.ToArray()).TrimEnd('\0');
        }
        return null;
    }

    private void Window_DragEnter(object sender, DragEventArgs e)
    {
        if (DroppedText(e) == null) return;
        DropHint.Visibility = Visibility.Visible;
        EmptyTitle.Text = "Drop to add";
    }

    private void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = DroppedText(e) != null ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private void Window_DragLeave(object sender, DragEventArgs e) => HideDropHint();

    private void Window_Drop(object sender, DragEventArgs e)
    {
        HideDropHint();
        if (DroppedText(e) is { } text) _vm.AddText(text);
    }

    private void HideDropHint()
    {
        DropHint.Visibility = Visibility.Collapsed;
        EmptyTitle.Text = "Add some guitar lessons";
    }

    // ---- card actions

    private void More_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: Border card } && card.ContextMenu is { } menu)
        {
            menu.PlacementTarget = card;
            menu.DataContext = card.DataContext;
            menu.IsOpen = true;
        }
    }

    private static JobViewModel? JobOf(object sender) => (sender as FrameworkElement)?.DataContext as JobViewModel;

    private void Preview_Click(object sender, RoutedEventArgs e)
    {
        if (JobOf(sender) is { } job) new PreviewWindow(_vm, job) { Owner = this }.ShowDialog();
    }

    private void Log_Click(object sender, RoutedEventArgs e)
    {
        if (JobOf(sender) is { } job) new LogWindow(job) { Owner = this }.ShowDialog();
    }

    private void Settings_Click(object sender, RoutedEventArgs e) =>
        new SettingsWindow(_vm.Tools) { Owner = this }.ShowDialog();
}
