import Foundation
import CryptoKit

/// The pure, deterministic core of LIVE group play (docs/specs/LIVE_PLAY.md §3–4): entry timestamps, the clock of the
/// seat to act, timeout validation, the claim (skip) chain and FORK CHOICE between two chains of the same match.
/// No clocks inside: "now" is always passed in, and validation only ever uses the claimed timestamps.
public enum LiveChain<R: GameRules> {
    // MARK: Wire helpers

    /// Absolute times -> wire deltas (first from `start`). Absolute times are non-decreasing, so deltas are >= 0.
    static func deltas(_ times: [Int], start: Int) -> [Int] {
        var prev = start
        return times.map { t in defer { prev = t }; return max(0, t - prev) }
    }

    /// Wire deltas -> absolute times; nil if anything is out of range (negative / huge / bad start).
    static func absolute(_ deltas: [Int], start: Int) -> [Int]? {
        guard start >= 0, start < LiveLimits.maxStartMs else { return nil }
        var t = start
        var out: [Int] = []
        out.reserveCapacity(deltas.count)
        for d in deltas {
            guard d >= 0, d <= LiveLimits.maxDeltaMs else { return nil }
            t += d
            out.append(t)
        }
        return out
    }

    // MARK: Clock

    /// Time of the last entry, or the start time (0 for classic records).
    public static func lastTime(_ record: MatchRecord<R>) -> Int { record.times.last ?? record.startTime ?? 0 }

    /// When the seat to act runs out of time: (last entry ts, or start ts) + turnSeconds.
    public static func deadline(_ record: MatchRecord<R>, live: LivePlay) -> Int { lastTime(record) + live.turnMs }

    // MARK: Timeouts

    /// The seat that claimed timeout `move` entered for `idle` (the rules encode it in the move), nil if none matches.
    public static func claimant(of move: R.Move, idle: Seat, seats: Int) -> Seat? {
        for c in 0..<max(0, seats) where c != idle {
            if let m = R.timeoutMove(for: idle, claimedBy: c), R.wireCompacted(m) == R.wireCompacted(move) { return c }
        }
        return nil
    }

    /// Why timeout entry `index` is invalid (nil = fine): it must come at least `turnSeconds` after the previous
    /// entry (or the start), and be claimed by another seat of the match. Deterministic: claimed timestamps only.
    static func timeoutProblem(_ record: MatchRecord<R>, index i: Int, live: LivePlay) -> String? {
        guard i < record.times.count, let st = record.startTime else { return "timeout without a time" }
        let prev = i == 0 ? st : record.times[i - 1]
        guard record.times[i] >= prev + live.turnMs else { return "claimed before the turn timed out" }
        guard claimant(of: record.moves[i].m, idle: record.moves[i].s, seats: record.players.count) != nil else {
            return "timeout claimed by an unknown seat"
        }
        return nil
    }

    /// A timeout claim the local seat may make now: the idle seats it skips (in order), the entries + their times,
    /// the state after each, and whether it ends the match (else it ends at the local seat's turn).
    public struct Claim {
        public var skipped: [Seat]
        public var entries: [SeatedMove<R.Move>]
        public var times: [Int]
        /// `states[j]` = the state after `entries[j]`.
        public var states: [R.State]
        public var endsMatch: Bool
        public var finalState: R.State { states[states.count - 1] }
    }

    /// The skip chain `local` may claim at `nowMs` (docs/specs/LIVE_PLAY.md §3): apply timeout moves (claimed by
    /// `local`) to scratch states until the phase reaches `local` (or the match finishes); nil if it loops, a seat
    /// can't be timed out, or the chain isn't due yet. Every skipped seat must have had its full `turnSeconds`:
    /// due when `now >= deadline + (k - 1) * turnSeconds`.
    ///
    /// Timestamps: the LATEST legal ones, counted back from `now - 1` one `turnSeconds` apart (each >= its own
    /// deadline), so a claim's entries carry about when the claimant really acted and fork choice ("earliest wins")
    /// favours whoever acted first. For one skip this is the spec's `max(deadline, now - 1)`.
    public static func claim(_ record: MatchRecord<R>, state: R.State, local: Seat, nowMs: Int, live: LivePlay) -> Claim? {
        let seats = record.players.count
        guard local >= 0, local < seats, case .turn(let first) = R.phase(of: state), first != local else { return nil }
        var s = state
        var skipped: [Seat] = [], entries: [SeatedMove<R.Move>] = [], states: [R.State] = []
        var ends = false
        while true {
            guard case .turn(let idle) = R.phase(of: s) else { ends = true; break }
            if idle == local { break }
            guard !skipped.contains(idle), skipped.count < seats,
                  let m = R.timeoutMove(for: idle, claimedBy: local), R.validate(m, by: idle, in: s) == .ok else { return nil }
            s = R.apply(m, by: idle, to: s)
            skipped.append(idle)
            entries.append(SeatedMove(seat: idle, move: m))
            states.append(s)
            if R.phase(of: s).isFinished { ends = true; break }
        }
        guard !entries.isEmpty else { return nil }
        let k = entries.count, t = live.turnMs
        let firstDeadline = lastTime(record) + t
        guard nowMs >= firstDeadline + (k - 1) * t else { return nil }
        var times: [Int] = []
        var lower = firstDeadline
        for j in 0..<k {
            let ts = max(lower, nowMs - 1 - (k - 1 - j) * t)
            times.append(ts)
            lower = ts + t
        }
        return Claim(skipped: skipped, entries: entries, times: times, states: states, endsMatch: ends)
    }

