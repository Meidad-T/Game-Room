import XCTest
import UIKit
@testable import GameRoomLab

final class ColorContestTests: XCTestCase {
    typealias R = ColorContestRules

    private func mask(_ count: Int) -> String {
        R.encodeMask((0..<R.cellCount).map { $0 < count })
    }

    private func move(_ cells: Int, ms: Int = 10_000, n: Int? = nil, p: String? = nil) -> R.Move {
        R.Move(m: mask(cells), ms: ms, n: n, p: p)
    }

    private func newState(_ seed: UInt64 = 7) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    /// Plays `cells` in turn order (seat from the rules, `rounds` on the first move); asserts every move is legal.
    private func play(_ cells: [Int], rounds: Int = 2, from s: R.State? = nil) -> R.State {
        var state = s ?? newState()
        for c in cells {
            guard case .turn(let seat) = R.phase(of: state) else { XCTFail("match ended early"); return state }
            let m = move(c, n: state.step == 0 ? rounds : nil)
            XCTAssertEqual(R.validate(m, by: seat, in: state), .ok)
            state = R.apply(m, by: seat, to: state)
        }
        return state
    }

    private func seats(_ cells: [Int], rounds: Int) -> [Seat] {
        var s = newState()
        var out: [Seat] = []
        for c in cells {
            guard case .turn(let seat) = R.phase(of: s) else { break }
            out.append(seat)
            s = R.apply(move(c, n: s.step == 0 ? rounds : nil), by: seat, to: s)
        }
        return out
    }

    // MARK: Rounds + turn order

