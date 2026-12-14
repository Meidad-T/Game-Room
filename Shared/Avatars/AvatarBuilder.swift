import UIKit

/// The avatar builder sheet: big live preview, Shuffle, optional name, category tabs and option grids drawn with
/// the real parts. Both looks (Dusk / Daylight). Saves to `ProfileStore` (shared with the home-screen app once the
/// App Group is on). Present with `AvatarBuilderViewController.sheet()`.
public final class AvatarBuilderViewController: UIViewController {
    /// Called after Save or Cancel (the sheet dismisses itself first).
    public var onFinish: ((_ saved: Bool) -> Void)?

    private let store: ProfileStore
    private var parts: AvatarParts
    private var category: AvatarParts.Part
    private let tabs = AvatarParts.Part.allCases

    private let backdrop = CAGradientLayer()
    private let glow = CAGradientLayer()
    private let titleLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private let saveButton = UIButton(type: .custom)
    private let previewHolder = UIView()
    private let preview = UIImageView()
    private let previewRing = UIView()
    private let shuffleButton = UIButton(type: .custom)
    private let shuffleGlass = GlassView()
    private let nameGlass = GlassView()
    private let nameField = UITextField()
    private let tabBar = AvatarTabBar()
    private var grid: UICollectionView!
    private var previewSide: NSLayoutConstraint!
    private let thumbQueue = DispatchQueue(label: "gameroom.avatar.thumbs", qos: .userInitiated, attributes: .concurrent)

    public init(store: ProfileStore = .shared, initialTab: AvatarParts.Part = .body) {
        self.store = store
        self.parts = store.avatar ?? AvatarParts.random()
        self.category = initialTab
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The builder, configured as a page sheet with a grabber (large detent), in the current look.
    public static func sheet(store: ProfileStore = .shared, initialTab: AvatarParts.Part = .body,
                             onFinish: ((Bool) -> Void)? = nil) -> AvatarBuilderViewController {
        let vc = AvatarBuilderViewController(store: store, initialTab: initialTab)
        vc.onFinish = onFinish
        vc.modalPresentationStyle = .pageSheet
        vc.overrideUserInterfaceStyle = Theme.isDay ? .light : .dark
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 28
        }
        vc.presentationController?.delegate = vc
        return vc
    }

    // MARK: View

