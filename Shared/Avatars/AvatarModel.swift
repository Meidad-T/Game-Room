import Foundation

/// A personal (human) avatar, ported from the owner's bRUSH app: numbered PNG layers in `Avatars.xcassets`
/// (`avatar/<part>_<n>`), stacked in bRUSH's order over a square background:
/// background (aspect-fill) -> body -> shirt -> eyes -> facial hair -> mouth -> hair (each fills the square).
///
/// Travels as a compact CODE string: `v1.bg3.b2.s5.e1.m4.h17.f0` (`0` = no such part). Parsing is forgiving:
/// unknown keys are ignored, missing or out-of-range parts become "none" (background falls back to 1), so a code
/// from a newer app with more parts still shows. Codes are display-only — never trusted for anything else.
public struct AvatarParts: Equatable, Hashable {
    /// One layer kind. `allCases` is the BUILDER tab order; `drawOrder` is the stacking order.
    public enum Part: String, CaseIterable {
        case body, shirt, eyes, mouth, hair, facialHair, background

        /// Key in the avatar code.
        var key: String {
            switch self {
            case .background: return "bg"
            case .body: return "b"
            case .shirt: return "s"
            case .eyes: return "e"
            case .mouth: return "m"
            case .hair: return "h"
            case .facialHair: return "f"
            }
        }

        /// Asset name prefix inside `Avatars.xcassets` (the `avatar` folder provides the namespace).
        var assetPrefix: String {
            switch self {
            case .background: return "avatar/background_"
            case .body: return "avatar/body_"
            case .shirt: return "avatar/shirt_"
            case .eyes: return "avatar/eyes_"
            case .mouth: return "avatar/mouth_"
            case .hair: return "avatar/hair_"
            case .facialHair: return "avatar/facial_hair_"
            }
        }

        /// Number of variants (1...count), exactly bRUSH's personal set.
        public var count: Int {
            switch self {
            case .background: return 21
            case .body: return 7
            case .shirt: return 16
            case .eyes: return 7
            case .mouth: return 8
            case .hair: return 56
            case .facialHair: return 10
            }
        }

        /// Only the background can't be removed.
        public var isOptional: Bool { self != .background }

        /// Builder tab title.
        public var title: String {
            switch self {
            case .background: return "Background"
            case .body: return "Skin"
            case .shirt: return "Shirt"
            case .eyes: return "Eyes"
            case .mouth: return "Mouth"
            case .hair: return "Hair"
            case .facialHair: return "Facial Hair"
            }
        }

        public func assetName(_ n: Int) -> String { assetPrefix + String(n) }

        /// bRUSH's layer order (AvatarView): background, body, shirt, eyes, facial hair, mouth, hair.
        public static let drawOrder: [Part] = [.background, .body, .shirt, .eyes, .facialHair, .mouth, .hair]
    }

    public var background: Int
    public var body: Int?
    public var shirt: Int?
    public var eyes: Int?
    public var mouth: Int?
    public var hair: Int?
    public var facialHair: Int?

    public init(background: Int = 1, body: Int? = nil, shirt: Int? = nil, eyes: Int? = nil, mouth: Int? = nil,
                hair: Int? = nil, facialHair: Int? = nil) {
        self.background = background
        self.body = body; self.shirt = shirt; self.eyes = eyes; self.mouth = mouth
        self.hair = hair; self.facialHair = facialHair
        normalize()
    }

    /// The selected variant of a part (nil = none). Setting an out-of-range value clears it (background -> 1).
    public subscript(part: Part) -> Int? {
        get {
            switch part {
            case .background: return background
            case .body: return body
            case .shirt: return shirt
            case .eyes: return eyes
            case .mouth: return mouth
            case .hair: return hair
            case .facialHair: return facialHair
            }
        }
        set {
            let v = newValue.flatMap { (1...part.count).contains($0) ? $0 : nil }
            switch part {
            case .background: background = v ?? 1
            case .body: body = v
            case .shirt: shirt = v
            case .eyes: eyes = v
            case .mouth: mouth = v
            case .hair: hair = v
            case .facialHair: facialHair = v
            }
        }
    }

    private mutating func normalize() {
        for p in Part.allCases { self[p] = self[p] }
    }

    /// Asset names to stack, bottom to top (background first).
    public var layers: [String] {
        Part.drawOrder.compactMap { p in self[p].map { p.assetName($0) } }
    }

