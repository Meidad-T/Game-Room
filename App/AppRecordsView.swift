import UIKit

/// Home screen: "Your record" (lifetime totals + one row per game played) and "Rivals" (the people I've played most
/// recently, with their last avatar + name). Reads a `RecordBook` (the shared App Group book; DEBUG
/// `-appRecords demo` = sample data) and rebuilds itself on `RecordBook.didChange`.
final class AppRecordsSection: UIStackView {
    private let book: RecordBook
    private var observer: NSObjectProtocol?

    /// The book the home screen shows.
    static var book: RecordBook {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "appRecords") == "demo" { return demoBook }
        #endif
        return .shared
    }

    #if DEBUG
    private static let demoBook = RecordDemo.book()
    #endif

    init(book: RecordBook = AppRecordsSection.book) {
        self.book = book
        super.init(frame: .zero)
        axis = .vertical
        alignment = .fill
        observer = NotificationCenter.default.addObserver(forName: RecordBook.didChange, object: book, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
        rebuild()
    }

    required init(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func rebuild() {
        arrangedSubviews.forEach { $0.removeFromSuperview() }
        let header = AppUI.eyebrow("Your record")
        addArrangedSubview(header)
        setCustomSpacing(10, after: header)
        let card = AppRecordCard(book: book)
        addArrangedSubview(card)
        let rivals = book.recentRivals(limit: 5)
        guard !rivals.isEmpty else { return }
        setCustomSpacing(30, after: card)
        let rivalsHeader = AppUI.eyebrow("Rivals")
        addArrangedSubview(rivalsHeader)
        setCustomSpacing(10, after: rivalsHeader)
        addArrangedSubview(AppRivalsCard(rivals: rivals))
    }
}

/// Glass card: Wins / Losses / Draws, a hairline, then one row per game played (most played first).
final class AppRecordCard: UIView {
    init(book: RecordBook) {
        super.init(frame: .zero)
        let glass = AppRecordsUI.glass()
        let stack = UIStackView()
        stack.axis = .vertical
        for v in [glass, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])

        let byGame = book.lifetimeByGame
        let games = GameCatalog.visible
            .compactMap { g -> (AnyGame, WinLoss)? in byGame[g.id].flatMap { $0.played > 0 ? (g, $0) : nil } }
            .sorted { $0.1.played != $1.1.played ? $0.1.played > $1.1.played : $0.0.descriptor.name < $1.0.descriptor.name }
        let total = book.total
        guard total.played > 0 else {
            let empty = UILabel()
            empty.text = "Finish a game in Messages and your wins show up here."
            empty.numberOfLines = 0
            empty.textAlignment = .center
            empty.font = Theme.pro(15, .regular)
            empty.textColor = Theme.P.textDim
            let wrap = AppRecordsUI.inset(empty, h: 20, v: 18)
            stack.addArrangedSubview(wrap)
            return
        }

        let totals = UIStackView(arrangedSubviews: [
            Self.total(total.wins, "Wins"), Self.total(total.losses, "Losses"), Self.total(total.draws, "Draws"),
        ])
        totals.distribution = .fillEqually
        totals.heightAnchor.constraint(equalToConstant: 70).isActive = true
        totals.isAccessibilityElement = true
        totals.accessibilityLabel = "Your record: \(total.spoken)"
        stack.addArrangedSubview(totals)
        guard !games.isEmpty else { return }
        stack.addArrangedSubview(AppRecordsUI.hairline(inset: 16))
        stack.setCustomSpacing(4, after: stack.arrangedSubviews.last!)
        for (g, r) in games { stack.addArrangedSubview(Self.gameRow(g, r)) }
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func total(_ n: Int, _ caption: String) -> UIView {
        let v = UIView()
        let number = UILabel()
        number.text = "\(n)"
        number.font = Theme.digits(26, .bold)
        number.textColor = Theme.P.text
        let label = UILabel()
        label.attributedText = Theme.label(caption, size: 11, color: Theme.P.textFaint)
        for s in [number, label] as [UIView] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            number.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            number.topAnchor.constraint(equalTo: v.topAnchor, constant: 12),
            label.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            label.topAnchor.constraint(equalTo: number.bottomAnchor, constant: 1),
        ])
        return v
    }

    private static func gameRow(_ g: AnyGame, _ r: WinLoss) -> UIView {
        let row = UIView()
        let icon = UIImageView(image: GameArt.icon(for: g, side: 30))
        let name = UILabel()
        name.text = g.descriptor.name
        name.font = Theme.pro(15, .semibold)
        name.textColor = Theme.P.text
        let record = UILabel()
        record.attributedText = AppRecordsUI.record(r)
        record.setContentCompressionResistancePriority(.required, for: .horizontal)
        record.setContentHuggingPriority(.required, for: .horizontal)
        for v in [icon, name, record] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(v) }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 48),
            icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            icon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 30), icon.heightAnchor.constraint(equalToConstant: 30),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 12),
            name.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: record.leadingAnchor, constant: -10),
            record.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            record.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(g.descriptor.name): \(r.spoken)"
        return row
    }
}

