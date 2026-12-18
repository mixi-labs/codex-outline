import Foundation

@main
struct TurnSelectionTests {
    static func main() {
        // Screen coordinates after excluding the composer.
        let visible = CGRect(x: 261, y: 71, width: 1034, height: 865)
        func bubble(_ y: CGFloat, _ height: CGFloat = 46) -> CGRect {
            CGRect(x: 600, y: y, width: 200, height: height)
        }
        func selected(_ frames: [CGRect?], bottom: CGFloat? = nil) -> Int? {
            TurnSelection.index(frames: frames, viewport: visible, contentBottom: bottom)
        }
        let clipped = bubble(71, 1)
        precondition(selected([]) == nil)
        precondition(selected([nil, nil]) == nil)
        precondition(selected([nil, bubble(540)]) == 1)
        precondition(selected([clipped, clipped, bubble(526)], bottom: 1050) == 1)
        precondition(selected([clipped, clipped, bubble(451)], bottom: 1050) == 2)
        precondition(selected([clipped, bubble(visible.midY)]) == 1)
        precondition(selected([clipped, bubble(visible.midY + 1)]) == 0)
        // A short last answer can be fully visible below the midpoint.
        precondition(selected([clipped, clipped, bubble(526)], bottom: 936) == 2)
        precondition(selected([clipped, bubble(936, 1)], bottom: 936) == 0)
        precondition(selected([clipped, bubble(950)], bottom: 936) == 0)
        precondition(selected([clipped, nil, bubble(300), bubble(740)]) == 2)
        // At 2x scale the reported 1.2 heading starts around 256 pt, below
        // the former 236 pt threshold but above the reading area's midpoint.
        let headings = [clipped, bubble(256), bubble(720)]
        precondition(headings.lastIndex { TurnSelection.reached($0, in: visible) } == 1)
        precondition(TurnSelection.reached(bubble(visible.midY), in: visible))
        precondition(!TurnSelection.reached(bubble(visible.midY + 1), in: visible))
        print("Turn and heading midpoints, clipped bounds, missing frames and short final turns OK")
    }
}
