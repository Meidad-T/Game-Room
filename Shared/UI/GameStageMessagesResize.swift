import UIKit
import SpriteKit

/// Messages resize / collapse gesture support for `GameStage` (see `GameSKView` and
/// `GameStage.allowsMessagesResize(at:)`).
extension GameStage {
    /// Minimum height of the "swipe from the top" strip, for layouts with little or no top safe area.
    public static var messagesResizeMinStrip: CGFloat { 24 }

    /// Scene y (y up) at or above which a touch counts as starting "from the top": the top of `playArea` (above it are
    /// the safe area / Messages grabber and the score bar), and at least the top `messagesResizeMinStrip` points.
    public var messagesResizeEdge: CGFloat { min(playArea.maxY, size.height - Self.messagesResizeMinStrip) }

    /// Host side: `GameSKView.allowsForeignGesture` calls this with the touch's start in view coordinates (y down).
    /// Until the stage is on screen and set up, Messages may always resize.
    func allowsMessagesResize(fromViewPoint p: CGPoint) -> Bool {
        guard view != nil, isSetUp else { return true }
        return allowsMessagesResize(at: convertPoint(fromView: p))
    }
}
