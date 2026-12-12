import UIKit

/// Draws the image + captions of the message bubble (same for every game, using the game's icon art).
enum BubbleRenderer {
    static func content(descriptor: GameDescriptor, board: Scoreboard, phase: MatchPhase,
                        iconDrawer: @escaping (CGContext, CGRect) -> Void) -> BubbleContent {
        let scores = board.lines.map(\.score).joined(separator: "  –  ")
        let img = image(descriptor: descriptor, scores: board.lines.count >= 2 ? scores : nil,
                        finished: phase.isFinished, iconDrawer: iconDrawer)
        return BubbleContent(image: img, caption: descriptor.name,
                             subcaption: phase.isFinished ? "Game over • \(scores)" : (board.status ?? "Your move!"),
                             trailingCaption: phase.isFinished ? "Rematch?" : "Tap to play",
                             summary: phase.isFinished ? "Finished a game of \(descriptor.name)" : "Played a turn of \(descriptor.name)")
    }

    static func image(descriptor: GameDescriptor, scores: String?, finished: Bool,
                      iconDrawer: (CGContext, CGRect) -> Void) -> UIImage {
        let size = CGSize(width: 300, height: 200)
        return GameArt.image(size: size, scale: 3) { ctx, rect in
            // Game art fills the bubble.
            ctx.saveGState()
            iconDrawer(ctx, CGRect(x: (rect.width - rect.width * 1.0) / 2, y: (rect.height - rect.width) / 2,
                                   width: rect.width, height: rect.width))
            ctx.restoreGState()
            // Bottom strip with the score.
            if let scores {
                let strip = CGRect(x: 0, y: rect.height - 46, width: rect.width, height: 46)
                GameArt.linearGradient(ctx, in: strip, colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.65)],
                                       start: CGPoint(x: 0, y: strip.minY), end: CGPoint(x: 0, y: strip.maxY))
                GameArt.drawText(scores, font: Theme.font(26, .black), color: .white,
                                 center: CGPoint(x: rect.midX, y: rect.height - 22), in: ctx)
            }
            if finished {
                let tag = CGRect(x: rect.width - 118, y: 12, width: 106, height: 28)
                ctx.addPath(UIBezierPath(roundedRect: tag, cornerRadius: 14).cgPath)
                ctx.setFillColor(Theme.gold.cgColor)
                ctx.fillPath()
                GameArt.drawText("FINAL", font: Theme.font(16, .black), color: UIColor(hex: 0x3A2400),
                                 center: CGPoint(x: tag.midX, y: tag.midY), in: ctx, shadow: false)
            }
        }
    }
}

/// Grid of game icons grouped by category. Used in the Messages drawer and in the Lab.
public final class GamePickerView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    public var onPick: ((AnyGame) -> Void)?
    private var sections: [(GameCategory, [AnyGame])] = []
    private var collection: UICollectionView!

    public init(games: [AnyGame]) {
        super.init(frame: .zero)
        var grouped: [(GameCategory, [AnyGame])] = []
        for cat in GameCategory.allCases {
            let g = games.filter { $0.descriptor.category == cat }
            if !g.isEmpty { grouped.append((cat, g)) }
        }
        sections = grouped

        let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(84), heightDimension: .absolute(104)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                          heightDimension: .absolute(104)),
                                                       subitems: [item])
        group.interItemSpacing = .flexible(8)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 6
        section.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 16, bottom: 14, trailing: 16)
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(30)),
            elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
        section.boundarySupplementaryItems = [header]
        let layout = UICollectionViewCompositionalLayout(section: section)

        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = .clear
        collection.dataSource = self
        collection.delegate = self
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
        h.label.text = sections[indexPath.section].0.rawValue.uppercased()
        return h
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onPick?(sections[indexPath.section].1[indexPath.item])
    }

    private final class GameCell: UICollectionViewCell {
        private let icon = UIImageView()
        private let title = UILabel()

        override init(frame: CGRect) {
            super.init(frame: frame)
            icon.layer.shadowColor = UIColor.black.cgColor
            icon.layer.shadowOpacity = 0.35
            icon.layer.shadowRadius = 6
            icon.layer.shadowOffset = CGSize(width: 0, height: 4)
            title.font = Theme.font(13, .heavy)
            title.textColor = .white
            title.textAlignment = .center
            title.adjustsFontSizeToFitWidth = true
            title.minimumScaleFactor = 0.7
            for v in [icon, title] { v.translatesAutoresizingMaskIntoConstraints = false; contentView.addSubview(v) }
            NSLayoutConstraint.activate([
                icon.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
                icon.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
                icon.widthAnchor.constraint(equalToConstant: 72), icon.heightAnchor.constraint(equalToConstant: 72),
                title.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 6),
                title.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
                title.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            ])
        }

        required init?(coder: NSCoder) { fatalError() }

        func configure(_ game: AnyGame) {
            icon.image = GameArt.icon(for: game, side: 72)
            title.text = game.descriptor.name
            accessibilityLabel = game.descriptor.name
        }

        override var isHighlighted: Bool {
            didSet { UIView.animate(withDuration: 0.1) { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.92, y: 0.92) : .identity } }
        }
    }

    private final class HeaderView: UICollectionReusableView {
        let label = UILabel()
        override init(frame: CGRect) {
            super.init(frame: frame)
            label.font = Theme.font(13, .black)
            label.textColor = Theme.textDim
            label.translatesAutoresizingMaskIntoConstraints = false
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ])
        }
        required init?(coder: NSCoder) { fatalError() }
    }
}

/// Simple gradient backdrop view.
public final class RoomBackgroundView: UIView {
    public override class var layerClass: AnyClass { CAGradientLayer.self }
    public override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [Theme.backgroundTop.cgColor, Theme.backgroundBottom.cgColor]
    }
    required init?(coder: NSCoder) { fatalError() }
}
