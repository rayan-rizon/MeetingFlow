using System;
using System.Collections.Generic;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace MeetingFlow.WinUI.Controls;

public sealed class ChipFlowPanel : Panel
{
    public double Spacing { get; set; } = 7;
    public bool CenterRows { get; set; } = true;
    protected override Size MeasureOverride(Size available)
    {
        foreach (var child in Children) child.Measure(new Size(available.Width, double.PositiveInfinity));
        return Layout(available.Width, false);
    }
    protected override Size ArrangeOverride(Size finalSize)
    {
        Layout(finalSize.Width, true);
        return finalSize;
    }
    private Size Layout(double width, bool arrange)
    {
        var row = new List<UIElement>();
        double rowWidth = 0, rowHeight = 0, y = 0, maxWidth = 0;
        void Flush()
        {
            if (row.Count == 0) return;
            double x = CenterRows && double.IsFinite(width) ? Math.Max(0, (width - rowWidth) / 2) : 0;
            foreach (var child in row)
            {
                if (arrange) child.Arrange(new Rect(x, y, child.DesiredSize.Width, rowHeight));
                x += child.DesiredSize.Width + Spacing;
            }
            maxWidth = Math.Max(maxWidth, rowWidth);
            y += rowHeight + Spacing;
            row.Clear(); rowWidth = 0; rowHeight = 0;
        }
        foreach (var child in Children)
        {
            double gap = row.Count == 0 ? 0 : Spacing;
            if (row.Count > 0 && rowWidth + gap + child.DesiredSize.Width > width) { Flush(); gap = 0; }
            row.Add(child); rowWidth += gap + child.DesiredSize.Width;
            rowHeight = Math.Max(rowHeight, child.DesiredSize.Height);
        }
        Flush();
        return new Size(double.IsFinite(width) ? width : maxWidth, Math.Max(0, y - Spacing));
    }
}
