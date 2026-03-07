import SwiftUI

/// A custom layout that wraps its children onto new lines, similar to a flex-wrap container in CSS.
public struct FlowLayout: Layout {
    public var spacing: CGFloat
    
    public init(spacing: CGFloat = 8) {
        self.spacing = spacing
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
            
            currentX += dimensions.width + spacing
            rowHeight = max(rowHeight, dimensions.height)
        }
        
        height = currentY + rowHeight
        return CGSize(width: width, height: height)
    }
    
    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0
        
        for subview in subviews {
            let dimensions = subview.dimensions(in: .unspecified)
            
            if currentX + dimensions.width > bounds.maxX {
                // Move to next line
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            
            subview.place(at: CGPoint(x: currentX, y: currentY), proposal: ProposedViewSize(width: dimensions.width, height: dimensions.height))
            
            currentX += dimensions.width + spacing
            rowHeight = max(rowHeight, dimensions.height)
        }
    }
}
