import UIKit

// Live message bubbles (FLOW lane), UI side: the pure text/layout model, the CoreGraphics renderer (same card art as
// the spoiler-free template, `BubbleRenderer.backdrop` / `iconTile`) and the view a transcript instance shows.

/// What one live bubble says. Pure (unit-tested): built from a `LiveBubbleState` + the verified summary.
public struct LiveBubbleModel: Equatable {
    public enum Glyph: Equatable { case none, crown, cross, draw }
    public enum PillTone: Equatable { case neutral, gold }
    public struct ScoreRow: Equatable {
        public var name: String
        public var score: String
        public var seat: Seat
        public var isLocal: Bool
    }

    public var state: LiveBubbleState
    public var gameID: String
    public var gameName: String
    /// Small tracked-caps line above the headline.
    public var eyebrow: String
    public var headline: String
    public var detail: String?
    public var pill: String?
    public var pillTone: PillTone
    public var glyph: Glyph
    /// nil = no score drawn (unwatched, problems, loading, earlier).
    public var scoreRows: [ScoreRow]?
    /// Featured player (the one I'm playing with): wire profile ("" = none) and seat (ring color).
    public var avatarProfile: String
    public var avatarSeat: Seat?
    /// Letter on the seat disc when that player has no avatar.
    public var avatarInitial: String?
    public var accessibilityText: String

    /// Every string the bubble draws (spoiler tests).
    public var allText: [String] {
        [eyebrow, headline, detail, pill].compactMap { $0 } + (scoreRows ?? []).flatMap { [$0.name, $0.score] }
    }

    /// Display name for a seat: "You" for mine, else the profile name, else `fallback`.
    static func name(of seat: Seat?, in s: LiveBubbleSummary?, me: Seat?, fallback: String) -> String {
        guard let seat else { return fallback }
        if seat == me { return "You" }
        return PlayerProfile(wire: s?.profile(of: seat) ?? "").name ?? fallback
    }

