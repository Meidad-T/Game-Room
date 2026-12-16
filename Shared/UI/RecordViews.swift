import UIKit

/// What the Messages drawer header shows about this chat: my record with the people in it and their faces.
/// Built from the `RecordBook` (`make`), drawn by `GameDrawerView.setRivalry(_:)`.
public struct DrawerRivalry: Equatable {
    /// Profile wire strings ("" = known person, no profile). 1:1: the friend; group: up to 3, newest first.
    public var faces: [String]
    /// The friend's Game Room name (1:1 chats only).
    public var name: String?
    /// 1:1: my record against this friend (all chats); group: my record in this chat.
    public var record: WinLoss
    public var isGroup: Bool

    public init(faces: [String], name: String?, record: WinLoss, isGroup: Bool) {
        self.faces = faces; self.name = name; self.record = record; self.isGroup = isGroup
    }

    /// nil when there's nothing to say (first visit: keep "Pick a game to play together").
    public static func make(book: RecordBook, chat: String, remotes: [String]) -> DrawerRivalry? {
        let members = Set(remotes.filter { !$0.isEmpty })
        if members.count > 1 {
            let faces = book.recentProfiles(chat: chat, limit: 3).map(\.profile).filter { !$0.isEmpty }
            let record = book.chat(chat)?.total ?? WinLoss()
            guard record.played > 0 || !faces.isEmpty else { return nil }
            return DrawerRivalry(faces: faces, name: nil, record: record, isGroup: true)
        }
        let chatRecord = book.chat(chat)?.total ?? WinLoss()
        guard let friend = book.friendID(chat: chat, remotes: remotes) else {
            return chatRecord.played > 0 ? DrawerRivalry(faces: [], name: nil, record: chatRecord, isGroup: false) : nil
        }
        let profile = book.person(friend)?.profile ?? ""
        let record = book.rival(friend)?.total ?? chatRecord
        guard record.played > 0 || !profile.isEmpty else { return nil }
        return DrawerRivalry(faces: profile.isEmpty ? [] : [profile], name: PlayerProfile(wire: profile).name,
                             record: record, isGroup: false)
    }

    /// The subtitle: record FIRST (tail truncation can only cut the name, never the numbers) — "5–3 vs Dana",
    /// "7–4 in this chat", or "Pick a game to play with Dana" before the first finished game. nil = default text.
    public var subtitleText: String? {
        if record.played > 0 {
            if isGroup { return record.short + " in this chat" }
            return record.short + (name.map { " vs \($0)" } ?? " in this chat")
        }
        if !isGroup, let name { return "Pick a game to play with \(name)" }
        return nil
    }

    /// `subtitleText` styled: numbers in monospaced semibold primary text, the rest in the drawer's subtitle color.
    func subtitle(size: CGFloat, color: UIColor) -> NSAttributedString? {
        guard let text = subtitleText else { return nil }
        let out = NSMutableAttributedString(string: text, attributes: [.font: Theme.pro(size, .regular), .foregroundColor: color])
        if record.played > 0 {
            out.addAttributes([.font: Theme.digits(size, .semibold), .foregroundColor: Theme.P.text],
                              range: NSRange(location: 0, length: (record.short as NSString).length))
        }
        return out
    }

    /// "Your record against Dana: 5 wins, 3 losses" (VoiceOver).
    public var spoken: String {
        let who = isGroup ? "in this chat" : (name.map { "against \($0)" } ?? "in this chat")
        if record.played == 0 { return name.map { "Pick a game to play with \($0)" } ?? "Pick a game to play together" }
        return "Your record \(who): \(record.spoken)"
    }
}

/// The small rivalry face(s) in the drawer header: 1:1 = one 30 pt disc; group = up to 3 overlapping 24 pt discs.
/// Avatar, else a glass disc with the name's initial, else a person glyph. Not interactive.
final class DrawerFacesView: UIView {
    static let single: CGFloat = 30
    static let small: CGFloat = 24
    static let overlap: CGFloat = 8

    private var profiles: [String] = []
    private var group = false
    private var discs: [UIView] = []
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        observer = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func set(profiles: [String], group: Bool) {
        let shown = Array(profiles.prefix(group ? 3 : 1))
        guard shown != self.profiles || group != self.group || discs.isEmpty != shown.isEmpty else { return }
        self.profiles = shown
        self.group = group
        rebuild()
        invalidateIntrinsicContentSize()
    }

    private var side: CGFloat { group ? Self.small : Self.single }

    override var intrinsicContentSize: CGSize {
        guard !profiles.isEmpty else { return CGSize(width: 0, height: Self.single) }
        let n = CGFloat(profiles.count)
        return CGSize(width: side + (n - 1) * (side - Self.overlap), height: Self.single)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Newest face on top at the right; earlier ones tuck under to the left.
        let y = (bounds.height - side) / 2
        for (i, d) in discs.enumerated() {
            let x = bounds.width - side - CGFloat(i) * (side - Self.overlap)
            d.frame = CGRect(x: x, y: y, width: side, height: side)
        }
    }

    private func rebuild() {
        discs.forEach { $0.removeFromSuperview() }
        discs = profiles.map(makeDisc)
        // Insert in reverse so the newest (index 0, rightmost) ends up on top.
        for d in discs.reversed() { addSubview(d) }
        setNeedsLayout()
    }

