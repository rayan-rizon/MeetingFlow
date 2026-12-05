using System;
using Windows.Foundation;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MeetingFlow.WinUI.Services;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// Flow layout panel matching macOS FlowLayout.swift.
/// Arranges children in a wrapping flow layout with configurable spacing.
/// </summary>
public sealed class FlowLayoutPanel : Panel
{
    public static readonly DependencyProperty SpacingProperty =
        DependencyProperty.Register(nameof(Spacing), typeof(double), typeof(FlowLayoutPanel),
            new PropertyMetadata(10.0));

    public static readonly DependencyProperty HorizontalSpacingProperty =
        DependencyProperty.Register(nameof(HorizontalSpacing), typeof(double), typeof(FlowLayoutPanel),
            new PropertyMetadata(10.0));

    public static readonly DependencyProperty VerticalSpacingProperty =
        DependencyProperty.Register(nameof(VerticalSpacing), typeof(double), typeof(FlowLayoutPanel),
            new PropertyMetadata(10.0));

    public static readonly DependencyProperty AlignmentProperty =
        DependencyProperty.Register(nameof(Alignment), typeof(FlowAlignment), typeof(FlowLayoutPanel),
            new PropertyMetadata(FlowAlignment.Center));

    public double Spacing
    {
        get => (double)GetValue(SpacingProperty);
        set => SetValue(SpacingProperty, value);
    }

    public double HorizontalSpacing
    {
        get => (double)GetValue(HorizontalSpacingProperty);
        set
        {
            SetValue(HorizontalSpacingProperty, value);
            Spacing = value;
        }
    }

    public double VerticalSpacing
    {
        get => (double)GetValue(VerticalSpacingProperty);
        set => SetValue(VerticalSpacingProperty, value);
    }

    public FlowAlignment Alignment
    {
        get => (FlowAlignment)GetValue(AlignmentProperty);
        set => SetValue(AlignmentProperty, value);
    }

    public FlowLayoutPanel()
    {
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        var currentX = 0.0;
        var currentY = 0.0;
        var rowHeight = 0.0;
        var totalWidth = 0.0;
        var totalHeight = 0.0;
        var isFirstInRow = true;

        foreach (var child in Children)
        {
            child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            var childSize = child.DesiredSize;

            // Check if we need to wrap
            if (!isFirstInRow && !FlowRowPolicy.FitsOnRow(currentX, HorizontalSpacing, childSize.Width, availableSize.Width))
            {
                // Move to next row
                totalHeight += rowHeight + VerticalSpacing;
                currentY += rowHeight + VerticalSpacing;
                currentX = 0;
                rowHeight = 0;
                isFirstInRow = true;
            }

            if (!isFirstInRow)
                currentX += HorizontalSpacing;

            // Position child
            currentX += childSize.Width;
            rowHeight = Math.Max(rowHeight, childSize.Height);
            totalWidth = Math.Max(totalWidth, currentX);
            isFirstInRow = false;
        }

        totalHeight += rowHeight;

        return new Size(
            double.IsInfinity(availableSize.Width) ? totalWidth : availableSize.Width,
            totalHeight);
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        var currentX = 0.0;
        var currentY = 0.0;
        var rowHeight = 0.0;
        var rowChildren = new System.Collections.Generic.List<(UIElement child, double x, double width)>();
        var isFirstInRow = true;

        void ArrangeRow()
        {
            if (rowChildren.Count == 0) return;

            // Calculate alignment offset
            var rowWidth = rowChildren[^1].x + rowChildren[^1].width;
            var startX = Alignment switch
            {
                FlowAlignment.Center => (finalSize.Width - rowWidth) / 2,
                FlowAlignment.Right or FlowAlignment.Trailing => finalSize.Width - rowWidth,
                _ => 0
            };

            foreach (var (child, x, width) in rowChildren)
            {
                var childHeight = child.DesiredSize.Height;
                var y = currentY + (rowHeight - childHeight) / 2;
                child.Arrange(new Rect(startX + x, y, width, childHeight));
            }

            rowChildren.Clear();
        }

        foreach (var child in Children)
        {
            var childSize = child.DesiredSize;

            // Check if we need to wrap
            if (!isFirstInRow && !FlowRowPolicy.FitsOnRow(currentX, HorizontalSpacing, childSize.Width, finalSize.Width))
            {
                // Arrange current row
                ArrangeRow();

                // Move to next row
                currentY += rowHeight + VerticalSpacing;
                currentX = 0;
                rowHeight = 0;
                isFirstInRow = true;
            }

            if (!isFirstInRow)
                currentX += HorizontalSpacing;

            // Store position for later arrangement
            rowChildren.Add((child, currentX, childSize.Width));

            currentX += childSize.Width;
            rowHeight = Math.Max(rowHeight, childSize.Height);
            isFirstInRow = false;
        }

        // Arrange final row
        ArrangeRow();

        return finalSize;
    }
}

public enum FlowAlignment
{
    Left,
    Leading,
    Center,
    Right,
    Trailing
}
