import UIKit

/// A truth or dare text box: tracked-caps kind label + "Suggest", a glass box with a growing text view (up to
/// 3 lines, then it scrolls) and a placeholder. Return moves on (`onReturn`); 140 characters max.
final class SpinTheBottleCardField: UIView, UITextViewDelegate {
    let kind: SpinTheBottleKind
    private let header = UILabel()
    let suggest = UIButton(type: .system)
    private let box = GlassView()
    let textView = UITextView()
    private let placeholder = UILabel()
    private var height: NSLayoutConstraint!
    static let minHeight: CGFloat = 46
    static let maxHeight: CGFloat = 86
    var onChange: (() -> Void)?
    var onReturn: (() -> Void)?
    var onSuggest: (() -> Void)?
    var onBeginEditing: ((UIView) -> Void)?

    init(kind: SpinTheBottleKind) {
        self.kind = kind
        super.init(frame: .zero)
        let day = Theme.isDay
        let color = SpinTheBottleArt.color(kind)
        header.attributedText = Theme.label(kind.title, size: 11, color: day ? color.shade(-0.25) : color)
        var cfg = UIButton.Configuration.plain()
        cfg.image = UIImage(systemName: "sparkles", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        cfg.imagePadding = 4
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 2)
        cfg.attributedTitle = AttributedString("Suggest", attributes: AttributeContainer([.font: Theme.pro(13, .semibold)]))
        cfg.baseForegroundColor = SpinTheBottleStyle.dim
        suggest.configuration = cfg
        suggest.accessibilityLabel = "Suggest a \(kind.title.lowercased())"
        suggest.addTarget(self, action: #selector(suggestTapped), for: .touchUpInside)

        box.cornerRadius = 16
        box.tintAlpha = day ? 0.5 : 0.3
        textView.backgroundColor = .clear
        textView.font = Theme.pro(16, .regular)
        textView.textColor = SpinTheBottleStyle.text
        textView.tintColor = color
        textView.isScrollEnabled = false
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        textView.returnKeyType = kind == .truth ? .next : .done
        textView.autocapitalizationType = .sentences
        textView.autocorrectionType = .default
        textView.delegate = self
        textView.accessibilityLabel = kind == .truth ? "Your truth question" : "Your dare"
        textView.keyboardAppearance = day ? .light : .dark
        placeholder.text = kind == .truth ? "A truth for someone else\u{2026}" : "A dare for someone else\u{2026}"
        placeholder.font = Theme.pro(16, .regular)
        placeholder.textColor = SpinTheBottleStyle.faint
        placeholder.isUserInteractionEnabled = false

        for v in [header, suggest, box, textView, placeholder] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(header)
        addSubview(suggest)
        addSubview(box)
        box.content.addSubview(textView)
        box.content.addSubview(placeholder)
        height = box.heightAnchor.constraint(equalToConstant: Self.minHeight)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            header.centerYAnchor.constraint(equalTo: suggest.centerYAnchor),
            suggest.topAnchor.constraint(equalTo: topAnchor),
            suggest.trailingAnchor.constraint(equalTo: trailingAnchor),
            suggest.heightAnchor.constraint(equalToConstant: 28),
            box.topAnchor.constraint(equalTo: suggest.bottomAnchor, constant: 2),
            box.leadingAnchor.constraint(equalTo: leadingAnchor),
            box.trailingAnchor.constraint(equalTo: trailingAnchor),
            box.bottomAnchor.constraint(equalTo: bottomAnchor),
            height,
            textView.topAnchor.constraint(equalTo: box.content.topAnchor),
            textView.bottomAnchor.constraint(equalTo: box.content.bottomAnchor),
            textView.leadingAnchor.constraint(equalTo: box.content.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: box.content.trailingAnchor),
            placeholder.leadingAnchor.constraint(equalTo: box.content.leadingAnchor, constant: 15),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: box.content.trailingAnchor, constant: -12),
            placeholder.topAnchor.constraint(equalTo: box.content.topAnchor, constant: 12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    var value: String {
        get { textView.text ?? "" }
        set { textView.text = newValue; refresh() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitHeight()
    }

    private func refresh() {
        placeholder.isHidden = !(textView.text ?? "").isEmpty
        fitHeight()
    }

    private func fitHeight() {
        guard textView.bounds.width > 20 else { return }
        let h = textView.sizeThatFits(CGSize(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
        let target = min(max(Self.minHeight, ceil(h)), Self.maxHeight)
        textView.isScrollEnabled = h > Self.maxHeight + 0.5
        if abs(height.constant - target) > 0.5 {
            height.constant = target
            superview?.setNeedsLayout()
        }
    }

    @objc private func suggestTapped() {
        Haptics.selection()
        onSuggest?()
    }

    func textViewDidChange(_ textView: UITextView) {
        refresh()
        onChange?()
    }

    func textViewDidBeginEditing(_ textView: UITextView) { onBeginEditing?(self) }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" {
            onReturn?()
            return false
        }
        let current = textView.text ?? ""
        guard let r = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: r, with: text).count <= SpinTheBottleModel.maxCardLength
    }
}

/// One person's card in setup: "PLAYER 3" (seat colour), a name capsule, one truth, one dare, a helper line.
/// Reused for every player; `clear` resets it for the next person.
final class SpinTheBottleEntryCard: UIView, UITextFieldDelegate {
    private let glass = GlassView()
    private let eyebrow = UILabel()
    private let nameGlass = GlassView()
    let nameField = UITextField()
    let truth = SpinTheBottleCardField(kind: .truth)
    let dare = SpinTheBottleCardField(kind: .dare)
    private let helper = UILabel()
    private let defaultHelper = "Only you see this. Tap Next Person and pass the phone on."
    var onChange: (() -> Void)?
    /// Return on the dare field.
    var onSubmit: (() -> Void)?
    /// A starter text for "Suggest" (different from what's in the field).
    var suggestion: ((SpinTheBottleKind, String) -> String?)?
    var onBeginEditing: ((UIView) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let day = Theme.isDay
        glass.cornerRadius = 24
        glass.tintAlpha = day ? 0.35 : 0.32
        nameGlass.isCapsule = true
        nameGlass.tintAlpha = day ? 0.5 : 0.3
        nameField.font = Theme.pro(17, .semibold)
        nameField.textColor = SpinTheBottleStyle.text
        nameField.tintColor = SpinTheBottleStyle.text
        nameField.textAlignment = .center
        nameField.returnKeyType = .next
        nameField.autocorrectionType = .no
        nameField.spellCheckingType = .no
        nameField.autocapitalizationType = .words
        nameField.textContentType = nil   // no AutoFill: every player types their own name
        nameField.keyboardAppearance = day ? .light : .dark
        nameField.attributedPlaceholder = NSAttributedString(string: "Your name", attributes: [
            .foregroundColor: SpinTheBottleStyle.faint, .font: Theme.pro(17, .regular)])
        nameField.delegate = self
        nameField.accessibilityLabel = "Your name"
        nameField.addTarget(self, action: #selector(nameChanged), for: .editingChanged)
        let pencil = UIImageView(image: UIImage(systemName: "pencil", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
        pencil.tintColor = SpinTheBottleStyle.faint
        pencil.isUserInteractionEnabled = false
        helper.font = Theme.pro(12.5, .regular)
        helper.textColor = SpinTheBottleStyle.faint
        helper.textAlignment = .center
        helper.numberOfLines = 2
        helper.text = defaultHelper

        for f in [truth, dare] {
            f.onChange = { [weak self] in self?.onChange?() }
            f.onBeginEditing = { [weak self] v in self?.onBeginEditing?(v) }
            f.onSuggest = { [weak self, weak f] in
                guard let self, let f, let s = self.suggestion?(f.kind, f.value) else { return }
                f.value = s
                self.onChange?()
            }
        }
        truth.onReturn = { [weak self] in self?.dare.textView.becomeFirstResponder() }
        dare.onReturn = { [weak self] in self?.onSubmit?() }

        let stack = UIStackView(arrangedSubviews: [eyebrow, nameGlass, truth, dare, helper])
        stack.axis = .vertical
        stack.spacing = 12
        stack.setCustomSpacing(10, after: eyebrow)
        stack.setCustomSpacing(10, after: nameGlass)
        stack.setCustomSpacing(10, after: truth)
        for v in [glass, stack, nameField, pencil] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.content.addSubview(stack)
        nameGlass.content.addSubview(nameField)
        nameGlass.content.addSubview(pencil)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -14),
            nameGlass.heightAnchor.constraint(equalToConstant: 48),
            nameField.leadingAnchor.constraint(equalTo: nameGlass.content.leadingAnchor, constant: 36),
            nameField.trailingAnchor.constraint(equalTo: nameGlass.content.trailingAnchor, constant: -36),
            nameField.topAnchor.constraint(equalTo: nameGlass.content.topAnchor),
            nameField.bottomAnchor.constraint(equalTo: nameGlass.content.bottomAnchor),
            pencil.trailingAnchor.constraint(equalTo: nameGlass.content.trailingAnchor, constant: -16),
            pencil.centerYAnchor.constraint(equalTo: nameGlass.content.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    var name: String { nameField.text ?? "" }

    /// Nothing typed (a prefilled name alone doesn't count when `prefilled` matches).
    func isEmpty(prefilled: String?) -> Bool {
        let n = SpinTheBottleModel.clean(name, max: SpinTheBottleModel.maxNameLength)
        let typedName = !n.isEmpty && n != (prefilled ?? "")
        return !typedName && truth.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && dare.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func configure(number: Int, colorIndex: Int, name: String?) {
        let c = SpinTheBottleArt.seatText(colorIndex)
        eyebrow.attributedText = Theme.label("Player \(number)", size: 11, color: c)
        nameField.text = name
        nameGlass.hairline = SpinTheBottleArt.seatColor(colorIndex).withAlphaComponent(Theme.pick(0.45, 0.55))
        truth.value = ""
        dare.value = ""
        showProblem(nil)
    }

    func showProblem(_ text: String?) {
        helper.text = text ?? defaultHelper
        helper.textColor = text == nil ? SpinTheBottleStyle.faint : SpinTheBottleStyle.warning
        helper.font = Theme.pro(12.5, text == nil ? .regular : .semibold)
        if text != nil { SpinTheBottleStyle.shake(nameGlass) }
    }

    @objc private func nameChanged() {
        if helper.text != defaultHelper { showProblem(nil) }
        onChange?()
    }

    func textFieldDidBeginEditing(_ textField: UITextField) { onBeginEditing?(nameGlass) }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        truth.textView.becomeFirstResponder()
        return false
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let current = textField.text ?? ""
        guard let r = Range(range, in: current) else { return true }
        return current.replacingCharacters(in: r, with: string).count <= SpinTheBottleModel.maxNameLength
    }
}