    public static func make(_ state: LiveBubbleState, summary s: LiveBubbleSummary?, gameName: String, gameID: String,
                            localPlayerID: String, localProfile: String, sentByMe: Bool) -> LiveBubbleModel {
        let me = s.flatMap { LiveBubbleState.localSeat($0, localPlayerID: localPlayerID, sentByMe: sentByMe) }
        let seats = s?.players.count ?? 2
        // The player I'm playing with (spectators: whoever moved last).
        let other: Seat? = {
            guard let s else { return nil }
            if let me { return (0..<seats).first { $0 != me } }
            return s.lastMover ?? s.activeSeat
        }()
        let otherName = name(of: other, in: s, me: me, fallback: "Your friend")
        let spectator = { (seat: Seat?) in name(of: seat, in: s, me: me, fallback: seat.map { "Player \($0 + 1)" } ?? "Someone") }

        var m = LiveBubbleModel(state: state, gameID: gameID, gameName: gameName, eyebrow: gameName, headline: gameName,
                                detail: nil, pill: nil, pillTone: .neutral, glyph: .none, scoreRows: nil,
                                avatarProfile: "", avatarSeat: nil, avatarInitial: nil, accessibilityText: "")
        switch state {
        case .loading:
            m.eyebrow = "Game Room"
        case .problem(.unknownGame):
            m.eyebrow = "Game Room"; m.headline = "New game"; m.detail = "Update Game Room to play"
        case .problem(.needsUpdate):
            m.headline = "Update to play"; m.detail = "This match needs the latest Game Room"
        case .problem(.unverifiable):
            m.pill = "Tap to open"
        case .unwatched:
            m.headline = "\(otherName) played"; m.pill = "Tap to watch"
        case .challenge:
            m.headline = "\(otherName) challenged you"; m.pill = "Tap to watch"
        case .unwatchedFinished:
            m.headline = "Match over"; m.pill = "Tap to see who won"
        case .earlier:
            m.headline = "Earlier turn"; m.detail = "Open the latest message"
        case .yourTurn:
            m.headline = "Your turn"; m.pill = "Tap to play"
        case .waiting:
            m.headline = other == nil ? "Waiting" : "Waiting for \(otherName == "Your friend" ? "your friend" : otherName)"
        case .spectating:
            m.headline = "\(spectator(s?.activeSeat)) to play"
        case .won:
            m.headline = "You win"; m.glyph = .crown; m.pill = "Final"; m.pillTone = .gold
        case .lost:
            m.headline = "You lost"; m.glyph = .cross; m.pill = "Final"
        case .draw:
            m.headline = "Draw"; m.glyph = .draw; m.pill = "Final"
        case .finishedSpectator:
            if case .win(let w)? = s?.result { m.headline = "\(spectator(w)) wins" } else { m.headline = "Match over" }
            m.pill = "Final"
        }

        // Scores (and the status when a game has no per-seat scores) only once this phone has watched the moves.
        if state.showsScore, let s {
            let rows = (0..<seats).map { seat in
                ScoreRow(name: name(of: seat, in: s, me: me, fallback: me == nil ? "Player \(seat + 1)" : "Friend"),
                         score: seat < s.scores.count ? s.scores[seat] : "", seat: seat, isLocal: seat == me)
            }
            if rows.count >= 2, rows.contains(where: { !$0.score.isEmpty }) {
                m.scoreRows = rows
            } else if m.detail == nil, let st = s.status, !st.isEmpty {
                m.detail = st
            }
        }

        // Featured avatar: the other player (never a spoiler: the sender is visible in the chat anyway).
        if s != nil, state != .loading, let other {
            m.avatarSeat = other
            m.avatarProfile = other == me ? PlayerProfile.sanitizedWire(localProfile) : (s?.profile(of: other) ?? "")
            let n = PlayerProfile(wire: m.avatarProfile).name
            m.avatarInitial = n.map { String($0.prefix(1)).uppercased() }
        }

        let score = m.scoreRows.map { $0.map { "\($0.name) \($0.score)" }.joined(separator: ", ") }
        m.accessibilityText = [gameName, m.headline, score, m.detail, m.pill].compactMap { $0 }.joined(separator: ". ")
        return m
    }
}

/// Draws a live bubble: the template's sky/hills card + icon tile, the featured player's avatar on the tile, and a
/// text column (eyebrow, glyph + headline, seat-colored score line, pill or detail). One fixed 3:2 size for every state
/// (Messages can't be asked to resize a live bubble later).
enum LiveBubbleRenderer {
    static let size = BubbleRenderer.size

    /// `contentSizeThatFits`: width = min(max.width, 300), 3:2, clamped to the max height.
    static func fittingSize(_ max: CGSize) -> CGSize {
        var w = min(max.width, size.width)
        var h = (w * size.height / size.width).rounded(.down)
        if max.height > 0, h > max.height { h = max.height; w = (h * size.width / size.height).rounded(.down) }
        return CGSize(width: Swift.max(0, w), height: Swift.max(0, h))
    }

    /// Where the result glyph sits (design coordinates, 300x200) — the view pops it in as an overlay.
    static func glyphRect(_ m: LiveBubbleModel) -> CGRect? { layout(m).glyph }

    private struct Layout {
        var icon: CGRect
        var badge: CGRect
        var textX: CGFloat
        var textW: CGFloat
        var eyebrowY: CGFloat
        var headline: NSAttributedString
        var headlineRect: CGRect
        var glyph: CGRect?
        var scoreLine: NSAttributedString?
        var scoreY: CGFloat
        var detail: NSAttributedString?
        var detailY: CGFloat
        var pill: CGRect?
        var pillLabel: NSAttributedString?
    }

    static func glyphColor(_ g: LiveBubbleModel.Glyph) -> UIColor {
        switch g {
        case .crown: return Theme.pick(Theme.Dusk.gold, Theme.Day.gold.shade(-0.3))   // deeper amber: readable on the pale sky
        case .cross, .draw, .none: return Theme.pick(UIColor(white: 1, alpha: 0.62), Theme.Day.ink.withAlphaComponent(0.5))
        }
    }