/// Glass card: up to 5 people — avatar (or initial), name, their games, my record against them.
final class AppRivalsCard: UIView {
    init(rivals: [RecordBook.RivalSummary]) {
        super.init(frame: .zero)
        let glass = AppRecordsUI.glass()
        let stack = UIStackView()
        stack.axis = .vertical
        for v in [glass, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for (i, r) in rivals.enumerated() {
            if i > 0 { stack.addArrangedSubview(AppRecordsUI.hairline(inset: 66)) }
            stack.addArrangedSubview(Self.row(r))
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func row(_ r: RecordBook.RivalSummary) -> UIView {
        let row = UIView()
        let profile = PlayerProfile(wire: r.profile)
        let face = AppRecordsUI.face(profile, side: 36)
        let name = UILabel()
        name.text = profile.name ?? "Friend"
        name.font = Theme.pro(15, .semibold)
        name.textColor = Theme.P.text
        let games = UILabel()
        let top = r.games.filter { $0.value.played > 0 }
            .sorted { $0.value.played != $1.value.played ? $0.value.played > $1.value.played : $0.key < $1.key }
            .compactMap { GameCatalog.game(id: $0.key)?.descriptor.name }
        games.text = top.prefix(2).joined(separator: " · ")
        games.font = Theme.pro(12, .regular)
        games.textColor = Theme.P.textFaint
        let texts = UIStackView(arrangedSubviews: [name, games])
        texts.axis = .vertical
        texts.spacing = 1
        games.isHidden = top.isEmpty
        let record = UILabel()
        record.attributedText = AppRecordsUI.record(r.record)
        record.setContentCompressionResistancePriority(.required, for: .horizontal)
        record.setContentHuggingPriority(.required, for: .horizontal)
        for v in [face, texts, record] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; row.addSubview(v) }
        NSLayoutConstraint.activate([
            row.heightAnchor.constraint(equalToConstant: 56),
            face.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 16),
            face.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            face.widthAnchor.constraint(equalToConstant: 36), face.heightAnchor.constraint(equalToConstant: 36),
            texts.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 14),
            texts.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: record.leadingAnchor, constant: -10),
            record.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -16),
            record.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(name.text ?? "Friend"): you \(r.record.spoken)"
        return row
    }
}

/// Shared bits of the records cards.
enum AppRecordsUI {
    static func glass() -> GlassView {
        let g = GlassView()
        g.cornerRadius = 24
        g.tintAlpha = Theme.pick(0.22, 0.35)
        g.isUserInteractionEnabled = false
        return g
    }

    /// "5–3" in monospaced semibold, plus " · 1 draw" in the faint color when there are draws.
    static func record(_ r: WinLoss) -> NSAttributedString {
        let out = NSMutableAttributedString(string: "\(r.wins)–\(r.losses)",
                                            attributes: [.font: Theme.digits(15, .semibold), .foregroundColor: Theme.P.text])
        if r.draws > 0 {
            out.append(NSAttributedString(string: " · \(r.draws) draw\(r.draws == 1 ? "" : "s")",
                                          attributes: [.font: Theme.pro(13, .regular), .foregroundColor: Theme.P.textFaint]))
        }
        return out
    }

    static func hairline(inset: CGFloat) -> UIView {
        let wrap = UIView()
        let line = UIView()
        line.backgroundColor = Theme.P.cardEdge
        line.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(line)
        NSLayoutConstraint.activate([
            wrap.heightAnchor.constraint(equalToConstant: 0.5),
            line.topAnchor.constraint(equalTo: wrap.topAnchor), line.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            line.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset),
            line.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -16),
        ])
        return wrap
    }

    static func inset(_ v: UIView, h: CGFloat, v vertical: CGFloat) -> UIView {
        let wrap = UIView()
        v.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(v)
        NSLayoutConstraint.activate([
            v.topAnchor.constraint(equalTo: wrap.topAnchor, constant: vertical),
            v.bottomAnchor.constraint(equalTo: wrap.bottomAnchor, constant: -vertical),
            v.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: h),
            v.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -h),
        ])
        return wrap
    }

    /// Round avatar with a hairline ring, or a glass disc with the name's initial (person glyph without a name).
    static func face(_ p: PlayerProfile, side: CGFloat) -> UIView {
        // Start at the final size: the fill's autoresizing would otherwise double it when a zero-size disc grows.
        let disc = UIView(frame: CGRect(x: 0, y: 0, width: side, height: side))
        disc.layer.cornerRadius = side / 2
        disc.clipsToBounds = true
        disc.layer.borderWidth = 0.75
        disc.layer.borderColor = Theme.pick(UIColor(white: 1, alpha: 0.18), UIColor(white: 0, alpha: 0.08)).cgColor
        let fill: UIView
        if let parts = p.avatar {
            fill = UIImageView(image: AvatarRenderer.image(parts, diameter: side))
        } else {
            let glass = GlassView()
            glass.isCapsule = true
            glass.tintAlpha = 0.2
            glass.hairline = .clear
            let initial = UILabel()
            initial.text = p.name?.first.map { String($0).uppercased() }
            initial.font = Theme.pro(15, .semibold)
            initial.textColor = Theme.P.textDim
            initial.textAlignment = .center
            initial.frame = CGRect(x: 0, y: 0, width: side, height: side)
            initial.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            glass.addSubview(initial)
            fill = glass
        }
        fill.frame = CGRect(x: 0, y: 0, width: side, height: side)
        fill.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        disc.addSubview(fill)
        return disc
    }
}