    func testTurnOrderGeneralizes() {
        // Round k (1-based) opened by seat 0 when odd, seat 1 when even.
        for k in 0..<R.maxRounds {
            XCTAssertEqual(R.firstSeat(of: k), k % 2 == 0 ? 0 : 1)
            XCTAssertEqual(R.slot(2 * k).round, k)
            XCTAssertEqual(R.slot(2 * k).seat, R.firstSeat(of: k))
            XCTAssertEqual(R.slot(2 * k + 1).seat, 1 - R.firstSeat(of: k))
        }
        // 2 rounds, seat 0 wins both: R1 s0 s1, R2 s1 s0.
        XCTAssertEqual(seats([500, 100, 100, 500], rounds: 2), [0, 1, 1, 0])
        // 4 rounds, alternating winners -> 2-2 -> tiebreaker (seat 0 first).
        let four = [500, 100, 500, 100, 500, 100, 500, 100, 300, 200]
        XCTAssertEqual(seats(four, rounds: 4), [0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
        // Every message (turn) carries 1-2 moves.
        var s = newState()
        var turn = 0, last: Seat? = nil, maxTurn = 0
        for c in [10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120] {
            guard case .turn(let seat) = R.phase(of: s) else { break }
            turn = seat == last ? turn + 1 : 1
            maxTurn = max(maxTurn, turn)
            last = seat
            s = R.apply(move(c, n: s.step == 0 ? 6 : nil), by: seat, to: s)
        }
        XCTAssertEqual(maxTurn, 2)
    }

    func testRoundsOptionPlaysAllPlannedRounds() {
        for n in R.roundOptions {
            // Seat 0 wins every round: the match still plays all n rounds (no early end), then ends.
            var s = newState()
            var moves = 0
            while case .turn(let seat) = R.phase(of: s) {
                let m = move(seat == 0 ? 600 : 100, n: s.step == 0 ? n : nil)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                moves += 1
                XCTAssertLessThanOrEqual(moves, R.maxSteps)
            }
            XCTAssertEqual(s.planned, n)
            XCTAssertEqual(moves, 2 * n, "\(n) rounds")
            XCTAssertEqual(s.points, [n, 0])
            XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
            XCTAssertEqual(R.completedRounds(s).count, n)
        }
    }

    func testTiebreakerAndDraw() {
        for n in R.roundOptions {
            // All planned rounds tied -> one tiebreaker round, opened by seat 0.
            let tied = play(Array(repeating: 300, count: 2 * n), rounds: n)
            XCTAssertEqual(tied.points, [0, 0])
            XCTAssertEqual(R.phase(of: tied), .turn(0), "tiebreaker after \(n)")
            XCTAssertTrue(R.isTiebreaker(R.currentRound(tied), tied))
            XCTAssertEqual(R.roundTitle(R.currentRound(tied), tied), "Tiebreaker")
            // The tiebreaker decides…
            let won = play([10, 20], from: tied)
            XCTAssertEqual(R.phase(of: won), .finished(.win(1)))
            // …or it's a draw.
            let draw = play([5, 5], from: tied)
            XCTAssertEqual(R.phase(of: draw), .finished(.draw))
            XCTAssertNotEqual(R.validate(move(1), by: 0, in: draw), .ok)
            XCTAssertNotEqual(R.validate(move(1), by: 1, in: draw), .ok)
        }
        // 1-1 after 2 rounds also goes to the tiebreaker.
        let s = play([600, 400, 800, 100])
        XCTAssertEqual(s.points, [1, 1])
        XCTAssertEqual(R.phase(of: s), .turn(0))
        // Longest match = 6 rounds + tiebreaker = 14 moves.
        let longest = play(Array(repeating: 1, count: 14), rounds: 6)
        XCTAssertEqual(longest.step, R.maxSteps)
        XCTAssertEqual(R.phase(of: longest), .finished(.draw))
    }

    func testRoundsFieldIsOnlyOnTheFirstMove() {
        let s = newState()
        for n in R.roundOptions { XCTAssertEqual(R.validate(move(10, n: n), by: 0, in: s), .ok) }
        for bad in [nil, 0, 1, 3, 5, 7, 8, -2, Int.max, Int.min] as [Int?] {
            XCTAssertNotEqual(R.validate(move(10, n: bad), by: 0, in: s), .ok, "n \(String(describing: bad))")
        }
        let after = R.apply(move(10, n: 4), by: 0, to: s)
        XCTAssertEqual(after.planned, 4)
        XCTAssertEqual(R.validate(move(10), by: 1, in: after), .ok)
        XCTAssertNotEqual(R.validate(move(10, n: 4), by: 1, in: after), .ok, "n only on the first move")
        XCTAssertEqual(R.roundTitle(0, after), "Round 1 of 4")
        XCTAssertEqual(R.roundTitle(0, s), "Round 1")
    }

    func testColorsAreSeededAndClearlyDifferent() {
        let bank = R.palette
        for seed in 0..<300 as Range<UInt64> {
            let a = newState(seed), b = newState(seed)
            XCTAssertEqual(a, b)
            XCTAssertEqual(a.rounds.count, R.maxRounds)
            let idx = a.rounds.map(\.color)
            XCTAssertEqual(Set(idx).count, R.maxRounds)
            XCTAssertTrue(idx.allSatisfy { bank.indices.contains($0) })
            for i in 0..<idx.count {
                for j in 0..<i {
                    XCTAssertGreaterThanOrEqual(bank[idx[i]].distance2(bank[idx[j]]).squareRoot(), 25, "seed \(seed)")
                }
            }
        }
    }

    // MARK: Palette

    func testPaletteSizeNamesAndSpread() {
        let bank = R.palette
        XCTAssertGreaterThanOrEqual(bank.count, 480)
        XCTAssertLessThanOrEqual(bank.count, 560)
        XCTAssertEqual(Set(bank.map(\.name)).count, bank.count, "unique names")
        XCTAssertEqual(Set(bank.map(\.hex)).count, bank.count, "unique colors")
        XCTAssertTrue(bank.allSatisfy { !$0.name.isEmpty && $0.name.count <= 18 && $0.hex <= 0xFFFFFF })
        // Every hue sector, light and dark, vivid and muted, plus neutrals.
        var sectors = Set<Int>()
        var light = 0, dark = 0, vivid = 0, neutral = 0
        for s in bank {
            let c = (s.a * s.a + s.b * s.b).squareRoot()
            if c > 15 { sectors.insert(Int((atan2(s.b, s.a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)) / 30) }
            if s.l > 85 { light += 1 }
            if s.l < 35 { dark += 1 }
            if c > 60 { vivid += 1 }
            if c < 5 { neutral += 1 }
        }
        XCTAssertEqual(sectors.count, 12, "all hues")
        XCTAssertGreaterThan(light, 50)
        XCTAssertGreaterThan(dark, 40)
        XCTAssertGreaterThan(vivid, 40)
        XCTAssertGreaterThan(neutral, 12)
        // The classics keep their exact hex codes.
        XCTAssertEqual(bank.first { $0.name == "Sunset Orange" }?.hex, 0xF28C28)
        XCTAssertEqual(bank.first { $0.name == "Cloud White" }?.hex, 0xE9ECEF)
        // Deterministic math sanity.
        XCTAssertEqual(ColorContestPalette.root(8, 3), 2, accuracy: 1e-15)
        XCTAssertEqual(ColorContestPalette.root(0.5, 12), pow(0.5, 1.0 / 12), accuracy: 1e-14)
        let white = ColorContestPalette.lab(0xFFFFFF)
        XCTAssertEqual(white.l, 100, accuracy: 0.01)
        XCTAssertEqual(white.a, 0, accuracy: 0.01)
        let red = ColorContestPalette.lab(0xFF0000), osRed = ColorContestAnalyzer.lab(0xFF0000)
        XCTAssertEqual(red.l, osRed.l, accuracy: 1e-9)
        XCTAssertEqual(red.a, osRed.a, accuracy: 1e-9)
        XCTAssertEqual(red.b, osRed.b, accuracy: 1e-9)
        print("COLORCONTEST-PALETTE: \(bank.count) colors, light \(light) dark \(dark) vivid \(vivid) neutral \(neutral)")
    }

    // MARK: Photos on the wire

    func testWireCompactedStripsOnlyThePhoto() throws {
        let photo = try XCTUnwrap(ColorContestPhoto.encode(ColorContestAnalyzer.demoImage(0)))
        let m = move(300, ms: 1234, n: 4, p: photo)
        let c = R.wireCompacted(m)
        XCTAssertNil(c.p)
        XCTAssertEqual(c.m, m.m)
        XCTAssertEqual(c.ms, m.ms)
        XCTAssertEqual(c.n, 4)
        // Rules, score and fingerprint never depend on the photo.
        let s = newState()
        XCTAssertEqual(R.validate(c, by: 0, in: s), .ok)
        let a = R.apply(m, by: 0, to: s), b = R.apply(c, by: 0, to: s)
        XCTAssertEqual(a.rounds[0].picks[0]?.p, photo)
        XCTAssertEqual(R.fingerprint(of: a), R.fingerprint(of: b))
        XCTAssertEqual(R.scoreboard(of: a), R.scoreboard(of: b))
        XCTAssertEqual(R.phase(of: a), R.phase(of: b))
        XCTAssertEqual(a.rounds[0].picks[0]?.cells, b.rounds[0].picks[0]?.cells)

        // Through the real codec: earlier messages' moves travel without photos, the current turn's with them.
        var record = MatchRecord<R>(gameID: ColorContestGame.descriptor.id, rulesVersion: ColorContestGame.descriptor.rulesVersion,
                                    matchID: "m1", seed: s.seed, players: ["a", "b"], options: [:], moves: [])
        var state = s
        for (i, cells) in [300, 200, 500].enumerated() {
            guard case .turn(let seat) = R.phase(of: state) else { return XCTFail() }
            let mv = move(cells, n: i == 0 ? 2 : nil, p: photo)
            state = R.apply(mv, by: seat, to: state)
            record.moves.append(SeatedMove(seat: seat, move: mv))
        }
        // Seat 1's turn = moves 1 and 2 (baseCount 1).
        let url = try MatchCodec.encode(record, finalState: state, senderID: "b", compactBefore: 1)
        let decoded = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: ColorContestGame.descriptor)
        XCTAssertNil(decoded.record.moves[0].m.p)
        XCTAssertEqual(decoded.record.moves[1].m.p, photo)
        XCTAssertEqual(decoded.record.moves[2].m.p, photo)
        XCTAssertEqual(R.fingerprint(of: decoded.states.last!), R.fingerprint(of: state))
    }

    func testPhotoCodecRoundTrip() throws {
        for k in 0..<ColorContestAnalyzer.demoNames.count {
            let p = try XCTUnwrap(ColorContestPhoto.encode(ColorContestAnalyzer.demoImage(k)))
            let bytes = try XCTUnwrap(Data(base64Encoded: p))
            XCTAssertLessThanOrEqual(bytes.count, ColorContestPhoto.maxBytes)
            XCTAssertLessThanOrEqual(p.count, R.maxPhotoChars)
            XCTAssertEqual(bytes.first, 1, "standard Huffman tables stripped")
            XCTAssertTrue(R.isValidPhoto(p))
            let img = try XCTUnwrap(ColorContestPhoto.decode(p))
            XCTAssertEqual(img.size.width * img.scale, CGFloat(ColorContestPhoto.side))
            let colors = try XCTUnwrap(ColorContestPhoto.cellColors(img))
            XCTAssertEqual(colors.count, 1024)
        }
        // A tight budget degrades quality, never breaks.
        let small = try XCTUnwrap(ColorContestPhoto.encode(ColorContestAnalyzer.demoImage(2), maxBytes: 600))
        XCTAssertLessThanOrEqual(try XCTUnwrap(Data(base64Encoded: small)).count, 600)
        XCTAssertNil(ColorContestPhoto.encode(ColorContestAnalyzer.demoImage(2), fits: { _ in false }))
        XCTAssertNil(ColorContestPhoto.decode("AAAAAAAA"))
        XCTAssertNil(ColorContestPhoto.decode(String(repeating: "A", count: 5000)))
    }

    func testPhotoCache() throws {
        let p = try XCTUnwrap(ColorContestPhoto.encode(ColorContestAnalyzer.demoImage(3)))
        let seed = MatchSeed(0xABCDEF12)
        ColorContestPhotoCache.store(p, seed: seed, round: 2, seat: 1)
        XCTAssertNotNil(ColorContestPhotoCache.image(seed: seed, round: 2, seat: 1))
        XCTAssertNil(ColorContestPhotoCache.image(seed: seed, round: 3, seat: 1))
        var s = newState(0xFEED)
        s = R.apply(move(10, n: 2, p: p), by: 0, to: s)
        ColorContestPhotoCache.harvest(s)
        XCTAssertNotNil(ColorContestPhotoCache.image(seed: s.seed, round: 0, seat: 0))
    }

    /// Real-looking matches (analyzer masks from the generated scenes, photos sized by the URL budget) at the longest
    /// length, sent the way the session sends them: every message URL stays < 4500 and carries the turn's photos.
    func testURLSizeWithPhotos() throws {
        let images = (0..<ColorContestAnalyzer.demoNames.count).map { ColorContestAnalyzer.demoImage($0) }
        let ids = [UUID().uuidString, UUID().uuidString]
        for scenario in 0..<3 {
            var state = newState(UInt64(1000 + scenario))
            var record = MatchRecord<R>(gameID: ColorContestGame.descriptor.id, rulesVersion: ColorContestGame.descriptor.rulesVersion,
                                        matchID: "k3j2h4g5f6d7s8a9q0w1", seed: state.seed, players: ids, options: [:], moves: [])
            var baseCount = 0, longest = 0, photos = 0, smallest = Int.max
            var rng = SeededRandom(raw: UInt64(scenario))
            while case .turn(let seat) = R.phase(of: state) {
                let round = R.currentRound(state)
                // Scenario 0: both pick the same scene every round (ties -> 6 rounds + tiebreaker = 14 moves).
                // Scenario 1: different scenes. Scenario 2: worst-case noise masks.
                let img = images[scenario == 0 ? round % images.count : (round * 2 + seat) % images.count]
                var mv: R.Move
                if scenario == 2 {
                    let bits = (0..<R.cellCount).map { _ in rng.chance(0.5) }
                    mv = R.Move(m: R.encodeMask(bits), ms: 45_000, n: state.step == 0 ? 6 : nil, p: nil)
                } else {
                    let a = ColorContestAnalyzer.analyze(img, target: R.swatch(state, round: round).hex, keepSquare: false)
                    mv = a.move(ms: 37_512, rounds: state.step == 0 ? 6 : nil)
                }
                let base = mv
                let before = state
                mv.p = ColorContestPhoto.encode(img) { cand in
                    var m = base
                    m.p = cand
                    return ColorContestPhoto.urlLength(before: before, move: m, seat: seat) <= ColorContestPhoto.urlBudget
                }
                if let p = mv.p { photos += 1; smallest = min(smallest, Data(base64Encoded: p)?.count ?? 0) }
                XCTAssertEqual(R.validate(mv, by: seat, in: state), .ok)
                state = R.apply(mv, by: seat, to: state)
                record.moves.append(SeatedMove(seat: seat, move: mv))
                if R.phase(of: state).activeSeat != seat {
                    let url = try MatchCodec.encode(record, finalState: state, senderID: ids[seat], compactBefore: baseCount)
                    longest = max(longest, url.absoluteString.count)
                    XCTAssertLessThan(url.absoluteString.count, 4500, "scenario \(scenario) at move \(record.moves.count)")
                    let decoded = try MatchCodec.decode(try MatchPacket.open(url), as: R.self, descriptor: ColorContestGame.descriptor)
                    XCTAssertEqual(R.fingerprint(of: decoded.states.last!), R.fingerprint(of: state))
                    baseCount = record.moves.count
                }
            }
            if scenario == 0 { XCTAssertEqual(record.moves.count, R.maxSteps) }
            if scenario < 2 { XCTAssertEqual(photos, record.moves.count, "every real pick carries a photo") }
            print("COLORCONTEST-URL: scenario \(scenario) moves \(record.moves.count) longest \(longest) photos \(photos) smallest \(smallest) B")
        }
    }

    // MARK: Validation

    func testValidateRejectsHostileMoves() {
        let s = newState()
        let good = move(100, n: 2)
        XCTAssertEqual(R.validate(good, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(good, by: 1, in: s), .ok, "out of turn")
        for ms in [-1, 92_001, Int.min, Int.max, Int(Int32.max)] {
            var m = good; m.ms = ms
            XCTAssertNotEqual(R.validate(m, by: 0, in: s), .ok, "ms \(ms)")
        }
        let bad = ["", "!!!!", "not base64 at all", String(repeating: "A", count: 171), String(repeating: "A", count: 100_000),
                   Data(count: 127).base64EncodedString(), Data(count: 129).base64EncodedString(), Data(count: 256).base64EncodedString()]
        for b in bad {
            var m1 = good; m1.m = b
            XCTAssertNotEqual(R.validate(m1, by: 0, in: s), .ok, "mask \(b.prefix(20))")
        }
        // Photo: absent or bounded base64.
        let badPhotos = ["", "A", "AAA", "!!!!!!!!", "ab=c" + String(repeating: "A", count: 8), String(repeating: "A", count: 2004),
                         String(repeating: "A", count: 1_000_000), String(repeating: "é", count: 400), "AAAA AAAA", "AAAAAAA\u{0}"]
        for b in badPhotos {
            var m = good; m.p = b
            XCTAssertNotEqual(R.validate(m, by: 0, in: s), .ok, "photo \(b.prefix(12))")
        }
        var withPhoto = good; withPhoto.p = Data(count: 1300).base64EncodedString()
        XCTAssertEqual(R.validate(withPhoto, by: 0, in: s), .ok)
        // Timeout move is legal; bounds are inclusive.
        XCTAssertEqual(R.validate(R.timeoutMove(rounds: 2), by: 0, in: s), .ok)
        var edge = good; edge.ms = 92_000
        XCTAssertEqual(R.validate(edge, by: 0, in: s), .ok)
        edge.ms = 0
        XCTAssertEqual(R.validate(edge, by: 0, in: s), .ok)
        // Corrupted states never trap.
        for step in [Int.max, Int.min, -1, 14, 15, 1_000] {
            var broken = s; broken.step = step
            XCTAssertNotEqual(R.validate(good, by: 0, in: broken), .ok)
            _ = R.apply(good, by: 0, to: broken)
            _ = R.scoreboard(of: broken)
            _ = R.phase(of: broken)
            _ = R.fingerprint(of: broken)
        }
        for planned in [Int.max, Int.min, -1, 3, 99] {
            var broken = R.apply(good, by: 0, to: s); broken.planned = planned
            _ = R.validate(move(5), by: 1, in: broken)
            _ = R.apply(move(5), by: 1, to: broken)
            _ = R.scoreboard(of: broken)
            XCTAssertTrue(R.phase(of: broken).isFinished || R.roundOptions.contains(planned))
        }
        var noRounds = s; noRounds.rounds = []
        XCTAssertNotEqual(R.validate(good, by: 0, in: noRounds), .ok)
        _ = R.scoreboard(of: noRounds)
        var noPoints = s; noPoints.points = []
        _ = R.apply(good, by: 0, to: noPoints)
    }

    /// Random hostile moves through validate + apply, every field, at every step of a match.
    func testValidateFuzz() {
        var rng = SeededRandom(raw: 0xF022)
        let ints = [Int.min, Int.max, -1, 0, 1, 2, 3, 4, 6, 7, 92_000, 92_001, 1 << 40]
        let strings = ["", "=", "====", Data(count: 128).base64EncodedString(), Data(count: 1500).base64EncodedString(),
                       Data(count: 1501).base64EncodedString(), String(repeating: "/", count: 172), String(repeating: "+", count: 2000),
                       "\u{1F600}\u{1F600}", String(repeating: "Zz", count: 3000)]
        var state = newState(99)
        var accepted = 0
        for _ in 0..<3000 {
            let m = R.Move(m: rng.chance(0.5) ? mask(rng.int(1025)) : rng.pick(strings), ms: rng.chance(0.5) ? rng.int(92_001) : rng.pick(ints),
                           n: rng.chance(0.3) ? nil : rng.pick(ints), p: rng.chance(0.4) ? nil : rng.pick(strings))
            let seat = rng.int(2)
            if R.validate(m, by: seat, in: state) == .ok {
                accepted += 1
                state = R.apply(m, by: seat, to: state)
                XCTAssertTrue(state.points.allSatisfy { $0 >= 0 && $0 <= R.maxRounds })
            }
            if R.phase(of: state).isFinished { state = newState(UInt64(rng.int(1000))) }
        }
        XCTAssertGreaterThan(accepted, 20)
    }

    func testRoundScoringAndTies() {
        let s1 = play([600, 400])
        XCTAssertEqual(s1.points, [1, 0])
        XCTAssertEqual(s1.rounds[0].picks[0]?.cells, 600)
        let t = play([300, 300])
        XCTAssertEqual(t.points, [0, 0])
        XCTAssertEqual(R.phase(of: t), .turn(1))
    }

    func testMaskRoundTrip() {
        var rng = SeededRandom(raw: 3)
        let bits = (0..<R.cellCount).map { _ in rng.chance(0.3) }
        let bytes = R.decodeMask(R.encodeMask(bits))!
        XCTAssertEqual(R.maskBits(bytes), bits)
        XCTAssertEqual(R.popcount(bytes), bits.filter { $0 }.count)
        XCTAssertEqual(R.percent(1024), 100)
        XCTAssertEqual(R.percent(0), 0)
        XCTAssertEqual(R.percent(381), 37.2)
        XCTAssertTrue(R.isTimeout(R.timeoutMove()))
        XCTAssertFalse(R.isTimeout(R.Move(m: R.emptyMask, ms: 12_000, n: nil, p: nil)), "a 0% photo is not a time-out")
    }

    func testScoreboardNeverShowsPercentages() {
        var rng = SeededRandom(raw: 99)
        for k in 0..<30 {
            var s = newState(UInt64(k) &+ 1000)
            var n = 0
            while case .turn(let seat) = R.phase(of: s), n < 20 {
                let board = R.scoreboard(of: s)
                let text = board.lines.map { $0.score + ($0.detail ?? "") }.joined() + (board.status ?? "")
                XCTAssertFalse(text.contains("%"), text)
                XCTAssertFalse(text.contains("."), text)
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                n += 1
            }
            XCTAssertTrue(R.phase(of: s).isFinished)
            let board = R.scoreboard(of: s)
            XCTAssertFalse((board.lines.map(\.score).joined() + (board.status ?? "")).contains("%"))
        }
    }

    func testBotCoverageIsPlausible() {
        var rng = SeededRandom(raw: 5)
        let s = newState()
        var rounds = Set<Int>()
        for _ in 0..<60 {
            let m = R.botMove(for: 0, in: s, rng: &rng)
            let c = R.popcount(R.decodeMask(m.m)!)
            XCTAssertGreaterThanOrEqual(c, 40)
            XCTAssertLessThanOrEqual(c, 820)
            XCTAssertTrue((0...R.maxMillis).contains(m.ms))
            XCTAssertNil(m.p)
            rounds.insert(m.n ?? 0)
        }
        XCTAssertEqual(rounds, Set(R.roundOptions), "the bot tries every rounds option")
    }

    func testContractAndURLSize() throws {
        let game = try XCTUnwrap(GameCatalog.game(id: "color-contest"))
        let report = game.selfTest()
        print("COLORCONTEST-SELFTEST:", report)
        XCTAssertTrue(report.passed, "\(report)")
        XCTAssertLessThan(report.longestURL, 4500)
        XCTAssertEqual(ColorContestGame.descriptor.rulesVersion, 3)
    }

    func testCounterEndsOnTheExactScore() {
        var rng = SeededRandom(raw: 11)
        for cells in [0, 1, 381, 1024] {
            var bits = (0..<R.cellCount).map { $0 < cells }
            rng.shuffle(&bits)
            let gray = Array(repeating: ColorContestRGB(gray: 0.5), count: R.cellCount)
            let grid = ColorContestDotGrid(side: 200, start: gray, end: gray, matched: bits)
            XCTAssertEqual(grid.litCount(at: 0, transition: 0.16), 0)
            XCTAssertEqual(grid.litCount(at: 1.0 + 0.16, transition: 0.16), cells)
            var last = 0
            for k in 0...40 {
                let n = grid.litCount(at: Double(k) / 34, transition: 0.16)
                XCTAssertGreaterThanOrEqual(n, last)
                last = n
            }
        }
    }

    func testPhotoThumbnailIsDownsampled() throws {
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4032, height: 3024), format: {
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f
        }()).image { r in
            r.cgContext.setFillColor(UIColor(hex: 0x7DB9E8).cgColor)
            r.cgContext.fill(CGRect(x: 0, y: 0, width: 4032, height: 3024))
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cc-thumb-test.jpg")
        try XCTUnwrap(big.jpegData(compressionQuality: 0.8)).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let thumb = try XCTUnwrap(ColorContestPickerCoordinator.thumbnail(url, maxPixel: 1024))
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height) * thumb.scale, 1024)
        XCTAssertGreaterThan(score(thumb, "Sky Blue"), 95)
    }

