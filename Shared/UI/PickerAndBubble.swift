import UIKit

/// Draws the image + captions of the message bubble (same for every game, using the game's icon art).
/// The image is a small dusk card: the game's icon, "GAME ROOM", the game name, the score and a status pill.
/// It must read well on its own — the friend may not have Game Room installed yet.
enum BubbleRenderer {
    static let size = CGSize(width: 300, height: 200)

    static func content(descriptor: GameDescriptor, board: Scoreboard, phase: MatchPhase,
                        iconDrawer: @escaping (CGContext, CGRect) -> Void) -> BubbleContent {
        let scores = board.lines.map(\.score).joined(separator: " – ")
        let hasScores = board.lines.count >= 2 && board.lines.contains { !$0.score.isEmpty }
        let img = image(descriptor: descriptor, scores: hasScores ? scores : nil, finished: phase.isFinished,
                        iconDrawer: iconDrawer)
        let sub: String
        if phase.isFinished {
            sub = hasScores ? "Final · \(scores)" : "Final"
        } else {
            sub = board.status.map { "Your move · \($0)" } ?? "Your move"
        }
        return BubbleContent(image: img, caption: descriptor.name, subcaption: sub,
                             trailingCaption: phase.isFinished ? "Rematch?" : "Tap to play",
                             summary: phase.isFinished ? "Finished a game of \(descriptor.name)" : "Played a turn of \(descriptor.name)")
    }

    static func image(descriptor: GameDescriptor, scores: String?, finished: Bool,
                      iconDrawer: (CGContext, CGRect) -> Void) -> UIImage {
        GameArt.image(size: size, scale: 3, opaque: true) { ctx, rect in
            let accent = UIColor(hex: descriptor.accent)
            // Scene: dusk sky, warm low glow, a few stars, two soft hill layers.
            FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: UIColor(hex: 0x231F48), low: UIColor(hex: 0x4A3A6C))
            FlatArt.glow(ctx, center: CGPoint(x: rect.width * 0.74, y: rect.height * 1.02), radius: rect.width * 0.75,
                         color: Theme.Dusk.horizon, strength: 0.5)
            FlatArt.stars(ctx, rect, count: 26, seed: 3, maxY: rect.height * 0.62)
            FlatArt.hills(ctx, rect, baseline: rect.height * 0.9, amplitude: rect.height * 0.07,
                          color: Theme.Dusk.farHill.withAlphaComponent(0.9), seed: 5, bumps: 3)
            FlatArt.hills(ctx, rect, baseline: rect.height * 0.99, amplitude: rect.height * 0.05,
                          color: Theme.Dusk.nearHill, seed: 9, bumps: 2)

            // Icon with a soft accent halo.
            let side: CGFloat = 100
            let icon = CGRect(x: 24, y: (rect.height - side) / 2 - 4, width: side, height: side)
            FlatArt.glow(ctx, center: CGPoint(x: icon.midX, y: icon.midY), radius: side * 0.95, color: accent, strength: 0.28)
            let iconPath = UIBezierPath(roundedRect: icon, cornerRadius: side * 0.23).cgPath
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 14, color: UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.addPath(iconPath)
            ctx.setFillColor(Theme.Dusk.ink.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(iconPath)
            ctx.clip()
            iconDrawer(ctx, icon)
            ctx.restoreGState()
            ctx.addPath(UIBezierPath(roundedRect: icon.insetBy(dx: 0.5, dy: 0.5), cornerRadius: side * 0.23).cgPath)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.14).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()

            // Text column.
            let x = icon.maxX + 20, w = rect.width - x - 18
            let eyebrow = Theme.label("Game Room", size: 9.5, color: UIColor(white: 1, alpha: 0.55))
            let name = NSAttributedString(string: descriptor.name, attributes: [
                .font: Theme.pro(descriptor.name.count > 12 ? 19 : 22, .bold), .foregroundColor: UIColor.white,
                .paragraphStyle: { let p = NSMutableParagraphStyle(); p.lineHeightMultiple = 0.92; return p }(),
            ])
            let nameH = ceil(name.boundingRect(with: CGSize(width: w, height: 60), options: [.usesLineFragmentOrigin],
                                               context: nil).height)
            var scoreText: NSAttributedString?
            if let scores {
                var size: CGFloat = 30
                var s = NSAttributedString(string: scores, attributes: [.font: Theme.digits(size, .heavy), .foregroundColor: UIColor.white])
                while s.size().width > w, size > 14 {
                    size -= 2
                    s = NSAttributedString(string: scores, attributes: [.font: Theme.digits(size, .heavy), .foregroundColor: UIColor.white])
                }
                scoreText = s
            }
            let pillText = finished ? "Final" : "Your move"
            let pillLabel = Theme.label(pillText, size: 9.5, color: finished ? Theme.Dusk.ink : .white)
            let pillSize = CGSize(width: pillLabel.size().width + 20, height: 22)

            let eyebrowH = eyebrow.size().height
            let scoreH = scoreText.map { ceil($0.size().height) } ?? 0
            let total = eyebrowH + 4 + nameH + (scoreText == nil ? 0 : 6 + scoreH) + 10 + pillSize.height
            var y = icon.midY - total / 2

            UIGraphicsPushContext(ctx)
            eyebrow.draw(at: CGPoint(x: x, y: y))
            y += eyebrowH + 4
            name.draw(with: CGRect(x: x, y: y, width: w, height: nameH + 2), options: [.usesLineFragmentOrigin], context: nil)
            y += nameH
            if let scoreText {
                y += 6
                scoreText.draw(at: CGPoint(x: x, y: y))
                y += scoreH
            }
            y += 10
            let pill = CGRect(origin: CGPoint(x: x, y: y), size: pillSize)
            let pillPath = UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2)
            if finished {
                Theme.Dusk.gold.setFill()
                pillPath.fill()
            } else {
                UIColor(white: 1, alpha: 0.14).setFill()
                pillPath.fill()
                UIColor(white: 1, alpha: 0.22).setStroke()
                pillPath.lineWidth = 0.75
                pillPath.stroke()
            }
            let ls = pillLabel.size()
            pillLabel.draw(at: CGPoint(x: pill.midX - ls.width / 2 + 0.7, y: pill.midY - ls.height / 2))
            UIGraphicsPopContext()
        }
    }
}

