import XCTest
@testable import GameRoomLab

/// Pile Up engine: deck, first flip, matching, actions, draw + auto-play, stacking, Dump, timeouts/removal, reshuffle,
/// hostile inputs, determinism, thousands of randomized games and a "chaos stack".
final class PileUpEngineTests: XCTestCase {
    typealias E = PileUpEngine
    typealias S = PileUpState
    typealias A = PileUpAction

    // Colors: 0 coral, 1 sun, 2 leaf, 3 sky.
    private func num(_ color: Int, _ value: Int, _ copy: Int = 0) -> Int { PileUpCards.ids(.number, color: color, value: value)[copy] }
    private func skip(_ color: Int, _ copy: Int = 0) -> Int { PileUpCards.ids(.skip, color: color)[copy] }
    private func rev(_ color: Int, _ copy: Int = 0) -> Int { PileUpCards.ids(.reverse, color: color)[copy] }
    private func plus(_ color: Int, _ value: Int, _ copy: Int = 0) -> Int { PileUpCards.ids(.draw, color: color, value: value)[copy] }
    private func wild(_ i: Int) -> Int { PileUpCards.firstWild + i }
    private func plus8(_ i: Int) -> Int { PileUpCards.firstWildDraw + i }
    private func dump(_ i: Int) -> Int { PileUpCards.firstDump + i }

    /// A hand-arranged game; `next` = the next cards drawn, in order.
    private func game(_ hands: [[Int]], top: Int, color: Int? = nil, next: [Int] = []) -> S {
        var s = E.arranged(hands: hands, top: top, color: color)!
        s.draw.removeAll { next.contains($0) }
        s.draw.append(contentsOf: next.reversed())
        XCTAssertNil(E.invariantViolation(s))
        return s
    }

    private func step(_ s: inout S, _ a: A, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(E.validate(a, by: s.turn, in: s), .ok, "\(a)", file: file, line: line)
        s = E.apply(a, by: s.turn, to: s)
        XCTAssertNil(E.invariantViolation(s), file: file, line: line)
        XCTAssertEqual(E.cardCount(s), 123, file: file, line: line)
    }

    private func rejects(_ s: S, _ a: A, seat: Seat? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(E.validate(a, by: seat ?? s.turn, in: s), .ok, "\(a) should be illegal", file: file, line: line)
    }

    private func ok(_ s: S, _ a: A, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(E.validate(a, by: s.turn, in: s), .ok, "\(a)", file: file, line: line)
    }

    // MARK: - Deck and setup

    func testDeckComposition() {
        let all = PileUpCards.all
        XCTAssertEqual(all.count, 123)
        XCTAssertEqual(all.map(\.id), Array(0..<123))
        for c in 0..<4 {
            XCTAssertEqual(all.filter { $0.color == c }.count, 27)
            XCTAssertEqual(PileUpCards.ids(.number, color: c, value: 0).count, 1)
            for v in 1...9 { XCTAssertEqual(PileUpCards.ids(.number, color: c, value: v).count, 2) }
            XCTAssertEqual(PileUpCards.ids(.skip, color: c).count, 2)
            XCTAssertEqual(PileUpCards.ids(.reverse, color: c).count, 2)
            XCTAssertEqual(PileUpCards.ids(.draw, color: c, value: 2).count, 2)
            XCTAssertEqual(PileUpCards.ids(.draw, color: c, value: 4).count, 1)
            XCTAssertEqual(PileUpCards.ids(.draw, color: c, value: 6).count, 1)
        }
        XCTAssertEqual(PileUpCards.ids(.wild).count, 4)
        XCTAssertEqual(PileUpCards.ids(.wildDraw, value: 8).count, 4)
        XCTAssertEqual(PileUpCards.ids(.dump).count, 7)
        XCTAssertTrue(all.filter(\.isWild).allSatisfy { $0.color == -1 })
        for bad in [Int.min, -1, 123, 999_999_999, Int.max] { XCTAssertNil(PileUpCards.card(bad)) }

        let d1 = PileUpCards.shuffledDeck(seed: MatchSeed(42))
        XCTAssertEqual(d1, PileUpCards.shuffledDeck(seed: MatchSeed(42)))
        XCTAssertNotEqual(d1, PileUpCards.shuffledDeck(seed: MatchSeed(43)))
        XCTAssertEqual(d1.sorted(), Array(0..<123))
    }

    func testNewGameDealsSevenAndFlipsANumber() {
        for seats in 2...8 {
            for seed in UInt64(1)...40 {
                let s = E.newGame(seed: MatchSeed(seed &* 7919), seats: seats)
                XCTAssertNil(E.invariantViolation(s))
                XCTAssertEqual(s.seats, seats)
                XCTAssertTrue(s.hands.allSatisfy { $0.count == 7 })
                XCTAssertEqual(s.discard.count, 1)
                XCTAssertEqual(s.topCard.kind, .number)
                XCTAssertEqual(s.color, s.topCard.color)
                XCTAssertEqual(s.turn, 0)
                XCTAssertEqual(s.direction, 1)
                XCTAssertEqual(s, E.newGame(seed: MatchSeed(seed &* 7919), seats: seats))
            }
        }
        XCTAssertNotEqual(E.newGame(seed: MatchSeed(1), seats: 4).hands, E.newGame(seed: MatchSeed(2), seats: 4).hands)
        XCTAssertEqual(E.newGame(seed: MatchSeed(1), seats: 1).seats, 2)
        XCTAssertEqual(E.newGame(seed: MatchSeed(1), seats: Int.max).seats, 8)
        XCTAssertEqual(E.newGame(seed: MatchSeed(1), seats: Int.min).seats, 2)
    }

