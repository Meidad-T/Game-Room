import UIKit

/// One seat at the table: a flat disc tinted with the seat colour, a thin ring, the initial (or my avatar).
/// The name label lives in the table (under the chip). Spinner = brighter ring; chosen = breathing glow.
final class SpinTheBottleSeatView: UIView {
    enum Mode { case normal, spinner, chosen }

    private let disc = UIView()
    private let tint = UIView()
    private let ring = CAShapeLayer()
    private let initial = UILabel()
    private let avatar = UIImageView()
    let color: UIColor
    private(set) var mode: Mode = .normal

    init(name: String, colorIndex: Int, avatar image: UIImage?) {
        color = SpinTheBottleArt.seatColor(colorIndex)
        super.init(frame: .zero)
        let day = Theme.isDay
        disc.backgroundColor = Theme.pick(UIColor(hex: 0x2A2552), UIColor(hex: 0xFFFDF9))
        disc.isUserInteractionEnabled = false
        addSubview(disc)
        tint.backgroundColor = color.withAlphaComponent(day ? 0.2 : 0.26)
        tint.isUserInteractionEnabled = false
        disc.addSubview(tint)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = day ? 0.1 : 0.28
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)
        ring.fillColor = nil
        ring.strokeColor = color.withAlphaComponent(0.65).cgColor
        ring.lineWidth = 1.5
        ring.shadowColor = color.cgColor
        ring.shadowOffset = .zero
        ring.shadowRadius = 8
        ring.shadowOpacity = 0
        layer.addSublayer(ring)
        initial.text = PlayerCircle.initial(of: name)
        initial.textColor = day ? color.shade(-0.18) : color.shade(0.35)
        initial.textAlignment = .center
        initial.adjustsFontSizeToFitWidth = true
        initial.minimumScaleFactor = 0.6
        addSubview(initial)
        avatar.image = image
        avatar.isHidden = image == nil
        initial.isHidden = image != nil
        avatar.contentMode = .scaleAspectFill
        avatar.clipsToBounds = true
        addSubview(avatar)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = bounds.width
        disc.frame = bounds
        disc.layer.cornerRadius = d / 2
        disc.clipsToBounds = true
        tint.frame = disc.bounds
        initial.frame = bounds.insetBy(dx: 5, dy: 5)
        initial.font = Theme.pro(d * 0.4, .bold)
        avatar.frame = bounds.insetBy(dx: 3.5, dy: 3.5)
        avatar.layer.cornerRadius = avatar.bounds.width / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75)).cgPath
        CATransaction.commit()
        layer.shadowPath = UIBezierPath(ovalIn: bounds).cgPath
    }

    func setMode(_ m: Mode) {
        guard m != mode else { return }
        mode = m
        let day = Theme.isDay
        ring.strokeColor = color.withAlphaComponent(m == .normal ? 0.6 : 1).cgColor
        ring.lineWidth = m == .normal ? 1.5 : 2.5
        tint.backgroundColor = color.withAlphaComponent(m == .chosen ? (day ? 0.32 : 0.4) : (day ? 0.2 : 0.26))
        ring.removeAnimation(forKey: "pulse")
        ring.shadowOpacity = m == .chosen ? (day ? 0.7 : 0.95) : 0
        if m == .chosen {
            let pulse = CABasicAnimation(keyPath: "shadowRadius")
            pulse.fromValue = 6
            pulse.toValue = 13
            pulse.duration = 1.3
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(pulse, forKey: "pulse")
        }
    }

    /// The bottle stopped here: a springy pop.
    func pop() {
        transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
        UIMotion.spring(0.5, damping: 0.6, { self.transform = .identity })
    }

    /// The neck just passed this seat (slow part of the spin).
    func nudge() {
        UIView.animate(withDuration: 0.08, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            self.transform = CGAffineTransform(scaleX: 1.06, y: 1.06)
        }, completion: { _ in UIMotion.spring(0.35, damping: 0.7, { self.transform = .identity }) })
    }
}

/// VoiceOver: the bottle is one element, "Bottle. Double-tap to spin." — activating it spins.
final class SpinTheBottleBottleElement: UIAccessibilityElement {
    var onActivate: (() -> Bool)?
    override func accessibilityActivate() -> Bool { onActivate?() ?? false }
}

private final class SpinTheBottleLinkProxy: NSObject {
    weak var table: SpinTheBottleTableView?
    @objc func tick(_ link: CADisplayLink) { table?.tick(link) }
}