    public override func viewDidLoad() {
        super.viewDidLoad()
        let day = Theme.isDay
        view.backgroundColor = Theme.P.skyTop
        backdrop.colors = day ? [UIColor(hex: 0xF8FBFE).cgColor, UIColor(hex: 0xEDF2F7).cgColor]
                              : [UIColor(hex: 0x221E45).cgColor, Theme.Dusk.skyTop.cgColor]
        view.layer.addSublayer(backdrop)
        glow.type = .radial
        glow.colors = day ? [Theme.Day.skyTop.withAlphaComponent(0.45).cgColor, Theme.Day.skyTop.withAlphaComponent(0).cgColor]
                          : [Theme.Dusk.horizon.withAlphaComponent(0.22).cgColor, Theme.Dusk.horizon.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        view.layer.addSublayer(glow)

        buildTopBar()
        buildPreview()
        buildTabsAndGrid()
        layout()
        refreshPreview(animated: false)
        tabBar.select(tabs.firstIndex(of: category) ?? 0, animated: false)

        let tap = UITapGestureRecognizer(target: self, action: #selector(endEditingTap))
        tap.cancelsTouchesInView = false
        previewHolder.addGestureRecognizer(tap)
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = view.bounds
        let c = previewHolder.convert(preview.center, to: view)
        let r = preview.bounds.width * 1.25
        glow.frame = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        CATransaction.commit()
        preview.layer.cornerRadius = preview.bounds.width / 2
        previewRing.layer.cornerRadius = previewRing.bounds.width / 2
        updateGridLayout()
    }

    private func buildTopBar() {
        titleLabel.text = "Avatar"
        titleLabel.font = Theme.pro(17, .semibold)
        titleLabel.textColor = Theme.P.text

        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.titleLabel?.font = Theme.pro(17, .regular)
        cancelButton.tintColor = Theme.P.textDim
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)

        saveButton.setTitle("Save", for: .normal)
        saveButton.titleLabel?.font = Theme.pro(15, .semibold)
        saveButton.setTitleColor(Theme.P.onPrimary, for: .normal)
        saveButton.backgroundColor = Theme.P.primary
        saveButton.layer.cornerRadius = 17
        saveButton.layer.cornerCurve = .continuous
        saveButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
        saveButton.addTarget(self, action: #selector(saveTapped), for: .touchUpInside)
        saveButton.addTarget(self, action: #selector(pressDown(_:)), for: [.touchDown, .touchDragEnter])
        saveButton.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        saveButton.accessibilityLabel = "Save avatar"

        for v in [titleLabel, cancelButton, saveButton] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
    }

    private func buildPreview() {
        let day = Theme.isDay
        previewHolder.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(previewHolder)

        previewRing.backgroundColor = .clear
        previewRing.layer.borderWidth = 1
        previewRing.layer.borderColor = (day ? UIColor(white: 0, alpha: 0.08) : UIColor(white: 1, alpha: 0.16)).cgColor
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        preview.isAccessibilityElement = true
        preview.accessibilityLabel = "Avatar preview"
        // Soft, short shadow under the disc (no gloss): a separate shadow carrier keeps the image clipped.
        let shadow = UIView()
        shadow.isUserInteractionEnabled = false
        shadow.layer.shadowColor = UIColor.black.cgColor
        shadow.layer.shadowOpacity = day ? 0.12 : 0.35
        shadow.layer.shadowRadius = day ? 14 : 22
        shadow.layer.shadowOffset = CGSize(width: 0, height: day ? 6 : 10)
        shadowCarrier = shadow

        shuffleGlass.isCapsule = true
        shuffleGlass.tintAlpha = day ? 0.5 : 0.3
        shuffleGlass.isUserInteractionEnabled = false
        shuffleButton.addSubview(shuffleGlass)
        let icon = UIImageView(image: UIImage(systemName: "shuffle", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
        icon.tintColor = Theme.P.text
        let label = UILabel()
        label.text = "Shuffle"
        label.font = Theme.pro(14, .semibold)
        label.textColor = Theme.P.text
        let row = UIStackView(arrangedSubviews: [icon, label])
        row.spacing = 6
        row.alignment = .center
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        shuffleButton.addSubview(row)
        shuffleGlass.translatesAutoresizingMaskIntoConstraints = false
        shuffleButton.addTarget(self, action: #selector(shuffleTapped), for: .touchUpInside)
        shuffleButton.addTarget(self, action: #selector(pressDown(_:)), for: [.touchDown, .touchDragEnter])
        shuffleButton.addTarget(self, action: #selector(pressUp(_:)), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        shuffleButton.accessibilityLabel = "Shuffle avatar"

        nameGlass.isCapsule = true
        nameGlass.tintAlpha = day ? 0.5 : 0.3
        nameField.text = store.displayName
        nameField.font = Theme.pro(15, .semibold)
        nameField.textColor = Theme.P.text
        nameField.tintColor = Theme.P.text
        nameField.textAlignment = .center
        nameField.returnKeyType = .done
        nameField.autocorrectionType = .no
        nameField.autocapitalizationType = .words
        nameField.clearButtonMode = .never
        nameField.attributedPlaceholder = NSAttributedString(string: "Your name (optional)", attributes: [
            .foregroundColor: Theme.P.textFaint, .font: Theme.pro(15, .regular)])
        nameField.delegate = self
        nameField.accessibilityLabel = "Your name"
        nameGlass.content.addSubview(nameField)
        // A faint pencil says "you can type here" (the field is centered, so the insets stay symmetric).
        let pencil = UIImageView(image: UIImage(systemName: "pencil", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        pencil.tintColor = Theme.P.textFaint
        pencil.isUserInteractionEnabled = false
        pencil.translatesAutoresizingMaskIntoConstraints = false
        nameGlass.content.addSubview(pencil)
        pencil.trailingAnchor.constraint(equalTo: nameGlass.content.trailingAnchor, constant: -14).isActive = true
        pencil.centerYAnchor.constraint(equalTo: nameGlass.content.centerYAnchor).isActive = true

        for v in [shadow, preview, previewRing, shuffleButton, nameGlass, nameField, shuffleGlass] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
        }
        for v in [shadow, preview, previewRing, shuffleButton, nameGlass] as [UIView] { previewHolder.addSubview(v) }

        NSLayoutConstraint.activate([
            shuffleGlass.topAnchor.constraint(equalTo: shuffleButton.topAnchor),
            shuffleGlass.bottomAnchor.constraint(equalTo: shuffleButton.bottomAnchor),
            shuffleGlass.leadingAnchor.constraint(equalTo: shuffleButton.leadingAnchor),
            shuffleGlass.trailingAnchor.constraint(equalTo: shuffleButton.trailingAnchor),
            row.centerXAnchor.constraint(equalTo: shuffleButton.centerXAnchor),
            row.centerYAnchor.constraint(equalTo: shuffleButton.centerYAnchor),
            shuffleButton.widthAnchor.constraint(equalTo: row.widthAnchor, constant: 30),
            nameField.leadingAnchor.constraint(equalTo: nameGlass.content.leadingAnchor, constant: 32),
            nameField.trailingAnchor.constraint(equalTo: nameGlass.content.trailingAnchor, constant: -32),
            nameField.topAnchor.constraint(equalTo: nameGlass.content.topAnchor),
            nameField.bottomAnchor.constraint(equalTo: nameGlass.content.bottomAnchor),
        ])
    }

    private var shadowCarrier: UIView!

    private func buildTabsAndGrid() {
        tabBar.titles = tabs.map(\.title)
        tabBar.onSelect = { [weak self] i in self?.selectTab(i) }
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(tabBar)

        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 6, left: 16, bottom: 24, right: 16)
        grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.backgroundColor = .clear
        grid.alwaysBounceVertical = true
        grid.showsVerticalScrollIndicator = false
        grid.keyboardDismissMode = .onDrag
        grid.dataSource = self
        grid.delegate = self
        grid.register(AvatarOptionCell.self, forCellWithReuseIdentifier: AvatarOptionCell.id)
        grid.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(grid)
    }

    private func layout() {
        let g = view.safeAreaLayoutGuide
        previewSide = preview.widthAnchor.constraint(equalToConstant: 168)
        let shadow = shadowCarrier!
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.topAnchor.constraint(equalTo: g.topAnchor, constant: 22),
            cancelButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            cancelButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            saveButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            saveButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            saveButton.heightAnchor.constraint(equalToConstant: 34),

            previewHolder.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 18),
            previewHolder.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            previewHolder.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            previewSide,
            preview.heightAnchor.constraint(equalTo: preview.widthAnchor),
            preview.centerXAnchor.constraint(equalTo: previewHolder.centerXAnchor),
            preview.topAnchor.constraint(equalTo: previewHolder.topAnchor, constant: 6),
            previewRing.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            previewRing.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            previewRing.widthAnchor.constraint(equalTo: preview.widthAnchor),
            previewRing.heightAnchor.constraint(equalTo: preview.heightAnchor),
            shadow.centerXAnchor.constraint(equalTo: preview.centerXAnchor),
            shadow.centerYAnchor.constraint(equalTo: preview.centerYAnchor),
            shadow.widthAnchor.constraint(equalTo: preview.widthAnchor),
            shadow.heightAnchor.constraint(equalTo: preview.heightAnchor),

            nameGlass.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 20),
            nameGlass.heightAnchor.constraint(equalToConstant: 40),
            nameGlass.leadingAnchor.constraint(equalTo: previewHolder.leadingAnchor, constant: 20),
            shuffleButton.leadingAnchor.constraint(equalTo: nameGlass.trailingAnchor, constant: 10),
            shuffleButton.trailingAnchor.constraint(equalTo: previewHolder.trailingAnchor, constant: -20),
            shuffleButton.centerYAnchor.constraint(equalTo: nameGlass.centerYAnchor),
            shuffleButton.heightAnchor.constraint(equalTo: nameGlass.heightAnchor),
            nameGlass.bottomAnchor.constraint(equalTo: previewHolder.bottomAnchor, constant: -4),

            tabBar.topAnchor.constraint(equalTo: previewHolder.bottomAnchor, constant: 14),
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.heightAnchor.constraint(equalToConstant: AvatarTabBar.height),

            grid.topAnchor.constraint(equalTo: tabBar.bottomAnchor, constant: 8),
            grid.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        shadow.layer.shadowPath = nil
    }

    private var lastGridWidth: CGFloat = 0
    private static let maxPreview: CGFloat = 184

    private func updateGridLayout() {
        // Preview: big on tall phones, smaller on short ones so the grid keeps room.
        let side = min(Self.maxPreview, max(116, (view.bounds.height - 420) * 0.42))
        if abs(previewSide.constant - side) > 0.5 { previewSide.constant = side }
        shadowCarrier.layer.shadowPath = UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).cgPath
        let w = grid.bounds.width
        guard w > 0, abs(w - lastGridWidth) > 0.5, let fl = grid.collectionViewLayout as? UICollectionViewFlowLayout else { return }
        lastGridWidth = w
        let cols: CGFloat = w >= 600 ? 7 : (w >= 400 ? 5 : 4)
        let avail = w - fl.sectionInset.left - fl.sectionInset.right - fl.minimumInteritemSpacing * (cols - 1)
        let cell = floor(avail / cols)
        fl.itemSize = CGSize(width: cell, height: cell)
        fl.invalidateLayout()
        grid.reloadData()   // thumbnails are rendered for the cell size
    }

    // MARK: State

    /// Options of the current tab: nil = "None" (optional parts only), then 1...count.
    private var options: [Int?] {
        (category.isOptional ? [nil] : []) + (1...category.count).map { Optional($0) }
    }

    private func refreshPreview(animated: Bool) {
        let img = AvatarRenderer.image(parts, diameter: Self.maxPreview)
        guard animated else { preview.image = img; return }
        UIView.transition(with: preview, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction],
                          animations: { self.preview.image = img })
    }

    private func bump(_ v: UIView, scale: CGFloat = 0.96, damping: CGFloat = 0.62) {
        v.layer.removeAllAnimations()
        v.transform = CGAffineTransform(scaleX: scale, y: scale)
        UIMotion.spring(0.5, damping: damping, velocity: 0.4, { v.transform = .identity })
    }

    private func selectTab(_ i: Int) {
        guard i >= 0, i < tabs.count, tabs[i] != category else { return }
        Haptics.selection()
        category = tabs[i]
        UIView.transition(with: grid, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction], animations: {
            self.grid.reloadData()
            self.grid.contentOffset = CGPoint(x: 0, y: -self.grid.adjustedContentInset.top)
        })
    }

    private func choose(_ variant: Int?) {
        guard parts[category] != variant else { return }
        Haptics.impact(.light)
        let old = options.firstIndex(where: { $0 == parts[category] })
        parts[category] = variant
        refreshPreview(animated: true)
        bump(preview, scale: 0.975, damping: 0.7)
        var paths = [IndexPath]()
        if let old { paths.append(IndexPath(item: old, section: 0)) }
        if let new = options.firstIndex(where: { $0 == variant }) { paths.append(IndexPath(item: new, section: 0)) }
        for p in paths { (grid.cellForItem(at: p) as? AvatarOptionCell)?.setChosen(options[p.item] == parts[category], animated: true) }
    }

    @objc private func shuffleTapped() {
        Haptics.impact(.medium)
        parts = AvatarParts.random()
        refreshPreview(animated: true)
        bump(preview, scale: 0.9, damping: 0.55)
        // Thumbnails of the other parts depend on the whole avatar: re-render the grid.
        UIView.transition(with: grid, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction],
                          animations: { self.grid.reloadData() })
    }

    @objc private func saveTapped() {
        view.endEditing(true)
        store.save(avatar: parts, name: nameField.text)
        Haptics.notify(.success)
        let done = onFinish
        dismiss(animated: true) { done?(true) }
    }

    @objc private func cancelTapped() {
        view.endEditing(true)
        let done = onFinish
        dismiss(animated: true) { done?(false) }
    }

    @objc private func endEditingTap() { view.endEditing(true) }

    @objc private func pressDown(_ b: UIView) {
        UIMotion.spring(0.3, damping: 0.8, { b.transform = CGAffineTransform(scaleX: 0.95, y: 0.95) })
    }

    @objc private func pressUp(_ b: UIView) {
        UIMotion.spring(0.4, damping: 0.6, { b.transform = .identity })
    }

    // MARK: Thumbnails

    fileprivate func loadThumb(for variant: Int?, side: CGFloat, into cell: AvatarOptionCell) {
        let base = parts, part = category, scale = GameArt.screenScale
        let token = "\(part.rawValue)|\(variant ?? 0)|\(base.code)|\(Int(side))"
        cell.token = token
        guard variant != nil || part == .background else { cell.setImage(nil, isNone: true); return }
        cell.setImage(nil, isNone: false)
        thumbQueue.async {
            let img = AvatarRenderer.optionTile(base, part: part, variant: variant, side: side, scale: scale)
            DispatchQueue.main.async {
                guard cell.token == token else { return }
                cell.setImage(img, isNone: false, fade: true)
            }
        }
    }
}

extension AvatarBuilderViewController: UIAdaptivePresentationControllerDelegate {
    /// Swiped down = cancel.
    public func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onFinish?(false)
    }
}

extension AvatarBuilderViewController: UITextFieldDelegate {
    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    public func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let r = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: r, with: string).count <= PlayerProfile.maxNameLength
    }
}