    // MARK: Analyzer

    private func solid(_ hex: UInt32, size: CGSize = CGSize(width: 300, height: 400)) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { r in
            r.cgContext.setFillColor(UIColor(hex: hex).cgColor)
            r.cgContext.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func score(_ image: UIImage, _ name: String) -> Double {
        let sw = R.palette.first { $0.name == name }!
        return R.percent(ColorContestAnalyzer.analyze(image, target: sw.hex, keepSquare: false).cells)
    }

    func testAnalyzerWorksForEveryColor() {
        let bank = R.palette
        for sw in bank {
            let a = ColorContestAnalyzer.analyze(solid(sw.hex, size: CGSize(width: 32, height: 32)), target: sw.hex, keepSquare: false)
            XCTAssertEqual(a.cells, 1024, sw.name)
            XCTAssertEqual(a.mask.count, 1024)
        }
        // A clearly different color (ΔE >= 40) never matches a solid frame.
        var checked = 0
        for (i, sw) in bank.enumerated() where i % 7 == 0 {
            guard let other = bank.first(where: { $0.distance2(sw) >= 1600 }) else { continue }
            XCTAssertEqual(ColorContestAnalyzer.analyze(solid(other.hex, size: CGSize(width: 32, height: 32)), target: sw.hex,
                                                        keepSquare: false).cells, 0, "\(other.name) vs \(sw.name)")
            checked += 1
        }
        XCTAssertGreaterThan(checked, 60)
        // Thresholds adapt a little at the extremes only.
        XCTAssertEqual(ColorContestAnalyzer.threshold(for: 0x7DB9E8), 24)
        XCTAssertLessThan(ColorContestAnalyzer.threshold(for: 0x111111), 24)
        XCTAssertGreaterThan(ColorContestAnalyzer.threshold(for: 0x111111), 19)
        XCTAssertLessThan(ColorContestAnalyzer.threshold(for: 0xFFFFFF), 24)
        XCTAssertEqual(score(solid(0x1F6FA8), "Sunset Orange"), 0)
        XCTAssertEqual(score(solid(0x111111), "Cloud White"), 0)
        let half = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { r in
            r.cgContext.setFillColor(UIColor(hex: 0x4E9A3A).cgColor)
            r.cgContext.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
            r.cgContext.setFillColor(UIColor(hex: 0x6B4A33).cgColor)
            r.cgContext.fill(CGRect(x: 100, y: 0, width: 100, height: 200))
        }
        XCTAssertEqual(score(half, "Leaf Green"), 50, accuracy: 0.5)
    }

    func testAnalyzerOnGeneratedScenes() {
        let park = ColorContestAnalyzer.demoImage(0)
        let brick = ColorContestAnalyzer.demoImage(2), beach = ColorContestAnalyzer.demoImage(3)
        let lavender = ColorContestAnalyzer.demoImage(4), coffee = ColorContestAnalyzer.demoImage(5)
        XCTAssertGreaterThan(score(park, "Sky Blue"), 20)
        XCTAssertGreaterThan(score(park, "Grass Green"), 15)
        XCTAssertGreaterThan(score(brick, "Brick Red"), 40)
        XCTAssertGreaterThan(score(beach, "Ocean Blue"), 12)
        XCTAssertGreaterThan(score(lavender, "Lavender"), 30)
        XCTAssertGreaterThan(score(coffee, "Coffee Brown"), 30)
        XCTAssertLessThan(score(brick, "Sky Blue"), 2)
        XCTAssertLessThan(score(coffee, "Leaf Green"), 2)
        XCTAssertLessThan(score(park, "Brick Red"), 2)
        XCTAssertLessThan(score(lavender, "Sunset Orange"), 2)
    }

    func testRoundTimerIs90Seconds() {
        XCTAssertEqual(R.roundSeconds, 90)
        XCTAssertGreaterThanOrEqual(R.maxMillis, R.roundSeconds * 1000)
        XCTAssertLessThanOrEqual(R.maxMillis, 92_000)
        let s = newState()
        XCTAssertEqual(R.validate(R.timeoutMove(rounds: 2), by: 0, in: s), .ok, "the 90 s time-out move is legal")
        var late = move(100, n: 2); late.ms = R.roundSeconds * 1000 + 1500
        XCTAssertEqual(R.validate(late, by: 0, in: s), .ok, "a little grace after the clock")
    }
}
