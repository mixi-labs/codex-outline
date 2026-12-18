import AppKit
import ApplicationServices

// All accessibility reads and actions run serially off the UI thread.
// No session files, clipboard contents or network services are needed.
enum AX {
    static func get(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }

    static func values(_ element: AXUIElement, _ names: [String]) -> [AnyObject] {
        var values: CFArray?
        AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values)
        return values as? [AnyObject] ?? []
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let raw = get(element, "AXFrame"), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var result = CGRect.zero
        return AXValueGetValue(raw as! AXValue, .cgRect, &result) ? result : nil
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        get(element, "AXChildren") as? [AXUIElement] ?? []
    }

    static func classes(_ element: AXUIElement) -> [String] {
        get(element, "AXDOMClassList") as? [String] ?? []
    }
}

struct Section: Hashable {
    let title: String
    let depth: Int
    let node: AXUIElement
}

// AX identities describe this rendering, not a persistent conversation ID.
struct Reading {
    struct Source: Equatable {
        let window: AXUIElement
        let area: AXUIElement
        // From the transcript content through layout groups to this turn's start.
        let path: [AXUIElement]
    }
    let source: Source
    let viewport: CGRect
    let question: String
    let sections: [Section]
    var selected: Int?
}

private enum Item {
    case questionLabel
    case question
    case answer
    case heading(Int)
    case container
    case group
    case ignored
}

private struct Turn {
    let start: AXUIElement
    let path: [AXUIElement]
    var question: AXUIElement?
    var headings: [(AXUIElement, Int)] = []
}

// Window coordinates are in points. AX can clamp several offscreen turns
// to the same top edge, so use document order to break ties.
enum TurnSelection {
    static func atBottom(_ contentBottom: CGFloat, _ visibleBottom: CGFloat) -> Bool {
        abs(contentBottom - visibleBottom) <= 2
    }

    static func reached(_ frame: CGRect, in viewport: CGRect) -> Bool {
        frame.minY <= viewport.midY
    }

    static func index(frames: [CGRect?], viewport: CGRect, contentBottom: CGFloat?) -> Int? {
        guard let first = frames.firstIndex(where: { $0 != nil }) else { return nil }
        // A short last turn may never reach the middle before scrolling stops.
        if let bottom = contentBottom, atBottom(bottom, viewport.maxY),
           let last = frames[frames.count - 1], last.height > 1,
           last.minY < viewport.maxY, last.maxY > viewport.minY {
            return frames.count - 1
        }
        return frames.lastIndex { frame in frame.map { reached($0, in: viewport) } ?? false } ?? first
    }
}

enum TranscriptChange { case none, content, moved, replaced }

final class Transcript {
    private let app: AXUIElement
    private var source: Reading.Source?
    private var viewportFrame: CGRect = .zero
    private var contentEdge: (node: AXUIElement, bottom: CGFloat)?
    private var footerEdge: (node: AXUIElement, top: CGFloat)?

    var windowIsOpen: Bool {
        guard let focusedWindow = source?.window else { return false }
        var role: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(focusedWindow, kAXRoleAttribute as CFString, &role)
        return result == .success || result == .cannotComplete
    }

    private var pinned: (node: AXUIElement, position: CGFloat?)?
    private var lastSections = [Section]()
    private var markers: [(node: AXUIElement, frame: CGRect)] = []

    // The focused window can be absent while the desktop restores its tabs.
    private func activeWindow() -> AXUIElement? {
        guard let window = AX.get(app, "AXFocusedWindow") ?? AX.get(app, "AXMainWindow"),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        return (window as! AXUIElement)
    }