    static func glyphImage(_ g: LiveBubbleModel.Glyph, pointSize: CGFloat) -> UIImage? {
        let name: String
        switch g {
        case .crown: name = "crown.fill"
        case .cross: name = "xmark.circle"
        case .draw: name = "equal.circle"
        case .none: return nil
        }
        let cfg = UIImage.SymbolConfiguration(pointSize: pointSize, weight: g == .crown ? .semibold : .medium)
        return UIImage(systemName: name, withConfiguration: cfg)?.withTintColor(glyphColor(g), renderingMode: .alwaysOriginal)
    }

    private static func layout(_ m: LiveBubbleModel) -> Layout {
        let rect = CGRect(origin: .zero, size: size)
        let day = Theme.isDay
        let ink = day ? Theme.Day.ink : UIColor.white
        let side: CGFloat = 88
        let icon = CGRect(x: 22, y: (rect.height - side) / 2 - 6, width: side, height: side)
        let bd: CGFloat = 38
        let badge = CGRect(x: icon.maxX - bd * 0.62, y: icon.maxY - bd * 0.62, width: bd, height: bd)
        let x = badge.maxX + 14, w = rect.width - x - 16

        // Headline: glyph + bold text, up to two lines, shrinks to fit.
        let glyphSide: CGFloat = m.glyph == .none ? 0 : 24
        let glyphGap: CGFloat = m.glyph == .none ? 0 : 7
        let headColor: UIColor = m.glyph == .crown ? glyphColor(.crown) : ink
        var fontSize: CGFloat = m.headline.count > 16 ? 19 : 23
        func head(_ fs: CGFloat) -> NSAttributedString {
            NSAttributedString(string: m.headline, attributes: [
                .font: Theme.pro(fs, .bold), .foregroundColor: headColor,
                .paragraphStyle: { let p = NSMutableParagraphStyle(); p.lineHeightMultiple = 0.92; p.lineBreakMode = .byWordWrapping; return p }(),
            ])
        }
        var headline = head(fontSize)
        let headW = w - glyphSide - glyphGap
        func height(_ s: NSAttributedString) -> CGFloat {
            ceil(s.boundingRect(with: CGSize(width: headW, height: 200), options: [.usesLineFragmentOrigin], context: nil).height)
        }
        func longestWord(_ s: NSAttributedString) -> CGFloat {
            m.headline.split(separator: " ").map { NSAttributedString(string: String($0), attributes: s.attributes(at: 0, effectiveRange: nil)).size().width }.max() ?? 0
        }
        while (height(headline) > fontSize * 2.1 || longestWord(headline) > headW), fontSize > 14 {
            fontSize -= 1
            headline = head(fontSize)
        }
        let headH = min(height(headline), ceil(fontSize * 2.1))

        let eyebrowH: CGFloat = 13
        var scoreLine = m.scoreRows.map { scoreText($0, size: 14) }
        if let rows = m.scoreRows {
            var fs: CGFloat = 14
            while let s = scoreLine, s.size().width > w, fs > 10 { fs -= 0.5; scoreLine = scoreText(rows, size: fs) }
        }
        let scoreH = scoreLine.map { ceil($0.size().height) } ?? 0
        let detail = m.detail.map {
            NSAttributedString(string: $0, attributes: [.font: Theme.pro(13, .regular),
                                                        .foregroundColor: ink.withAlphaComponent(day ? 0.62 : 0.7)])
        }
        let detailH = detail.map { ceil($0.boundingRect(with: CGSize(width: w, height: 60), options: [.usesLineFragmentOrigin], context: nil).height) } ?? 0
        let pillLabel = m.pill.map { Theme.label($0, size: 10.5, color: pillTextColor(m.pillTone)) }
        let pillSize = pillLabel.map { CGSize(width: min(w, $0.size().width + 22), height: 24) }

        var total = eyebrowH + 5 + headH
        if scoreLine != nil { total += 7 + scoreH }
        if detail != nil { total += 5 + detailH }
        if let pillSize { total += 11 + pillSize.height }
        var y = (icon.midY + 3) - total / 2
        let eyebrowY = y
        y += eyebrowH + 5
        let headlineRect = CGRect(x: x + glyphSide + glyphGap, y: y, width: headW, height: headH + 2)
        let firstLine = min(headH, ceil(fontSize * 1.05))
        let glyph = m.glyph == .none ? nil : CGRect(x: x, y: y + (firstLine - glyphSide) / 2, width: glyphSide, height: glyphSide)
        y += headH
        var scoreY: CGFloat = 0, detailY: CGFloat = 0
        if scoreLine != nil { y += 7; scoreY = y; y += scoreH }
        if detail != nil { y += 5; detailY = y; y += detailH }
        var pill: CGRect?
        if let pillSize { y += 11; pill = CGRect(origin: CGPoint(x: x, y: y), size: pillSize) }
        return Layout(icon: icon, badge: badge, textX: x, textW: w, eyebrowY: eyebrowY, headline: headline,
                      headlineRect: headlineRect, glyph: glyph, scoreLine: scoreLine, scoreY: scoreY, detail: detail,
                      detailY: detailY, pill: pill, pillLabel: pillLabel)
    }

