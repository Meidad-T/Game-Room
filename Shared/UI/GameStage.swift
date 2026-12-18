import UIKit
import SpriteKit

/// A timeout claim open to the local player (live games): the idle seats it skips, in order, and whether claiming
/// ends the match by itself (no move needed; the host offers a "Continue" button).
public struct LiveClaimInfo: Equatable {
    public var skipped: [Seat]
    public var endsMatch: Bool
    public init(skipped: [Seat], endsMatch: Bool) { self.skipped = skipped; self.endsMatch = endsMatch }
}

/// Base class for a game's screen. Subclass it once per game:
///
///     final class HoopsStage: GameStage<HoopsRules> { ... }
///
/// The host owns the match flow (replays, sending, results, HUD). The stage only:
///  1. draws a state                      -> override `show(_:)`
///  2. animates one move                  -> override `animate(_:by:from:to:isReplay:completion:)`
///  3. turns touches into moves           -> call `submit(_:)` when `isInputEnabled`
///
/// The SAME `animate` is used for your own moves and for watching your friend's turn, so a move always
/// looks the same everywhere. For physics games, re-run your deterministic simulation inside
/// `animate` to get the exact trajectory `Rules.apply` computed.
///
/// Coordinates: scene size == view size in points, origin bottom-left (`anchorPoint = .zero`).
/// Keep important content inside `playArea` (the HUD covers the top, panels may cover the bottom).
/// When the user taps "Skip" during a replay the host raises `speed` — if you animate in `update(_:)`
/// multiply your dt by `speed`.
open class GameStage<R: GameRules>: SKScene {
    /// Seat of the person holding the phone (nil when spectating).
    public internal(set) var localSeat: Seat?
    /// True when the local player may act. Ignore touches when false.
    public private(set) var isInputEnabled = false
    /// The latest state handed to `show` or `animate` (after the move).
    public internal(set) var shownState: R.State?
    /// Area not covered by the HUD (top), in scene coordinates.
    public private(set) var playArea: CGRect = .zero
    /// Height of the "panel zone" at the bottom of `playArea`: when a turn ends, the Send / Result card
    /// slides over it. Keep the final board state above it when you can (aim UI may live in it).
    public static var panelZone: CGFloat { 150 }
    /// Display labels per seat (e.g. ["You", "Friend"]).
    public internal(set) var playerNames: [String] = []
    /// The view controller hosting this stage — use it to present system UI (e.g. a photo picker):
    /// `hostViewController?.present(picker, animated: true)`. Works inside the Messages extension too.
    public internal(set) weak var hostViewController: UIViewController?
    /// The shared score bar (avatar circles + points), in scene coordinates.
    public internal(set) var hudBand: CGRect = .zero
    /// The free middle of the score bar, between the two avatar circles. Games may draw their own hero element here
    /// (Color Contest puts the target color badge in it). Empty if the bar has no free middle.
    public internal(set) var hudCenterSlot: CGRect = .zero
    /// Override to `true` if you draw your own content in `hudCenterSlot` (the host then hides its status line).
    open var hidesHUDStatus: Bool { false }
    /// Override to `true` to hide the shared score bar completely and draw your own header (Color Contest does).
    /// Then `playArea` starts right under the safe area and you show names/points yourself (`playerNames`,
    /// `color(for:)`, your scoreboard).
    open var hidesHUD: Bool { false }

    /// Where the host puts the small "my avatar" button that opens the sound / haptics quick settings when `hidesHUD`
    /// is true (with the score bar shown, tapping your own avatar circle opens them). Default: top-left of the safe
    /// area. Return `.hidden` if you open them yourself from your own header (`showQuickSettings(below:)`).
    open var quickSettingsButton: QuickSettingsButtonPlacement { .topLeading }
    /// Override to `false` if you play your own win / lose sounds (the host plays `.win` / `.lose` on the result card).
    open var playsResultSounds: Bool { true }

    /// A player's avatar (their Game Room profile picture) as a circular image `diameter` points wide, or nil if they
    /// have none (then draw their initial). Supplied by the host; games that draw their own header use it.
    public func avatarImage(for seat: Seat, diameter: CGFloat) -> UIImage? { avatarProvider?(seat, diameter) }
    var avatarProvider: ((Seat, CGFloat) -> UIImage?)?

    var submitHandler: ((R.Move) -> Void)?
    var quickSettingsHandler: ((CGRect) -> Void)?
    var attachHandler: ((TurnAttachment) -> Void)?
    var insets: UIEdgeInsets = .zero { didSet { if insets != oldValue { relayout() } } }
    private var didSetUp = false

    public override init(size: CGSize) {
        super.init(size: size)
        scaleMode = .resizeFill
        anchorPoint = .zero
        backgroundColor = Theme.backgroundBottom
    }

