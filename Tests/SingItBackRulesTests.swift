import AVFoundation
import XCTest
@testable import GameRoomLab

/// Sing It Back rules: the Move carries what the analyzer heard (features), `apply` re-scores it with the engine;
/// strict alternation over 3 rounds, highest total wins; hostile moves are rejected without trapping; real recordings
/// (synth singer through the analyzer, cut to the recording window) are valid; the worst-case message fits; and a
/// turn's recording travels as an attachment through the host -> transport seam.
final class SingItBackRulesTests: XCTestCase {
    typealias R = SingItBackRules

    private func newState(_ seed: UInt64) -> R.State {
        R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2))
    }

    /// A real take of the current phrase: the synth singer (another voice + key, sloppy timing) recorded over exactly
    /// the recording window, analysed like the stage does.
    private func realTake(_ s: R.State, late: Double = 0, style: SingItBackVoice.Style? = nil) -> R.Move {
        let p = R.phrase(s, step: s.step)
        var st = style ?? SingItBackVoice.Style.woman
        st.transpose = style == nil ? -5 : st.transpose
        st.jitterMs = 50
        st.leadIn = Double(R.leadMs) / 1000 + late
        st.tail = 2
        let rate = 16000.0
        var x = SingItBackVoice.render(phrase: p, style: st, sampleRate: rate)
        let window = Int(Double(R.leadMs + p.durationMs + R.tailMs) / 1000 * rate)
        if x.count > window { x.removeLast(x.count - window) } else { x += [Float](repeating: 0, count: window - x.count) }
        let f = SingItBackAnalyzer.analyze(samples: x, sampleRate: rate, phraseStartMs: R.leadMs)
        return R.move(step: s.step, features: f)
    }

    // MARK: Contract

    func testCatalogAndContract() {
        XCTAssertTrue(GameCatalog.all.contains { $0.id == "sing-it-back" })
        XCTAssertEqual(SingItBackGame.descriptor.category, .music)
        XCTAssertTrue(SingItBackGame.descriptor.revealsScoresInBubble)
        let report = SelfTest.run(R.self, descriptor: SingItBackGame.descriptor, config: SelfTestConfig())
        XCTAssertTrue(report.passed, report.description)
        XCTAssertLessThan(report.longestURL, 5000)
        print("SING-IT-BACK:", report)
    }

    // MARK: Order + winner

    func testStrictAlternationAndHighestTotalWins() {
        var s = newState(11)
        var rng = SeededRandom(raw: 5)
        var order: [Seat] = []
        while case .turn(let seat) = R.phase(of: s) {
            order.append(seat)
            XCTAssertEqual(R.validate(R.botMove(for: 1 - seat, in: s, rng: &rng), by: 1 - seat, in: s), .illegal("not your turn"))
            let m = R.botMove(for: seat, in: s, rng: &rng)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            s = R.apply(m, by: seat, to: s)
        }
        XCTAssertEqual(order, [0, 1, 0, 1, 0, 1])
        let t0 = R.total(s, seat: 0), t1 = R.total(s, seat: 1)
        XCTAssertEqual(s.result, t0 == t1 ? .draw : .win(t0 > t1 ? 0 : 1))
        XCTAssertEqual(R.scoreboard(of: s).lines.map(\.score), ["\(t0)", "\(t1)"])
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")

        // Skips score 0: the other player wins with anything; equal skips = draw.
        var a = newState(12), b = newState(12)
        for step in 0..<R.steps {
            let seat = R.seatFor(step: step)
            let sung = R.botMove(for: seat, in: a, rng: &rng)
            a = R.apply(seat == 0 ? sung : R.move(step: step, features: .empty, take: .noMic), by: seat, to: a)
            b = R.apply(R.move(step: step, features: .empty, take: .interrupted), by: seat, to: b)
        }
        XCTAssertEqual(a.result, .win(0))
        XCTAssertEqual(R.total(a, seat: 1), 0)
        XCTAssertEqual(R.take(a, seat: 1, round: 2), .noMic)
        XCTAssertEqual(b.result, .draw)
        XCTAssertEqual(R.take(b, seat: 0, round: 1), .interrupted)
    }

    func testScoreIsTheEngineScore() {
        var s = newState(21)
        var rng = SeededRandom(raw: 9)
        while case .turn(let seat) = R.phase(of: s) {
            let m = R.botMove(for: seat, in: s, rng: &rng)
            let f = try! XCTUnwrap(R.features(of: m))
            let p = SingItBackPhrases.phrase(seed: s.seed, round: R.roundFor(step: s.step), seat: seat)
            let e = SingItBackScore.score(f, phrase: p)
            let round = R.roundFor(step: s.step)
            s = R.apply(m, by: seat, to: s)
            XCTAssertEqual(R.points(s, seat: seat, round: round), e.total)
            XCTAssertEqual(R.parts(s, seat: seat, round: round), [e.pitch, e.rhythm, e.words])
            // The move <-> features mapping is lossless.
            XCTAssertEqual(R.move(step: m.r, features: f), m)
        }
    }

    // MARK: Bot

    func testBotIsValidAndSingsLikeAHuman() {
        var scores: [Int] = []
        for seed in 0..<40 as Range<UInt64> {
            var s = newState(seed &* 7919 &+ 3)
            var rng = SeededRandom(raw: seed)
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                scores.append(R.score(m, in: s).total)
                s = R.apply(m, by: seat, to: s)
            }
        }
        let inRange = scores.filter { (55...95).contains($0) }.count
        let mean = scores.reduce(0, +) / scores.count
        print("SING-IT-BACK bot scores: mean \(mean), min \(scores.min()!), max \(scores.max()!), in 55-95: \(inRange)/\(scores.count)")
        XCTAssertGreaterThanOrEqual(inRange * 100, scores.count * 80)
        XCTAssertTrue((60...90).contains(mean))
    }

    // MARK: Real recordings fit the rules

    func testRealTakesAreValidAndScoreWell() {
        var s = newState(31)
        var rng = SeededRandom(raw: 1)
        for late in [0.0, 0.35] {
            for _ in 0..<R.seats * R.rounds {
                guard case .turn(let seat) = R.phase(of: s) else { break }
                let m = realTake(s, late: late)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok, "step \(s.step) late \(late)")
                let sc = R.score(m, in: s).total
                XCTAssertGreaterThanOrEqual(sc, 75, "step \(s.step) late \(late)")
                s = R.apply(m, by: seat, to: s)
            }
            s = newState(32)
            _ = rng.next()
        }
    }

    // MARK: Hostile moves

    func testHostileMovesAreRejectedWithoutTrapping() {
        let s = newState(41)
        var rng = SeededRandom(raw: 2)
        let good = R.botMove(for: 0, in: s, rng: &rng)
        XCTAssertEqual(R.validate(good, by: 0, in: s), .ok)
        let extremes = [Int.min, Int.max, 1_000_000, -999_999, Int(Int32.min)]
        func bad(_ m: R.Move, _ why: String) {
            if case .ok = R.validate(m, by: 0, in: s) { XCTFail(why) }
            _ = R.apply(m, by: 0, to: s)   // never traps, returns the state unchanged
            XCTAssertEqual(R.apply(m, by: 0, to: s), s, why)
        }
        var m = good; m.r = 1; bad(m, "wrong round")
        XCTAssertEqual(R.validate(good, by: 1, in: s), .illegal("not your turn"))
        for e in extremes {
            m = good; m.r = e; bad(m, "r \(e)")
            m = good; m.x = e; bad(m, "x \(e)")
            m = good; m.s = e; bad(m, "s \(e)")
            m = good; m.b = e; bad(m, "b \(e)")
            for i in [0, 1, 2, 3, 4] where good.n.count > i {
                m = good; m.n[i] = e; bad(m, "n[\(i)] \(e)")
            }
            if !good.k.isEmpty { m = good; m.k[0] = e; bad(m, "k \(e)") }
        }
        m = good; m.n.removeLast(); bad(m, "note list not a multiple of 5")
        m = good; m.n = Array(repeating: 100, count: (SingItBackFeatures.maxNotes + 1) * 5); bad(m, "too many notes")
        m = good; m.k = Array(repeating: 5, count: SingItBackFeatures.maxContour + 1); bad(m, "contour too long")
        m = good; m.x = 1; bad(m, "a skip with singing")
        m = good; m.x = 3; m.n = []; m.k = []; bad(m, "unknown take")
        // Plausibility: nothing outside the recording window of this phrase.
        let p = R.phrase(s, step: 0)
        let late = SingItBackSungNote(on: p.durationMs + R.tailMs, dur: 300, p: 600, v: 2, c: 5)
        m = R.move(step: 0, features: SingItBackFeatures(notes: [late], contourStart: 0, contourBase: 500, contour: []))
        bad(m, "note after the recording ended")
        let early = SingItBackSungNote(on: -R.leadMs - 200, dur: 100, p: 600, v: 2, c: 5)
        m = R.move(step: 0, features: SingItBackFeatures(notes: [early], contourStart: 0, contourBase: 500, contour: []))
        bad(m, "note before the recording started")
        m = R.move(step: 0, features: SingItBackFeatures(notes: [], contourStart: 0, contourBase: 500,
                                                         contour: Array(repeating: 9, count: SingItBackFeatures.maxContour)))
        bad(m, "contour longer than the recording")
        let unordered = [SingItBackSungNote(on: 500, dur: 100, p: 600, v: 2, c: 5), SingItBackSungNote(on: 100, dur: 100, p: 600, v: 2, c: 5)]
        m = R.move(step: 0, features: SingItBackFeatures(notes: unordered, contourStart: 0, contourBase: 500, contour: []))
        bad(m, "notes out of order")
        // Legit edge cases stay valid: silence, a skip.
        XCTAssertEqual(R.validate(R.move(step: 0, features: .empty), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.move(step: 0, features: .empty, take: .noMic), by: 0, in: s), .ok)
        XCTAssertEqual(R.score(R.move(step: 0, features: .empty), in: s).total, 0)
        // A finished match takes no more moves.
        var done = s
        done.result = .draw
        XCTAssertEqual(R.validate(good, by: 0, in: done), .illegal("game over"))
        // Malformed states never trap either.
        var broken = s
        broken.score = []
        XCTAssertEqual(R.validate(good, by: 0, in: broken), .illegal("bad state"))
    }

    // MARK: Message size

    /// The biggest take a real recording can produce in every round (24 notes, a contour over the whole window,
    /// random content) for all 6 turns, with long ids and profiles: the message stays < 5000 chars.
    func testWorstCaseURLFits() throws {
        // The match with the LONGEST phrases among many seeds (the longest windows allow the longest contours).
        let seed = (UInt64(1)...400).max { a, b in
            func length(_ x: UInt64) -> Int {
                (0..<R.steps).reduce(0) { $0 + R.phrase(newState(x), step: $1).durationMs }
            }
            return length(a) < length(b)
        }!
        var s = newState(seed)
        var rng = SeededRandom(raw: 77)
        let profile = PlayerProfile(avatar: AvatarParts(background: 9, body: 3), name: "Alexandria-Rose").wire
        var record = MatchRecord<R>(gameID: "sing-it-back", rulesVersion: SingItBackGame.descriptor.rulesVersion,
                                    matchID: String(repeating: "x", count: 36), seed: s.seed,
                                    players: [UUID().uuidString, UUID().uuidString], options: [:], moves: [],
                                    profiles: [profile, profile])
        var longest = 0
        while case .turn(let seat) = R.phase(of: s) {
            let p = R.phrase(s, step: s.step)
            let lo = -R.leadMs, hi = p.durationMs + R.tailMs
            let span = (hi - lo) / SingItBackFeatures.maxNotes
            var notes: [SingItBackSungNote] = []
            for i in 0..<SingItBackFeatures.maxNotes {
                let on = (lo + i * span) / 10 * 10
                notes.append(SingItBackSungNote(on: on, dur: 10 * (1 + rng.int(span / 10 - 1)), p: 400 + rng.int(500),
                                                v: rng.int(in: -1...4), c: rng.int(10)))
            }
            let steps = (hi - lo) / SingItBackFeatures.contourStepMs
            let f = SingItBackFeatures(notes: notes, contourStart: lo, contourBase: 480,
                                       contour: (0..<min(steps, SingItBackFeatures.maxContour)).map { _ in rng.int(64) })
            let m = R.move(step: s.step, features: f)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            record.moves.append(SeatedMove(seat: seat, move: m))
            s = R.apply(m, by: seat, to: s)
            let url = try MatchCodec.encode(record, finalState: s, senderID: record.players[seat])
            longest = max(longest, url.absoluteString.count)
        }
        print("SING-IT-BACK worst-case URL (seed \(seed)):", longest)
        XCTAssertLessThan(longest, 5000)
    }

    // MARK: Attachments (the recording goes to the chat with the turn)

    @MainActor func testTurnAttachmentReachesTheTransport() throws {
        let store = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib.")
        store.reset()
        let me = SingItBackFakeTransport(id: "me")
        let session = GameSession<R>.make(.new(seed: MatchSeed(61)), descriptor: SingItBackGame.descriptor, transport: me, store: store)
        let stage = SingItBackGame.makeStage()
        stage.attachHandler = { session.attach($0) }   // what GameHostViewController wires

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sib-test-take.m4a")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        // Nothing played yet: no turn to attach to.
        stage.attachToTurn(file, filename: "Sing It Back - Round 1.m4a")
        XCTAssertTrue(try XCTUnwrap(session.outgoingTurn(names: [], iconDrawer: { _, _ in })).attachments.isEmpty)

        var rng = SeededRandom(raw: 3)
        XCTAssertNotNil(session.submit(R.botMove(for: 0, in: session.current, rng: &rng)))
        stage.attachToTurn(file, filename: "Sing It Back - Round 1.m4a")   // same name: replaces, no duplicate
        let turn = try XCTUnwrap(session.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        XCTAssertEqual(turn.attachments, [TurnAttachment(fileURL: file, filename: "Sing It Back - Round 1.m4a")])
        me.deliver(turn)
        session.markDelivered()
        XCTAssertEqual(me.delivered.first?.attachments.map(\.filename), ["Sing It Back - Round 1.m4a"])
        // The packet itself never carries the audio.
        XCTAssertFalse(turn.url.absoluteString.contains("m4a"))

        // Delivered: the next turn starts clean; a vanished file is never handed over.
        let friend = SingItBackFakeTransport(id: "friend")
        let fs = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib2.")
        fs.reset()
        let s2 = GameSession<R>.make(.open(turn.url), descriptor: SingItBackGame.descriptor, transport: friend, store: fs)
        XCTAssertNil(s2.problem)
        XCTAssertNotNil(s2.submit(R.botMove(for: 1, in: s2.current, rng: &rng)))
        s2.attach(TurnAttachment(fileURL: file.appendingPathExtension("gone"), filename: "x.m4a"))
        XCTAssertTrue(try XCTUnwrap(s2.outgoingTurn(names: [], iconDrawer: { _, _ in })).attachments.isEmpty)
    }
    /// A whole match between two phones: EVERY round's turn (all 6, the last one included) carries that round's
    /// recording, attached the way the stage does it (before submitting), and only that one.
    @MainActor func testEveryRoundsTurnCarriesItsRecording() throws {
        let stores = [MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib5."),
                      MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib6.")]
        stores.forEach { $0.reset() }
        let phones = [SingItBackFakeTransport(id: "me"), SingItBackFakeTransport(id: "friend")]
        var rng = SeededRandom(raw: 12)
        var files: [URL] = []
        defer { files.forEach { try? FileManager.default.removeItem(at: $0) } }
        var url: URL?
        for step in 0..<R.steps {
            let seat = R.seatFor(step: step)
            let session = GameSession<R>.make(url.map { .open($0) } ?? .new(seed: MatchSeed(63)), descriptor: SingItBackGame.descriptor,
                                              transport: phones[seat], store: stores[seat])
            XCTAssertNil(session.problem, "step \(step)")
            let stage = SingItBackGame.makeStage()
            stage.attachHandler = { session.attach($0) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("sib-test-take-\(step).m4a")
            try Data([UInt8(step)]).write(to: file)
            files.append(file)
            let name = "Sing It Back - Round \(R.roundFor(step: step) + 1).m4a"
            stage.attachToTurn(file, filename: name)
            XCTAssertNotNil(session.submit(R.botMove(for: seat, in: session.current, rng: &rng)), "step \(step)")
            let turn = try XCTUnwrap(session.outgoingTurn(names: [], iconDrawer: { _, _ in }))
            XCTAssertEqual(turn.attachments, [TurnAttachment(fileURL: file, filename: name)], "step \(step)")
            phones[seat].deliver(turn)
            session.markDelivered()
            url = turn.url
        }
        XCTAssertEqual(phones[0].delivered.map { $0.attachments.map(\.filename) },
                       (1...3).map { ["Sing It Back - Round \($0).m4a"] })
        XCTAssertEqual(phones[1].delivered.map { $0.attachments.map(\.filename) },
                       (1...3).map { ["Sing It Back - Round \($0).m4a"] })
        XCTAssertTrue(phones[1].delivered.last?.isFinished ?? false)
    }

    /// Messages closed before Send: the turn is restored unsent on reopening, WITH its recording (kept with the
    /// pending turn); a vanished file is skipped.
    @MainActor func testUnsentTurnKeepsItsAttachment() throws {
        let mine = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib3.")
        let theirs = MatchStore(defaults: UserDefaults(suiteName: "gr-tests-sib")!, prefix: "sib4.")
        mine.reset(); theirs.reset()
        let me = SingItBackFakeTransport(id: "me"), friend = SingItBackFakeTransport(id: "friend")
        var rng = SeededRandom(raw: 8)
        let d = SingItBackGame.descriptor
        // R1: me, then the friend.
        let a = GameSession<R>.make(.new(seed: MatchSeed(62)), descriptor: d, transport: me, store: mine)
        XCTAssertNotNil(a.submit(R.botMove(for: 0, in: a.current, rng: &rng)))
        let t1 = try XCTUnwrap(a.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        a.markDelivered()
        let b = GameSession<R>.make(.open(t1.url), descriptor: d, transport: friend, store: theirs)
        XCTAssertNotNil(b.submit(R.botMove(for: 1, in: b.current, rng: &rng)))
        let t2 = try XCTUnwrap(b.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        b.markDelivered()
        // R2: I sing (the stage attaches before submitting), then close without sending.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sib-test-unsent.m4a")
        try Data([1, 2, 3]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let c = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: mine)
        XCTAssertNil(c.problem)
        c.attach(TurnAttachment(fileURL: file, filename: "Sing It Back - Round 2.m4a"))
        XCTAssertNotNil(c.submit(R.botMove(for: 0, in: c.current, rng: &rng)))
        // Reopened: the unsent turn is back, with the recording.
        let again = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: mine)
        XCTAssertNil(again.problem)
        XCTAssertTrue(again.hasUnsentMoves)
        let turn = try XCTUnwrap(again.outgoingTurn(names: [], iconDrawer: { _, _ in }))
        XCTAssertEqual(turn.attachments, [TurnAttachment(fileURL: file, filename: "Sing It Back - Round 2.m4a")])
        // The file is gone (tmp cleanup): the turn still goes, without it.
        try FileManager.default.removeItem(at: file)
        let late = GameSession<R>.make(.open(t2.url), descriptor: d, transport: me, store: mine)
        XCTAssertTrue(try XCTUnwrap(late.outgoingTurn(names: [], iconDrawer: { _, _ in })).attachments.isEmpty)
        XCTAssertEqual(late.current.step, 3)
    }

    // MARK: Recording file + anti-redo store

    /// The take is written as a small mono AAC .m4a that plays back (what goes to the chat).
    func testRecordingIsWrittenAsMonoAAC() throws {
        let rate = 48_000.0
        let x = (0..<Int(rate * 2)).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
        let url = SingItBackAudio.folder.appendingPathComponent("test-take.m4a")
        try SingItBackAudio.writeM4A(x, sampleRate: rate, to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let f = try AVAudioFile(forReading: url)
        XCTAssertEqual(f.fileFormat.channelCount, 1)
        XCTAssertEqual(f.fileFormat.settings[AVFormatIDKey] as? UInt32, kAudioFormatMPEG4AAC)
        XCTAssertEqual(Double(f.length) / f.fileFormat.sampleRate, 2, accuracy: 0.1)
        let bytes = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        print("SING-IT-BACK 2 s take:", bytes, "bytes")
        XCTAssertLessThan(bytes, 120_000)   // a few hundred KB at most for a whole take
        XCTAssertTrue(try AVAudioPlayer(contentsOf: url).duration > 1.9)
        // The in-memory WAV of the synth plays too.
        XCTAssertTrue(try AVAudioPlayer(data: SingItBackAudio.wav(x, sampleRate: rate)).duration > 1.9)
    }

    /// Every input rate a microphone may run at (8 kHz Bluetooth / headset ... 96 kHz) gives a playable take.
    func testRecordingWritesAtEveryMicRate() throws {
        for rate in [8000.0, 11025, 16000, 24000, 44100, 48000] {
            let x = (0..<Int(rate)).map { Float(0.3 * sin(2 * Double.pi * 220 * Double($0) / rate)) }
            let url = SingItBackAudio.folder.appendingPathComponent("test-rate-\(Int(rate)).m4a")
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertNoThrow(try SingItBackAudio.writeM4A(x, sampleRate: rate, to: url), "\(rate) Hz")
            XCTAssertEqual(try AVAudioPlayer(contentsOf: url).duration, 1, accuracy: 0.15, "\(rate) Hz")
        }
    }

    func testRoundStoreKeepsTheTakeAndClears() {
        let s = newState(71)
        let key = SingItBackRoundStore.key(s, 0)
        SingItBackRoundStore.clear(key)
        XCTAssertFalse(SingItBackRoundStore.started(key))
        SingItBackRoundStore.begin(key)
        XCTAssertTrue(SingItBackRoundStore.started(key))
        XCTAssertNil(SingItBackRoundStore.savedMove(key))
        var rng = SeededRandom(raw: 8)
        let m = R.botMove(for: 0, in: s, rng: &rng)
        SingItBackRoundStore.save(key, move: m)
        XCTAssertEqual(SingItBackRoundStore.savedMove(key), m)
        SingItBackRoundStore.clear(key)
        XCTAssertFalse(SingItBackRoundStore.started(key))
    }
}

@MainActor final class SingItBackFakeTransport: MatchTransport {
    let id: String
    var delivered: [OutgoingTurn] = []
    init(id: String) { self.id = id }
    var localPlayerID: String { id }
    var conversationKey: String { "c-sib" }
    var chatKey: String { "c-sib" }
    var remotePlayerIDs: [String] { [] }
    var openedMessageSenderID: String? { nil }
    var countsRecords: Bool { false }
    var sendTitle: String { "Send" }
    var localProfileCode: String { "" }
    func displayName(seat: Seat, playerID: String, isLocal: Bool) -> String { isLocal ? "You" : "Friend" }
    func deliver(_ turn: OutgoingTurn) { delivered.append(turn) }
    func closeGame() {}
    func startNewMatch(gameID: String) {}
}
