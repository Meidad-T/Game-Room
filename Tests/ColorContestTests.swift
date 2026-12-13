import XCTest
import UIKit
@testable import GameRoomLab

final class ColorContestTests: XCTestCase {
    typealias R = ColorContestRules

    private func mask(_ count: Int) -> String {
        R.encodeMask((0..<R.cellCount).map { $0 < count })
    }

    private func move(_ cells: Int, ms: Int = 10_000) -> R.Move {
        R.Move(m: mask(cells), l: R.encodeLuma(Array(repeating: 7, count: 256)), ms: ms)
    }

    private func newState(_ seed: UInt64 = 7) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    /// Plays `cells` in turn order (seat taken from the rules); asserts every move is legal.
    private func play(_ cells: [Int], from s: R.State? = nil) -> R.State {
        var state = s ?? newState()
        for c in cells {
            guard case .turn(let seat) = R.phase(of: state) else { XCTFail("match ended early"); return state }
            let m = move(c)
            XCTAssertEqual(R.validate(m, by: seat, in: state), .ok)
            state = R.apply(m, by: seat, to: state)
        }
        return state
    }

    func testTurnOrder() {
        var s = newState()
        var seats: [Seat] = []
        // 1-1 after two rounds so all 6 steps happen.
        for c in [500, 100, 600, 100, 300, 200] {
            guard case .turn(let seat) = R.phase(of: s) else { return XCTFail("ended early") }
            seats.append(seat)
            s = R.apply(move(c), by: seat, to: s)
        }
        XCTAssertEqual(seats, [0, 1, 1, 0, 0, 1])
        XCTAssertEqual(s.points, [2, 1])
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
    }

    func testColorsAreSeededAndDistinct() {
        for seed in 0..<50 as Range<UInt64> {
            let a = newState(seed), b = newState(seed)
            XCTAssertEqual(a, b)
            XCTAssertEqual(Set(a.rounds.map(\.color)).count, 3)
            XCTAssertTrue(a.rounds.allSatisfy { R.palette.indices.contains($0.color) })
        }
        XCTAssertGreaterThanOrEqual(R.palette.count, 20)
    }

    func testRoundScoringAndTies() {
        // R1: seat0 600 vs seat1 400 -> seat0 point.
        let s1 = play([600, 400])
        XCTAssertEqual(s1.points, [1, 0])
        XCTAssertEqual(s1.rounds[0].picks[0]?.cells, 600)
        // R1 tie -> nobody scores.
        let t = play([300, 300])
        XCTAssertEqual(t.points, [0, 0])
        XCTAssertEqual(R.phase(of: t), .turn(1))
    }

    func testEndsAfterRoundTwoWhenPointsDiffer() {
        // R1 seat0 wins, R2 tie -> 1-0 -> match over after 4 moves.
        let s = play([600, 400, 200, 200])
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        // R1 tie, R2 seat1 wins (R2 order: seat1 then seat0).
        let s2 = play([100, 100, 900, 50])
        XCTAssertEqual(R.phase(of: s2), .finished(.win(1)))
        XCTAssertEqual(s2.points, [0, 1])
    }

    func testTiebreakerAndDraw() {
        // 1-1 after R2 -> R3.
        let s = play([600, 400, 800, 100])   // R2: seat1 800 vs seat0 100 -> seat1
        XCTAssertEqual(s.points, [1, 1])
        XCTAssertEqual(R.phase(of: s), .turn(0))
        let won = play([10, 20], from: s)
        XCTAssertEqual(R.phase(of: won), .finished(.win(1)))
        // 0-0 after R2 -> R3; R3 tie -> draw.
        let z = play([5, 5, 7, 7])
        XCTAssertEqual(R.phase(of: z), .turn(0))
        let d = play([0, 0], from: z)
        XCTAssertEqual(R.phase(of: d), .finished(.draw))
        // Nothing more is legal.
        XCTAssertNotEqual(R.validate(move(1), by: 0, in: d), .ok)
        XCTAssertNotEqual(R.validate(move(1), by: 1, in: d), .ok)
    }

