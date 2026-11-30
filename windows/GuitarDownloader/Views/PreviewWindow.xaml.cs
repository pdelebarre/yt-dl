using System.Windows;
using GuitarDownloader.ViewModels;

namespace GuitarDownloader.Views;

public partial class PreviewWindow : Window
{
    public PreviewWindow(MainViewModel vm, JobViewModel job)
    {
        InitializeComponent();
        Heading.Text = job.Name;
        Loaded += async (_, _) =>
        {
            var (entries, error) = await vm.PreviewAsync(job);
            Busy.Visibility = Visibility.Collapsed;
            if (error != null)
            {
                Status.Text = "Couldn't read this link";
                Message.Text = error;
                Message.Visibility = Visibility.Visible;
            }
            else if (entries.Count == 0)
            {
                Status.Text = "No videos match your filters";
                Message.Text = "Try loosening the filters in Options.";
                Message.Visibility = Visibility.Visible;
            }
            else
            {
                Status.Text = $"{entries.Count} video{(entries.Count == 1 ? "" : "s")} match your filters";
                EntryList.ItemsSource = entries;
                EntryList.Visibility = Visibility.Visible;
            }
        };
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