    public override convenience init() { self.init(size: CGSize(width: 390, height: 760)) }

    public required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: Overridables

    /// Build your nodes. Called once, when the stage first has its real size.
    open func setUp() {}

    /// The size or `playArea` changed — reposition nodes. Called after `setUp` and on every change.
    open func layoutStage() {}

    /// Jump to `state` without animation.
    open func show(_ state: R.State) {}

    /// Animate `move` by `seat` turning `before` into `after`; call `completion` exactly once when done.
    /// Default: jump to `after`.
    open func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                      isReplay: Bool, completion: @escaping () -> Void) {
        show(after)
        completion()
    }

    /// `isInputEnabled` changed (show/hide aim guides, "your turn" hints...).
    open func inputEnabledChanged() {}

    /// May Messages' resize / collapse pan (iOS 17+, a vertical pan anywhere on the expanded card) take a touch that
    /// BEGAN at `point`? Scene coordinates (y up), the same space as `touch.location(in: self)`.
    /// Default: yes while input is off (replays, waiting, results) or when it began in the top strip
    /// (`point.y >= messagesResizeEdge`, the safe area / grabber above `playArea`); no anywhere else, so drags on the
    /// board and the controls never collapse the game. Swipes on the HUD or the Send / Result card always reach
    /// Messages (separate views). Override to give Messages more (e.g. your own header when `hidesHUD`).
    open func allowsMessagesResize(at point: CGPoint) -> Bool {
        !isInputEnabled || point.y >= messagesResizeEdge
    }

    // MARK: Live games (GameDescriptor.live; docs/specs/LIVE_PLAY.md) — all optional, no-op by default

    /// The seat that must act now and when it runs out of time (nil when finished). Also set while the local player
    /// is in claim mode (then `liveTurnSeat == localSeat`).
    public internal(set) var liveTurnSeat: Seat?
    public internal(set) var liveDeadline: Date?
    /// The timeout claim open to the local player right now (nil = none). While it is open the host has already
    /// shown the post-timeout state (`shownState`), input is enabled, and the next `submit` sends the claimed
    /// timeouts + that move together.
    public internal(set) var liveClaim: LiveClaimInfo?

    /// Whose turn it is / its deadline changed (every entry resets the clock). Draw your own timer ring from it.
    open func liveTurnChanged(seat: Seat?, deadline: Date?) {}
    /// A short live message ("Dana was first", "Sam ran out of time — your turn"). The host shows its own glass toast
    /// too unless `drawsLiveToasts` is true.
    open func liveToast(_ text: String) {}
    /// Override to `true` if `liveToast` draws the message itself (the host then shows none).
    open var drawsLiveToasts: Bool { false }
    /// A claim opened (non-nil) or closed (nil) for the local player — e.g. show "Dana ran out of time — your turn".
    open func liveClaimChanged(_ claim: LiveClaimInfo?) {}

    // MARK: For subclasses

    /// Hand a move made by the local player to the host. Ignored if input is disabled or the move is illegal.
    public final func submit(_ move: R.Move) {
        guard isInputEnabled else { return }
        submitHandler?(move)
    }

    /// Sends a media file (e.g. the voice recording of this turn) to the chat together with the turn being played:
    /// Messages posts it as its own message before the game message (the Lab just logs it). Display-only — the
    /// receiver's game never reads it. The file must stay until the turn is sent (e.g. in the tmp directory).
    public final func attachToTurn(_ fileURL: URL, filename: String) {
        attachHandler?(TurnAttachment(fileURL: fileURL, filename: filename))
    }

    /// Color of a seat (consistent with the HUD).
    public func color(for seat: Seat) -> UIColor { Theme.seatColor(seat) }

    /// Light haptic helpers.
    public func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        Haptics.impact(style)
    }

    /// Success / warning / error haptic (silenced by the Settings switch, like every Game Room haptic).
    public func hapticNotify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        Haptics.notify(type)
    }

    /// Selection tick (aiming steps, picking an option).
    public func hapticSelection() {
        Haptics.selection()
    }

    // MARK: Host plumbing

    func setInputEnabled(_ on: Bool) {
        guard on != isInputEnabled else { return }
        isInputEnabled = on
        inputEnabledChanged()
    }

    open override func didMove(to view: SKView) {
        super.didMove(to: view)
        relayout()
    }

    open override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        relayout()
    }

    private func relayout() {
        guard size.width > 10, size.height > 10, view != nil else { return }
        playArea = CGRect(x: insets.left, y: insets.bottom, width: max(1, size.width - insets.left - insets.right),
                          height: max(1, size.height - insets.top - insets.bottom))
        if !didSetUp {
            didSetUp = true
            setUp()
            layoutStage()
            if let s = shownState { show(s) }
        } else {
            layoutStage()
        }
    }

    var isSetUp: Bool { didSetUp }
}
