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
    private bool _showSolutionTab;
    public bool ShowSolutionTab { get => _showSolutionTab; private set { _showSolutionTab = value; OnPropertyChanged(); } }
    private double _contentHeight = double.IsFinite(Services.AppPreferences.Shared.CodePanelHeight)
        ? Math.Clamp(Services.AppPreferences.Shared.CodePanelHeight, 200, 700) : 340;
    private bool _resizing;
    private double _resizeStartY;
    private double _resizeStartHeight;
    public double PanelContentHeight => IsAnalyzing ? 64 : _contentHeight;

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

    public bool IsProblemTab { get => _isProblemTab; set { _isProblemTab = value; OnPropertyChanged(); OnPropertyChanged(nameof(IsSolutionTab)); } }
    public bool IsSolutionTab => !_isProblemTab;
    public bool IsAnalyzing { get => _isAnalyzing; set { _isAnalyzing = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowEmptyState)); OnPropertyChanged(nameof(PanelContentHeight)); } }
    public string AnalysisStatusText { get => _analysisStatusText; set { _analysisStatusText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasStatusText)); } }
    public bool HasStatusText => !string.IsNullOrWhiteSpace(AnalysisStatusText);
    public string ProblemStatement { get => _problemStatement; set { _problemStatement = value; OnPropertyChanged(); OnPropertyChanged(nameof(ShowEmptyState)); } }
    public string ExtractedCode { get => _extractedCode; set { _extractedCode = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasExtractedCode)); } }
    public string Constraints { get => _constraints; set { _constraints = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasConstraints)); } }
    public string DetectedLanguage { get => _detectedLanguage; set { _detectedLanguage = value; OnPropertyChanged(); } }
    public string SolutionApproach { get => _solutionApproach; set { _solutionApproach = value; OnPropertyChanged(); } }
    public string SolutionCode { get => _solutionCode; set { _solutionCode = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasSolutionCode)); } }
    public string ComplexityText { get => _complexityText; set { _complexityText = value; OnPropertyChanged(); OnPropertyChanged(nameof(HasComplexity)); } }

    public bool HasExtractedCode => !string.IsNullOrEmpty(_extractedCode);
    public bool HasConstraints => !string.IsNullOrEmpty(_constraints);
    public bool HasSolutionCode => !string.IsNullOrEmpty(_solutionCode);
    public bool HasComplexity => !string.IsNullOrEmpty(_complexityText);
    public bool ShowEmptyState => string.IsNullOrEmpty(_problemStatement) && !_isAnalyzing;

    public void SetAnalysis(Services.CodeAnalysisResult analysis)
    {
        Clear();
        var sections = new System.Collections.Generic.List<string>();
        if (!string.IsNullOrWhiteSpace(analysis.Headline)) sections.Add(analysis.Headline);
        sections.AddRange(analysis.KeyPoints);
        if (!string.IsNullOrWhiteSpace(analysis.Ask)) sections.Add("Ask: " + analysis.Ask);
        if (!string.IsNullOrWhiteSpace(analysis.WatchOut)) sections.Add("Watch out: " + analysis.WatchOut);
        if (!string.IsNullOrWhiteSpace(analysis.ProblemStatement)) sections.Add(analysis.ProblemStatement);
        SetProblem(sections.Count > 0 ? string.Join("\n\n", sections) : analysis.ScreenContext,
            analysis.ExtractedCode, analysis.Language, analysis.Constraints);
        ShowSolutionTab = analysis.WarrantsSolutionCall && analysis.ContainsCode;
    }

    public void SetProblem(string statement, string code, string language, string constraints)
    {
        ProblemStatement = statement;
        ExtractedCode = code;
        DetectedLanguage = language;
        Constraints = constraints;
        IsProblemTab = true;
    }

    public void SetSolution(string approach, string code, string complexity)
    {
        SolutionApproach = approach;
        SolutionCode = code;
        ComplexityText = complexity;
        ShowSolutionTab = true;
        IsProblemTab = false;
    }

    public void Clear()
    {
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
    }

    private void DismissButton_Click(object sender, RoutedEventArgs e) => DismissRequested?.Invoke(this, EventArgs.Empty);

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        var textToCopy = _isProblemTab
            ? (string.IsNullOrEmpty(_extractedCode) ? _problemStatement : _extractedCode)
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