    func testFirstFlipSendsActionsAndWildsToTheBottom() {
        // Deck END = top: 14 cards dealt (2 seats), then Skip, Wild, +2 come up before the first number.
        let dealt = Array(0..<14)
        let start = num(3, 5)
        let special = [plus(1, 2), wild(0), skip(2)]      // skip is on top (flipped first)
        let rest = (0..<123).filter { !dealt.contains($0) && $0 != start && !special.contains($0) }
        let deck = rest + [start] + special + dealt
        let s = E.newGame(deck: deck, seed: MatchSeed(5), seats: 2)
        XCTAssertNil(E.invariantViolation(s))
        XCTAssertEqual(s.discard, [start])
        XCTAssertEqual(s.color, 3)
        // Each flipped card went to the bottom in turn: skip first, then wild under it, then +2 under that.
        XCTAssertEqual(Array(s.draw.prefix(3)), [plus(1, 2), wild(0), skip(2)])
        XCTAssertEqual(Set(s.hands.joined()), Set(dealt))
        // Dealt one at a time: seat 0 got the top card.
        XCTAssertEqual(s.hands[0].first, dealt.last)
        XCTAssertEqual(s.hands[1].first, dealt[dealt.count - 2])
    }

    // MARK: - Matching, wilds, actions

    func testMatchByColorOrSymbol() {
        let s = game([[num(0, 2), num(1, 5), num(1, 7), skip(2), plus(1, 2), plus(1, 4)], [num(3, 1)]], top: num(0, 5))
        ok(s, .play(num(0, 2)))            // same color
        ok(s, .play(num(1, 5)))            // same number
        rejects(s, .play(num(1, 7)))
        rejects(s, .play(skip(2)))
        rejects(s, .play(plus(1, 2)))
        rejects(s, .play(plus(1, 4)))
        XCTAssertEqual(E.legalPlays(s), [num(0, 2), num(1, 5)])

        let t = game([[skip(1), rev(1), plus(1, 2), num(1, 5)], [num(3, 1)]], top: skip(0))
        ok(t, .play(skip(1)))              // same action kind, other color
        rejects(t, .play(rev(1)))
        rejects(t, .play(plus(1, 2)))
        rejects(t, .play(num(1, 5)))
        let u = game([[plus(1, 2), plus(1, 4), plus(1, 6), rev(2)], [num(3, 1)]], top: plus(0, 2))   // a taken +2
        ok(u, .play(plus(1, 2)))
        rejects(u, .play(plus(1, 4)))
        rejects(u, .play(plus(1, 6)))
        rejects(u, .play(rev(2)))
        let r = game([[rev(2), num(1, 1)], [num(3, 1)]], top: rev(0))
        ok(r, .play(rev(2)))
        let x = game([[num(1, 4), plus(1, 4)], [num(3, 1)]], top: plus(0, 4))
        ok(x, .play(plus(1, 4)))
        rejects(x, .play(num(1, 4)))

        var v = s
        step(&v, .play(num(1, 5)))
        XCTAssertEqual(v.color, 1)
        XCTAssertEqual(v.turn, 1)
        XCTAssertEqual(v.discard.last, num(1, 5))
        XCTAssertEqual(v.hands[0].count, 5)
    }

    func testWildsNeedAColorAndSetIt() {
        let s = game([[wild(0), plus8(0), dump(0), num(0, 2), num(1, 7)], [num(3, 1), num(0, 9)]], top: num(0, 5))
        for w in [wild(0), plus8(0), dump(0)] {
            for col in [Int.min, -1, 4, 5, Int.max] { rejects(s, .play(w, color: col)) }
            for col in 0..<4 { ok(s, .play(w, color: col)) }
        }
        rejects(s, .play(num(0, 2), color: 1))   // colors only when required
        ok(s, .play(num(0, 2)))
        var t = s
        step(&t, .play(wild(0), color: 3))
        XCTAssertEqual(t.color, 3)
        XCTAssertEqual(t.turn, 1)
        ok(t, .play(num(3, 1)))
        rejects(t, .play(num(0, 9)))              // coral no longer matches, a wild top has no symbol
        // A wild on a wild is fine; +8 without a stack starts one.
        var w = s
        step(&w, .play(plus8(0), color: 2))
        XCTAssertEqual(w.stack, 8)
        XCTAssertEqual(w.stackTop, 8)
        XCTAssertEqual(w.color, 2)
        XCTAssertEqual(w.turn, 1)
    }

    func testSkip() {
        var s3 = game([[skip(0), num(1, 1)], [num(1, 2)], [num(1, 3)]], top: num(0, 5))
        step(&s3, .play(skip(0)))
        XCTAssertEqual(s3.turn, 2)
        XCTAssertTrue(s3.log.contains(PileUpEvent(kind: .skipped, seat: 1, value: 0)))
        var s2 = game([[skip(0), num(1, 1)], [num(1, 2)]], top: num(0, 5))
        step(&s2, .play(skip(0)))
        XCTAssertEqual(s2.turn, 0)
    }

