import SwiftUI

/// A custom layout that wraps its children onto new lines, similar to a flex-wrap container in CSS.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    public var alignment: HorizontalAlignment
    
    public init(spacing: CGFloat = 8, alignment: HorizontalAlignment = .leading) {
        self.spacing = spacing
        self.alignment = alignment
    }
    
    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var height: CGFloat = 0
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        
        for subview in subviews {
            let dimensions = subview.dimensions(in: .unspecified)
            
            if currentX + dimensions.width > width {
                // Move to next line
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            
            if currentX == 0 {
                currentX = dimensions.width
            } else {
                currentX += dimensions.width + spacing
            }
            rowHeight = max(rowHeight, dimensions.height)
        }
        
        height = currentY + rowHeight
        return CGSize(width: width, height: height)
    }
    
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[LayoutSubview]] = [[]]
        var rowWidths: [CGFloat] = [0]
        var rowHeights: [CGFloat] = [0]
        var currentX: CGFloat = 0
        
        // Group subviews into rows
        for subview in subviews {
            let dimensions = subview.dimensions(in: .unspecified)
            
            if !rows[rows.count - 1].isEmpty && currentX + dimensions.width > bounds.width {
                rows.append([subview])
                rowWidths.append(dimensions.width)
                rowHeights.append(dimensions.height)
                currentX = dimensions.width + spacing
            } else {
                rows[rows.count - 1].append(subview)
                rowWidths[rows.count - 1] += dimensions.width + (rows[rows.count - 1].count > 1 ? spacing : 0)
                rowHeights[rows.count - 1] = max(rowHeights[rows.count - 1], dimensions.height)
                currentX += dimensions.width + spacing
            }
        }
        
        var currentY = bounds.minY
        for (index, row) in rows.enumerated() {
            let rowWidth = rowWidths[index]
            let rowHeight = rowHeights[index]
            
            let xOffset: CGFloat
            switch alignment {
            case .leading: xOffset = 0
            case .trailing: xOffset = bounds.width - rowWidth
            default: xOffset = (bounds.width - rowWidth) / 2
            }
            
            var x = bounds.minX + xOffset
            for subview in row {
                let dimensions = subview.dimensions(in: .unspecified)
                subview.place(at: CGPoint(x: x, y: currentY), proposal: ProposedViewSize(width: dimensions.width, height: dimensions.height))
                x += dimensions.width + spacing
            }
            
            currentY += rowHeight + spacing
        }
    }
}