    // MARK: Fork choice

    /// How an incoming chain relates to mine (same match).
    public enum Relation: Equatable {
        /// Different seed / players / start: not the same match (ignored).
        case incompatible
        /// Mine has every entry of theirs (equal or longer): nothing new.
        case mineCovers
        /// Theirs = mine + more entries, starting at index `from`.
        case theirsExtends(from: Int)
        /// The chains first differ at `index`; `theirsWins` by fork choice (smaller timestamp, then smaller hash).
        case diverge(index: Int, theirsWins: Bool)
    }

    /// Entry identity on the wire: seat + (compacted) move + timestamp.
    static func sameEntry(_ a: MatchRecord<R>, _ b: MatchRecord<R>, _ i: Int) -> Bool {
        a.moves[i].s == b.moves[i].s && R.wireCompacted(a.moves[i].m) == R.wireCompacted(b.moves[i].m)
            && time(a, i) == time(b, i)
    }

    static func time(_ r: MatchRecord<R>, _ i: Int) -> Int { i < r.times.count ? r.times[i] : 0 }

    /// SHA-256 (hex) of the entry's canonical JSON `{"m":…,"s":…,"t":…}` (sorted keys, compacted move): the tiebreak
    /// when two competing entries carry the same timestamp.
    public static func entryHash(_ r: MatchRecord<R>, _ i: Int) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let data = (try? enc.encode(EntryKey(s: r.moves[i].s, m: R.wireCompacted(r.moves[i].m), t: time(r, i)))) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// True when entry `i` of `a` beats entry `i` of `b` (earlier timestamp; equal -> smaller hash).
    static func beats(_ a: MatchRecord<R>, _ b: MatchRecord<R>, at i: Int) -> Bool {
        let ta = time(a, i), tb = time(b, i)
        if ta != tb { return ta < tb }
        return entryHash(a, i) < entryHash(b, i)
    }

    /// Fork choice (docs/specs/LIVE_PLAY.md §4). A total order on chains (a prefix loses to its extension; at the
    /// first difference the earlier entry wins), so every device that sees the same chains ends on the same one,
    /// whatever the order they arrived in.
    public static func relation(mine: MatchRecord<R>, theirs: MatchRecord<R>) -> Relation {
        guard mine.matchID == theirs.matchID, mine.seed == theirs.seed, mine.players == theirs.players,
              mine.startTime == theirs.startTime, mine.options == theirs.options else { return .incompatible }
        let n = min(mine.moves.count, theirs.moves.count)
        for i in 0..<n where !sameEntry(mine, theirs, i) {
            return .diverge(index: i, theirsWins: beats(theirs, mine, at: i))
        }
        return theirs.moves.count > mine.moves.count ? .theirsExtends(from: mine.moves.count) : .mineCovers
    }

    /// Who "was first" with entry `i`: the claimant of a timeout, else the seat that moved.
    public static func actor(_ r: MatchRecord<R>, _ i: Int) -> Seat {
        let e = r.moves[i]
        if R.isTimeout(e.m), let c = claimant(of: e.m, idle: e.s, seats: r.players.count) { return c }
        return e.s
    }

    /// Index of the first NON-timeout entry for `seat` at or after `from` (a forged move if `seat` is mine and I
    /// never made it), nil if none.
    public static func firstOwnMove(_ r: MatchRecord<R>, seat: Seat, from: Int) -> Int? {
        guard from < r.moves.count else { return nil }
        return (max(0, from)..<r.moves.count).first { r.moves[$0].s == seat && !R.isTimeout(r.moves[$0].m) }
    }
}

/// Canonical JSON of one live entry (fork-choice tiebreak).
struct EntryKey<Move: Encodable>: Encodable {
    var s: Seat
    var m: Move
    var t: Int
}