    func testReverse() {
        var s4 = game([[rev(0), num(1, 1)], [num(1, 2)], [num(1, 3)], [num(0, 4), num(1, 4)]], top: num(0, 5))
        step(&s4, .play(rev(0)))
        XCTAssertEqual(s4.direction, -1)
        XCTAssertEqual(s4.turn, 3)
        step(&s4, .play(num(0, 4)))
        XCTAssertEqual(s4.turn, 2)
        // Two players: Reverse acts as Skip.
        var s2 = game([[rev(0), num(1, 1)], [num(1, 2)]], top: num(0, 5))
        step(&s2, .play(rev(0)))
        XCTAssertEqual(s2.turn, 0)
    }

    // MARK: - Draw and auto-play

    func testDrawAndAutoPlay() {
        let hands = [[num(1, 7), num(2, 8)], [num(3, 1)], [num(3, 2)]]
        // Playable draw → played automatically.
        var a = game(hands, top: num(0, 5), next: [num(0, 3)])
        step(&a, .draw)
        XCTAssertEqual(a.discard.last, num(0, 3))
        XCTAssertEqual(a.hands[0], [num(1, 7), num(2, 8)])
        XCTAssertEqual(a.turn, 1)
        XCTAssertTrue(a.log.contains(PileUpEvent(kind: .autoPlayed, seat: 0, value: num(0, 3))))
        // Unplayable draw → kept, turn passes.
        var b = game(hands, top: num(0, 5), next: [num(3, 9)])
        step(&b, .draw)
        XCTAssertEqual(b.hands[0], [num(1, 7), num(2, 8), num(3, 9)])
        XCTAssertEqual(b.discard, [num(0, 5)])
        XCTAssertEqual(b.turn, 1)
        // Drawn Skip with the right color → its effect applies.
        var g = game(hands, top: num(0, 5), next: [skip(0)])
        step(&g, .draw)
        XCTAssertEqual(g.turn, 2)
        // Drawn +2 by symbol starts a stack.
        var h = game(hands, top: plus(3, 2), color: 3, next: [plus(0, 2)])
        step(&h, .draw)
        XCTAssertEqual(h.stack, 2)
        XCTAssertEqual(h.color, 0)
        XCTAssertEqual(h.turn, 1)
        // Drawing is allowed while holding a playable card.
        ok(game([[num(0, 2), num(1, 7)], [num(3, 1)]], top: num(0, 5)), .draw)
    }

    func testDrawnWildWaitsForItsColor() {
        let hands = [[num(1, 7), num(2, 8)], [num(3, 1)], [num(3, 2)]]
        var c = game(hands, top: num(0, 5), next: [wild(1)])
        step(&c, .draw)
        XCTAssertEqual(c.pick, wild(1))
        XCTAssertEqual(c.turn, 0)
        XCTAssertEqual(c.discard.last, wild(1))
        XCTAssertEqual(E.legalActions(c), (0..<4).map { A.pickColor($0) })
        for bad in [A.draw, .play(num(1, 7)), .dumpDone, .pickColor(4), .pickColor(-1), .pickColor(Int.min),
                    A(k: 2, c: 1, col: 1), A(k: 2, col: 1, cl: 1)] { rejects(c, bad) }
        step(&c, .pickColor(2))
        XCTAssertNil(c.pick)
        XCTAssertEqual(c.color, 2)
        XCTAssertEqual(c.turn, 1)
        rejects(c, .pickColor(1))
        // Drawn +8 → color pick → stack of 8 for the next seat.
        var d = game(hands, top: num(0, 5), next: [plus8(1)])
        step(&d, .draw)
        XCTAssertEqual(d.stack, 0)
        step(&d, .pickColor(1))
        XCTAssertEqual(d.stack, 8)
        XCTAssertEqual(d.color, 1)
        XCTAssertEqual(d.turn, 1)
        // Drawn Dump → color pick → Dump mode.
        var e = game(hands, top: num(0, 5), next: [dump(3)])
        step(&e, .draw)
        step(&e, .pickColor(1))
        XCTAssertEqual(e.dump, PileUpDump(color: 1, count: 0, last: -1))
        XCTAssertEqual(e.turn, 0)
        step(&e, .play(num(1, 7)))
        XCTAssertNil(e.dump)
        XCTAssertEqual(e.turn, 1)
    }

    // MARK: - Stacking

    func testStacking() {
        var s = game([
            [plus(0, 2), num(1, 1)],
            [num(1, 5), num(0, 3), plus(1, 2), plus(2, 4), plus8(0), wild(0), dump(0), skip(0), rev(0)],
            [plus(1, 2, 1), plus(3, 4), plus(3, 6), plus8(1), num(2, 2)],
            [plus(2, 2), plus(2, 6), num(3, 7)],
        ], top: num(0, 5))
        step(&s, .play(plus(0, 2)))
        XCTAssertEqual(s.stack, 2)
        XCTAssertEqual(s.turn, 1)
        // While a stack is pending only draw cards >= the top value (any color) are playable.
        XCTAssertEqual(E.legalPlays(s), [plus(1, 2), plus(2, 4), plus8(0)])
        for c in [num(1, 5), num(0, 3), skip(0), rev(0)] { rejects(s, .play(c)) }
        for c in [wild(0), dump(0)] { rejects(s, .play(c, color: 0)) }
        step(&s, .play(plus(2, 4)))
        XCTAssertEqual(s.stack, 6)
        XCTAssertEqual(s.stackTop, 4)
        XCTAssertEqual(s.color, 2)
        // +2 only on +2.
        rejects(s, .play(plus(1, 2, 1)))
        rejects(s, .play(num(2, 2)))
        XCTAssertEqual(E.legalPlays(s), [plus(3, 4), plus(3, 6), plus8(1)])
        // +8 is wild: it sets the color.
        step(&s, .play(plus8(1), color: 3))
        XCTAssertEqual(s.stack, 14)
        XCTAssertEqual(s.stackTop, 8)
        XCTAssertEqual(s.stackCards, 3)
        XCTAssertEqual(s.color, 3)
        XCTAssertEqual(s.turn, 3)
        // Nothing fits on +8 except +8 (even a same-color number is out): take the stack, no auto-play.
        XCTAssertEqual(E.legalPlays(s), [])
        XCTAssertEqual(E.legalActions(s), [.draw])
        rejects(s, .play(num(3, 7)))
        step(&s, .draw)
        XCTAssertEqual(s.hands[3].count, 3 + 14)
        XCTAssertEqual(s.stack, 0)
        XCTAssertEqual(s.stackTop, 0)
        XCTAssertEqual(s.discard.last, plus8(1))
        XCTAssertEqual(s.turn, 0)
        XCTAssertTrue(s.log.contains(PileUpEvent(kind: .tookStack, seat: 3, value: 14)))
        // Back to normal play on the +8 (sky).
        rejects(s, .play(num(1, 1)))
    }