    private static func pillTextColor(_ t: LiveBubbleModel.PillTone) -> UIColor {
        t == .gold ? Theme.Dusk.ink : .white
    }

    /// "● You  3    ● Dana  2" — seat dots, names at 70%, bold monospaced scores.
    static func scoreText(_ rows: [LiveBubbleModel.ScoreRow], size: CGFloat) -> NSAttributedString {
        let day = Theme.isDay
        let out = NSMutableAttributedString()
        for (i, r) in rows.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "    ", attributes: [.font: Theme.pro(size, .regular)])) }
            out.append(NSAttributedString(string: "\u{25CF} ", attributes: [
                .font: Theme.pro(size * 0.6, .regular), .foregroundColor: Theme.seatColor(r.seat), .baselineOffset: size * 0.16,
            ]))
            let name = r.name.count > 10 ? String(r.name.prefix(9)) + "…" : r.name
            out.append(NSAttributedString(string: name + "  ", attributes: [
                .font: Theme.pro(size, .medium),
                .foregroundColor: day ? Theme.Day.ink.withAlphaComponent(0.62) : UIColor(white: 1, alpha: 0.72),
            ]))
            out.append(NSAttributedString(string: r.score.isEmpty ? "–" : r.score, attributes: [
                .font: Theme.digits(size + 1, .bold), .foregroundColor: day ? Theme.Day.ink : UIColor.white,
            ]))
        }
        return out
    }

    /// The bubble image (300x200 design size). `includeGlyph: false` leaves the result glyph to an overlay (pop-in).
    @MainActor static func image(_ m: LiveBubbleModel, scale: CGFloat = 0, includeGlyph: Bool = true,
                                 iconDrawer: ((CGContext, CGRect) -> Void)?, accent: UInt32?) -> UIImage {
        let l = layout(m)
        return GameArt.image(size: size, scale: scale, opaque: true) { ctx, rect in
            let day = Theme.isDay
            let ink = day ? Theme.Day.ink : UIColor.white
            BubbleRenderer.backdrop(ctx, rect)
            // A win warms the scene with a soft gold glow behind the tile (flat, no gloss).
            if m.glyph == .crown {
                FlatArt.glow(ctx, center: CGPoint(x: l.icon.midX, y: l.icon.midY), radius: rect.width * 0.62,
                             color: Theme.pick(Theme.Dusk.gold, Theme.Day.gold), strength: day ? 0.32 : 0.26)
            }
            let accentColor = accent.map { UIColor(hex: $0) } ?? Theme.P.glow
            BubbleRenderer.iconTile(ctx, l.icon, accent: accentColor) { c, r in
                if let iconDrawer { iconDrawer(c, r) } else { GameArt.duskTile(c, r) }
            }
            if m.avatarSeat != nil { drawBadge(ctx, l.badge, m) }

            UIGraphicsPushContext(ctx)
            let eyebrow = Theme.label(m.eyebrow, size: 10.5, color: ink.withAlphaComponent(day ? 0.5 : 0.6))
            var eb = eyebrow
            if eyebrow.size().width > l.textW {
                eb = Theme.label(String(m.eyebrow.prefix(18)) + "…", size: 10, color: ink.withAlphaComponent(day ? 0.5 : 0.6))
            }
            eb.draw(at: CGPoint(x: l.textX, y: l.eyebrowY))
            if includeGlyph, let g = l.glyph, let img = glyphImage(m.glyph, pointSize: 20) {
                img.draw(in: fit(img.size, in: g))
            }
            l.headline.draw(with: l.headlineRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            if let s = l.scoreLine {
                s.draw(with: CGRect(x: l.textX, y: l.scoreY, width: l.textW, height: 40),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], context: nil)
            }
            if let d = l.detail {
                d.draw(with: CGRect(x: l.textX, y: l.detailY, width: l.textW, height: 40), options: [.usesLineFragmentOrigin], context: nil)
            }
            if let p = l.pill, let label = l.pillLabel {
                let path = UIBezierPath(roundedRect: p, cornerRadius: p.height / 2)
                if m.pillTone == .gold {
                    (day ? Theme.Day.gold : Theme.Dusk.gold).setFill()
                    path.fill()
                } else if day {
                    Theme.Day.ink.setFill()
                    path.fill()
                } else {
                    UIColor(white: 1, alpha: 0.14).setFill()
                    path.fill()
                    UIColor(white: 1, alpha: 0.22).setStroke()
                    path.lineWidth = 0.75
                    path.stroke()
                }
                let ls = label.size()
                label.draw(at: CGPoint(x: p.midX - ls.width / 2 + 0.7, y: p.midY - ls.height / 2))
            }
            UIGraphicsPopContext()
        }
    }

    /// The featured player's avatar (or initial / person glyph) in a seat-colored ring at the tile's corner.
    private static func drawBadge(_ ctx: CGContext, _ r: CGRect, _ m: LiveBubbleModel) {
        let day = Theme.isDay
        let seat = Theme.seatColor(m.avatarSeat ?? 1)
        ctx.saveGState()
        // Separation ring in the backdrop's color, so the badge reads on top of the tile.
        ctx.setShadow(offset: CGSize(width: 0, height: day ? 1.5 : 2), blur: day ? 5 : 7,
                      color: UIColor(white: 0, alpha: day ? 0.12 : 0.3).cgColor)
        ctx.setFillColor((day ? UIColor.white : Theme.Dusk.skyTop).cgColor)
        ctx.fillEllipse(in: r)
        ctx.restoreGState()
        let ringR = r.insetBy(dx: 2.5, dy: 2.5)
        ctx.setStrokeColor(seat.cgColor)
        ctx.setLineWidth(2.25)
        ctx.strokeEllipse(in: ringR.insetBy(dx: 1.1, dy: 1.1))
        let inner = ringR.insetBy(dx: 3.5, dy: 3.5)
        if let img = AvatarRenderer.image(code: m.avatarProfile, diameter: inner.width) {
            img.draw(in: inner)
            return
        }
        ctx.setFillColor((day ? seat.withAlphaComponent(0.18) : seat.withAlphaComponent(0.22)).cgColor)
        ctx.fillEllipse(in: inner)
        let color = day ? seat.shade(-0.12) : seat.shade(0.35)
        if let letter = m.avatarInitial {
            GameArt.drawText(letter, font: Theme.pro(inner.height * 0.5, .bold), color: color,
                             center: CGPoint(x: inner.midX, y: inner.midY), in: ctx, shadow: false)
        } else if let p = UIImage(systemName: "person.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: inner.height * 0.46, weight: .semibold))?
                    .withTintColor(color, renderingMode: .alwaysOriginal) {
            p.draw(in: fit(p.size, in: inner.insetBy(dx: inner.width * 0.24, dy: inner.height * 0.24)))
        }
    }

    static func fit(_ s: CGSize, in r: CGRect) -> CGRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = min(r.width / s.width, r.height / s.height)
        return CGRect(x: r.midX - s.width * k / 2, y: r.midY - s.height * k / 2, width: s.width * k, height: s.height * k)
    }
}

