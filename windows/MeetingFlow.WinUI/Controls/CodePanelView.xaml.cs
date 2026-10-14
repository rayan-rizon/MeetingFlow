using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.ApplicationModel.DataTransfer;

namespace MeetingFlow.WinUI.Controls;

public sealed partial class CodePanelView : UserControl, INotifyPropertyChanged
{
    private bool _isProblemTab = true;
    private bool _isAnalyzing;
    private string _analysisStatusText = "";
    private string _problemStatement = "";
    private string _extractedCode = "";
    private string _constraints = "";
    private string _detectedLanguage = "";
    private string _solutionApproach = "";
    private string _solutionCode = "";
    private string _complexityText = "";
    public string TimeComplexity { get; private set; } = "";
    public string SpaceComplexity { get; private set; } = "";
    public bool HasTimeComplexity => !string.IsNullOrWhiteSpace(TimeComplexity);
    public bool HasSpaceComplexity => !string.IsNullOrWhiteSpace(SpaceComplexity);
    private bool _showSolutionTab;
    public string KindLabel { get; private set; } = "Screen insight";
    public string Headline { get; private set; } = "";
    public string KeyPointsText { get; private set; } = "";
    public string Ask { get; private set; } = "";
    public string WatchOut { get; private set; } = "";
    public bool HasAsk => !string.IsNullOrWhiteSpace(Ask);
    public bool HasWatchOut => !string.IsNullOrWhiteSpace(WatchOut);
    public string ErrorText { get; private set; } = "";
    public bool HasError => !string.IsNullOrWhiteSpace(ErrorText);
    public bool ShowProblemPanel => IsProblemTab && !HasError && !IsAnalyzing;
    public string SolutionExplanation { get; private set; } = "";
    public bool HasExplanation => !string.IsNullOrWhiteSpace(SolutionExplanation);
    public bool HasProblem => !string.IsNullOrWhiteSpace(ProblemStatement);
    public Microsoft.UI.Xaml.Media.SolidColorBrush KindBrush { get; private set; } = new(Microsoft.UI.Colors.SlateGray);
    public bool ShowSolutionTab { get => _showSolutionTab; private set { _showSolutionTab = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowCodeTabs)); OnPropertyChanged(nameof(ShowInsightHeader)); OnPropertyChanged(nameof(CanRegenerate)); OnPropertyChanged(nameof(ShowRegenerate)); } }
    public bool ShowCodeTabs => ShowSolutionTab && !IsAnalyzing && !HasError;
    public bool ShowInsightHeader => !ShowCodeTabs;
    public string LoadingHeading => AnalysisStatusText.Contains("solution", StringComparison.OrdinalIgnoreCase) ? "Preparing the solution" : AnalysisStatusText.Contains("Captur", StringComparison.OrdinalIgnoreCase) ? "Capturing the window" : "Reading the window";
    public string LoadingDetail => AnalysisStatusText.Contains("solution", StringComparison.OrdinalIgnoreCase) ? "Working through the problem…" : "Finding key points and useful follow-ups…";
    public string LoadingSteps => AnalysisStatusText.Contains("solution", StringComparison.OrdinalIgnoreCase) ? "Read   ›   Solve" : "Capture   ›   Read";
    private double _contentHeight = double.IsFinite(Services.AppPreferences.Shared.CodePanelHeight)
        ? Math.Clamp(Services.AppPreferences.Shared.CodePanelHeight, 200, 700) : 340;
    private bool _resizing;
    private double _resizeStartY;
    private double _resizeStartHeight;
    public double PanelContentHeight => IsAnalyzing ? 0 : HasError ? 120 : _contentHeight;

    private void SetContentHeight(double value)
    {
        _contentHeight = Math.Clamp(value, 200, 700);
        Services.AppPreferences.Shared.CodePanelHeight = _contentHeight;
        OnPropertyChanged(nameof(PanelContentHeight));
    }

    private void ResizeGrip_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (!e.GetCurrentPoint(this).Properties.IsLeftButtonPressed) return;
        _resizing = ResizeGrip.CapturePointer(e.Pointer);
        _resizeStartY = e.GetCurrentPoint(null).Position.Y;
        _resizeStartHeight = _contentHeight;
        e.Handled = true;
    }

    private void ResizeGrip_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_resizing) return;
        SetContentHeight(_resizeStartHeight - (e.GetCurrentPoint(null).Position.Y - _resizeStartY));
        e.Handled = true;
    }

    private void ResizeGrip_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        _resizing = false;
        ResizeGrip.ReleasePointerCapture(e.Pointer);
    }

    private void ResizeGrip_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key is not (Windows.System.VirtualKey.Up or Windows.System.VirtualKey.Down)) return;
        SetContentHeight(_contentHeight + (e.Key == Windows.System.VirtualKey.Up ? 20 : -20));
        e.Handled = true;
    }

    public CodePanelView()
    {
        this.InitializeComponent();
        ResizeGrip.AddHandler(UIElement.PointerPressedEvent, new PointerEventHandler(ResizeGrip_PointerPressed), true);
        ResizeGrip.AddHandler(UIElement.PointerMovedEvent, new PointerEventHandler(ResizeGrip_PointerMoved), true);
        ResizeGrip.AddHandler(UIElement.PointerReleasedEvent, new PointerEventHandler(ResizeGrip_PointerReleased), true);
        ResizeGrip.AddHandler(UIElement.PointerCanceledEvent, new PointerEventHandler(ResizeGrip_PointerReleased), true);
    }

    public event PropertyChangedEventHandler? PropertyChanged;
    public event EventHandler? DismissRequested;
    public event EventHandler? RetryRequested;
    public event EventHandler? RegenerateRequested;
    private void RegenerateButton_Click(object sender, RoutedEventArgs e) => RegenerateRequested?.Invoke(this, EventArgs.Empty);
    public bool ShowRegenerate => IsSolutionTab && HasSolutionCode;
    public bool CanRegenerate => ShowRegenerate && !IsAnalyzing && !HasError;
    public Microsoft.UI.Xaml.Media.Imaging.BitmapImage? CaptureThumbnail { get; private set; }
    public bool HasCaptureThumbnail => CaptureThumbnail is not null;
    private int _thumbnailVersion;
    public async void SetCaptureThumbnail(string? base64)
    {
        var version = ++_thumbnailVersion;
        CaptureThumbnail = null;
        OnPropertyChanged(nameof(CaptureThumbnail));
        OnPropertyChanged(nameof(HasCaptureThumbnail));
        if (string.IsNullOrWhiteSpace(base64)) return;
        try
        {
            using var stream = new Windows.Storage.Streams.InMemoryRandomAccessStream();
            using (var writer = new Windows.Storage.Streams.DataWriter(stream))
            {
                writer.WriteBytes(Convert.FromBase64String(base64));
                await writer.StoreAsync();
                writer.DetachStream();
            }
            stream.Seek(0);
            var image = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage { DecodePixelWidth = 208 };
            await image.SetSourceAsync(stream);
            if (version != _thumbnailVersion) return;
            CaptureThumbnail = image;
            OnPropertyChanged(nameof(CaptureThumbnail));
            OnPropertyChanged(nameof(HasCaptureThumbnail));
        }
        catch (Exception ex) { Services.AppLogger.Core.Error("Could not show capture thumbnail", ex); }
    }
    private void RetryButton_Click(object sender, RoutedEventArgs e) => RetryRequested?.Invoke(this, EventArgs.Empty);
    public void SetError(string message)
    {
        ErrorText = message;
        foreach (var name in new[] { nameof(ErrorText), nameof(HasError), nameof(ShowEmptyState), nameof(PanelContentHeight), nameof(CanCopy), nameof(ShowProblemPanel), nameof(ShowCodeTabs), nameof(ShowInsightHeader) }) OnPropertyChanged(name);
    }

    public bool IsProblemTab { get => _isProblemTab; set { if (_isProblemTab == value) return; _isProblemTab = value; OnPropertyChanged(); OnPropertyChanged(nameof(IsSolutionTab)); OnPropertyChanged(nameof(ShowProblemPanel)); OnPropertyChanged(nameof(ShowCodeTabs)); OnPropertyChanged(nameof(ShowInsightHeader)); OnPropertyChanged(nameof(CanRegenerate)); OnPropertyChanged(nameof(ShowRegenerate)); } }
    public bool IsSolutionTab => !_isProblemTab;
    public bool IsAnalyzing { get => _isAnalyzing; set { _isAnalyzing = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowEmptyState)); OnPropertyChanged(nameof(PanelContentHeight)); OnPropertyChanged(nameof(CanCopy)); OnPropertyChanged(nameof(ShowProblemPanel)); OnPropertyChanged(nameof(ShowCodeTabs)); OnPropertyChanged(nameof(ShowInsightHeader)); OnPropertyChanged(nameof(CanRegenerate)); OnPropertyChanged(nameof(ShowRegenerate)); } }
    public string AnalysisStatusText { get => _analysisStatusText; set { _analysisStatusText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasStatusText)); OnPropertyChanged(nameof(LoadingHeading)); OnPropertyChanged(nameof(LoadingDetail)); OnPropertyChanged(nameof(LoadingSteps)); } }
    public bool HasStatusText => !string.IsNullOrWhiteSpace(AnalysisStatusText);
    public string ProblemStatement { get => _problemStatement; set { _problemStatement = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowEmptyState)); } }
    public string ExtractedCode { get => _extractedCode; set { _extractedCode = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasExtractedCode)); } }
    public string Constraints { get => _constraints; set { _constraints = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasConstraints)); } }
    public string DetectedLanguage { get => _detectedLanguage; set { _detectedLanguage = value; OnPropertyChanged(); } }
    public string SolutionApproach { get => _solutionApproach; set { _solutionApproach = value; OnPropertyChanged(); } }
    public string SolutionCode { get => _solutionCode; set { _solutionCode = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasSolutionCode)); OnPropertyChanged(nameof(ShowRegenerate)); OnPropertyChanged(nameof(CanRegenerate)); } }
    public string ComplexityText { get => _complexityText; set { _complexityText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasComplexity)); } }

    public bool HasExtractedCode => !string.IsNullOrEmpty(_extractedCode);
    public bool HasConstraints => !string.IsNullOrEmpty(_constraints);
    public bool HasSolutionCode => !string.IsNullOrEmpty(_solutionCode);
    public bool HasComplexity => !string.IsNullOrEmpty(_complexityText);
    public bool ShowEmptyState => string.IsNullOrEmpty(_problemStatement) && string.IsNullOrEmpty(Headline) && string.IsNullOrEmpty(KeyPointsText) && !_isAnalyzing && !HasError;
    public bool CanCopy => !IsAnalyzing && !HasError && (HasProblem || !ShowEmptyState || HasSolutionCode);

    public void SetAnalysis(Services.CodeAnalysisResult analysis)
    {
        Clear();
        KindLabel = string.IsNullOrWhiteSpace(analysis.ScreenKind) ? "Screen insight" : analysis.ScreenKind;
        Headline = analysis.Headline;
        KeyPointsText = string.Join("\n", System.Linq.Enumerable.Select(analysis.KeyPoints, point => "• " + point));
        Ask = analysis.Ask;
        WatchOut = analysis.WatchOut;
        var color = analysis.ScreenKind.ToLowerInvariant() switch
        {
            "code" => Microsoft.UI.Colors.MediumSlateBlue,
            "slide" => Microsoft.UI.Colors.CornflowerBlue,
            "data" => Microsoft.UI.Colors.Teal,
            "document" => Microsoft.UI.Colors.DodgerBlue,
            "design" => Microsoft.UI.Colors.HotPink,
            "dashboard" => Microsoft.UI.Colors.MediumAquamarine,
            "diagnostic" => Microsoft.UI.Colors.Coral,
            _ => Microsoft.UI.Colors.SlateGray
        };
        KindBrush = new(color);
        foreach (var name in new[] { nameof(KindLabel), nameof(Headline), nameof(KeyPointsText), nameof(Ask), nameof(WatchOut), nameof(HasAsk), nameof(HasWatchOut), nameof(KindBrush) }) OnPropertyChanged(name);
        SetProblem(analysis.ProblemStatement,
            analysis.ExtractedCode, analysis.Language, analysis.Constraints);
        ShowSolutionTab = analysis.WarrantsSolutionCall && analysis.ContainsCode;
        OnPropertyChanged(nameof(CanCopy));
    }

    public void SetProblem(string statement, string code, string language, string constraints)
    {
        ProblemStatement = statement;
        ExtractedCode = code;
        DetectedLanguage = language;
        Constraints = constraints;
        OnPropertyChanged(nameof(HasProblem));
        IsProblemTab = true;
    }

    public void SetSolution(string approach, string code, string complexity, string explanation = "", string timeComplexity = "", string spaceComplexity = "")
    {
        TimeComplexity = timeComplexity;
        SpaceComplexity = spaceComplexity;
        foreach (var property in new[] { nameof(TimeComplexity), nameof(SpaceComplexity), nameof(HasTimeComplexity), nameof(HasSpaceComplexity) }) OnPropertyChanged(property);
        SolutionExplanation = explanation;
        OnPropertyChanged(nameof(SolutionExplanation)); OnPropertyChanged(nameof(HasExplanation));
        SolutionApproach = approach;
        SolutionCode = code;
        ComplexityText = complexity;
        ShowSolutionTab = true;
        IsProblemTab = false;
        OnPropertyChanged(nameof(CanCopy));
    }

    public void Clear()
    {
        SetError("");
        SolutionExplanation = "";
        OnPropertyChanged(nameof(SolutionExplanation)); OnPropertyChanged(nameof(HasExplanation));
        Headline = KeyPointsText = Ask = WatchOut = "";
        foreach (var name in new[] { nameof(Headline), nameof(KeyPointsText), nameof(Ask), nameof(WatchOut), nameof(HasAsk), nameof(HasWatchOut), nameof(HasProblem) }) OnPropertyChanged(name);
        ProblemStatement = "";
        ExtractedCode = "";
        Constraints = "";
        SolutionApproach = "";
        SolutionCode = "";
        ComplexityText = "";
        IsAnalyzing = false;
        IsProblemTab = true;
        ShowSolutionTab = false;
        DetectedLanguage = string.Empty;
    }

    private void TabChanged(object sender, RoutedEventArgs e)
    {
        IsProblemTab = ReferenceEquals(sender, ProblemTab);
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            if (CaptureContentScroll is null) return;
            CaptureContentScroll.ChangeView(null, 0, null, true);
            Services.AnimationHelper.Reveal(IsProblemTab ? ProblemPanel : SolutionPanel, TimeSpan.FromMilliseconds(180), rise: 0);
        });
    }

    private void DismissButton_Click(object sender, RoutedEventArgs e) => DismissRequested?.Invoke(this, EventArgs.Empty);

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        var textToCopy = _isProblemTab
            ? (string.IsNullOrEmpty(_extractedCode) ? string.Join("\n\n", new[] { Headline, KeyPointsText, Ask, WatchOut, _problemStatement }) : _extractedCode)
            : _solutionCode;
        if (string.IsNullOrEmpty(textToCopy)) return;

        var package = new DataPackage();
        package.SetText(textToCopy);
        Clipboard.SetContent(package);
    }

    private void OnPropertyChanged([CallerMemberName] string? name = null)
    {
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}