    // A detached AX element may still report its old bounds. Check membership
    // along the selected turn's path, without walking unrelated subtrees.
    func change() -> TranscriptChange {
        guard let source, let current = activeWindow(), CFEqual(current, source.window),
              let area = scrollArea(current), CFEqual(area, source.area) else { return .replaced }
        let children = AX.children(area)
        var siblings = children
        for (index, node) in source.path.enumerated() {
            guard siblings.contains(node) else { return .replaced }
            if index + 1 < source.path.count { siblings = AX.children(node) }
        }
        if AX.frame(area) != viewportFrame { return .moved }
        if let edge = footerEdge, !children.contains(edge.node) || AX.frame(edge.node)?.minY != edge.top { return .moved }
        for marker in markers where AX.frame(marker.node) != marker.frame { return .moved }
        // Streaming growth triggers another read, but stable anchors still identify the turn.
        if let edge = contentEdge {
            guard let bottom = AX.frame(edge.node)?.maxY else { return .moved }
            if bottom != edge.bottom {
                // Entering or leaving the bottom can change the short-final-turn rule.
                let visibleBottom = footerEdge?.top ?? viewportFrame.maxY
                if TurnSelection.atBottom(bottom, visibleBottom) != TurnSelection.atBottom(edge.bottom, visibleBottom) {
                    return .moved
                }
                return .content
            }
        }
        return .none
    }

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private func scrollArea(_ window: AXUIElement) -> AXUIElement? {
        guard let bounds = AX.frame(window) else { return nil }
        // Resolve the transcript from the host window, not a fixed AX tree path.
        for x in [0.52, 0.38, 0.68, 0.25] {
            var hit: AXUIElement?
            AXUIElementCopyElementAtPosition(app, Float(bounds.minX + bounds.width * x), Float(bounds.midY), &hit)
            for _ in 0..<36 {
                guard let e = hit else { break }
                if AX.classes(e).contains("thread-scroll-container") {
                    if let owner = AX.get(e, "AXWindow"), CFEqual(owner, window) { return e }
                    break
                }
                guard let p = AX.get(e, "AXParent") else { break }
                hit = (p as! AXUIElement)
            }
        }
        // Fall back to a bounded scan when the middle is covered by a popover.
        var stack = [window]
        for _ in 0..<240 {
            guard let e = stack.popLast() else { break }
            let cls = AX.classes(e)
            if cls.contains("thread-scroll-container") { return e }
            if cls.contains("group/sidebar") { continue }
            let kids = AX.children(e)
            if kids.count <= 24 { stack.append(contentsOf: kids) }
        }
        return nil
    }

    private func classify(_ e: AXUIElement) -> Item {
        let fields = AX.values(e, ["AXRole", "AXDOMClassList", "AXDisclosureLevel"])
        guard fields.count == 3 else { return .ignored }
        let classes = fields[1] as? [String] ?? []
        if classes.contains("bg-user-message") || classes.contains("text-user-message") { return .question }
        let role = fields[0] as? String
        if role == "AXGroup" {
            if classes.contains(where: { $0.contains("code-block") || $0.hasPrefix("footer-") }) { return .ignored }
            return classes.contains("shrink-0") || classes.contains("flex-col") ? .container : .group
        }
        guard role == "AXHeading" else { return .ignored }
        if classes.contains("sr-only") {
            // User and assistant labels are visually hidden headings on desktop.
            let title = (AX.get(e, "AXTitle") as? String ?? "").lowercased()
            if title.contains("you said") || title.hasPrefix("你说") || title.hasPrefix("您说") { return .questionLabel }
            if title.contains("chatgpt") || title.contains("codex") || title.contains("assistant") { return .answer }
            return .ignored
        }
        return .heading((fields[2] as? NSNumber)?.intValue ?? 0)
    }

    private func collect(_ content: AXUIElement) -> [Turn] {
        // Restored threads may wrap turns in groups or prepend a spacer.
        // Follow layout groups even in long lists, without entering the composer.
        var turns = [Turn]()
        // Streaming can change an element's role. Reuse classifications only within this scan.
        var cache = [AXUIElement: Item]()
        var previousWasQuestion = false
        var extraGroups = 0
        var path = [AXUIElement]()
        func visit(_ parent: AXUIElement, depth: Int) {
            path.append(parent)
            defer { path.removeLast() }
            let children = AX.children(parent)
            for child in children {
                let type = cache[child] ?? classify(child)
                cache[child] = type
                switch type {
                case .questionLabel, .question:
                    if !previousWasQuestion {
                        turns.append(Turn(start: child, path: path + [child]))
                    }
                    if case .question = type { turns[turns.count - 1].question = child }
                    previousWasQuestion = true
                case .answer:
                    if turns.isEmpty { turns.append(Turn(start: child, path: path + [child])) }
                    previousWasQuestion = false
                case .heading(let level):
                    if turns.isEmpty { turns.append(Turn(start: child, path: path + [child])) }
                    turns[turns.count - 1].headings.append((child, level))
                    previousWasQuestion = false
                case .container:
                    if depth < 10 { visit(child, depth: depth + 1) }
                case .group:
                    if depth < 10 && (children.count == 1 || extraGroups > 0) {
                        if children.count > 1 { extraGroups -= 1 }
                        visit(child, depth: depth + 1)
                    }
                case .ignored:
                    break
                }
            }
        }
        visit(content, depth: 0)
        if turns.isEmpty {
            // Some startup layouts have no CSS class metadata yet.
            extraGroups = 160
            visit(content, depth: 0)
        }
        return turns
    }