/// Grid of game icons grouped by category. Used in the Messages drawer and in the Lab.
/// Each game sits on a subtle glass card; sections get tracked-caps headers.
public final class GamePickerView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    public var onPick: ((AnyGame) -> Void)?
    private var sections: [(GameCategory, [AnyGame])] = []
    private var collection: UICollectionView!

    public init(games: [AnyGame], topInset: CGFloat = 0) {
        super.init(frame: .zero)
        var grouped: [(GameCategory, [AnyGame])] = []
        for cat in GameCategory.allCases {
            let g = games.filter { $0.descriptor.category == cat }
            if !g.isEmpty { grouped.append((cat, g)) }
        }
        sections = grouped

        let layout = UICollectionViewCompositionalLayout { _, env in
            let width = env.container.effectiveContentSize.width
            let inset: CGFloat = 16, spacing: CGFloat = 10
            let cols = max(3, min(6, Int((width - inset * 2 + spacing) / (78 + spacing))))
            let tile = floor((width - inset * 2 - spacing * CGFloat(cols - 1)) / CGFloat(cols))
            let height = tile + 24
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(tile), heightDimension: .absolute(height)))
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height)),
                repeatingSubitem: item, count: cols)
            group.interItemSpacing = .fixed(spacing)
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: inset, bottom: 18, trailing: inset)
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(30)),
                elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
            section.boundarySupplementaryItems = [header]
            return section
        }

        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
        collection.delaysContentTouches = false
        collection.contentInset.top = topInset
        collection.register(GameCell.self, forCellWithReuseIdentifier: "g")
        collection.register(HeaderView.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
                            withReuseIdentifier: "h")
        collection.translatesAutoresizingMaskIntoConstraints = false
        addSubview(collection)
        NSLayoutConstraint.activate([
            collection.topAnchor.constraint(equalTo: topAnchor),
            collection.bottomAnchor.constraint(equalTo: bottomAnchor),
            collection.leadingAnchor.constraint(equalTo: leadingAnchor),
            collection.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    public func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].1.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "g", for: indexPath) as! GameCell
        cell.configure(sections[indexPath.section].1[indexPath.item])
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                               at indexPath: IndexPath) -> UICollectionReusableView {
        let h = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "h", for: indexPath) as! HeaderView
        h.label.attributedText = Theme.label(sections[indexPath.section].0.rawValue, size: 11,
                                             color: UIColor(white: 1, alpha: 0.5))
        return h
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onPick?(sections[indexPath.section].1[indexPath.item])
    }

    private final class GameCell: UICollectionViewCell {
        private let card = UIView()
        private let icon = UIImageView()
        private let title = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            card.backgroundColor = UIColor(white: 1, alpha: 0.05)
            card.layer.cornerRadius = 20
            card.layer.cornerCurve = .continuous
            card.layer.borderWidth = 0.75
            card.layer.borderColor = UIColor(white: 1, alpha: 0.08).cgColor
            icon.layer.cornerCurve = .continuous
            title.font = Theme.pro(12, .semibold)
            title.textColor = UIColor(white: 1, alpha: 0.88)
            title.textAlignment = .center
            title.adjustsFontSizeToFitWidth = true
            title.minimumScaleFactor = 0.75
            for v in [card, icon, title] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
            NSLayoutConstraint.activate([
                card.topAnchor.constraint(equalTo: contentView.topAnchor),
                card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                icon.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
                icon.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                icon.widthAnchor.constraint(equalTo: contentView.widthAnchor, constant: -22),
                icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
                title.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 7),
                title.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 4),
                title.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            ])
            isAccessibilityElement = true
            accessibilityTraits = .button
        }

        required init?(coder: NSCoder) { fatalError() }

        func configure(_ game: AnyGame) {
            icon.image = GameArt.icon(for: game, side: 72)
            title.text = game.descriptor.name
            accessibilityLabel = game.descriptor.name
            accessibilityHint = game.descriptor.tagline
        }

        override var isHighlighted: Bool {
            didSet {
                guard isHighlighted != oldValue else { return }
                let down = isHighlighted
                UIMotion.spring(down ? 0.25 : 0.5, damping: down ? 1 : 0.62, {
                    self.contentView.transform = down ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity
                    self.card.backgroundColor = UIColor(white: 1, alpha: down ? 0.1 : 0.05)
                })
            }
        }
    }

    private final class HeaderView: UICollectionReusableView {
        let label = UILabel()
        override init(frame: CGRect) {
            super.init(frame: frame)
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
    }
}