    private func makeDisc(_ wire: String) -> UIView {
        let s = side
        let disc = UIView(frame: CGRect(x: 0, y: 0, width: s, height: s))
        disc.layer.cornerRadius = s / 2
        disc.clipsToBounds = true
        // Group discs get a cut-out ring in the sky color so overlapping faces read separately; 1:1 = a hairline.
        disc.layer.borderWidth = group ? 1.5 : 0.75
        disc.layer.borderColor = group ? Theme.P.skyTop.cgColor
                                       : Theme.pick(UIColor(white: 1, alpha: 0.18), UIColor(white: 0, alpha: 0.08)).cgColor
        let profile = PlayerProfile(wire: wire)
        if let img = AvatarRenderer.image(code: wire, diameter: s) {
            let iv = UIImageView(image: img)
            iv.frame = disc.bounds
            iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            disc.addSubview(iv)
        } else {
            let glass = GlassView(frame: disc.bounds)
            glass.isCapsule = true
            glass.tintAlpha = 0.2
            glass.hairline = .clear
            glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            disc.addSubview(glass)
            let label = UILabel(frame: disc.bounds)
            label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            label.textAlignment = .center
            label.textColor = Theme.P.textDim
            if let initial = profile.name?.first {
                label.text = String(initial).uppercased()
                label.font = Theme.pro(group ? 11 : 13, .semibold)
            } else {
                let icon = UIImage(systemName: "person.fill",
                                   withConfiguration: UIImage.SymbolConfiguration(pointSize: s * 0.42, weight: .medium))
                let iv = UIImageView(image: icon)
                iv.frame = disc.bounds
                iv.contentMode = .center
                iv.tintColor = Theme.P.textFaint
                iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                disc.addSubview(iv)
            }
            disc.addSubview(label)
        }
        return disc
    }
}

#if DEBUG
/// Sample records for review screens (Lab `-uiRivalry …`, app `-appRecords demo`). Writes into the given book.
enum RecordDemo {
    static let chat = "demo-chat-1to1"
    static let remote = "demo-remote-dana"
    static let groupChat = "demo-chat-group"
    static let groupRemotes = ["demo-remote-dana", "demo-remote-sam", "demo-remote-noa"]

    /// A fixed random avatar (display only — a stdlib generator over SeededRandom is fine here).
    static func avatar(_ seed: UInt64) -> AvatarParts {
        struct Fixed: RandomNumberGenerator { var r: SeededRandom; mutating func next() -> UInt64 { r.next() } }
        var g = Fixed(r: SeededRandom(raw: seed))
        return AvatarParts.random(using: &g)
    }

    static func profile(_ name: String?, seed: UInt64) -> String { PlayerProfile(avatar: avatar(seed), name: name).wire }

    /// A separate in-memory-ish book (its own suite), filled with a believable history.
    static func book(friendName: String = "Dana") -> RecordBook {
        let suite = UserDefaults(suiteName: "gameroom.demo.records") ?? .standard
        let book = RecordBook(defaults: suite, prefix: "demo.")
        book.reset()
        fill(book, friendName: friendName)
        return book
    }

    static func fill(_ book: RecordBook, friendName: String = "Dana") {
        let me = "demo-me"
        let friends: [(id: String, profile: String)] = [
            ("demo-dana", profile(friendName, seed: 0x2A7A_7A12)),
            ("demo-sam", profile("Sam", seed: 0x51_7E)),
            ("demo-noa", profile("Noa", seed: 0x40A)),
            ("demo-lee", profile("Lee", seed: 0x1EE7)),
        ]
        let games = GameCatalog.visible.filter { !$0.isLocalOnly }.map(\.id)   // party games keep no records
        guard !games.isEmpty else { return }
        // Learn faces: Dana in our 1:1 chat; Sam + Noa (and Dana) in the group.
        book.notePlayers(players: [me, friends[0].id], profiles: ["", friends[0].profile], local: me, chat: chat,
                         remotes: [remote], senderRemote: remote, senderPlayer: friends[0].id, holdsSeat: true)
        for (i, f) in friends.prefix(3).enumerated() {
            book.notePlayers(players: [me, f.id], profiles: ["", f.profile], local: me, chat: groupChat,
                             remotes: groupRemotes, senderRemote: groupRemotes[i], senderPlayer: f.id, holdsSeat: true)
        }
        book.notePlayers(players: [me, friends[3].id], profiles: ["", friends[3].profile], local: me, chat: "demo-chat-lee",
                         remotes: ["demo-remote-lee"], senderRemote: nil, senderPlayer: nil, holdsSeat: true)
        // Results: Dana 5–3 (1:1), the group 6–3, Lee 2–2–1; spread over the games.
        var n = 0
        func play(_ friend: Int, _ chatKey: String, _ outcomes: [RecordBook.Outcome]) {
            for o in outcomes {
                n += 1
                book.record(.init(gameID: games[(n * 7 + friend) % games.count], matchID: "demo-\(n)", outcome: o,
                                  opponents: [friends[friend].id], chat: chatKey))
            }
        }
        play(0, chat, [.win, .loss, .win, .win, .loss, .win, .loss, .win])
        play(1, groupChat, [.win, .win, .loss, .win])
        play(2, groupChat, [.loss, .win, .win, .loss, .win])
        play(3, "demo-chat-lee", [.win, .loss, .draw, .loss, .win])
    }

    /// The Lab: a history against Player 2 (`lab-player-2`) in this game, and Player 2's face cached.
    static func seedLab(_ book: RecordBook, game: String, player2Profile: String) {
        book.notePlayers(players: ["lab-player-1", "lab-player-2"], profiles: ["", player2Profile], local: "lab-player-1",
                         chat: "lab", remotes: ["lab-remote-2"], senderRemote: "lab-remote-2", senderPlayer: "lab-player-2",
                         holdsSeat: true)
        let outcomes: [RecordBook.Outcome] = [.win, .loss, .win, .win, .loss, .win, .loss]
        for (i, o) in outcomes.enumerated() {
            book.record(.init(gameID: game, matchID: "lab-demo-\(i)", outcome: o, opponents: ["lab-player-2"], chat: "lab"))
        }
    }
}
#endif