/// The table seen from above: seat chips around a flat disc, the sea-glass bottle in the middle.
/// Flick (or tap) the bottle to spin. It asks `targetProvider` for the seat and angle chosen in advance, then
/// decelerates along `SpinTheBottleSpin.Plan` and lands exactly there.
///
/// Messages' resize pan (iOS 17+) is refused while a spin drag is in progress or for touches on the disc
/// (`gestureRecognizerShouldBegin`, Apple's documented route), and a stroke Messages still steals spins anyway.
final class SpinTheBottleTableView: UIView {
    struct Seat {
        var name: String
        var color: Int
        var avatar: UIImage?
    }

    private(set) var seats: [Seat] = []
    private var chips: [SpinTheBottleSeatView] = []
    private var names: [UILabel] = []
    private let disc = UIImageView()
    private let chosenGlow = CAGradientLayer()
    private let bottleShadow = CALayer()
    private let bottle = CALayer()
    private let bottleElement: SpinTheBottleBottleElement
    private(set) var layoutInfo = SpinTheBottleSpin.layout(area: CGSize(width: 375, height: 375), players: 2)
    private var pivot: CGPoint = .zero
    private var renderedKey = ""

    /// Current bottle angle (radians, screen angle of the neck).
    private(set) var angle: Double = 0
    var spinnerIndex: Int? { didSet { refreshModes() } }
    var chosenIndex: Int? { didSet { refreshModes() } }
    /// Off while the reveal card is up.
    var isSpinEnabled = true

    /// Asked when a spin starts: the seat the bottle will stop at and the exact landing angle (nil = no spin).
    var targetProvider: (() -> (index: Int, angle: Double)?)?
    var onSpinStarted: (() -> Void)?
    var onLanded: ((Int) -> Void)?
    /// A slow drag-and-release ("Give it a flick").
    var onWeakDrag: (() -> Void)?
    /// DEBUG screenshots: stop the next spin at this fraction of its duration.
    var freezeFraction: Double?

    private var tracker = SpinTheBottleSpinTracker(pivot: .zero)
    private weak var touch: UITouch?
    private var link: CADisplayLink?
    private var plan: SpinTheBottleSpin.Plan?
    private var planStart: CFTimeInterval = 0
    private var windup: (start: CFTimeInterval, from: Double, to: Double, speed: Double)?
    private var target = 0
    private var lastTick: CFTimeInterval = 0
    private var lastFrameAngle: Double = 0
    /// Bottle angle at the last whirr swish (one every half turn).
    private var lastWhirr: Double = 0
    private var reduceMotion = false
    var isSpinning: Bool { plan != nil || windup != nil }
    /// A finger is holding the bottle.
    var isTracking: Bool { touch != nil }

    override init(frame: CGRect) {
        bottleElement = SpinTheBottleBottleElement(accessibilityContainer: NSObject())
        super.init(frame: frame)
        bottleElement.accessibilityContainer = self
        disc.isUserInteractionEnabled = false
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = Theme.pick(0.32, 0.1)
        disc.layer.shadowRadius = Theme.pick(26, 18)
        disc.layer.shadowOffset = CGSize(width: 0, height: Theme.pick(12, 8))
        addSubview(disc)
        chosenGlow.type = .radial
        chosenGlow.startPoint = CGPoint(x: 0.5, y: 0.5)
        chosenGlow.endPoint = CGPoint(x: 1, y: 1)
        chosenGlow.opacity = 0
        layer.addSublayer(chosenGlow)
        bottleShadow.shadowColor = UIColor.black.cgColor
        bottleShadow.shadowOpacity = Float(Theme.pick(0.38, 0.14))
        bottleShadow.shadowRadius = 5
        bottleShadow.shadowOffset = .zero
        layer.addSublayer(bottleShadow)
        bottle.contentsScale = GameArt.screenScale
        layer.addSublayer(bottle)
        bottleElement.accessibilityLabel = "Bottle"
        bottleElement.accessibilityHint = "Double-tap to spin."
        bottleElement.accessibilityTraits = .button
        bottleElement.onActivate = { [weak self] in
            guard let self, self.isSpinEnabled, !self.isSpinning else { return false }
            self.tapSpin()
            return true
        }
        isMultipleTouchEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { link?.invalidate() }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { stopLink() }
    }

    // MARK: Seats + layout