extension AvatarBuilderViewController: UICollectionViewDataSource, UICollectionViewDelegate {
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { options.count }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: AvatarOptionCell.id, for: indexPath) as! AvatarOptionCell
        let variant = options[indexPath.item]
        let side = (collectionView.collectionViewLayout as? UICollectionViewFlowLayout)?.itemSize.width ?? 80
        cell.setChosen(variant == parts[category], animated: false)
        cell.isBackgroundTile = category == .background
        loadThumb(for: variant, side: max(40, side - AvatarOptionCell.inset * 2), into: cell)
        cell.accessibilityLabel = variant.map { "\(category.title) \($0)" } ?? "No \(category.title.lowercased())"
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        choose(options[indexPath.item])
    }

    public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard let c = collectionView.cellForItem(at: indexPath) else { return }
        UIMotion.spring(0.25, damping: 0.8, { c.transform = CGAffineTransform(scaleX: 0.95, y: 0.95) })
    }

    public func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        guard let c = collectionView.cellForItem(at: indexPath) else { return }
        UIMotion.spring(0.4, damping: 0.6, { c.transform = .identity })
    }
}

/// One option: a rounded tile with the part drawn on the current avatar, a ring with a small gap when chosen.
final class AvatarOptionCell: UICollectionViewCell {
    static let id = "AvatarOptionCell"
    /// Space between the selection ring and the tile.
    static let inset: CGFloat = 4