    func testValidateRejectsHostileMoves() {
        let s = newState()
        let good = move(100)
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
            var m2 = good; m2.l = b
            XCTAssertNotEqual(R.validate(m2, by: 0, in: s), .ok, "luma \(b.prefix(20))")
        }
        // Timeout move is legal; bounds are inclusive.
        XCTAssertEqual(R.validate(R.timeoutMove(), by: 0, in: s), .ok)
        var edge = good; edge.ms = 92_000
        XCTAssertEqual(R.validate(edge, by: 0, in: s), .ok)
        edge.ms = 0
        XCTAssertEqual(R.validate(edge, by: 0, in: s), .ok)
        // A corrupted state never traps.
        var broken = s; broken.step = Int.max
        XCTAssertNotEqual(R.validate(good, by: 0, in: broken), .ok)
        broken.step = Int.min
        XCTAssertNotEqual(R.validate(good, by: 0, in: broken), .ok)
        _ = R.scoreboard(of: broken)
    }

    func testMaskAndLumaRoundTrip() {
        var rng = SeededRandom(raw: 3)
        let bits = (0..<R.cellCount).map { _ in rng.chance(0.3) }
        let bytes = R.decodeMask(R.encodeMask(bits))!
        XCTAssertEqual(R.maskBits(bytes), bits)
        XCTAssertEqual(R.popcount(bytes), bits.filter { $0 }.count)
        let luma = (0..<256).map { _ in UInt8(rng.int(16)) }
        XCTAssertEqual(R.lumaValues(R.decodeLuma(R.encodeLuma(luma))!), luma)
        XCTAssertEqual(R.percent(1024), 100)
        XCTAssertEqual(R.percent(0), 0)
        XCTAssertEqual(R.percent(381), 37.2)
    }

    func testScoreboardNeverShowsPercentages() {
        var rng = SeededRandom(raw: 99)
        for k in 0..<30 {
            var s = newState(UInt64(k) &+ 1000)
            var n = 0
            while case .turn(let seat) = R.phase(of: s), n < 10 {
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
        for _ in 0..<60 {
            let m = R.botMove(for: 0, in: s, rng: &rng)
            let c = R.popcount(R.decodeMask(m.m)!)
            XCTAssertGreaterThanOrEqual(c, 40)
            XCTAssertLessThanOrEqual(c, 820)
            XCTAssertTrue((0...R.maxMillis).contains(m.ms))
        }
    }

    func testContractAndURLSize() throws {
        let game = try XCTUnwrap(GameCatalog.game(id: "color-contest"))
        let report = game.selfTest()
        print("COLORCONTEST-SELFTEST:", report)
        XCTAssertTrue(report.passed, "\(report)")
        XCTAssertLessThan(report.longestURL, 4500)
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
            // Monotonic.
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

    func testAnalyzerSanity() {
        for sw in R.palette {
            let a = ColorContestAnalyzer.analyze(solid(sw.hex), target: sw.hex, keepSquare: false)
            XCTAssertEqual(a.cells, 1024, sw.name)
            XCTAssertEqual(a.mask.count, 1024)
            XCTAssertEqual(a.luma.count, 256)
        }
        // Unrelated colors score ~0.
        XCTAssertEqual(score(solid(0x1F6FA8), "Sunset Orange"), 0)
        XCTAssertEqual(score(solid(0xF28C28), "Leaf Green"), 0)
        XCTAssertEqual(score(solid(0x111111), "Cloud White"), 0)
        // Half the frame (center-square crop of a portrait image split left/right).
        let half = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 200)).image { r in
            r.cgContext.setFillColor(UIColor(hex: 0x4E9A3A).cgColor)
            r.cgContext.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
            r.cgContext.setFillColor(UIColor(hex: 0x6B4A33).cgColor)
            r.cgContext.fill(CGRect(x: 100, y: 0, width: 100, height: 200))
        }
        XCTAssertEqual(score(half, "Leaf Green"), 50, accuracy: 0.5)
        // Luma: white is bright, black is dark.
        XCTAssertTrue(ColorContestAnalyzer.analyze(solid(0xFFFFFF), target: 0, keepSquare: false).luma.allSatisfy { $0 == 15 })
        XCTAssertTrue(ColorContestAnalyzer.analyze(solid(0x000000), target: 0, keepSquare: false).luma.allSatisfy { $0 == 0 })
    }

    func testAnalyzerOnGeneratedScenes() {
        let park = ColorContestAnalyzer.demoImage(0), sunset = ColorContestAnalyzer.demoImage(1)
        let brick = ColorContestAnalyzer.demoImage(2), beach = ColorContestAnalyzer.demoImage(3)
        let lavender = ColorContestAnalyzer.demoImage(4), coffee = ColorContestAnalyzer.demoImage(5)
        var table: [String] = []
        for (i, img) in [park, sunset, brick, beach, lavender, coffee].enumerated() {
            let row = R.palette.map { "\($0.name)=\(score(img, $0.name))" }.filter { !$0.hasSuffix("=0.0") }
            table.append("\(ColorContestAnalyzer.demoNames[i]): " + row.joined(separator: " "))
        }
        print("COLORCONTEST-SCENES:\n" + table.joined(separator: "\n"))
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
        XCTAssertEqual(R.validate(R.timeoutMove(), by: 0, in: s), .ok, "the 90 s time-out move is legal")
        var late = move(100); late.ms = R.roundSeconds * 1000 + 1500
        XCTAssertEqual(R.validate(late, by: 0, in: s), .ok, "a little grace after the clock")
    }
}
