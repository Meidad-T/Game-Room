import UIKit
import SpriteKit

/// The SKView every game stage runs in (`GameHostViewController`). Beyond a plain SKView it does one thing: it keeps
/// Messages' resize / collapse pan from stealing in-game drags.
///
/// Since iOS 17 Messages resizes (and collapses) an expanded iMessage app with a vertical pan that can start anywhere
/// on the card. Apple's guidance for apps with manual touch handling (`touchesBegan/Moved/Ended` — every GameStage):
/// "use your UIView to override gestureRecognizerShouldBegin(_:) and return NO when your iMessage app doesn't own the
/// gesture" (Messages framework overview, "iMessage apps"; `UIView.gestureRecognizerShouldBegin(_:)`). UIKit asks
/// the view a touch hit-tested to whenever a recognizer that would cancel that touch wants to begin — including the
/// in-process stand-in of Messages' pan.
///
/// - Recognizers attached to this view or its subviews: plain UIView behaviour (always asked of `super`).
/// - Any other ("foreign") recognizer: `allowsForeignGesture` decides, from where the touch BEGAN (not where the
///   finger is now: a drag that started on a control stays the game's even after it slides into the top strip).
/// - Touches on the HUD, the Send / Result card or other sibling views never reach this view, so swipes starting on
///   them always go to Messages.
/// DEBUG builds log every foreign decision (`GAMEROOM-TOUCH …`) so the behaviour can be confirmed on a device.
final class GameSKView: SKView {
    /// May a foreign recognizer take a touch that began at this point (view coordinates, UIKit y-down)?
    /// nil = always (plain SKView behaviour).
    var allowsForeignGesture: ((CGPoint) -> Bool)?

    /// Where the touches currently down on this view began.
    let touchStarts = GameTouchStarts()

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard !isOwnRecognizer(g), allowsForeignGesture != nil else { return super.gestureRecognizerShouldBegin(g) }
        // No recorded start (e.g. a recognizer that delays touchesBegan): fall back to where the finger is.
        let starts = touchStarts.points.isEmpty ? [g.location(in: self)] : touchStarts.points
        let allow = foreignGestureAllowed(startingAt: starts)
        #if DEBUG
        NSLog("GAMEROOM-TOUCH foreign %@ state %d start %@ -> %@", String(describing: type(of: g)), g.state.rawValue,
              starts.map { "(\(Int($0.x)),\(Int($0.y)))" }.joined(separator: " "), allow ? "allow" : "BLOCK")
        #endif
        return allow && super.gestureRecognizerShouldBegin(g)
    }

    /// The policy for touches that began at `points` (all of them must allow it).
    func foreignGestureAllowed(startingAt points: [CGPoint]) -> Bool {
        guard let policy = allowsForeignGesture else { return true }
        return points.allSatisfy(policy)
    }

    func isOwnRecognizer(_ g: UIGestureRecognizer) -> Bool {
        guard let v = g.view else { return false }
        return v.isDescendant(of: self)
    }

    // Record where touches start; always forward to SKView so SpriteKit (the scene) gets every touch as before.

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { touchStarts.begin(t, at: t.location(in: self)) }
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        for t in touches { touchStarts.end(t) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        for t in touches { touchStarts.end(t) }
    }
}

/// Start points of the touches that are currently down (keyed weakly by the touch object, which UIKit keeps for the
/// whole life of a touch). Entries whose touch is gone are dropped on the next `begin`.
final class GameTouchStarts {
    private struct Entry { weak var key: AnyObject?; let point: CGPoint }
    private var entries: [Entry] = []

    var points: [CGPoint] { entries.compactMap { $0.key == nil ? nil : $0.point } }

    func begin(_ key: AnyObject, at point: CGPoint) {
        entries.removeAll { e in
            guard let k = e.key, k !== key else { return true }
            if let t = k as? UITouch { return t.phase == .ended || t.phase == .cancelled }   // missed end: stale
            return false
        }
        entries.append(Entry(key: key, point: point))
    }

    func end(_ key: AnyObject) {
        entries.removeAll { $0.key == nil || $0.key === key }
    }

    func removeAll() { entries.removeAll() }
}
