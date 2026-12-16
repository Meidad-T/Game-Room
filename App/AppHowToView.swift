import UIKit

/// The welcome screen's little film: how a game starts in Messages, looping (~9 s).
///   0 a chat with a friend · 1 tap +, the app menu, tap Game Room · 2 the Game Room drawer, tap a game ·
///   3 the game bubble lands in the chat.
/// Flat shapes in the current look, spring motion, a soft touch dot. Drawn on a fixed 270×300 canvas, scaled to fit.
final class AppHowToView: UIView {
    /// Which instruction row is playing (0...2).
    var onStep: ((Int) -> Void)?
    /// DEBUG/screenshots: show step N frozen (no loop).
    var frozenStep: Int?

    static let canvasSize = CGSize(width: 270, height: 300)
    private let canvas = UIView(frame: CGRect(origin: .zero, size: AppHowToView.canvasSize))
    private let chat = UIView()
    private let messages = UIView()
    private let incoming = AppChatBubble(text: "Game night?", outgoing: false)
    private let outgoing = AppChatBubble(text: "You're on!", outgoing: true)
    private let gameBubble = UIView()
    private let plus = UIView()
    private let menu = UIVisualEffectView(effect: nil)
    private var menuRows: [UIView] = []
    private let menuHighlight = UIView()
    private let drawer = UIView()
    private var drawerIcons: [UIView] = []
    private var pickIndex = 0
    private let touch = UIView()
    private var generation = 0

    private static let friendCode = "v1.bg7.b4.s3.e2.m5.h12.f0"
    private static let menuTop: CGFloat = 84
    private static let rowHeight: CGFloat = 33
    private static let drawerTop: CGFloat = 132

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityLabel = "Animation: open a chat in Messages, tap plus, choose Game Room, then pick a game."
        addSubview(canvas)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Build

    private var day: Bool { Theme.isDay }

    private func build() {
        let W = Self.canvasSize.width, H = Self.canvasSize.height
        chat.frame = canvas.bounds
        chat.backgroundColor = day ? UIColor(white: 1, alpha: 0.94) : UIColor(hex: 0x08071A, alpha: 0.55)
        chat.layer.cornerRadius = 26
        chat.layer.cornerCurve = .continuous
        chat.layer.borderWidth = 0.75
        chat.layer.borderColor = (day ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: 0.1)).cgColor
        chat.clipsToBounds = true
        canvas.addSubview(chat)

        // Header: the friend's avatar + name, a hairline under it.
        let face = UIImageView(frame: CGRect(x: W / 2 - 16, y: 10, width: 32, height: 32))
        face.image = AvatarRenderer.image(code: Self.friendCode, diameter: 32)
        chat.addSubview(face)
        let name = UILabel(frame: CGRect(x: 0, y: 43, width: W, height: 12))
        name.text = "Sam"
        name.font = Theme.pro(9.5, .semibold)
        name.textColor = Theme.P.textDim
        name.textAlignment = .center
        chat.addSubview(name)
        let rule = UIView(frame: CGRect(x: 0, y: 61, width: W, height: 0.5))
        rule.backgroundColor = day ? UIColor(white: 0, alpha: 0.08) : UIColor(white: 1, alpha: 0.08)
        chat.addSubview(rule)

        messages.frame = CGRect(x: 0, y: 62, width: W, height: H - 62)
        messages.clipsToBounds = true
        chat.addSubview(messages)
        messages.addSubview(incoming)
        messages.addSubview(outgoing)

        buildGameBubble()
        messages.addSubview(gameBubble)

