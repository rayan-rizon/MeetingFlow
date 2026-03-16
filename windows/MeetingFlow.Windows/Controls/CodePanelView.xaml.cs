using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Code analysis panel matching macOS CodePanelView.swift.
/// Problem/Solution tabbed view with syntax highlighting, language badges, complexity badges.
/// </summary>
public partial class CodePanelView : UserControl
{
    private bool _isProblemTab = true;
    private bool _isResizing;
    private Point _resizeStartPoint;
    private double _resizeStartMaxHeight;

    #region Dependency Properties

    public static readonly DependencyProperty ProblemTypeProperty =
        DependencyProperty.Register(nameof(ProblemType), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string ProblemType
    {
        get => (string)GetValue(ProblemTypeProperty);
        set => SetValue(ProblemTypeProperty, value);
    }

    public static readonly DependencyProperty LanguageProperty =
        DependencyProperty.Register(nameof(Language), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string Language
    {
        get => (string)GetValue(LanguageProperty);
        set => SetValue(LanguageProperty, value);
    }

    public static readonly DependencyProperty ProblemStatementProperty =
        DependencyProperty.Register(nameof(ProblemStatement), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string ProblemStatement
    {
        get => (string)GetValue(ProblemStatementProperty);
        set => SetValue(ProblemStatementProperty, value);
    }

    public static readonly DependencyProperty ExtractedCodeProperty =
        DependencyProperty.Register(nameof(ExtractedCode), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string ExtractedCode
    {
        get => (string)GetValue(ExtractedCodeProperty);
        set => SetValue(ExtractedCodeProperty, value);
    }

    public static readonly DependencyProperty ConstraintsProperty =
        DependencyProperty.Register(nameof(Constraints), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string Constraints
    {
        get => (string)GetValue(ConstraintsProperty);
        set => SetValue(ConstraintsProperty, value);
    }

    public static readonly DependencyProperty ApproachProperty =
        DependencyProperty.Register(nameof(Approach), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string Approach
    {
        get => (string)GetValue(ApproachProperty);
        set => SetValue(ApproachProperty, value);
    }

    public static readonly DependencyProperty TimeComplexityProperty =
        DependencyProperty.Register(nameof(TimeComplexity), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string TimeComplexity
    {
        get => (string)GetValue(TimeComplexityProperty);
        set => SetValue(TimeComplexityProperty, value);
    }

    public static readonly DependencyProperty SpaceComplexityProperty =
        DependencyProperty.Register(nameof(SpaceComplexity), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string SpaceComplexity
    {
        get => (string)GetValue(SpaceComplexityProperty);
        set => SetValue(SpaceComplexityProperty, value);
    }

    public static readonly DependencyProperty SolutionCodeProperty =
        DependencyProperty.Register(nameof(SolutionCode), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string SolutionCode
    {
        get => (string)GetValue(SolutionCodeProperty);
        set => SetValue(SolutionCodeProperty, value);
    }

    public static readonly DependencyProperty ExplanationProperty =
        DependencyProperty.Register(nameof(Explanation), typeof(string), typeof(CodePanelView),
            new PropertyMetadata(string.Empty));

    public string Explanation
    {
        get => (string)GetValue(ExplanationProperty);
        set => SetValue(ExplanationProperty, value);
    }

    public static readonly DependencyProperty IsAnalyzingProperty =
        DependencyProperty.Register(nameof(IsAnalyzing), typeof(bool), typeof(CodePanelView),
            new PropertyMetadata(false, OnAnalyzingChanged));

    public bool IsAnalyzing
    {
        get => (bool)GetValue(IsAnalyzingProperty);
        set => SetValue(IsAnalyzingProperty, value);
    }

    public static readonly DependencyProperty IsSolvingProperty =
        DependencyProperty.Register(nameof(IsSolving), typeof(bool), typeof(CodePanelView),
            new PropertyMetadata(false, OnSolvingChanged));

    public bool IsSolving
    {
        get => (bool)GetValue(IsSolvingProperty);
        set => SetValue(IsSolvingProperty, value);
    }

    public bool ShowRegenerate => !_isProblemTab && !string.IsNullOrEmpty(SolutionCode);

    #endregion

    public event RoutedEventHandler? DismissRequested;
    public event RoutedEventHandler? RegenerateRequested;

    public CodePanelView()
    {
        InitializeComponent();
        UpdateTabs();

        // Restore persisted code panel height
        Loaded += (_, _) =>
        {
            var sv = FindContentScrollViewer();
            if (sv != null)
            {
                var saved = Services.AppPreferences.Shared.CodePanelHeight;
                if (saved >= 150 && saved <= 600)
                    sv.MaxHeight = saved;
            }
        };
    }

    private void ProblemTab_Click(object sender, RoutedEventArgs e)
    {
        _isProblemTab = true;
        UpdateTabs();
    }

    private void SolutionTab_Click(object sender, RoutedEventArgs e)
    {
        _isProblemTab = false;
        UpdateTabs();
    }

    private void UpdateTabs()
    {
        ProblemContent.Visibility = _isProblemTab ? Visibility.Visible : Visibility.Collapsed;
        SolutionContent.Visibility = _isProblemTab ? Visibility.Collapsed : Visibility.Visible;

        // Update tab button styling
        ProblemTabBtn.Background = _isProblemTab
            ? new SolidColorBrush(Color.FromArgb(89, 0, 188, 212))
            : Brushes.Transparent;
        SolutionTabBtn.Background = _isProblemTab
            ? Brushes.Transparent
            : new SolidColorBrush(Color.FromArgb(89, 0, 188, 212));
    }

    private static void OnAnalyzingChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CodePanelView v)
            v.AnalyzingIndicator.Visibility = (bool)e.NewValue ? Visibility.Visible : Visibility.Collapsed;
    }

    private static void OnSolvingChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is CodePanelView v)
            v.SolvingIndicator.Visibility = (bool)e.NewValue ? Visibility.Visible : Visibility.Collapsed;
    }

    private void Dismiss_Click(object sender, RoutedEventArgs e)
    {
        DismissRequested?.Invoke(this, e);
    }

    private void Regenerate_Click(object sender, RoutedEventArgs e)
    {
        RegenerateRequested?.Invoke(this, e);
    }

    private void CopyProblem_Click(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrEmpty(ProblemStatement))
            Clipboard.SetText(ProblemStatement);
    }

    private void CopySolution_Click(object sender, RoutedEventArgs e)
    {
        if (!string.IsNullOrEmpty(SolutionCode))
            Clipboard.SetText(SolutionCode);
    }

    // ── Resize Handle ─────────────────────────────────────────

    private void ResizeHandle_MouseDown(object sender, MouseButtonEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) return;

        _isResizing = true;
        _resizeStartPoint = e.GetPosition(this);

        // Find the content ScrollViewer (Grid.Row=3)
        var sv = FindContentScrollViewer();
        _resizeStartMaxHeight = sv?.MaxHeight ?? 350;

        ((UIElement)sender).CaptureMouse();
        e.Handled = true;
    }

    private void ResizeHandle_MouseMove(object sender, MouseEventArgs e)
    {
        if (!_isResizing) return;

        var current = e.GetPosition(this);
        // Dragging up (negative delta) = increase panel height
        double delta = _resizeStartPoint.Y - current.Y;
        double newHeight = Math.Clamp(_resizeStartMaxHeight + delta, 150, 600);

        var sv = FindContentScrollViewer();
        if (sv != null)
            sv.MaxHeight = newHeight;
    }

    private void ResizeHandle_MouseUp(object sender, MouseButtonEventArgs e)
    {
        if (!_isResizing) return;

        _isResizing = false;
        ((UIElement)sender).ReleaseMouseCapture();

        // Persist the preferred height
        var sv = FindContentScrollViewer();
        if (sv != null)
            Services.AppPreferences.Shared.CodePanelHeight = sv.MaxHeight;
    }

    private ScrollViewer? FindContentScrollViewer()
    {
        // The ScrollViewer is at Grid.Row="3" inside the root Border > Grid
        if (Content is Border border && border.Child is Grid grid)
        {
            foreach (UIElement child in grid.Children)
            {
                if (child is ScrollViewer sv && Grid.GetRow(sv) == 3)
                    return sv;
            }
        }
        return null;
    }
}
