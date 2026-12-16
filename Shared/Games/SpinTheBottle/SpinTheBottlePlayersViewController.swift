import UIKit

/// The Players sheet (page sheet, medium + large): rename (tap), remove (swipe; never below 2), reorder seats
/// (Edit), Add Player (the setup card), "Mix in starter cards", "Reshuffle cards" and New Game.
/// Card text is never shown here, only how many each person wrote.
final class SpinTheBottlePlayersViewController: UITableViewController {
    private unowned let game: SpinTheBottleViewController
    private enum Section: Int, CaseIterable { case players, add, deck, reset }

    init(game: SpinTheBottleViewController) {
        self.game = game
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// "1 truth · 1 dare" (never the text itself).
    static func countText(_ c: (truths: Int, dares: Int)) -> String {
        if c.truths == 0, c.dares == 0 { return "No cards yet" }
        let t = c.truths == 1 ? "1 truth" : "\(c.truths) truths"
        let d = c.dares == 1 ? "1 dare" : "\(c.dares) dares"
        return "\(t) \u{00B7} \(d)"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Players"
        navigationItem.rightBarButtonItem = editButtonItem
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        view.tintColor = SpinTheBottleArt.glass.shade(Theme.isDay ? -0.12 : 0)
        tableView.backgroundColor = Theme.pick(UIColor(hex: 0x16132E), UIColor(hex: 0xF3F1EC))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "plain")
        tableView.allowsSelectionDuringEditing = true
    }

    private var players: [SpinTheBottlePlayer] { game.model.players }

    override func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .players: return players.count
        case .add, .reset: return 1
        case .deck: return 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .players: return "Seating order"
        case .deck: return "Cards"
        default: return nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .players: return "Tap a name to rename. The bottle never picks the person spinning."
        case .deck: return "Starter cards always fill in when yours run out."
        default: return nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = Theme.pick(UIColor(hex: 0x24203F), .white)
        var c = cell.defaultContentConfiguration()
        switch Section(rawValue: indexPath.section)! {
        case .players:
            let p = players[indexPath.row]
            c.text = p.name
            c.textProperties.font = Theme.pro(17, .semibold)
            var detail = Self.countText(game.model.counts(for: p.id))
            if indexPath.row == game.model.spinnerIndex, game.model.started { detail += " \u{00B7} Spins next" }
            c.secondaryText = detail
            c.secondaryTextProperties.color = .secondaryLabel
            c.image = Self.seatDot(p)
            cell.accessibilityLabel = "\(p.name), \(detail)"
            cell.accessibilityHint = "Double-tap to rename."
        case .add:
            c.text = "Add Player"
            c.image = UIImage(systemName: "plus.circle.fill")
            c.textProperties.color = view.tintColor
            let full = players.count >= SpinTheBottleModel.maxPlayers
            cell.isUserInteractionEnabled = !full
            c.textProperties.color = full ? .tertiaryLabel : view.tintColor
            if full { c.secondaryText = "The table is full (12 players)." }
        case .deck:
            if indexPath.row == 0 {
                c.text = "Mix in starter cards"
                let s = UISwitch()
                s.isOn = game.model.mixStarters
                s.onTintColor = view.tintColor
                s.addAction(UIAction { [weak self] a in
                    guard let sw = a.sender as? UISwitch else { return }
                    Haptics.selection()
                    self?.game.update { $0.mixStarters = sw.isOn }
                }, for: .valueChanged)
                cell.accessoryView = s
                cell.selectionStyle = .none
            } else {
                c.text = "Reshuffle cards"
                c.secondaryText = "Every card can come up again."
                c.secondaryTextProperties.color = .secondaryLabel
                c.textProperties.color = view.tintColor
            }
        case .reset:
            c.text = "New Game"
            c.textProperties.color = .systemRed
            c.textProperties.alignment = .center
        }
        cell.contentConfiguration = c
        return cell
    }

    /// A flat seat-colour disc with the initial, like the chips at the table.
    private static func seatDot(_ p: SpinTheBottlePlayer) -> UIImage {
        let side: CGFloat = 30
        let color = SpinTheBottleArt.seatColor(p.color)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            color.withAlphaComponent(Theme.pick(0.28, 0.22)).setFill()
            UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: side, height: side)).fill()
            color.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 0.75, y: 0.75, width: side - 1.5, height: side - 1.5))
            ring.lineWidth = 1.5
            ring.stroke()
            let s = PlayerCircle.initial(of: p.name) as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.pro(13, .bold), .foregroundColor: SpinTheBottleArt.seatText(p.color)]
            let size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), withAttributes: attrs)
        }.withRenderingMode(.alwaysOriginal)
    }

    // MARK: Actions

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .players:
            let p = players[indexPath.row]
            game.askName(title: "Rename", current: p.name) { [weak self] name in
                guard let self else { return nil }
                if let problem = self.game.update({ $0.rename(p.id, to: name) }) {
                    return problem == .duplicateName ? "Already playing. Add an initial?" : "Add a name first."
                }
                self.changed()
                return nil
            }
        case .add:
            Haptics.selection()
            dismiss(animated: true)
            game.addPlayerFromSheet()
        case .deck:
            guard indexPath.row == 1 else { return }
            game.update { $0.reshuffle() }
            Haptics.notify(.success)
            SpinTheBottleToast.show("Cards reshuffled", symbol: "shuffle", in: view, top: 8)
        case .reset:
            let a = UIAlertController(title: "Start a new game?", message: "Everyone and their truths and dares will be cleared.",
                                      preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            a.addAction(UIAlertAction(title: "New Game", style: .destructive) { [weak self] _ in self?.game.newGameFromSheet() })
            game.presentThemed(a)
        }
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == Section.players.rawValue
    }

    override func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell.EditingStyle {
        indexPath.section == Section.players.rawValue && players.count > SpinTheBottleModel.minPlayers ? .delete : .none
    }

    override func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        players.count > SpinTheBottleModel.minPlayers
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, players.count > SpinTheBottleModel.minPlayers else { return }
        let id = players[indexPath.row].id
        game.update { $0.remove(id) }
        Haptics.impact(.light)
        tableView.performBatchUpdates({ tableView.deleteRows(at: [indexPath], with: .automatic) }, completion: { _ in
            tableView.reloadData()
        })
        game.playersChanged()
    }

    override func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        indexPath.section == Section.players.rawValue
    }

    override func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath,
                            toProposedIndexPath proposed: IndexPath) -> IndexPath {
        guard proposed.section == Section.players.rawValue else {
            return IndexPath(row: proposed.section < Section.players.rawValue ? 0 : players.count - 1, section: Section.players.rawValue)
        }
        return proposed
    }

    override func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        game.update { $0.move(from: source.row, to: destination.row) }
        game.playersChanged()
        DispatchQueue.main.async { tableView.reloadSections(IndexSet(integer: Section.players.rawValue), with: .none) }
    }

    private func changed() {
        tableView.reloadSections(IndexSet(integer: Section.players.rawValue), with: .none)
        game.playersChanged()
    }
}
