using System.Windows;
using System.Windows.Controls;

namespace MeetingFlow.Windows.Controls;

public partial class TranscriptSearchBar : UserControl
{
    public static readonly DependencyProperty SearchQueryProperty =
        DependencyProperty.Register(
            nameof(SearchQuery),
            typeof(string),
            typeof(TranscriptSearchBar),
            new FrameworkPropertyMetadata(string.Empty, FrameworkPropertyMetadataOptions.BindsTwoWayByDefault));

    public string SearchQuery
    {
        get => (string)GetValue(SearchQueryProperty);
        set => SetValue(SearchQueryProperty, value);
    }

    public static readonly DependencyProperty PinnedCountProperty =
        DependencyProperty.Register(
            nameof(PinnedCount),
            typeof(int),
            typeof(TranscriptSearchBar),
            new PropertyMetadata(0, OnPinnedCountChanged));

    public int PinnedCount
    {
        get => (int)GetValue(PinnedCountProperty);
        set => SetValue(PinnedCountProperty, value);
    }

    public bool HasPins => PinnedCount > 0;

    public event RoutedEventHandler? SearchClosed;

    public TranscriptSearchBar()
    {
        InitializeComponent();
        Loaded += (_, _) => SearchField.Focus();
    }

    private static void OnPinnedCountChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        // Force HasPins re-evaluation via binding
    }

    private void ClearSearch_Click(object sender, RoutedEventArgs e)
    {
        SearchQuery = string.Empty;
    }

    private void Done_Click(object sender, RoutedEventArgs e)
    {
        SearchQuery = string.Empty;
        SearchClosed?.Invoke(this, e);
    }
}
