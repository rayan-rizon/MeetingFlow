import SwiftUI
import MeetingFlowCore

/// The diagram a design answer ends with, laid out by the shared core
/// (`answer_diagram.rs`) and drawn here as boxes and arrows. Scales down to
/// the answer's width, never up.
struct AnswerDiagramView: View {
    let diagram: AnswerDiagram
    var fontSize: CGFloat = 12

    private static let padding: CGFloat = 10

    var body: some View {
        let size = CGSize(width: diagram.width + Self.padding * 2, height: diagram.height + Self.padding * 2)
        ViewThatFits(in: .horizontal) {
            canvas.frame(width: size.width, height: size.height)
            GeometryReader { proxy in
                let scale = min(1, proxy.size.width / size.width)
                canvas
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(scale, anchor: .topLeading)
            }
            .aspectRatio(size.width / size.height, contentMode: .fit)
        }
        // Centred under the answer's text, whatever the column width.
        .frame(maxWidth: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var canvas: some View {
        Canvas { context, _ in
            context.translateBy(x: Self.padding, y: Self.padding)
            let stroke = Color.primary.opacity(0.55)
            for edge in diagram.edges {
                drawEdge(edge, in: &context, color: stroke)
            }
            for node in diagram.nodes {
                drawNode(node, in: &context, color: stroke)
            }
        }
    }

    private func drawNode(_ node: DiagramNode, in context: inout GraphicsContext, color: Color) {
        let rect = CGRect(x: node.x, y: node.y, width: node.width, height: node.height)
        let path: Path
        switch node.shape {
        case .box:
            path = Path(roundedRect: rect, cornerRadius: 6)
        case .rounded:
            path = Path(roundedRect: rect, cornerRadius: rect.height / 2)
        case .circle:
            path = Path(ellipseIn: rect)
        case .decision:
            path = Path { p in
                p.move(to: CGPoint(x: rect.midX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
                p.closeSubpath()
            }
        case .database:
            // A cylinder: elliptical caps, and the rim of the top cap.
            let lip: CGFloat = 6
            path = Path { p in
                p.addPath(Path(roundedRect: rect, cornerSize: CGSize(width: rect.width / 2, height: lip)))
                p.addEllipse(in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: lip * 2))
            }
        }
        context.fill(path, with: .color(Color.accentColor.opacity(0.14)))
        context.stroke(path, with: .color(color), lineWidth: 1)
        let text = Text(node.label).font(.system(size: fontSize, weight: .medium)).foregroundColor(.primary)
        let centre = node.shape == .database
            ? CGPoint(x: rect.midX, y: rect.midY + 3)
            : CGPoint(x: rect.midX, y: rect.midY)
        context.draw(text, at: centre, anchor: .center)
    }

    private func drawEdge(_ edge: DiagramEdge, in context: inout GraphicsContext, color: Color) {
        let start = CGPoint(x: edge.startX, y: edge.startY)
        let end = CGPoint(x: edge.endX, y: edge.endY)
        var line = Path()
        line.move(to: start)
        line.addLine(to: end)
        context.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 1.2, dash: edge.dashed ? [4, 3] : []))
        // Arrow head.
        let angle = atan2(end.y - start.y, end.x - start.x)
        let head: CGFloat = 7
        var arrow = Path()
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(x: end.x - head * cos(angle - .pi / 7), y: end.y - head * sin(angle - .pi / 7)))
        arrow.addLine(to: CGPoint(x: end.x - head * cos(angle + .pi / 7), y: end.y - head * sin(angle + .pi / 7)))
        arrow.closeSubpath()
        context.fill(arrow, with: .color(color))
        if !edge.label.isEmpty {
            let mid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 - 7)
            context.draw(Text(edge.label).font(.system(size: fontSize - 2)).foregroundColor(.secondary),
                         at: mid, anchor: .center)
        }
    }

    private var accessibilityText: String {
        let labels = Dictionary(diagram.nodes.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a })
        let links = diagram.edges.map { "\(labels[$0.from] ?? $0.from) to \(labels[$0.to] ?? $0.to)" }
        return "Diagram: " + links.joined(separator: ", ")
    }
}