    func configure(seats new: [Seat], spinner: Int?, angle a: Double) {
        seats = new
        chips.forEach { $0.removeFromSuperview() }
        names.forEach { $0.removeFromSuperview() }
        chips = []
        names = []
        let n = new.count
        for (i, s) in new.enumerated() {
            let chip = SpinTheBottleSeatView(name: s.name, colorIndex: s.color, avatar: s.avatar)
            chip.isAccessibilityElement = true
            chip.accessibilityLabel = "\(s.name), seat \(i + 1) of \(n)"
            addSubview(chip)
            chips.append(chip)
            let l = UILabel()
            l.text = s.name
            l.textAlignment = .center
            l.lineBreakMode = .byTruncatingTail
            l.isAccessibilityElement = false
            if !Theme.isDay {
                l.layer.shadowColor = UIColor.black.cgColor
                l.layer.shadowOpacity = 0.35
                l.layer.shadowRadius = 2
                l.layer.shadowOffset = CGSize(width: 0, height: 1)
            }
            addSubview(l)
            names.append(l)
        }
        angle = a
        spinnerIndex = spinner
        renderedKey = ""
        setNeedsLayout()
        layoutIfNeeded()
        refreshModes()
    }

    /// Staggered pop of the chips (play start).
    func popInSeats() {
        for (i, c) in chips.enumerated() {
            c.alpha = 0
            c.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
            UIMotion.spring(0.55, delay: 0.04 * Double(i), damping: 0.7, { c.alpha = 1; c.transform = .identity })
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 40, bounds.height > 40 else { return }
        let n = max(seats.count, 2)
        let l = SpinTheBottleSpin.layout(area: bounds.size, players: n)
        layoutInfo = l
        // Leave room for the name labels under the bottom chip.
        pivot = CGPoint(x: bounds.midX, y: (bounds.height - 10) / 2)
        tracker.pivot = pivot
        let key = "\(Theme.mode.rawValue)|\(l.diameter)|\(l.chip)|\(n)"
        let d = l.diameter
        disc.frame = CGRect(x: pivot.x - d / 2, y: pivot.y - d / 2, width: d, height: d)
        disc.layer.shadowPath = UIBezierPath(ovalIn: disc.bounds).cgPath
        if key != renderedKey {
            renderedKey = key
            disc.image = SpinTheBottleArt.tableImage(diameter: d, ringRadius: l.ringRadius)
            let art = SpinTheBottleArt.bottleImage(length: l.bottleLength, width: l.bottleWidth)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in [bottle, bottleShadow] {
                layer.setAffineTransform(.identity)
                layer.bounds = CGRect(origin: .zero, size: art.image.size)
                layer.anchorPoint = art.pivot
            }
            bottle.contents = art.image.cgImage
            bottleShadow.shadowPath = SpinTheBottleArt.bottlePath(base: CGPoint(x: SpinTheBottleArt.bottlePad, y: art.image.size.height / 2),
                                                                  length: l.bottleLength, width: l.bottleWidth)
            CATransaction.commit()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bottle.position = pivot
        bottleShadow.position = CGPoint(x: pivot.x, y: pivot.y + 4)
        CATransaction.commit()
        applyAngle()
        let nameW = l.nameWidth(n: n)
        for (i, chip) in chips.enumerated() {
            let a = SpinTheBottleSpin.seatAngle(i, of: chips.count)
            let c = CGPoint(x: pivot.x + CGFloat(cos(a)) * l.ringRadius, y: pivot.y + CGFloat(sin(a)) * l.ringRadius)
            chip.bounds = CGRect(x: 0, y: 0, width: l.chip, height: l.chip)
            chip.center = c
            let label = names[i]
            label.font = Theme.pro(l.nameFont, .semibold)
            let x = min(max(c.x, nameW / 2 + 2), bounds.width - nameW / 2 - 2)
            label.frame = CGRect(x: x - nameW / 2, y: c.y + l.chip / 2 + SpinTheBottleSpin.Layout.nameGap,
                                 width: nameW, height: SpinTheBottleSpin.Layout.nameHeight)
        }
        refreshNameColors()
        if let i = chosenIndex, chips.indices.contains(i) { placeGlow(at: chips[i].center) }
        bottleElement.accessibilityFrameInContainerSpace = CGRect(x: pivot.x - d * 0.3, y: pivot.y - d * 0.3, width: d * 0.6, height: d * 0.6)
        accessibilityElements = [bottleElement] + chips
    }

    /// Centre of seat i in this view (for bursts and overlays).
    func seatCenter(_ i: Int) -> CGPoint? { chips.indices.contains(i) ? chips[i].center : nil }

    /// The disc's frame in this view.
    var discFrame: CGRect { disc.frame }

    private func refreshModes() {
        for (i, c) in chips.enumerated() {
            c.setMode(i == chosenIndex ? .chosen : (i == spinnerIndex && chosenIndex == nil ? .spinner : .normal))
        }
        refreshNameColors()
        if let i = chosenIndex, chips.indices.contains(i) {
            placeGlow(at: chips[i].center)
            let c = chips[i].color
            chosenGlow.colors = [c.withAlphaComponent(Theme.pick(0.4, 0.32)).cgColor, c.withAlphaComponent(0).cgColor]
            if chosenGlow.opacity == 0 {
                let a = CABasicAnimation(keyPath: "opacity")
                a.fromValue = 0
                a.toValue = 1
                a.duration = 0.35
                chosenGlow.add(a, forKey: "in")
            }
            chosenGlow.opacity = 1
        } else {
            chosenGlow.opacity = 0
        }
    }

    private func refreshNameColors() {
        for (i, l) in names.enumerated() {
            let chosen = i == chosenIndex
            l.textColor = chosen ? SpinTheBottleArt.seatText(seats[i].color)
                                 : Theme.pick(UIColor(white: 1, alpha: 0.82), Theme.Day.ink.withAlphaComponent(0.72))
        }
    }

    private func placeGlow(at p: CGPoint) {
        let r = layoutInfo.chip * 1.25
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chosenGlow.frame = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        CATransaction.commit()
    }

    private func applyAngle() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let t = CGAffineTransform(rotationAngle: CGFloat(angle))
        bottle.setAffineTransform(t)
        bottleShadow.setAffineTransform(t)
        CATransaction.commit()
    }

    /// Jumps the bottle (no animation).
    func setAngle(_ a: Double) {
        angle = a
        applyAngle()
    }

    /// Idle reminder: a gentle ±3° wiggle.
    func wiggle() {
        guard !isSpinning else { return }
        let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        let d = 3 * Double.pi / 180
        a.values = [0, d, -d, d * 0.5, 0]
        a.keyTimes = [0, 0.25, 0.6, 0.85, 1]
        a.duration = 0.9
        a.isAdditive = true
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        bottle.add(a, forKey: "wiggle")
        bottleShadow.add(a, forKey: "wiggle")
    }

    // MARK: Touch

    private func discContains(_ p: CGPoint) -> Bool {
        hypot(p.x - pivot.x, p.y - pivot.y) <= layoutInfo.diameter / 2
    }

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if let v = g.view, v.isDescendant(of: self) { return true }
        // Apple (Messages, iOS 17+): views with manual touch handling return NO when the app owns the gesture,
        // so Messages' vertical resize pan doesn't collapse the card mid-flick.
        if tracker.isTracking || isSpinning { return false }
        return !discContains(g.location(in: self))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard touch == nil, let t = touches.first, isSpinEnabled, !isSpinning else { return }
        let p = t.location(in: self)
        guard discContains(p) else { return }
        bottle.removeAnimation(forKey: "wiggle")
        bottleShadow.removeAnimation(forKey: "wiggle")
        touch = t
        tracker.begin(p, at: t.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        for c in event?.coalescedTouches(for: t) ?? [t] {
            let p = c.location(in: self)
            let turn = tracker.move(p, at: c.timestamp)
            // Grab and turn: the bottle follows the finger around the pivot (not too close to it).
            if hypot(p.x - pivot.x, p.y - pivot.y) > 28, tracker.travel > tracker.tapSlop { angle += turn }
        }
        applyAngle()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        touch = nil
        switch tracker.end(t.location(in: self), at: t.timestamp) {
        case .flick(let speed): startSpin(speed: speed)
        case .tap: tapSpin()
        case .none: onWeakDrag?()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touch, touches.contains(t) else { return }
        touch = nil
        // Like FlickTracker.cancel: a stroke the system stole mid-flick still spins.
        if let speed = tracker.cancel() { startSpin(speed: speed) }
    }

    // MARK: Spin

    /// A tap (or VoiceOver / the demo): a short wind-up nudge, then a medium spin in a random direction.
    func tapSpin() {
        guard isSpinEnabled, !isSpinning else { return }
        let dir: Double = Bool.random() ? 1 : -1
        let speed = dir * Double.random(in: 12...15)
        let reduce = UIAccessibility.isReduceMotionEnabled
        if reduce { startSpin(speed: speed); return }
        windup = (CACurrentMediaTime(), angle, angle - dir * 4 * Double.pi / 180, speed)
        startLink()
    }

    /// Starts a spin with a signed release speed (rad/s).
    func startSpin(speed: Double) {
        guard plan == nil, let t = targetProvider?() else { windup = nil; return }
        reduceMotion = UIAccessibility.isReduceMotionEnabled
        target = t.index
        plan = SpinTheBottleSpin.plan(from: angle, speed: speed, target: t.angle, reduceMotion: reduceMotion)
        planStart = CACurrentMediaTime()
        lastFrameAngle = angle
        chosenIndex = nil
        Haptics.impact(.light)
        GameSound.play(.whoosh, volume: 0.7, pitch: 0.8)
        lastWhirr = angle
        onSpinStarted?()
        if let f = freezeFraction, let p = plan {
            // DEBUG: a still frame mid-spin.
            freezeFraction = nil
            setAngle(p.angle(at: p.duration * min(max(f, 0), 1)))
            stopLink()
            return
        }
        startLink()
    }

    private func startLink() {
        guard link == nil else { return }
        let proxy = SpinTheBottleLinkProxy()
        proxy.table = self
        let l = CADisplayLink(target: proxy, selector: #selector(SpinTheBottleLinkProxy.tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
    }

    fileprivate func tick(_ l: CADisplayLink) {
        let now = CACurrentMediaTime()
        if let w = windup {
            let u = min(1, (now - w.start) / 0.08)
            setAngle(w.from + (w.to - w.from) * (1 - (1 - u) * (1 - u)))
            if u >= 1 {
                windup = nil
                startSpin(speed: w.speed)
            }
            return
        }
        guard let p = plan else { stopLink(); return }
        let t = now - planStart
        if t < p.duration {
            setAngle(p.angle(at: t))
            whirr(speed: abs(p.speed(at: t)))
            tickHaptics(speed: abs(p.speed(at: t)), now: now)
            return
        }
        let settle = t - p.duration
        if !reduceMotion, settle < 0.3 {
            // A tiny rock back (0.8°) that ends exactly on the target.
            setAngle(p.end - p.direction * 0.014 * sin(Double.pi * settle / 0.3))
            return
        }
        setAngle(p.end)
        plan = nil
        stopLink()
        landed()
    }

    /// The whirr of the spinning bottle: a swish every half turn, higher and louder the faster it goes.
    private func whirr(speed: Double) {
        guard abs(angle - lastWhirr) >= Double.pi else { return }
        lastWhirr = angle
        let k = Float(min(1, speed / 14))
        guard k > 0.08 else { return }
        GameSound.play(.whoosh, volume: 0.12 + 0.4 * k, pitch: 0.7 + 0.65 * k)
    }

    /// Selection ticks as the neck passes a seat while slowing down (at most one per 60 ms).
    private func tickHaptics(speed: Double, now: CFTimeInterval) {
        defer { lastFrameAngle = angle }
        guard speed < 6, chips.count > 0 else { return }
        let n = chips.count
        for i in 0..<n {
            let phi = SpinTheBottleSpin.seatAngle(i, of: n)
            let a = floor((lastFrameAngle - phi) / SpinTheBottleSpin.twoPi), b = floor((angle - phi) / SpinTheBottleSpin.twoPi)
            if a != b, now - lastTick >= 0.06 {
                lastTick = now
                Haptics.selection()
                GameSound.play(.tick, volume: 0.45, pitch: 1.15)
                chips[i].nudge()
            }
        }
    }

    private func landed() {
        let i = target
        angle = SpinTheBottleSpin.normalized(angle)
        applyAngle()
        Haptics.impact(.medium)
        GameSound.play(.select, volume: 1.1, pitch: 0.8)   // the ding on landing
        GameSound.play(.sparkle, volume: 0.6)
        chosenIndex = i
        if chips.indices.contains(i) {
            chips[i].pop()
            UIMotion.burst(in: self, at: chips[i].center, colors: [chips[i].color, chips[i].color.shade(0.3), Theme.P.gold],
                           count: 16, radius: layoutInfo.chip * 1.4)
            UIAccessibility.post(notification: .announcement, argument: "The bottle points at \(seats[i].name)")
        }
        onLanded?(i)
    }

    /// DEBUG / tests: land at once on seat i (no animation).
    func land(on i: Int, angle a: Double) {
        stopLink()
        plan = nil
        windup = nil
        target = i
        setAngle(a)
        landed()
    }
}
