using System;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace MeetingFlow.WinUI.Controls;

// Each row follows its tallest card; wrapped text never overlaps the next row.
public sealed class AdaptiveCardPanel : Panel
{
    public double MinimumCardWidth { get; set; } = 240;
    public double Spacing { get; set; } = 8;
    public int MaximumColumns { get; set; } = 2;
    public bool KeepSingleRow { get; set; }

    protected override Size MeasureOverride(Size availableSize) => Layout(availableSize.Width, false);
    protected override Size ArrangeOverride(Size finalSize)
    {
        Layout(finalSize.Width, true);
        return finalSize;
    }

    private Size Layout(double availableWidth, bool arrange)
    {
        double width = double.IsFinite(availableWidth) ? availableWidth : MinimumCardWidth;
        int columns = KeepSingleRow ? Math.Max(1, Children.Count) :
            ResolveColumnCount(width, MinimumCardWidth, Spacing, MaximumColumns);
        double cardWidth = Math.Max(0, (width - Spacing * (columns - 1)) / columns);
        double y = 0;
        for (int start = 0; start < Children.Count; start += columns)
        {
            int count = Math.Min(columns, Children.Count - start);
            double height = 0;
            for (int column = 0; column < count; column++)
            {
                var child = Children[start + column];
                if (!arrange) child.Measure(new Size(cardWidth, double.PositiveInfinity));
                height = Math.Max(height, child.DesiredSize.Height);
            }
            if (arrange)
                for (int column = 0; column < count; column++)
                    Children[start + column].Arrange(new Rect(column * (cardWidth + Spacing), y, cardWidth, height));
            y += height + Spacing;
        }
        return new Size(width, Math.Max(0, y - Spacing));
    }
    internal static int ResolveColumnCount(double width, double minimum, double spacing, int maximum) =>
        Math.Clamp((int)((width + spacing) / (minimum + spacing)), 1, maximum);
}