    var token: String?
    var isBackgroundTile = false { didSet { applyTileStyle() } }
    private let tile = UIView()
    private let imageView = UIImageView()
    private let ring = UIView()
    private let noneIcon = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.layer.cornerRadius = 20
        ring.layer.cornerCurve = .continuous
        ring.layer.borderWidth = 2.5
        ring.layer.borderColor = Theme.P.primary.cgColor
        ring.alpha = 0
        tile.layer.cornerRadius = 16
        tile.layer.cornerCurve = .continuous
        tile.clipsToBounds = true
        imageView.contentMode = .scaleAspectFit
        noneIcon.image = UIImage(systemName: "circle.slash", withConfiguration: UIImage.SymbolConfiguration(pointSize: 24, weight: .regular))
        noneIcon.tintColor = Theme.P.textFaint
        noneIcon.contentMode = .center
        contentView.addSubview(ring)
        contentView.addSubview(tile)
        tile.addSubview(imageView)
        tile.addSubview(noneIcon)
        isAccessibilityElement = true
        accessibilityTraits = .button
        applyTileStyle()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyTileStyle() {
        let day = Theme.isDay
        tile.backgroundColor = day ? .white : UIColor(white: 1, alpha: 0.06)
        tile.layer.borderWidth = isBackgroundTile ? 0 : 0.75
        tile.layer.borderColor = (day ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: 0.08)).cgColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ring.frame = contentView.bounds
        tile.frame = contentView.bounds.insetBy(dx: Self.inset, dy: Self.inset)
        imageView.frame = tile.bounds
        noneIcon.frame = tile.bounds
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        token = nil
        imageView.image = nil
        transform = .identity
    }

    func setImage(_ img: UIImage?, isNone: Bool, fade: Bool = false) {
        noneIcon.isHidden = !isNone
        imageView.image = img
        guard fade, img != nil else { return }
        imageView.alpha = 0
        UIView.animate(withDuration: 0.16) { self.imageView.alpha = 1 }
    }

    func setChosen(_ on: Bool, animated: Bool) {
        accessibilityTraits = on ? [.button, .selected] : .button
        guard animated else { ring.alpha = on ? 1 : 0; ring.transform = .identity; return }
        if on {
            ring.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
            UIMotion.spring(0.45, damping: 0.62, { self.ring.alpha = 1; self.ring.transform = .identity })
        } else {
            UIView.animate(withDuration: 0.15) { self.ring.alpha = 0 }
        }
    }
}

