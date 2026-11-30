using System.Windows;
using GuitarDownloader.ViewModels;

namespace GuitarDownloader.Views;

public partial class SettingsWindow : Window
{
    public SettingsWindow(ToolsViewModel tools)
    {
        InitializeComponent();
        DataContext = tools;
        Loaded += async (_, _) => await tools.RefreshAsync();
    }

    private void Close_Click(object sender, RoutedEventArgs e) => Close();
}
