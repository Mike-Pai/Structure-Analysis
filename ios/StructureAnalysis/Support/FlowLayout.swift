import SwiftUI

/// 由左排到右，放不下就換行。
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            subview.place(
                at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var size = CGSize.zero
        var x: CGFloat = 0
        var y: CGFloat = 0
        for subview in subviews {
            let item = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            // 容許些微誤差，剛好放得下時不會因為小數誤差多換一行。
            if x > 0, x + item.width > width + 0.5 {
                x = 0
                y = size.height + lineSpacing
            }
            origins.append(CGPoint(x: x, y: y))
            size = CGSize(width: max(size.width, x + item.width), height: max(size.height, y + item.height))
            x += item.width + spacing
        }
        return (origins, size)
    }
}