    // Read only the selected bubble. Inline formatting may split a paragraph.
    private func questionText(_ bubble: AXUIElement) -> String {
        var text = ""
        var remaining = 512
        var truncated = false
        func append(_ node: AXUIElement) {
            guard remaining > 0 else { truncated = true; return }
            remaining -= 1
            let fields = AX.values(node, ["AXRole", "AXValue", "AXDOMClassList", "AXChildren"])
            guard fields.count == 4, let role = fields[0] as? String else { return }
            let classes = fields[2] as? [String] ?? []
            if role == "AXButton" || role == "AXImage" || classes.contains("sr-only") { return }
            if role == "AXStaticText" {
                text += fields[1] as? String ?? ""
                return
            }
            for child in fields[3] as? [AXUIElement] ?? [] {
                append(child)
                if truncated { break }
            }
            if role == "AXParagraph" || role == "AXListItem" || classes.contains(where: { $0.hasPrefix("Paragraph-") }) {
                if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
            }
        }
        append(bubble)
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return truncated && !result.isEmpty ? result + "…" : result
    }

    func jump(to section: Section) -> Bool {
        guard lastSections.contains(section),
              AXUIElementPerformAction(section.node, "AXScrollToVisible" as CFString) == .success else {
            return false
        }
        pinned = (section.node, nil)
        return true
    }

    private func reset() -> Reading? {
        source = nil
        contentEdge = nil
        footerEdge = nil
        pinned = nil
        lastSections = []
        markers.removeAll()
        return nil
    }

    func read() -> Reading? {
        guard let window = activeWindow(),
              let area = scrollArea(window),
              let viewport = AX.frame(area), viewport.height > 20 else { return reset() }
        let children = AX.children(area)
        let contentNode = children.first { AX.classes($0).contains { $0.hasPrefix("transcriptContent-") } }
        guard let content = contentNode ?? children.first(where: { child in
            let classes = AX.classes(child)
            return !classes.contains("sticky") && !classes.contains(where: { $0.hasPrefix("footer-") })
        }) else { return reset() }
        let turns = collect(content)
        guard !turns.isEmpty else { return reset() }

        // The scroll area includes the fixed composer. Only the unobscured
        // transcript counts when choosing a turn or observing the wheel.
        var visible = viewport
        footerEdge = nil
        if let footer = children.last(where: { AX.classes($0).contains { $0.hasPrefix("footer-") } }),
           let frame = AX.frame(footer), frame.minY > viewport.minY + 20, frame.minY < viewport.maxY {
            visible.size.height = frame.minY - viewport.minY
            footerEdge = (footer, frame.minY)
        }
        contentEdge = AX.frame(content).map { (content, $0.maxY) }
        let anchors = turns.map { turn -> (node: AXUIElement, frame: CGRect?) in
            if let bubble = turn.question, let frame = AX.frame(bubble) { return (bubble, frame) }
            if let frame = AX.frame(turn.start) { return (turn.start, frame) }
            // A restored answer can be mounted before its question has bounds.
            for (heading, _) in turn.headings {
                if let frame = AX.frame(heading) { return (heading, frame) }
            }
            return (turn.start, nil)
        }
        let frames = anchors.map { $0.frame }
        guard let current = TurnSelection.index(frames: frames, viewport: visible,
                                               contentBottom: contentEdge?.bottom) else { return reset() }
        let turn = turns[current]
        let origin = Reading.Source(window: window, area: area, path: turn.path)
        if source != origin { pinned = nil }
        source = origin
        viewportFrame = viewport
        markers = []
        for index in [current, current + 1] where turns.indices.contains(index) {
            if let frame = frames[index] { markers.append((anchors[index].node, frame)) }
        }
        var above: (AXUIElement, CGRect)?
        var below: (AXUIElement, CGRect)?
        var levels = [Int]()
        var sections = [Section]()
        var selected: Int?
        var pinnedIndex: Int?
        for (node, level) in turn.headings {
            guard let raw = AX.get(node, "AXTitle") as? String,
                  let frame = AX.frame(node) else { continue }
            let title = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            if title.isEmpty { continue }
            // Normalize skipped Markdown levels, e.g. H1 → H3 is one visual indent.
            while let parent = levels.last, parent >= level { levels.removeLast() }
            if TurnSelection.reached(frame, in: visible) {
                selected = sections.count
                above = (node, frame)
            } else if below == nil {
                below = (node, frame)
            }
            // A click can intentionally select a heading below the midpoint.
            // Compare with a fixed position so slow manual scrolling releases it.
            if let anchor = pinned, CFEqual(anchor.node, node), frame.height > 1,
               frame.maxY > visible.minY, frame.minY < visible.maxY,
               abs((anchor.position ?? frame.minY) - frame.minY) <= 3 {
                pinnedIndex = sections.count
                if anchor.position == nil { pinned?.position = frame.minY }
                markers.append((node, frame))
            }
            sections.append(Section(title: title, depth: levels.count, node: node))
            levels.append(level)
        }
        if pinnedIndex == nil {
            pinned = nil
        }
        if let above { markers.append(above) }
        if let below { markers.append(below) }
        lastSections = sections
        return Reading(source: origin, viewport: visible, question: turn.question.map(questionText) ?? "",
                       sections: sections, selected: pinnedIndex ?? selected)
    }
}
