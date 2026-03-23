using System;
using System.ComponentModel;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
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

    public CodePanelView()
    {
        this.InitializeComponent();
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    public bool IsProblemTab { get => _isProblemTab; set { _isProblemTab = value; OnPropertyChanged(); OnPropertyChanged(nameof(IsSolutionTab)); } }
    public bool IsSolutionTab => !_isProblemTab;
    public bool IsAnalyzing { get => _isAnalyzing; set { _isAnalyzing = value; OnPropertyChanged(); } }
    public string AnalysisStatusText { get => _analysisStatusText; set { _analysisStatusText = value; OnPropertyChanged(); } }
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
    }

    private void TabChanged(object sender, RoutedEventArgs e)
    {
        IsProblemTab = ProblemTab?.IsChecked == true;
    }

    private void CopyButton_Click(object sender, RoutedEventArgs e)
    {
        var textToCopy = _isProblemTab ? _extractedCode : _solutionCode;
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