    // MARK: Code

    public static let codeVersion = 1
    /// Hard cap for a code (and for a whole wire profile).
    public static let maxCodeLength = 64

    /// `v1.bg3.b2.s5.e1.m4.h17.f0` — always every key, in a fixed order, `0` for none.
    public var code: String {
        let order: [Part] = [.background, .body, .shirt, .eyes, .mouth, .hair, .facialHair]
        return (["v\(Self.codeVersion)"] + order.map { "\($0.key)\(self[$0] ?? 0)" }).joined(separator: ".")
    }

    /// Parses a code. nil for anything that isn't a versioned avatar code with at least one known part.
    public init?(code raw: String) {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty, s.count <= Self.maxCodeLength,
              s.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." })
        else { return nil }
        var tokens = s.split(separator: ".", omittingEmptySubsequences: true)[...]
        guard let head = tokens.popFirst(), head.first == "v", head.count >= 2, head.count <= 4,
              Int(head.dropFirst()) != nil else { return nil }
        var parts = AvatarParts()
        var known = 0
        for t in tokens {
            let key = String(t.prefix(while: { $0.isLetter }))
            let digits = t.dropFirst(key.count)
            guard let part = Part.allCases.first(where: { $0.key == key }), !digits.isEmpty, digits.count <= 4,
                  digits.allSatisfy(\.isNumber), let n = Int(digits) else { continue }   // unknown / future key
            known += 1
            parts[part] = n == 0 ? nil : n
        }
        guard known > 0 else { return nil }
        self = parts
    }

    // MARK: Random

    /// A complete, good-looking random avatar (every part, facial hair now and then).
    public static func random<G: RandomNumberGenerator>(using g: inout G) -> AvatarParts {
        var p = AvatarParts()
        for part in Part.allCases { p[part] = Int.random(in: 1...part.count, using: &g) }
        if Int.random(in: 0..<10, using: &g) >= 3 { p.facialHair = nil }
        return p
    }

    public static func random() -> AvatarParts {
        var g = SystemRandomNumberGenerator()
        return random(using: &g)
    }
}

/// A player's profile as it travels with a match: avatar code + optional short display name,
/// `"<avatar code>|<name>"` (either side may be empty; `""` = unknown). Display-only, sanitized on the way in.
public struct PlayerProfile: Equatable {
    public var avatar: AvatarParts?
    public var name: String?

    /// Longest display name we keep (characters).
    public static let maxNameLength = 20

    public init(avatar: AvatarParts?, name: String?) {
        self.avatar = avatar
        self.name = Self.sanitizedName(name)
    }

    /// Parses a wire profile; anything malformed or oversized yields an empty profile.
    public init(wire raw: String) {
        guard !raw.isEmpty, raw.count <= AvatarParts.maxCodeLength, raw.utf8.count <= 256 else {
            self.init(avatar: nil, name: nil)
            return
        }
        let pieces = raw.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        let avatar = pieces.first.flatMap { AvatarParts(code: String($0)) }
        self.init(avatar: avatar, name: pieces.count > 1 ? String(pieces[1]) : nil)
    }

    public var isEmpty: Bool { avatar == nil && name == nil }

    /// Canonical wire string (`""` when empty). Always <= 64 characters.
    public var wire: String {
        guard !isEmpty else { return "" }
        let code = avatar?.code ?? ""
        guard let name else { return code }
        return code + "|" + name
    }

    /// Canonical form of a received wire string ("" if unusable).
    public static func sanitizedWire(_ raw: String) -> String { PlayerProfile(wire: raw).wire }

    /// Trims, drops control / format / separator characters, collapses spaces, caps the length. nil if empty.
    public static func sanitizedName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var out = ""
        var lastWasSpace = true
        for ch in raw.prefix(200) {
            // Bound combining-mark stacks and odd scalars; keep normal letters, digits, punctuation, emoji.
            guard ch.unicodeScalars.count <= 8, ch != "|" else { continue }
            if ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || CharacterSet.illegalCharacters.contains($0) }) {
                continue
            }
            if ch.isWhitespace || ch.isNewline {
                if !lastWasSpace { out.append(" ") }
                lastWasSpace = true
                continue
            }
            out.append(ch)
            lastWasSpace = false
            if out.count >= maxNameLength { break }
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