        // Input bar: + button and the iMessage field.
        plus.frame = CGRect(x: 12, y: H - 40, width: 28, height: 28)
        plus.layer.cornerRadius = 14
        plus.backgroundColor = day ? UIColor(hex: 0xE9E9EB) : UIColor(white: 1, alpha: 0.12)
        let plusIcon = UIImageView(image: UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)))
        plusIcon.tintColor = day ? Theme.Day.ink.withAlphaComponent(0.55) : UIColor(white: 1, alpha: 0.7)
        plusIcon.contentMode = .center
        plusIcon.frame = plus.bounds
        plus.addSubview(plusIcon)
        chat.addSubview(plus)
        let field = UIView(frame: CGRect(x: 48, y: H - 40, width: W - 60, height: 28))
        field.layer.cornerRadius = 14
        field.layer.borderWidth = 0.75
        field.layer.borderColor = (day ? UIColor(white: 0, alpha: 0.12) : UIColor(white: 1, alpha: 0.18)).cgColor
        let ph = UILabel(frame: field.bounds.insetBy(dx: 12, dy: 0))
        ph.text = "iMessage"
        ph.font = Theme.pro(11, .regular)
        ph.textColor = Theme.P.textFaint
        field.addSubview(ph)
        chat.addSubview(field)

        buildMenu()
        buildDrawer()

        touch.bounds = CGRect(x: 0, y: 0, width: 26, height: 26)
        touch.layer.cornerRadius = 13
        touch.backgroundColor = day ? Theme.Day.ink.withAlphaComponent(0.16) : UIColor(white: 1, alpha: 0.35)
        touch.layer.borderWidth = 1.5
        touch.layer.borderColor = (day ? Theme.Day.ink.withAlphaComponent(0.28) : UIColor(white: 1, alpha: 0.75)).cgColor
        canvas.addSubview(touch)
    }

    private func buildGameBubble() {
        let games = GameCatalog.visible
        // Same index as the film's drawer icons; never a party game (they make no bubble).
        pickIndex = games.firstIndex { $0.id == "four-in-a-row" } ?? games.firstIndex { $0.kind == .match } ?? 0
        let w: CGFloat = 124, imgH = w / BubbleRenderer.size.width * BubbleRenderer.size.height, capH: CGFloat = 28
        gameBubble.bounds = CGRect(x: 0, y: 0, width: w, height: imgH + capH)
        gameBubble.layer.cornerRadius = 14
        gameBubble.layer.cornerCurve = .continuous
        gameBubble.clipsToBounds = true
        gameBubble.backgroundColor = AppChatBubble.grayFill
        guard pickIndex < games.count else { return }
        let g = games[pickIndex]
        let img = UIImageView(frame: CGRect(x: 0, y: 0, width: w, height: imgH))
        img.image = BubbleRenderer.image(descriptor: g.descriptor, scores: nil, finished: false,
                                         iconDrawer: { ctx, rect in g.drawIcon(in: ctx, rect: rect) })
        img.contentMode = .scaleAspectFill
        gameBubble.addSubview(img)
        let t = UILabel(frame: CGRect(x: 9, y: imgH + 3, width: w - 18, height: 12))
        t.text = g.descriptor.name
        t.font = Theme.pro(9, .semibold)
        t.textColor = AppChatBubble.grayText
        let s = UILabel(frame: CGRect(x: 9, y: imgH + 14, width: w - 18, height: 11))
        s.text = "Your move"
        s.font = Theme.pro(8, .regular)
        s.textColor = AppChatBubble.grayText.withAlphaComponent(0.6)
        gameBubble.addSubview(t)
        gameBubble.addSubview(s)
    }

    private func buildMenu() {
        menu.frame = chat.bounds
        chat.addSubview(menu)
        menuHighlight.layer.cornerRadius = Self.rowHeight / 2
        menuHighlight.backgroundColor = day ? Theme.Day.ink.withAlphaComponent(0.08) : UIColor(white: 1, alpha: 0.14)
        menuHighlight.frame = CGRect(x: 10, y: Self.menuTop + Self.rowHeight * 3, width: 132, height: Self.rowHeight)
        menu.contentView.addSubview(menuHighlight)
        let rows: [(String, String?, UIColor)] = [
            ("Camera", "camera.fill", UIColor(hex: 0x8E8E93)),
            ("Photos", "photo.fill", UIColor(hex: 0xFF9F0A)),
            ("Stickers", "face.smiling.fill", UIColor(hex: 0x5E5CE6)),
            ("Game Room", nil, Theme.Dusk.skyMid),
            ("More", "chevron.down", UIColor(hex: 0x8E8E93)),
        ]
        for (i, r) in rows.enumerated() {
            let row = UIView(frame: CGRect(x: 16, y: Self.menuTop + CGFloat(i) * Self.rowHeight, width: 140, height: Self.rowHeight))
            let icon = UIImageView(frame: CGRect(x: 0, y: 4, width: 25, height: 25))
            icon.layer.cornerRadius = 12.5
            icon.clipsToBounds = true
            if let symbol = r.1 {
                icon.backgroundColor = r.2
                icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
                icon.tintColor = .white
                icon.contentMode = .center
            } else {
                icon.image = AppUI.appIcon
                icon.backgroundColor = r.2
                icon.contentMode = .scaleAspectFill
            }
            row.addSubview(icon)
            let l = UILabel(frame: CGRect(x: 34, y: 0, width: 106, height: Self.rowHeight))
            l.text = r.0
            l.font = Theme.pro(12.5, .semibold)
            l.textColor = Theme.P.text
            row.addSubview(l)
            menu.contentView.addSubview(row)
            menuRows.append(row)
        }
    }

    private func buildDrawer() {
        let W = Self.canvasSize.width, H = Self.canvasSize.height, top = Self.drawerTop
        drawer.frame = CGRect(x: 0, y: top, width: W, height: H - top)
        drawer.backgroundColor = day ? UIColor(hex: 0xF2F6FA) : UIColor(hex: 0x1B1938)
        drawer.layer.cornerRadius = 22
        drawer.layer.cornerCurve = .continuous
        drawer.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        drawer.layer.shadowColor = UIColor.black.cgColor
        drawer.layer.shadowOpacity = day ? 0.1 : 0.35
        drawer.layer.shadowRadius = 12
        drawer.layer.shadowOffset = CGSize(width: 0, height: -2)
        chat.addSubview(drawer)
        let me = UIImageView(frame: CGRect(x: 16, y: 12, width: 20, height: 20))
        if let a = ProfileStore.shared.avatar {
            me.image = AvatarRenderer.image(a, diameter: 20)
        } else {
            me.image = UIImage(systemName: "person.crop.circle.fill")
            me.tintColor = Theme.P.textFaint
        }
        drawer.addSubview(me)
        let title = UILabel(frame: CGRect(x: 42, y: 12, width: 150, height: 20))
        title.text = "Game Room"
        title.font = Theme.pro(11.5, .bold)
        title.textColor = Theme.P.text
        drawer.addSubview(title)
        let games = Array(GameCatalog.visible.prefix(6))
        let cols = 3, cellW = (W - 32) / CGFloat(cols), side: CGFloat = 40
        for (i, g) in games.enumerated() {
            let cx = 16 + cellW * (CGFloat(i % cols) + 0.5)
            let y = 42 + CGFloat(i / cols) * 62
            let tile = UIImageView(frame: CGRect(x: cx - side / 2, y: y, width: side, height: side))
            tile.image = GameArt.icon(for: g, side: side)
            drawer.addSubview(tile)
            let l = UILabel(frame: CGRect(x: cx - cellW / 2, y: y + side + 3, width: cellW, height: 11))
            l.text = g.descriptor.name
            l.font = Theme.pro(8.5, .semibold)
            l.textColor = Theme.P.textDim
            l.textAlignment = .center
            drawer.addSubview(l)
            drawerIcons.append(tile)
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let s = Self.canvasSize
        let k = min(1.15, bounds.width / s.width, bounds.height / s.height)
        canvas.transform = CGAffineTransform(scaleX: k, y: k)
        canvas.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    override var intrinsicContentSize: CGSize { Self.canvasSize }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { start() } else { generation += 1 }
    }

    // MARK: Positions

    private var messagesH: CGFloat { messages.bounds.height }
    /// Bottom of the last message (8 pt above the input bar).
    private var stackBottom: CGFloat { messagesH - 48 }

    /// While the drawer is up the transcript scrolls so the last messages stay visible above it (like Messages).
    private var chatLift: CGAffineTransform {
        CGAffineTransform(translationX: 0, y: -(messages.frame.minY + stackBottom - Self.drawerTop + 6))
    }

    private func placeChat(sent: Bool) {
        let W = Self.canvasSize.width
        var y = stackBottom
        // The game bubble always waits in its landing spot (hidden until sent), so it pops in place.
        gameBubble.center = CGPoint(x: W - 14 - gameBubble.bounds.width / 2, y: y - gameBubble.bounds.height / 2)
        if sent { y -= gameBubble.bounds.height + 8 }
        outgoing.center = CGPoint(x: W - 14 - outgoing.bounds.width / 2, y: y - outgoing.bounds.height / 2)
        y -= outgoing.bounds.height + 6
        incoming.center = CGPoint(x: 14 + incoming.bounds.width / 2, y: y - incoming.bounds.height / 2)
    }

    private var plusPoint: CGPoint { CGPoint(x: plus.frame.midX + 2, y: plus.frame.midY + 3) }
    private var rowPoint: CGPoint { CGPoint(x: 64, y: Self.menuTop + Self.rowHeight * 3.5 + 3) }
    private var gamePoint: CGPoint {
        guard pickIndex < drawerIcons.count else { return CGPoint(x: 135, y: 200) }
        let f = drawerIcons[pickIndex].frame
        return CGPoint(x: drawer.frame.minX + f.midX + 3, y: drawer.frame.minY + f.midY + 4)
    }

    private func setMenu(visible: Bool) {
        menu.effect = visible ? UIBlurEffect(style: Theme.P.blur) : nil
        menu.contentView.alpha = visible ? 1 : 0
        menu.isHidden = false
    }

    private func reset() {
        for v in [incoming, outgoing, gameBubble] { v.alpha = 0; v.transform = CGAffineTransform(scaleX: 0.8, y: 0.8) }
        placeChat(sent: false)
        setMenu(visible: false)
        menuHighlight.alpha = 0
        for r in menuRows { r.transform = .identity; r.alpha = 1 }
        drawer.transform = CGAffineTransform(translationX: 0, y: drawer.bounds.height + 20)
        drawerIcons.forEach { $0.transform = .identity }
        messages.transform = .identity
        touch.alpha = 0
        touch.transform = .identity
        plus.transform = .identity
        canvas.alpha = 1
    }

    // MARK: Film

    private func start() {
        generation += 1
        reset()
        if let s = frozenStep ?? (UIAccessibility.isReduceMotionEnabled ? 3 : nil) { freeze(s); return }
        let g = generation
        func at(_ t: TimeInterval, _ block: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self] in
                guard let self, self.generation == g else { return }
                block()
            }
        }
        at(0.15) { self.onStep?(0) }
        at(0.35) { self.pop(self.incoming) }
        at(0.85) { self.pop(self.outgoing) }
        // + and the app menu
        at(1.9) { self.onStep?(1); self.showTouch(at: self.plusPoint) }
        at(2.3) { self.press(self.plus) }
        at(2.45) {
            UIView.animate(withDuration: 0.3) { self.setMenu(visible: true) }
            for (i, r) in self.menuRows.enumerated() {
                r.alpha = 0
                r.transform = CGAffineTransform(translationX: 0, y: 14).scaledBy(x: 0.94, y: 0.94)
                UIMotion.spring(0.55, delay: 0.04 * Double(self.menuRows.count - i), damping: 0.72, { r.alpha = 1; r.transform = .identity })
            }
        }
        at(3.3) { self.moveTouch(to: self.rowPoint) }
        at(3.85) {
            self.press(nil)
            UIView.animate(withDuration: 0.18) { self.menuHighlight.alpha = 1 }
        }
        // Game Room drawer
        at(4.25) {
            self.onStep?(2)
            UIView.animate(withDuration: 0.25) { self.setMenu(visible: false) }
            UIMotion.spring(0.6, damping: 0.86, { self.drawer.transform = .identity; self.messages.transform = self.chatLift })
        }
        at(4.95) { self.moveTouch(to: self.gamePoint) }
        at(5.5) {
            self.press(nil)
            if self.pickIndex < self.drawerIcons.count { self.bump(self.drawerIcons[self.pickIndex]) }
        }
        // Sent
        at(6.0) {
            UIView.animate(withDuration: 0.2) { self.touch.alpha = 0 }
            UIView.animate(withDuration: 0.4, delay: 0, options: [.curveEaseIn]) {
                self.drawer.transform = CGAffineTransform(translationX: 0, y: self.drawer.bounds.height + 20)
            }
        }
        at(6.3) {
            UIMotion.spring(0.6, damping: 0.8, { self.messages.transform = .identity; self.placeChat(sent: true) })
            self.pop(self.gameBubble, from: 0.7)
        }
        at(8.7) { UIView.animate(withDuration: 0.35) { self.canvas.alpha = 0 } }
        at(9.15) {
            self.start()
            self.canvas.alpha = 0
            UIView.animate(withDuration: 0.3) { self.canvas.alpha = 1 }
        }
    }

    /// Static frame of step `s` (screenshots / Reduce Motion).
    private func freeze(_ s: Int) {
        onStep?(min(2, max(0, s)))
        for v in [incoming, outgoing] { v.alpha = 1; v.transform = .identity }
        switch s {
        case 1:
            setMenu(visible: true)
            menuHighlight.alpha = 1
            touch.center = rowPoint
            touch.alpha = 1
        case 2:
            drawer.transform = .identity
            messages.transform = chatLift
            touch.center = gamePoint
            touch.alpha = 1
        case 3...:
            placeChat(sent: true)
            gameBubble.alpha = 1
            gameBubble.transform = .identity
        default:
            break
        }
    }

    private func pop(_ v: UIView, from k: CGFloat = 0.8) {
        v.alpha = 0
        v.transform = CGAffineTransform(scaleX: k, y: k)
        UIMotion.spring(0.55, damping: 0.66, { v.alpha = 1; v.transform = .identity })
    }

    private func bump(_ v: UIView) {
        v.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        UIMotion.spring(0.5, damping: 0.55, { v.transform = .identity })
    }

    private func showTouch(at p: CGPoint) {
        touch.center = p
        touch.transform = CGAffineTransform(scaleX: 1.4, y: 1.4)
        touch.alpha = 0
        UIMotion.spring(0.45, damping: 0.8, { self.touch.alpha = 1; self.touch.transform = .identity })
    }

    private func moveTouch(to p: CGPoint) {
        UIMotion.spring(0.55, damping: 0.85, { self.touch.center = p })
    }

    private func press(_ target: UIView?) {
        UIView.animate(withDuration: 0.12, animations: { self.touch.transform = CGAffineTransform(scaleX: 0.78, y: 0.78) }) { _ in
            UIMotion.spring(0.4, damping: 0.6, { self.touch.transform = .identity })
        }
        if let target { bump(target) }
    }
}

/// A flat chat bubble (Messages colors, both looks).
final class AppChatBubble: UIView {
    static var grayFill: UIColor { Theme.isDay ? UIColor(hex: 0xE9E9EB) : UIColor(hex: 0x2C2B3A) }
    static var grayText: UIColor { Theme.isDay ? Theme.Day.ink : .white }

    init(text: String, outgoing: Bool) {
        super.init(frame: .zero)
        let l = UILabel()
        l.text = text
        l.font = Theme.pro(11.5, .regular)
        l.textColor = outgoing ? .white : Self.grayText
        let w = ceil(l.intrinsicContentSize.width) + 24
        bounds = CGRect(x: 0, y: 0, width: w, height: 27)
        l.frame = bounds.insetBy(dx: 12, dy: 0)
        addSubview(l)
        backgroundColor = outgoing ? UIColor(hex: Theme.isDay ? 0x007AFF : 0x0A84FF) : Self.grayFill
        layer.cornerRadius = 13.5
        layer.cornerCurve = .continuous
    }

    required init?(coder: NSCoder) { fatalError() }
}