    func testTakingAStackNeverAutoPlays() {
        var s = game([[plus(0, 2), num(1, 1)], [num(1, 5), num(2, 5)]], top: num(0, 5), next: [num(0, 7), wild(2)])
        step(&s, .play(plus(0, 2)))
        step(&s, .draw)
        XCTAssertEqual(s.hands[1], [num(1, 5), num(2, 5), num(0, 7), wild(2)])
        XCTAssertNil(s.pick)
        XCTAssertEqual(s.turn, 0)
    }

    /// +2/+4/+6/+8 chains go around a 4-seat table five times (88 cards) before someone has to take it.
    func testChaosStack() {
        var hands: [[Int]] = []
        for k in 0..<4 {
            hands.append([plus(k, 2, 0), plus(k, 2, 1), plus(k, 4), plus(k, 6), plus8(k), num(k, 1, 0), num(k, 1, 1)])
        }
        var s = game(hands, top: num(0, 5))
        step(&s, .play(plus(0, 2)))
        var rng = SeededRandom(raw: 1)
        var totals = [s.stack]
        while s.stack > 0 {
            let a = PileUpBot.action(for: s.turn, in: s, rng: &rng)
            if a == .draw { break }
            step(&s, a)
            totals.append(s.stack)
        }
        XCTAssertEqual(totals, [2, 4, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 44, 50, 56, 64, 72, 80, 88])
        XCTAssertGreaterThan(s.stack, 40)
        XCTAssertEqual(s.stackCards, 20)
        XCTAssertEqual(s.turn, 0)
        step(&s, .draw)
        XCTAssertEqual(s.hands[0].count, 2 + 88)
        XCTAssertEqual(s.stack, 0)
        XCTAssertEqual(s.turn, 1)
    }

    // MARK: - Dump

    func testDumpNotAllowedWhileStackPending() {
        var s = game([[plus(0, 2), num(1, 1)], [dump(0), plus(1, 2), num(0, 3)], [num(2, 2)]], top: num(0, 5))
        step(&s, .play(plus(0, 2)))
        for col in 0..<4 { rejects(s, .play(dump(0), color: col)) }
        XCTAssertEqual(E.legalPlays(s), [plus(1, 2)])
    }