/// Horizontally scrolling category capsules with a sliding selection pill.
final class AvatarTabBar: UIView {
    static let height: CGFloat = 36
    var titles: [String] = [] { didSet { rebuild() } }
    var onSelect: ((Int) -> Void)?
    private let scroll = UIScrollView()
    private let pill = UIView()
    private var buttons: [UIButton] = []
    private(set) var selected = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.contentInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        addSubview(scroll)
        pill.backgroundColor = Theme.P.primary
        pill.layer.cornerCurve = .continuous
        scroll.addSubview(pill)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func rebuild() {
        buttons.forEach { $0.removeFromSuperview() }
        buttons = titles.enumerated().map { i, t in
            let b = UIButton(type: .custom)
            b.setTitle(t, for: .normal)
            b.titleLabel?.font = Theme.pro(14, .semibold)
            b.contentEdgeInsets = UIEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
            b.tag = i
            b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            b.accessibilityTraits = .button
            scroll.addSubview(b)
            return b
        }
        applyColors()
        setNeedsLayout()
    }

    /// Soft fade at both edges so tabs scrolled out of view read as "more this way" (the first and last tabs sit in
    /// the 16 pt content inset, clear of the fade, when scrolled to an end).
    private let edgeFade: CAGradientLayer = {
        let g = CAGradientLayer()
        g.startPoint = CGPoint(x: 0, y: 0.5)
        g.endPoint = CGPoint(x: 1, y: 0.5)
        g.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        return g
    }()

