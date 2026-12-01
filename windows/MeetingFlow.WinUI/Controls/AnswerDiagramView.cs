using System;
using System.Linq;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using uniffi.meeting_flow_core;
using Windows.Foundation;

namespace MeetingFlow.WinUI.Controls;

/// <summary>
/// The diagram a design answer ends with, laid out by the shared core
/// (<c>answer_diagram.rs</c>) and drawn here as boxes and arrows. Scales down
/// to the answer's width, never up. Mirrors macOS <c>AnswerDiagramView</c>.
/// </summary>
internal static class AnswerDiagramView
{
    private const double Padding = 10;

    internal static FrameworkElement Create(AnswerDiagram diagram, double fontSize)
    {
        var canvas = new Canvas
        {
            Width = diagram.width + Padding * 2,
            Height = diagram.height + Padding * 2,
        };
        var stroke = new SolidColorBrush(Color(0x8C, 0xFF, 0xFF, 0xFF));
        var fill = new SolidColorBrush(Color(0x24, 0xFF, 0x55, 0x00));
        var text = new SolidColorBrush(Colors.White);
        var edgeText = new SolidColorBrush(Color(0xB3, 0xFF, 0xFF, 0xFF));

        foreach (var edge in diagram.edges) DrawEdge(canvas, edge, stroke, edgeText, fontSize);
        foreach (var node in diagram.nodes) DrawNode(canvas, node, stroke, fill, text, fontSize);

        var labels = diagram.nodes.ToDictionary(n => n.id, n => n.label);
        var view = new Viewbox
        {
            Child = canvas,
            Stretch = Stretch.Uniform,
            StretchDirection = StretchDirection.DownOnly,
            // Centred under the answer's text, as on macOS.
            HorizontalAlignment = HorizontalAlignment.Center,
        };
        void ApplyTheme(ElementTheme theme)
        {
            bool light = theme == ElementTheme.Light;
            stroke.Color = light ? Color(0x8C, 0x1F, 0x1C, 0x1A) : Color(0x8C, 0xFF, 0xFF, 0xFF);
            fill.Color = light ? Color(0x1F, 0xFF, 0x55, 0x00) : Color(0x24, 0xFF, 0x55, 0x00);
            text.Color = light ? Color(0xFF, 0x1F, 0x1C, 0x1A) : Color(0xFF, 0xF5, 0xF5, 0xF7);
            edgeText.Color = light ? Color(0xB3, 0x1F, 0x1C, 0x1A) : Color(0xB3, 0xFF, 0xFF, 0xFF);
        }
        view.Loaded += (_, _) => ApplyTheme(view.ActualTheme);
        view.ActualThemeChanged += (_, _) => ApplyTheme(view.ActualTheme);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(view, "Diagram: " + string.Join(", ",
            diagram.edges.Select(e => $"{labels.GetValueOrDefault(e.from, e.from)} to {labels.GetValueOrDefault(e.to, e.to)}")));
        return view;
    }

    private static void DrawNode(Canvas canvas, DiagramNode node, Brush stroke, Brush fill, Brush text, double fontSize)
    {
        double x = node.x + Padding, y = node.y + Padding;
        Shape shape = node.shape switch
        {
            DiagramShape.Circle => new Ellipse(),
            DiagramShape.Rounded => new Rectangle { RadiusX = node.height / 2, RadiusY = node.height / 2 },
            DiagramShape.Database => new Rectangle { RadiusX = node.width / 2, RadiusY = 6 },
            DiagramShape.Decision => new Polygon
            {
                Points =
                {
                    new Point(node.width / 2, 0), new Point(node.width, node.height / 2),
                    new Point(node.width / 2, node.height), new Point(0, node.height / 2),
                },
            },
            _ => new Rectangle { RadiusX = 6, RadiusY = 6 },
        };
        shape.Width = node.width;
        shape.Height = node.height;
        shape.Fill = fill;
        shape.Stroke = stroke;
        shape.StrokeThickness = 1;
        Place(canvas, shape, x, y);

        if (node.shape == DiagramShape.Database)
        {
            // The rim of the cylinder's top cap.
            var rim = new Ellipse { Width = node.width, Height = 12, Stroke = stroke, StrokeThickness = 1 };
            Place(canvas, rim, x, y);
        }

        var label = new TextBlock
        {
            Text = node.label,
            FontSize = fontSize,
            FontWeight = FontWeights.Medium,
            Foreground = text,
            Width = node.width,
            TextAlignment = TextAlignment.Center,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        var offset = node.shape == DiagramShape.Database ? 3 : 0;
        Place(canvas, label, x, y + node.height / 2 - fontSize * 0.7 + offset);
    }

    private static void DrawEdge(Canvas canvas, DiagramEdge edge, Brush stroke, Brush edgeText, double fontSize)
    {
        double x1 = edge.startX + Padding, y1 = edge.startY + Padding;
        double x2 = edge.endX + Padding, y2 = edge.endY + Padding;
        var line = new Line { X1 = x1, Y1 = y1, X2 = x2, Y2 = y2, Stroke = stroke, StrokeThickness = 1.2 };
        if (edge.dashed) line.StrokeDashArray = new DoubleCollection { 4, 3 };
        canvas.Children.Add(line);

        var angle = Math.Atan2(y2 - y1, x2 - x1);
        const double head = 7;
        canvas.Children.Add(new Polygon
        {
            Fill = stroke,
            Points =
            {
                new Point(x2, y2),
                new Point(x2 - head * Math.Cos(angle - Math.PI / 7), y2 - head * Math.Sin(angle - Math.PI / 7)),
                new Point(x2 - head * Math.Cos(angle + Math.PI / 7), y2 - head * Math.Sin(angle + Math.PI / 7)),
            },
        });

        if (!string.IsNullOrEmpty(edge.label))
        {
            var label = new TextBlock { Text = edge.label, FontSize = fontSize - 2, Foreground = edgeText };
            label.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            Place(canvas, label, (x1 + x2) / 2 - label.DesiredSize.Width / 2, (y1 + y2) / 2 - fontSize - 2);
        }
    }

    private static void Place(Canvas canvas, UIElement element, double x, double y)
    {
        Canvas.SetLeft(element, x);
        Canvas.SetTop(element, y);
        canvas.Children.Add(element);
    }

    private static Windows.UI.Color Color(byte a, byte r, byte g, byte b) =>
        Windows.UI.Color.FromArgb(a, r, g, b);
}
