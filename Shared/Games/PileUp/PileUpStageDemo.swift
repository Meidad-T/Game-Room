#if DEBUG
import UIKit
import SpriteKit

/// Lab scenes for screenshots (`-pileUpDemo table|stack|hand|picker|dump|dumpfill|claim|win|nomove|nostack|bighand|
/// wild|wild8|theirs|deal` with `-labSeats N`): the stage shows a crafted state (built with `PileUpEngine.arranged`)
/// instead of the real one. Display only.
extension PileUpStage {
    private static func num(_ c: Int, _ v: Int, _ k: Int = 0) -> Int { v == 0 ? c * 27 : c * 27 + 2 * v - 1 + k }
    private static func skip(_ c: Int, _ k: Int = 0) -> Int { c * 27 + 19 + k }
    private static func rev(_ c: Int, _ k: Int = 0) -> Int { c * 27 + 21 + k }
    private static func plus2(_ c: Int, _ k: Int = 0) -> Int { c * 27 + 23 + k }
    private static func plus4(_ c: Int) -> Int { c * 27 + 25 }
    private static func plus6(_ c: Int) -> Int { c * 27 + 26 }

    func demoState(_ mode: String, seats: Int) -> PileUpState? {
        let n = max(2, min(8, seats))
        typealias D = PileUpStage
        var mine: [Int]
        var top = D.num(3, 8)
        var under: [Int] = [D.num(2, 4), D.rev(2), D.num(3, 2, 1)]
        var counts = [5, 1, 9, 3, 6, 2, 8]
        switch mode {
        case "hand":
            mine = [D.num(0, 1), D.num(0, 4), D.num(0, 9), D.skip(0), D.num(1, 2), D.num(1, 6), D.plus2(1), D.num(2, 0),
                    D.num(2, 3), D.num(2, 7), D.rev(2), D.num(3, 5), D.num(3, 8, 1), D.plus4(3), 108, 113]
            top = D.num(2, 6)
        case "dump", "dumpfill":
            mine = [D.num(3, 1), D.num(3, 6), D.skip(3), D.num(0, 2), D.num(1, 9), D.plus2(2)]
            top = 116
            under = [D.num(1, 3), D.num(2, 4), D.num(3, 2, 1)]
        case "nomove":
            // Top: Sky 8; nothing sky, no 8, no wild in my hand.
            mine = [D.num(0, 1), D.num(0, 4), D.skip(0), D.num(1, 2), D.num(1, 6), D.num(2, 3), D.num(2, 7)]
        case "nostack":
            mine = [D.num(0, 5), D.num(1, 7), D.skip(2), D.num(3, 3), D.plus2(0), D.rev(1)]
            top = D.plus4(1); under = [D.num(2, 4), D.num(1, 4), D.plus2(1)]
        case "bighand":
            mine = [D.num(0, 1), D.num(0, 3), D.num(0, 4), D.num(0, 7), D.num(0, 9), D.skip(0), D.plus2(0),
                    D.num(1, 0), D.num(1, 2), D.num(1, 5), D.num(1, 6), D.rev(1), D.plus4(1),
                    D.num(2, 1), D.num(2, 3), D.num(2, 6), D.num(2, 8), D.skip(2), D.plus6(2),
                    D.num(3, 2), D.num(3, 4), D.num(3, 5), D.num(3, 9), D.rev(3), 108, 113, 117]
            top = D.num(2, 5)
        case "wild", "wild8":
            mine = [D.num(0, 5), D.num(1, 7), D.skip(2), D.num(3, 3), D.plus2(0), D.num(0, 8), D.plus4(0)]
            top = mode == "wild" ? 108 : 112
            under = [D.num(2, 4), D.num(1, 4), D.plus2(1)]
        default:
            mine = [D.plus4(3), D.plus2(0), D.num(0, 5), D.num(1, 7), D.skip(2), D.num(3, 3), 108]
            if mode == "table" || mode == "stack" { top = D.plus4(1); under = [D.num(2, 4), D.num(1, 4), D.plus2(1)] }
            if mode == "picker" { mine = [D.num(0, 5), D.num(1, 7), 112, D.skip(2), D.num(3, 3), 108, 117] }
        }
        // Opponents' cards are hidden: any unused ids will do.
        var used = Set(mine + under + [top])
        var pool = (0..<PileUpCards.count).filter { !used.contains($0) }
        var hands = Array(repeating: [Int](), count: n)
        hands[0] = mine
        if mode == "win" { counts = [0, 4, 7, 2, 5, 3, 6]; hands[0] = Array(mine.prefix(3)) }
        if mode == "bighand" { counts = [12, 1, 9, 3, 15, 2, 7] }
        for s in 1..<n {
            let c = counts[(s - 1) % counts.count]
            hands[s] = Array(pool.prefix(c))
            pool.removeFirst(min(c, pool.count))
        }
        let turn = mode == "theirs" ? min(2, n - 1) : 0
        guard var st = PileUpEngine.arranged(seed: MatchSeed(7), hands: hands, top: top, turn: turn) else { return nil }
        st.draw.removeAll { under.contains($0) }
        st.discard = under + [top]
        if n > 2 { st.strikes[2] = 1 }
        if n > 3 { st.strikes[3] = 2 }
        switch mode {
        case "table", "stack", "nostack":
            st.color = 1
            st.stack = 12
            st.stackTop = 4
            st.stackCards = 3
        case "wild":
            st.color = 0
        case "wild8":
            st.color = 3
            st.stack = 8
            st.stackTop = 8
            st.stackCards = 1
        case "dump", "dumpfill":
            st.color = 3
            st.dump = PileUpDump(color: 3, count: 0, last: -1)
        case "claim":
            st.strikes[n - 1] = 1
            if claim == nil { claim = LiveClaimInfo(skipped: [n - 1], endsMatch: false) }
        case "win":
            st.winner = 1
            if n > 4 { st.removed[4] = true; st.hands[4] = [] }
        default: break
        }
        return st
    }

    func applyDemoExtras(_ mode: String, _ s: PileUpState) {
        if mode == "picker", picker == nil, isMyTurn(s) { openPicker(card: 112, cancellable: true, s: s) }
        if mode == "dumpfill", let top = s.discard.last, let node = pileNodes[top] {
            node.show(.dump(filled: nil))
        }
        if mode == "dumpfill", let top = s.discard.last, let node = pileNodes[top], node.body.childNode(withName: "demoFill") == nil {
            let fill = PileUpDumpFill(cardWidth: node.cardWidth, color: 3)
            fill.name = "demoFill"
            fill.zPosition = 1
            fill.setPose(progress: 0.56, phase: 1.3, shimmer: nil)
            node.body.addChild(fill)
        }
        guard !demoToastShown else { return }
        demoToastShown = true
        let other = name(min(1, s.seats - 1))
        switch mode {
        case "table", "stack": enqueueToast("\(other) took 6")
        case "claim": enqueueToast("\(name(s.seats - 1)) ran out of time — your turn")
        case "dump", "dumpfill": enqueueToast("Dump Sky")
        case "hand": enqueueToast("\(other) was skipped")
        default: break
        }
    }
}
#endif