    func testDumpSequenceAppliesOnlyTheLastCard() {
        var s = game([[dump(0), num(0, 3), num(0, 7), skip(0), num(1, 4), wild(0), plus8(0)], [num(2, 1)], [num(2, 2)]],
                     top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        XCTAssertEqual(s.dump, PileUpDump(color: 0, count: 0, last: -1))
        XCTAssertEqual(s.turn, 0)
        XCTAssertEqual(s.color, 0)
        XCTAssertEqual(E.legalPlays(s), [num(0, 3), num(0, 7), skip(0)])
        for bad in [A.play(num(1, 4)), .play(wild(0), color: 0), .play(plus8(0), color: 0), .draw, .pickColor(0)] {
            rejects(s, bad)
        }
        rejects(s, .play(num(0, 3)), seat: 1)
        step(&s, .play(num(0, 7)))
        XCTAssertEqual(s.turn, 0)
        step(&s, .play(skip(0)))
        XCTAssertEqual(s.turn, 0)
        step(&s, .play(num(0, 3)))                 // last coral card → ends by itself
        XCTAssertNil(s.dump)
        XCTAssertEqual(s.turn, 1)                  // the Skip was not last: no skip
        XCTAssertTrue(s.log.contains(PileUpEvent(kind: .dumpEnded, seat: 0, value: 3)))
        XCTAssertEqual(s.hands[0], [num(1, 4), wild(0), plus8(0)])
        XCTAssertEqual(s.color, 0)
    }

    func testDumpDoneWithSkipLast() {
        var s = game([[dump(0), num(0, 3), skip(0), num(0, 8), num(1, 4)], [num(2, 1)], [num(2, 2)]], top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        step(&s, .play(num(0, 3)))
        step(&s, .play(skip(0)))
        step(&s, .dumpDone)
        XCTAssertEqual(s.turn, 2)
        XCTAssertEqual(s.hands[0], [num(0, 8), num(1, 4)])
        rejects(s, .dumpDone)
    }

    func testDumpEndingWithADrawCardStartsAStack() {
        var s = game([[dump(0), num(0, 3), plus(0, 4), num(1, 4)], [plus(1, 4), num(0, 1)], [num(2, 2)]], top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        step(&s, .play(num(0, 3)))
        XCTAssertEqual(s.stack, 0)
        step(&s, .play(plus(0, 4)))
        XCTAssertEqual(s.stack, 4)
        XCTAssertEqual(s.stackTop, 4)
        XCTAssertEqual(s.turn, 1)
        XCTAssertEqual(E.legalPlays(s), [plus(1, 4)])
    }

    func testDumpEndingWithReverse() {
        var s = game([[dump(0), rev(0), num(1, 4)], [num(2, 1)], [num(2, 2)], [num(2, 3)]], top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        step(&s, .play(rev(0)))
        XCTAssertEqual(s.direction, -1)
        XCTAssertEqual(s.turn, 3)
    }

    func testDumpingZeroIsAColorChange() {
        var s = game([[dump(0), num(0, 3), num(1, 4)], [num(2, 1)]], top: num(2, 9))
        step(&s, .play(dump(0), color: 0))
        XCTAssertEqual(s.turn, 0)
        step(&s, .dumpDone)
        XCTAssertEqual(s.color, 0)
        XCTAssertEqual(s.turn, 1)
        XCTAssertEqual(s.hands[0], [num(0, 3), num(1, 4)])
        // Picking a color you hold none of ends the Dump at once.
        var t = game([[dump(0), num(1, 4)], [num(2, 1)]], top: num(2, 9))
        step(&t, .play(dump(0), color: 3))
        XCTAssertNil(t.dump)
        XCTAssertEqual(t.color, 3)
        XCTAssertEqual(t.turn, 1)
    }

    func testWinningMidDumpAndWithADump() {
        var s = game([[dump(0), num(0, 3), num(0, 5)], [num(2, 1)]], top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        step(&s, .play(num(0, 3)))
        step(&s, .play(num(0, 5)))
        XCTAssertEqual(s.winner, 0)
        XCTAssertEqual(E.phase(s), .finished(.win(0)))
        XCTAssertNil(E.whoseTurn(s))
        XCTAssertNil(s.dump)
        for a in [A.draw, .dumpDone, .timeout(claimant: 0), .play(num(2, 1))] {
            XCTAssertEqual(E.validate(a, by: 1, in: s), .illegal("game over"))
        }
        var t = game([[dump(0)], [num(2, 1)]], top: num(1, 9))
        step(&t, .play(dump(0), color: 2))
        XCTAssertEqual(t.winner, 0)
        XCTAssertTrue(E.isFinished(t))
    }

    // MARK: - Timeouts

    func testTimeoutDrawsOneWithoutAutoPlayAndStrikesReset() {
        var s = game([[num(1, 7), num(2, 8)], [num(3, 1)], [num(3, 2)]], top: num(0, 5), next: [num(0, 3), num(3, 9), num(3, 8)])
        step(&s, .timeout(claimant: 1))
        XCTAssertEqual(s.hands[0], [num(1, 7), num(2, 8), num(0, 3)])
        XCTAssertEqual(s.discard, [num(0, 5)])
        XCTAssertEqual(s.turn, 1)
        XCTAssertEqual(s.strikes[0], 1)
        XCTAssertTrue(s.log.contains(PileUpEvent(kind: .timedOut, seat: 0, value: 1)))
        step(&s, .draw)
        step(&s, .draw)
        XCTAssertEqual(s.turn, 0)
        XCTAssertEqual(s.strikes[0], 1)
        step(&s, .play(num(0, 3)))
        XCTAssertEqual(s.strikes[0], 0)
    }

    func testTimeoutTakesAPendingStack() {
        var s = game([[plus(0, 2), num(1, 1)], [num(3, 1)], [num(3, 2)]], top: num(0, 5))
        step(&s, .play(plus(0, 2)))
        step(&s, .timeout(claimant: 2))
        XCTAssertEqual(s.hands[1].count, 3)
        XCTAssertEqual(s.stack, 0)
        XCTAssertEqual(s.turn, 2)
        XCTAssertEqual(s.strikes[1], 1)
    }

    func testThreeStrikesRemoveASeat() {
        var s = game([[num(0, 1), num(0, 2), num(0, 3), num(0, 4), num(0, 6)], [num(3, 9), num(3, 8)],
                      [num(0, 1, 1), num(0, 2, 1), num(0, 3, 1), num(0, 4, 1), num(0, 6, 1)]], top: num(0, 5))
        let plays0 = [num(0, 1), num(0, 2), num(0, 3)], plays2 = [num(0, 1, 1), num(0, 2, 1), num(0, 3, 1)]
        for round in 0..<3 {
            step(&s, .play(plays0[round]))
            if round == 2 {
                let expected = s.hands[1] + [s.draw.last!]
                step(&s, .timeout(claimant: 2))
                XCTAssertTrue(s.removed[1])
                XCTAssertEqual(s.hands[1], [])
                XCTAssertEqual(Array(s.draw.prefix(expected.count)), expected)
                XCTAssertTrue(s.log.contains(PileUpEvent(kind: .removed, seat: 1, value: 0)))
            } else {
                step(&s, .timeout(claimant: 2))
                XCTAssertFalse(s.removed[1])
            }
            XCTAssertEqual(s.turn, 2)
            if round < 2 { step(&s, .play(plays2[round])) }
        }
        XCTAssertNil(s.winner)
        rejects(s, .timeout(claimant: 1))           // a removed seat can't claim
        step(&s, .play(plays2[2]))
        XCTAssertEqual(s.turn, 0)
        step(&s, .play(num(0, 4)))
        XCTAssertEqual(s.turn, 2)                   // seat 1 is skipped forever
        rejects(s, .draw, seat: 1)
    }

    func testRemovedSeatsAreSkippedByReverseAndSkip() {
        // 3 seats, seat 2 removed → 2 active: Reverse acts as Skip.
        var s = game([[rev(0), num(0, 2), num(1, 1)], [num(0, 1), num(3, 3), num(3, 4), num(3, 5)], [num(2, 2)]], top: num(0, 5))
        s.turn = 2
        for _ in 0..<3 {
            step(&s, .timeout(claimant: 0))
            if s.removed[2] { break }
            s.turn = 2   // test shortcut: hand the turn back to the idle seat
        }
        XCTAssertTrue(s.removed[2])
        XCTAssertEqual(s.turn, 0)
        step(&s, .play(rev(0)))
        XCTAssertEqual(s.turn, 0)
    }

    func testLastActiveSeatWins() {
        var s = game([[num(0, 1), num(0, 2), num(0, 3), num(0, 4)], [num(3, 9)]], top: num(0, 5))
        for i in 1...3 {
            step(&s, .play(num(0, i)))
            step(&s, .timeout(claimant: 0))
        }
        XCTAssertTrue(s.removed[1])
        XCTAssertEqual(s.winner, 0)
        XCTAssertEqual(s.hands[0], [num(0, 4)])
        XCTAssertEqual(E.phase(s), .finished(.win(0)))
    }

    func testTimeoutMidDump() {
        // Nothing dumped yet: the Dump ends with no effect, the idle seat draws 1, the next seat plays.
        var s = game([[dump(0), num(0, 3), num(1, 4)], [num(2, 1)], [num(2, 2)]], top: num(1, 9))
        step(&s, .play(dump(0), color: 0))
        step(&s, .timeout(claimant: 1))
        XCTAssertNil(s.dump)
        XCTAssertEqual(s.hands[0].count, 3)
        XCTAssertEqual(s.color, 0)
        XCTAssertEqual(s.turn, 1)
        XCTAssertEqual(s.strikes[0], 1)
        // A dumped Skip (the last one) still applies.
        var t = game([[dump(0), skip(0), num(0, 3), num(1, 4)], [num(2, 1)], [num(2, 2)]], top: num(1, 9))
        step(&t, .play(dump(0), color: 0))
        step(&t, .play(skip(0)))
        step(&t, .timeout(claimant: 1))
        XCTAssertEqual(t.turn, 2)
        XCTAssertEqual(t.hands[0].count, 3)
    }

    func testTimeoutWhileADrawnWildWaitsForItsColor() {
        let hands = [[num(1, 7), num(2, 8)], [num(3, 1)], [num(3, 2)]]
        var a = game(hands, top: num(0, 5), next: [wild(1)])
        step(&a, .draw)
        step(&a, .timeout(claimant: 1))
        XCTAssertNil(a.pick)
        XCTAssertEqual(a.color, 0)
        XCTAssertEqual(a.turn, 1)
        XCTAssertEqual(a.discard.last, wild(1))
        var b = game(hands, top: num(0, 5), next: [plus8(1)])
        step(&b, .draw)
        step(&b, .timeout(claimant: 2))
        XCTAssertEqual(b.stack, 8)
        XCTAssertEqual(b.turn, 1)
        var c = game([[num(0, 7), num(2, 8)], [num(3, 1)], [num(3, 2)]], top: num(0, 5), next: [dump(1)])
        step(&c, .draw)
        step(&c, .timeout(claimant: 1))
        XCTAssertNil(c.dump)
        XCTAssertEqual(c.turn, 1)
    }

    func testTimeoutValidation() {
        let s = game([[num(1, 7)], [num(3, 1)], [num(3, 2)]], top: num(0, 5))
        for cl in [Int.min, -1, 0, 3, 8, 999_999_999, Int.max] { rejects(s, .timeout(claimant: cl)) }
        rejects(s, A(k: 4, c: 5, col: 0, cl: 1))
        rejects(s, A(k: 4, c: 0, col: 1, cl: 1))
        ok(s, .timeout(claimant: 1))
        ok(s, .timeout(claimant: 2))
        rejects(s, .timeout(claimant: 0), seat: 1)
    }

    // MARK: - Draw pile

    func testReshuffleKeepsTheTopCard() {
        func run(_ seed: UInt64) -> S {
            var s = game([[num(1, 7), num(2, 8)], [num(3, 1)]], top: num(0, 5))
            s.seed = MatchSeed(seed)
            s.discard = s.draw + s.discard
            s.draw = []
            step(&s, .draw)
            return s
        }
        let s = run(9)
        XCTAssertEqual(s.reshuffles, 1)
        XCTAssertEqual(s.discard.first, num(0, 5))
        XCTAssertTrue(s.log.contains(PileUpEvent(kind: .reshuffled, seat: 0, value: 1)))
        XCTAssertEqual(s.draw.count, 118)
        XCTAssertEqual(s, run(9))
        XCTAssertNotEqual(s.draw, run(10).draw)
    }

    func testBothPilesEmptyDrawWhatIsLeft() {
        let top = num(0, 5)
        let rest = (0..<123).filter { ![top, num(1, 7), plus(0, 2)].contains($0) }
        var s = game([[num(1, 7), plus(0, 2)], rest], top: top)
        XCTAssertEqual(s.draw, [])
        step(&s, .play(plus(0, 2)))
        step(&s, .draw)                       // stack of 2, only 1 card left to reshuffle
        XCTAssertEqual(s.hands[1].count, rest.count + 1)
        XCTAssertEqual(s.stack, 0)
        XCTAssertEqual(s.draw, [])
        XCTAssertEqual(s.discard, [plus(0, 2)])
        XCTAssertTrue(s.log.contains(PileUpEvent(kind: .tookStack, seat: 1, value: 1)))
        step(&s, .draw)                       // nothing left at all: the turn just passes
        XCTAssertEqual(s.hands[0], [num(1, 7)])
        XCTAssertEqual(s.turn, 1)
    }

    // MARK: - Hostile input, Codable, determinism

    func testHostileInputsNeverTrapAndOnlyLegalActionsPass() {
        var states: [S] = []
        let base = game([[num(0, 2), wild(0), plus8(0), dump(0), num(0, 3), plus(1, 2)], [num(3, 1), plus(3, 2)], [num(3, 2)]],
                        top: num(0, 5), next: [wild(1)])
        states.append(base)
        var st = base; step(&st, .play(num(0, 2))); states.append(st)                  // next seat
        st = base; step(&st, .play(dump(0), color: 0)); states.append(st)              // dump mode
        st = base; step(&st, .draw); states.append(st)                                 // pending pick
        st = base; step(&st, .play(plus8(0), color: 1)); states.append(st)             // stack
        let extremes = [Int.min, Int.min + 1, -1, 0, 1, 2, 3, 4, 5, 122, 123, Int(Int32.max), Int.max]
        for s in states.filter({ E.invariantViolation($0) == nil }) {
            let legal = E.legalActions(s)
            for a in legal { ok(s, a) }
            let cards = extremes + s.hands[s.turn]
            for k in extremes { for c in cards { for col in extremes { for cl in extremes {
                let a = A(k: k, c: c, col: col, cl: cl)
                guard E.validate(a, by: s.turn, in: s) == .ok else { continue }
                let isTimeout = k == 4 && c == 0 && col == 0 && (0..<s.seats).contains(cl) && cl != s.turn
                XCTAssertTrue(legal.contains(a) || isTimeout, "\(a) accepted")
                XCTAssertNil(E.invariantViolation(E.apply(a, by: s.turn, to: s)))
            } } } }
            for seat in [Int.min, -1, s.turn + 1, s.seats, Int.max] { rejects(s, legal[0], seat: seat) }
            // Unvalidated garbage must not trap apply either.
            for k in extremes { _ = E.apply(A(k: k, c: Int.min, col: Int.max, cl: Int.min), by: s.turn, to: s) }
            _ = E.apply(.draw, by: Int.max, to: s)
        }
        XCTAssertEqual(states.count, 5)
    }

    func testCodableAndDeterministicReplay() throws {
        var s = E.newGame(seed: MatchSeed(0xC0FFEE), seats: 5)
        let start = s
        var rng = SeededRandom(raw: 77)
        var actions: [(Seat, A)] = []
        while !s.isFinished && actions.count < 5000 {
            let a = PileUpBot.action(for: s.turn, in: s, rng: &rng)
            actions.append((s.turn, a))
            s = E.apply(a, by: s.turn, to: s)
        }
        XCTAssertTrue(s.isFinished)
        let replayed = actions.reduce(start) { E.apply($1.1, by: $1.0, to: $0) }
        XCTAssertEqual(replayed, s)
        XCTAssertEqual(try JSONDecoder().decode(S.self, from: JSONEncoder().encode(s)), s)
        let mid = actions.prefix(actions.count / 2).reduce(start) { E.apply($1.1, by: $1.0, to: $0) }
        XCTAssertEqual(try JSONDecoder().decode(S.self, from: JSONEncoder().encode(mid)), mid)
        let a = A.play(plus8(2), color: 3)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(a)) as? [String: Int]
        XCTAssertEqual(json, ["c": plus8(2), "col": 3])   // compact: zero fields are omitted
        XCTAssertEqual(try JSONDecoder().decode(A.self, from: JSONEncoder().encode(a)), a)
    }

    // MARK: - Bot

    func testBotChoices() {
        var rng = SeededRandom(raw: 3)
        // Stacks with the smallest card that fits and saves +8.
        var s = game([[plus(0, 2), num(1, 1)], [plus8(0), plus(1, 6), plus(1, 2), num(2, 2)], [num(3, 3)]], top: num(0, 5))
        step(&s, .play(plus(0, 2)))
        XCTAssertEqual(PileUpBot.action(for: 1, in: s, rng: &rng), .play(plus(1, 2)))
        // Uses Dump with >= 2 cards of one color.
        let d = game([[dump(0), num(0, 3), num(0, 4), num(1, 9)], [num(3, 3)]], top: num(2, 1))
        XCTAssertEqual(PileUpBot.action(for: 0, in: d, rng: &rng), .play(dump(0), color: 0))
        // ...not with a single card of a color when a normal card fits.
        let n = game([[dump(0), num(0, 3), num(1, 9), num(2, 8)], [num(3, 3)]], top: num(2, 1))
        XCTAssertEqual(PileUpBot.action(for: 0, in: n, rng: &rng), .play(num(2, 8)))
        // Picks its most common color for a wild.
        let w = game([[wild(0), num(3, 1), num(3, 2), num(0, 3)], [num(3, 3)]], top: num(2, 5))
        XCTAssertEqual(PileUpBot.action(for: 0, in: w, rng: &rng), .play(wild(0), color: 3))
        // Dumps plain cards first, the strongest effect last.
        var m = game([[dump(0), plus(0, 4), num(0, 3), skip(0), num(1, 9)], [num(3, 3)]], top: num(2, 1))
        step(&m, PileUpBot.action(for: 0, in: m, rng: &rng))
        var order: [Int] = []
        while m.dump != nil {
            let a = PileUpBot.action(for: 0, in: m, rng: &rng)
            order.append(a.c)
            step(&m, a)
        }
        XCTAssertEqual(order, [num(0, 3), skip(0), plus(0, 4)])
        XCTAssertEqual(m.stack, 4)
    }

    // MARK: - Randomized simulations

    /// What the contract test will do: bots on every seat (2...8) plus random timeout claims; every match ends.
    func testBotsAloneAlwaysFinish() {
        var total = 0, longest = 0
        for g in 0..<700 {
            var r = SeededRandom(raw: UInt64(g), stream: 21)
            var s = E.newGame(seed: MatchSeed(UInt64(g) &+ 0xB07), seats: 2 + g % 7)
            var n = 0
            while !s.isFinished && n < 5_000 {
                let a = r.chance(0.05) ? A.timeout(claimant: r.pick(s.activeSeats.filter { $0 != s.turn }))
                                       : PileUpBot.action(for: s.turn, in: s, rng: &r)
                guard E.validate(a, by: s.turn, in: s) == .ok else { return XCTFail("game \(g): bot move \(a) rejected") }
                s = E.apply(a, by: s.turn, to: s)
                n += 1
            }
            XCTAssertTrue(s.isFinished, "game \(g) did not end")
            if let v = E.invariantViolation(s) { XCTFail("game \(g) end: \(v)") }
            total += n
            longest = max(longest, n)
        }
        print("PILEUP-BOTS games=700 avgActions=\(total / 700) maxActions=\(longest)")
    }


    /// 3,000+ full games, 2...8 seats: bots, random legal moves, random Dumps and early Done, random timeout claims and
    /// some idle seats (removed after 3 strikes). Invariants after EVERY action; every game must end.
    func testRandomGamesKeepInvariantsAndAlwaysEnd() {
        let games = 3_024, cap = 5_000
        var total = 0, longest = 0, removals = 0, reshuffles = 0, maxStack = 0, dumps = 0, byRemoval = 0, timeouts = 0
        for g in 0..<games {
            var r = SeededRandom(raw: UInt64(g), stream: 11)
            var botRng = SeededRandom(raw: UInt64(g), stream: 12)
            let seats = 2 + g % 7
            var s = E.newGame(seed: MatchSeed(UInt64(g) &* 0x9E37_79B9 &+ 1), seats: seats)
            if let v = E.invariantViolation(s) { return XCTFail("game \(g) start: \(v)") }
            let idle: [Double] = (0..<seats).map { _ in r.chance(0.12) ? 0.85 : 0.03 }
            var n = 0
            while !s.isFinished && n < cap {
                let seat = s.turn
                var a: A
                if r.chance(idle[seat]) {
                    a = .timeout(claimant: r.pick(s.activeSeats.filter { $0 != seat }))
                    timeouts += 1
                } else if s.dump != nil && r.chance(0.2) {
                    a = .dumpDone
                } else if let d = E.legalPlays(s).first(where: { PileUpCards.all[$0].kind == .dump }), r.chance(0.3) {
                    a = .play(d, color: r.int(4))
                } else if r.chance(0.15) {
                    a = r.pick(E.legalActions(s))
                } else {
                    a = PileUpBot.action(for: seat, in: s, rng: &botRng)
                }
                if a.kind == .play, PileUpCards.card(a.c)?.kind == .dump { dumps += 1 }
                guard E.validate(a, by: seat, in: s) == .ok else {
                    return XCTFail("game \(g) step \(n): \(a) rejected: \(E.validate(a, by: seat, in: s))")
                }
                s = E.apply(a, by: seat, to: s)
                n += 1
                if let v = E.invariantViolation(s) { return XCTFail("game \(g) step \(n) after \(a): \(v)") }
                maxStack = max(maxStack, s.stack)
                if n % 40 == 0 { for x in E.legalActions(s) where E.validate(x, by: s.turn, in: s) != .ok {
                    return XCTFail("game \(g): legal action \(x) rejected")
                } }
            }
            guard let w = s.winner else { return XCTFail("game \(g) (\(seats) seats) did not end in \(cap) actions") }
            if !s.hands[w].isEmpty && s.actions < E.maxActions { XCTAssertEqual(s.activeSeats, [w]); byRemoval += 1 }
            removals += s.removed.filter { $0 }.count
            reshuffles += s.reshuffles
            total += n
            longest = max(longest, n)
        }
        print("PILEUP-SIM games=\(games) avgActions=\(total / games) maxActions=\(longest) timeouts=\(timeouts) "
              + "removals=\(removals) winsByRemoval=\(byRemoval) reshuffles=\(reshuffles) dumps=\(dumps) maxStack=\(maxStack)")
        XCTAssertGreaterThan(removals, 0)
        XCTAssertGreaterThan(reshuffles, 0)
        XCTAssertGreaterThan(dumps, 0)
    }
}
