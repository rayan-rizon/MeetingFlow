using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

public sealed partial class TranscriptSearchBar : UserControl, INotifyPropertyChanged
{
    private string _searchQuery = "";
    private int _matchCount;

    public TranscriptSearchBar()
    {
        this.InitializeComponent();
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event Action? CloseRequested;
    public event Action<string>? SearchChanged;

    public string SearchQuery
    {
        get => _searchQuery;
        set
        {
            if (_searchQuery == value) return;
            _searchQuery = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(HasMatches));
            SearchChanged?.Invoke(value);
        }
    }

    public int MatchCount
    {
        get => _matchCount;
        set
        {
            _matchCount = value;
            OnPropertyChanged();
            OnPropertyChanged(nameof(MatchCountText));
            OnPropertyChanged(nameof(HasMatches));
        }
    }

    public string MatchCountText => _matchCount > 0 ? $"{_matchCount} found" : "";
    public bool HasMatches => _matchCount > 0 && !string.IsNullOrEmpty(_searchQuery);

    public void Focus()
    {
        SearchInput?.Focus(FocusState.Programmatic);
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e)
    {
        SearchQuery = "";
        MatchCount = 0;
        CloseRequested?.Invoke();
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}
