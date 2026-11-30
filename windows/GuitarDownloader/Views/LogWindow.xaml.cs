using System.Windows;
using GuitarDownloader.ViewModels;

namespace GuitarDownloader.Views;

public partial class LogWindow : Window
{
    public LogWindow(JobViewModel job)
    {
        InitializeComponent();
        Heading.Text = "Log · " + job.Name;
        LogText.Text = job.Log.Count == 0
            ? "No log yet. It fills in once this link starts downloading."
            : string.Join(Environment.NewLine, job.Log.TakeLast(2000));
        Loaded += (_, _) => LogText.ScrollToEnd();
    }

    private void Copy_Click(object sender, RoutedEventArgs e) => Clipboard.SetText(LogText.Text);
    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