    override func layoutSubviews() {
        super.layoutSubviews()
        scroll.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        edgeFade.frame = bounds
        let f = bounds.width > 0 ? NSNumber(value: Double(14 / bounds.width)) : 0
        edgeFade.locations = [0, f, NSNumber(value: 1 - f.doubleValue), 1]
        layer.mask = edgeFade
        CATransaction.commit()
        var x: CGFloat = 0
        for b in buttons {
            let w = ceil(b.intrinsicContentSize.width)
            b.frame = CGRect(x: x, y: 0, width: w, height: bounds.height)
            x += w + 4
        }
        scroll.contentSize = CGSize(width: max(0, x - 4), height: bounds.height)
        placePill()
    }

    private func placePill() {
        guard selected < buttons.count else { return }
        pill.frame = buttons[selected].frame
        pill.layer.cornerRadius = pill.bounds.height / 2
    }

    private func applyColors() {
        for (i, b) in buttons.enumerated() {
            b.setTitleColor(i == selected ? Theme.P.onPrimary : Theme.P.textDim, for: .normal)
            b.accessibilityTraits = i == selected ? [.button, .selected] : .button
        }
    }

    func select(_ i: Int, animated: Bool) {
        guard i >= 0, i < titles.count else { return }
        selected = i
        layoutIfNeeded()
        let apply = {
            self.placePill()
            self.applyColors()
        }
        if animated {
            UIMotion.spring(0.45, damping: 0.78, velocity: 0.3, apply)
        } else {
            apply()
        }
        if i < buttons.count {
            let f = buttons[i].frame.insetBy(dx: -40, dy: 0)
            scroll.scrollRectToVisible(f, animated: animated)
        }
    }

