using System.Windows;
using System.Windows.Controls;

namespace MeetingFlow.Windows.Controls;

/// <summary>
/// Real-time AI response display matching macOS StreamingResponseView.swift.
/// </summary>
public partial class StreamingResponseView : UserControl
{
    public static readonly DependencyProperty StreamingBufferProperty =
        DependencyProperty.Register(
            nameof(StreamingBuffer),
            typeof(string),
            typeof(StreamingResponseView),
            new PropertyMetadata(string.Empty, OnContentChanged));

    public string StreamingBuffer
    {
        get => (string)GetValue(StreamingBufferProperty);
        set => SetValue(StreamingBufferProperty, value);
    }

    public static readonly DependencyProperty IsGeneratingProperty =
        DependencyProperty.Register(
            nameof(IsGenerating),
            typeof(bool),
            typeof(StreamingResponseView),
            new PropertyMetadata(false, OnContentChanged));

    public bool IsGenerating
    {
        get => (bool)GetValue(IsGeneratingProperty);
        set => SetValue(IsGeneratingProperty, value);
    }

    public static readonly DependencyProperty QuestionProperty =
        DependencyProperty.Register(
            nameof(Question),
            typeof(string),
            typeof(StreamingResponseView),
            new PropertyMetadata(string.Empty, OnContentChanged));

    public string Question
    {
        get => (string)GetValue(QuestionProperty);
        set => SetValue(QuestionProperty, value);
    }

    public static readonly DependencyProperty CompletedResponseProperty =
        DependencyProperty.Register(
            nameof(CompletedResponse),
            typeof(string),
            typeof(StreamingResponseView),
            new PropertyMetadata(string.Empty, OnContentChanged));

    public string CompletedResponse
    {
        get => (string)GetValue(CompletedResponseProperty);
        set => SetValue(CompletedResponseProperty, value);
    }

    public static readonly DependencyProperty ResponseFontSizeProperty =
        DependencyProperty.Register(
            nameof(ResponseFontSize),
            typeof(double),
            typeof(StreamingResponseView),
            new PropertyMetadata(13.0));

    public double ResponseFontSize
    {
        get => (double)GetValue(ResponseFontSizeProperty);
        set => SetValue(ResponseFontSizeProperty, value);
    }

    public StreamingResponseView()
    {
        InitializeComponent();
    }

    private static void OnContentChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is StreamingResponseView view) view.UpdateDisplay();
    }

    private void UpdateDisplay()
    {
        bool hasStreamText = !string.IsNullOrEmpty(StreamingBuffer);
        bool hasCompleted = !string.IsNullOrEmpty(CompletedResponse);
        bool hasQuestion = !string.IsNullOrEmpty(Question);

        if (hasStreamText)
        {
            // Actively streaming
            ShimmerPanel.Visibility = Visibility.Collapsed;
            ContentPanel.Visibility = Visibility.Visible;
            StreamingText.Visibility = Visibility.Visible;
            ResponseText.Visibility = Visibility.Collapsed;
            StreamingText.AnimatedText = StreamingBuffer;

            // Show question if available
            QuestionPanel.Visibility = hasQuestion ? Visibility.Visible : Visibility.Collapsed;
            if (hasQuestion) QuestionText.Text = Question;
        }
        else if (hasCompleted)
        {
            // Completed response (show formatted)
            ShimmerPanel.Visibility = Visibility.Collapsed;
            ContentPanel.Visibility = Visibility.Visible;
            StreamingText.Visibility = Visibility.Collapsed;
            ResponseText.Visibility = Visibility.Visible;
            ResponseText.MarkdownText = CompletedResponse;
            ResponseText.ResponseFontSize = ResponseFontSize;

            QuestionPanel.Visibility = hasQuestion ? Visibility.Visible : Visibility.Collapsed;
            if (hasQuestion) QuestionText.Text = Question;
        }
        else if (IsGenerating)
        {
            // Waiting for first token — show shimmer
            ShimmerPanel.Visibility = Visibility.Visible;
            ContentPanel.Visibility = Visibility.Collapsed;
        }
        else
        {
            // Nothing to show
            ShimmerPanel.Visibility = Visibility.Collapsed;
            ContentPanel.Visibility = Visibility.Collapsed;
        }

        // Visibility of entire control
        ResponseBorder.Visibility = (hasStreamText || hasCompleted || IsGenerating)
            ? Visibility.Visible
            : Visibility.Collapsed;
    }
}
