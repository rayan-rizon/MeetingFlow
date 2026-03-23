using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using System;
using Windows.UI;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Draws a row of animated vertical bars that reflect a real-time RMS audio level.
/// Used inside live transcript bubbles to show speech activity when no partial text is present.
/// <para>Mirrors macOS <c>AudioLevelBars</c> view in <c>TranscriptPanelView.swift</c>.</para>
/// </summary>
public sealed class AudioLevelBars : Control
{
    // ── Dependency Properties ─────────────────────────────────────────────

    /// <summary>RMS level in the range [0.0, 1.0].</summary>
    public static readonly DependencyProperty LevelProperty =
        DependencyProperty.Register(
            nameof(Level),
            typeof(double),
            typeof(AudioLevelBars),
            new PropertyMetadata(0.0, OnLevelChanged));

    /// <summary>Accent color of the bars.</summary>
    public static readonly DependencyProperty BarColorProperty =
        DependencyProperty.Register(
            nameof(BarColor),
            typeof(Windows.UI.Color),
            typeof(AudioLevelBars),
            new PropertyMetadata(Color.FromArgb(180, 59, 130, 246), OnBarColorChanged));

    /// <summary>Total number of bars (default 5).</summary>
    public static readonly DependencyProperty BarCountProperty =
        DependencyProperty.Register(
            nameof(BarCount),
            typeof(int),
            typeof(AudioLevelBars),
            new PropertyMetadata(5, OnBarCountChanged));

    // ── Fields ────────────────────────────────────────────────────────────

    private StackPanel? _container;
    private readonly DispatcherTimer _animTimer;
    private double _targetLevel;
    private double _displayLevel;

    // ── Constructor ───────────────────────────────────────────────────────

    public AudioLevelBars()
    {
        DefaultStyleKey = typeof(AudioLevelBars);
        Height = 28;
        MinWidth = 36;

        _animTimer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
        _animTimer.Tick += OnAnimTick;
        _animTimer.Start();
    }

    // ── Properties ────────────────────────────────────────────────────────

    public double Level
    {
        get => (double)GetValue(LevelProperty);
        set => SetValue(LevelProperty, value);
    }

    public Windows.UI.Color BarColor
    {
        get => (Windows.UI.Color)GetValue(BarColorProperty);
        set => SetValue(BarColorProperty, value);
    }

    public int BarCount
    {
        get => (int)GetValue(BarCountProperty);
        set => SetValue(BarCountProperty, value);
    }

    // ── Template ──────────────────────────────────────────────────────────

    protected override void OnApplyTemplate()
    {
        base.OnApplyTemplate();
        _container = GetTemplateChild("PART_Container") as StackPanel;
        if (_container is null)
        {
            // Build fallback inline panel
            _container = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                Spacing = 2,
                VerticalAlignment = VerticalAlignment.Center,
                HorizontalAlignment = HorizontalAlignment.Center
            };
        }
        RebuildBars();
    }

    // ── Change Callbacks ──────────────────────────────────────────────────

    private static void OnLevelChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is AudioLevelBars self && e.NewValue is double lv)
            self._targetLevel = Math.Clamp(lv, 0.0, 1.0);
    }

    private static void OnBarColorChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is AudioLevelBars self) self.ApplyBarColor();
    }

    private static void OnBarCountChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is AudioLevelBars self) self.RebuildBars();
    }

    // ── Animation ─────────────────────────────────────────────────────────

    /// <summary>50 ms ticker: lerp display level toward target and redraw bar heights.</summary>
    private void OnAnimTick(object? sender, object e)
    {
        if (_container is null) return;

        // Smooth follow: rise fast, decay slowly (like a VU meter)
        double step = _targetLevel > _displayLevel ? 0.25 : 0.12;
        _displayLevel += (_targetLevel - _displayLevel) * step;

        UpdateBarHeights(_displayLevel);
    }

    // ── Bar Building ──────────────────────────────────────────────────────

    /// <summary>Recreates all bar rectangles to match current <see cref="BarCount"/>.</summary>
    private void RebuildBars()
    {
        if (_container is null) return;
        _container.Children.Clear();

        var count = Math.Max(1, BarCount);
        for (int i = 0; i < count; i++)
        {
            var bar = new Rectangle
            {
                Width = 3,
                RadiusX = 1.5,
                RadiusY = 1.5,
                VerticalAlignment = VerticalAlignment.Bottom,
                Fill = new SolidColorBrush(BarColor),
                Height = 4,
                MinHeight = 4,
                MaxHeight = 22
            };
            _container.Children.Add(bar);
        }
    }

    /// <summary>Sets each bar's height based on a sinusoidal envelope scaled by <paramref name="level"/>.</summary>
    private void UpdateBarHeights(double level)
    {
        if (_container is null) return;
        var bars = _container.Children;
        int count = bars.Count;
        if (count == 0) return;

        double baseHeight = 4.0;
        double maxBoost = 18.0;
        double now = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0;

        for (int i = 0; i < count; i++)
        {
            if (bars[i] is not Rectangle bar) continue;

            // Each bar oscillates at a slightly different frequency for a natural look
            double phase = i * Math.PI / count;
            double wave = 0.5 + 0.5 * Math.Sin(now * (2.5 + i * 0.4) + phase);
            double height = baseHeight + level * maxBoost * wave;
            bar.Height = Math.Clamp(height, baseHeight, baseHeight + maxBoost);
        }
    }

    private void ApplyBarColor()
    {
        if (_container is null) return;
        var brush = new SolidColorBrush(BarColor);
        foreach (var child in _container.Children)
            if (child is Rectangle r) r.Fill = brush;
    }

    // ── Cleanup ───────────────────────────────────────────────────────────

    ~AudioLevelBars()
    {
        try { _animTimer.Stop(); } catch { /* ignore */ }
    }
}