    @objc private func tapped(_ b: UIButton) {
        guard b.tag != selected else { return }
        select(b.tag, animated: true)
        onSelect?(b.tag)
    }
}

/// Round button showing my avatar (or a person glyph until I make one). Top left of the game picker; it opens
/// the builder. Refreshes itself when the profile or the look changes.
public final class AvatarButton: UIControl {
    private let glass = GlassView()
    private let image = UIImageView()
    private let glyph = UIImageView()
    private let side: CGFloat
    private var observers: [NSObjectProtocol] = []

    public init(side: CGFloat = 40) {
        self.side = side
        super.init(frame: CGRect(x: 0, y: 0, width: side, height: side))
        glass.isCapsule = true
        glass.tintAlpha = 0.2
        glass.isUserInteractionEnabled = false
        image.contentMode = .scaleAspectFill
        image.clipsToBounds = true
        image.isUserInteractionEnabled = false
        glyph.contentMode = .center
        glyph.isUserInteractionEnabled = false
        glyph.image = UIImage(systemName: "person.fill",
                              withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .medium))
        for v in [glass, glyph, image] as [UIView] { addSubview(v) }
        isAccessibilityElement = true
        accessibilityTraits = .button
        addTarget(self, action: #selector(down), for: [.touchDown, .touchDragEnter])
        addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        for name in [ProfileStore.didChange, Theme.didChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refresh()
            })
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    public override var intrinsicContentSize: CGSize { CGSize(width: side, height: side) }

    public override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        glyph.frame = bounds
        image.frame = bounds
        image.layer.cornerRadius = bounds.width / 2
    }

    public func refresh() {
        glass.restyle()
        let day = Theme.isDay
        glyph.tintColor = day ? Theme.Day.ink.withAlphaComponent(0.55) : UIColor(white: 1, alpha: 0.75)
        if let parts = ProfileStore.shared.avatar {
            image.image = AvatarRenderer.image(parts, diameter: side)
            image.isHidden = false
            glyph.isHidden = true
            glass.isHidden = true
            image.layer.borderWidth = 0.75
            image.layer.borderColor = (day ? UIColor(white: 0, alpha: 0.08) : UIColor(white: 1, alpha: 0.2)).cgColor
            accessibilityLabel = "Edit your avatar"
        } else {
            image.image = nil
            image.isHidden = true
            glyph.isHidden = false
            glass.isHidden = false
            accessibilityLabel = "Create your avatar"
        }
    }

    @objc private func down() { UIMotion.spring(0.3, damping: 0.8, { self.transform = CGAffineTransform(scaleX: 0.92, y: 0.92) }) }
    @objc private func up() { UIMotion.spring(0.45, damping: 0.55, { self.transform = .identity }) }
}