/// Dusk backdrop view: sky gradient, a faint warm glow low on the screen and a few stars.
public final class RoomBackgroundView: UIView {
    private var renderedSize: CGSize = .zero

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Dusk.skyTop
        layer.contentsGravity = .resize
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let s = bounds.size
        guard s.width > 1, s.height > 1,
              abs(s.width - renderedSize.width) > 1 || abs(s.height - renderedSize.height) > 1 else { return }
        renderedSize = s
        // Low resolution is fine for soft gradients; stars stay crisp enough at 2x.
        let img = GameArt.image(size: s, scale: 2, opaque: true) { ctx, rect in GameArt.roomBackdrop(ctx, rect) }
        layer.contents = img.cgImage
    }
}

/// The Messages drawer (compact view): "Game Room" title + tiny subtitle above the picker grid.
/// Shared so the Lab can preview exactly what the extension shows (`-uiDrawer YES`).
public final class GameDrawerView: UIView {
    public let picker: GamePickerView

    public init(games: [AnyGame], subtitle: String = "Pick a game to play together") {
        picker = GamePickerView(games: games)
        super.init(frame: .zero)
        let name = UILabel()
        name.text = "Game Room"
        name.font = Theme.pro(17, .bold)
        name.textColor = .white
        let sub = UILabel()
        sub.text = subtitle
        sub.font = Theme.pro(12, .regular)
        sub.textColor = UIColor(white: 1, alpha: 0.55)
        let title = UIStackView(arrangedSubviews: [name, sub])
        title.axis = .vertical
        title.spacing = 1
        for v in [title, picker] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            picker.topAnchor.constraint(equalTo: title.bottomAnchor),
            picker.leadingAnchor.constraint(equalTo: leadingAnchor),
            picker.trailingAnchor.constraint(equalTo: trailingAnchor),
            picker.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}
