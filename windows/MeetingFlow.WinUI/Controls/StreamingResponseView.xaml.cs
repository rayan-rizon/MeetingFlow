using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MeetingFlow.WinUI.Controls;

public sealed partial class StreamingResponseView : UserControl, INotifyPropertyChanged
{
    private string _displayText = "";
    private string _questionText = "";
    private string _category = "General";
    private double _confidence = 0;
    private bool _isGenerating;

    public StreamingResponseView()
    {
        this.InitializeComponent();
        StartCursorBlink();
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public string DisplayText
    {
        get => _displayText;
        set { _displayText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasResponse)); OnPropertyChanged(nameof(ShowShimmer)); }
    }

    public string QuestionText
    {
        get => _questionText;
        set { _questionText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasQuestion)); }
    }

    public string Category
    {
        get => _category;
        set { _category = value; OnPropertyChanged(); }
    }

    public double Confidence
    {
        get => _confidence;
        set { _confidence = value; OnPropertyChanged(); OnPropertyChanged(nameof(ConfidenceText)); }
    }

    public bool IsGenerating
    {
        get => _isGenerating;
        set { _isGenerating = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowShimmer)); }
    }

    public bool HasQuestion => !string.IsNullOrEmpty(_questionText);
    public bool HasResponse => !string.IsNullOrEmpty(_displayText);
    public bool ShowShimmer => _isGenerating && string.IsNullOrEmpty(_displayText);
    public string ConfidenceText => _confidence > 0 ? $"{_confidence:F0}% confidence" : "";

    public void AppendToken(string token)
    {
        _displayText += token;
        OnPropertyChanged(nameof(DisplayText));
        OnPropertyChanged(nameof(HasResponse));
        OnPropertyChanged(nameof(ShowShimmer));

        // Auto-scroll to bottom during streaming
        ResponseScroller?.ChangeView(null, ResponseScroller.ScrollableHeight, null);
    }

    public void Clear()
    {
        DisplayText = "";
        QuestionText = "";
        Category = "General";
        Confidence = 0;
        IsGenerating = false;
    }

    private void StartCursorBlink()
    {
        if (CursorBlink == null) return;
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        timer.Tick += (_, _) =>
        {
            if (CursorBlink != null)
                CursorBlink.Opacity = CursorBlink.Opacity > 0.5 ? 0.2 : 0.8;
        };
        timer.Start();
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}
