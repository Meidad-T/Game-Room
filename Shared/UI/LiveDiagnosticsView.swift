import UIKit

/// The hidden live-play diagnostics panel (docs/specs/LIVE_PLAY.md §4 "Delivery robustness"): a small glass card
/// with the last `LiveDiagnostics` events (newest at the bottom), so the owner can show what iOS delivered on a real
/// two-phone test. Opened by triple-tapping the top of a live lobby / match (`LiveHostViewController`); tap it to
/// close. Read-only, in memory, never shown unless asked for.
@MainActor
final class LiveDiagnosticsView: UIView {
    private let glass = GlassView()
    private let title = UILabel()
    private let body = UILabel()
    private let hint = UILabel()
    private var observer: NSObjectProtocol?
    /// Extra lines on top (my id, the match on screen, the poll interval).
    var header: () -> String = { "" } { didSet { refresh() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "live-diagnostics"
        glass.cornerRadius = 18
        glass.tintAlpha = 0.55
        let p = Theme.P
        title.attributedText = Theme.label("Live diagnostics", size: 10,
                                           color: Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.5)))
        body.font = Theme.mono(10.5, .regular)
        body.textColor = p.text
        body.numberOfLines = 0
        body.lineBreakMode = .byCharWrapping
        hint.font = Theme.pro(11, .regular)
        hint.textColor = p.textDim
        hint.text = "Tap to close · newest last · 2 s poll"
        let stack = UIStackView(arrangedSubviews: [title, body, hint])
        stack.axis = .vertical
        stack.spacing = 6
        for v in [glass, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.content.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -14),
        ])
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(close)))
        observer = NotificationCenter.default.addObserver(forName: LiveDiagnostics.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The text on the panel (also what tests read).
    var text: String { body.text ?? "" }

    func refresh() {
        let events = LiveDiagnostics.shared.lines
        let top = header()
        body.text = ([top].filter { !$0.isEmpty } + (events.isEmpty ? ["(nothing yet)"] : events)).joined(separator: "\n")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, superview == nil, let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
    }

    @objc private func close() {
        UIMotion.exit(self) { [weak self] in self?.removeFromSuperview() }
    }
}