/// The transcript view: the rendered bubble (aspect-fill), the result glyph as an overlay that pops in once per
/// message, a light press on tap. Everything else (decode, state) lives in the container.
public final class LiveBubbleView: UIView {
    public var onTap: (() -> Void)?
    private let imageView = UIImageView()
    private let glyphView = UIImageView()
    private(set) var model: LiveBubbleModel?
    private var renderedMode: ThemeMode?
    private var renderedGame: String?
    /// Tags whose crown already popped in this process.
    private static var celebrated = Set<String>()

    public override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        layer.cornerCurve = .continuous
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(imageView)
        glyphView.contentMode = .scaleAspectFit
        addSubview(glyphView)
        isAccessibilityElement = true
        accessibilityTraits = .button
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Renders `m` in the current look. `animated`: cross-dissolve when the content changed; `celebrateTag`: pop the
    /// crown in (once per tag per process).
    @MainActor public func configure(_ m: LiveBubbleModel, game: AnyGame?, animated: Bool, celebrateTag: String? = nil) {
        let changed = m != model || renderedMode != Theme.mode || renderedGame != game?.id
        guard changed else { return }
        let first = model == nil
        model = m
        renderedMode = Theme.mode
        renderedGame = game?.id
        let img = LiveBubbleRenderer.image(m, includeGlyph: false,
                                           iconDrawer: game.map { g in { g.drawIcon(in: $0, rect: $1) } },
                                           accent: game?.descriptor.accent)
        if animated, !first {
            UIView.transition(with: imageView, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: { self.imageView.image = img })
        } else {
            imageView.image = img
        }
        glyphView.image = LiveBubbleRenderer.glyphImage(m.glyph, pointSize: 40)
        glyphView.isHidden = glyphView.image == nil
        accessibilityLabel = m.accessibilityText
        setNeedsLayout()
        layoutIfNeeded()
        if m.glyph == .crown, let tag = celebrateTag, !Self.celebrated.contains(tag) {
            Self.celebrated.insert(tag)
            popGlyph()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        guard let m = model, let g = LiveBubbleRenderer.glyphRect(m) else { return }
        // Aspect-fill mapping from the 300x200 design.
        let k = max(bounds.width / LiveBubbleRenderer.size.width, bounds.height / LiveBubbleRenderer.size.height)
        let ox = (bounds.width - LiveBubbleRenderer.size.width * k) / 2
        let oy = (bounds.height - LiveBubbleRenderer.size.height * k) / 2
        let t = glyphView.transform
        glyphView.transform = .identity
        glyphView.frame = CGRect(x: ox + g.minX * k, y: oy + g.minY * k, width: g.width * k, height: g.height * k)
        glyphView.transform = t
    }

    private func popGlyph() {
        glyphView.alpha = 0
        glyphView.transform = CGAffineTransform(scaleX: 0.3, y: 0.3).rotated(by: -0.25)
        UIMotion.spring(0.6, delay: 0.25, damping: 0.55, velocity: 0.6, {
            self.glyphView.alpha = 1
            self.glyphView.transform = .identity
        })
    }

    @objc private func tapped() {
        Haptics.impact(.light)
        UIView.animate(withDuration: 0.09, animations: { self.transform = CGAffineTransform(scaleX: 0.97, y: 0.97) }) { _ in
            UIMotion.spring(0.35, damping: 0.6, { self.transform = .identity })
        }
        onTap?()
    }
}

/// The user's "Live bubbles" switch (home-screen app Settings), shared through the App Group defaults.
public enum LiveBubbleSettings {
    /// On by default.
    public static var isEnabled: Bool {
        get { SharedDefaults.store.object(forKey: LiveBubbles.settingKey) as? Bool ?? true }
        set { SharedDefaults.store.set(newValue, forKey: LiveBubbles.settingKey) }
    }
}
