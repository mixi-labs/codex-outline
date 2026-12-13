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

struct Section: Equatable {
    let title: String
    let depth: Int
    let node: AXUIElement
    static func == (lhs: Section, rhs: Section) -> Bool {
        lhs.depth == rhs.depth && lhs.title == rhs.title && CFEqual(lhs.node, rhs.node)
    }
}

struct Reading {
    let viewport: CGRect
    let textFrame: CGRect
    let question: String
    let sections: [Section]
    let selected: Int?
}

private enum Item {
    case questionLabel
    case question
    case answer
    case heading(Int)
    case ignored
}

private struct Turn {
    let start: AXUIElement
    var question: AXUIElement?
    var headings: [(AXUIElement, Int)] = []
}

final class Transcript {
    private let app: AXUIElement
    private var scroller: AXUIElement?
    private var cache = [AXUIElement: Item]()
    private var pinned: (node: AXUIElement, time: Date, position: CGFloat?)?
    private var lastSections = [Section]()
    private var markers: [(node: AXUIElement, top: CGFloat)] = []

    // Programmatic jumps can move a whole turn without a wheel or AX notification.
    // Check only its boundaries and the headings around the reading line.
    func positionChanged() -> Bool {
        for marker in markers {
            guard let frame = AX.frame(marker.node) else { return true }
            if abs(frame.minY - marker.top) > 1 { return true }
        }
        return false
    }

    init(pid: pid_t) {
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private func scrollArea(_ window: AXUIElement) -> AXUIElement? {
        if let area = scroller, let owner = AX.get(area, "AXWindow"),
           CFEqual(owner, window), let rect = AX.frame(area), rect.height > 20 {
            return area
        }
        guard let bounds = AX.frame(window) else { return nil }
        // Resolve the transcript from the host window, not a fixed AX tree path.
        for x in [0.52, 0.38, 0.68] {
            var hit: AXUIElement?
            AXUIElementCopyElementAtPosition(app, Float(bounds.minX + bounds.width * x), Float(bounds.midY), &hit)
            for _ in 0..<36 {
                guard let e = hit else { break }
                if AX.classes(e).contains("thread-scroll-container") { return e }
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
        guard fields[0] as? String == "AXHeading" else { return .ignored }
        if classes.contains("sr-only") {
            // User and assistant labels are visually hidden headings on desktop.
            let title = (AX.get(e, "AXTitle") as? String ?? "").lowercased()
            if title.contains("you said") || title.hasPrefix("你说") || title.hasPrefix("您说") { return .questionLabel }
            if title.contains("chatgpt") || title.contains("codex") || title.contains("assistant") { return .answer }
            return .ignored
        }
        return .heading((fields[2] as? NSNumber)?.intValue ?? 0)
    }

    private func collect(_ area: AXUIElement) -> ([Turn], CGRect)? {
        // Chromium flattens the Markdown blocks of mounted turns into a shared group.
        // Stay inside the transcript, skipping the composer, sidebar and code blocks.
        guard let content = AX.children(area).first else { return nil }
        var root = content
        for _ in 0..<7 {
            let children = AX.children(root)
            if children.count != 1 { break }
            if AX.get(children[0], "AXRole") as? String != "AXGroup" { break }
            root = children[0]
        }
        guard let textFrame = AX.frame(root) else { return nil }
        var turns = [Turn]()
        var nextCache = [AXUIElement: Item]()
        var previousWasQuestion = false
        func visit(_ parent: AXUIElement, depth: Int) {
            let children = AX.children(parent)
            for child in children {
                let type = cache[child] ?? classify(child)
                nextCache[child] = type
                switch type {
                case .questionLabel, .question:
                    if !previousWasQuestion {
                        turns.append(Turn(start: child))
                    }
                    if case .question = type { turns[turns.count - 1].question = child }
                    previousWasQuestion = true
                case .answer:
                    if turns.isEmpty { turns.append(Turn(start: child)) }
                    previousWasQuestion = false
                case .heading(let level):
                    if turns.isEmpty { turns.append(Turn(start: child)) }
                    turns[turns.count - 1].headings.append((child, level))
                    previousWasQuestion = false
                case .ignored:
                    if depth < 3 && children.count < 32 {
                        let classes = AX.classes(child)
                        if classes.contains("shrink-0") || classes.contains("flex-col") &&
                            !classes.contains(where: { $0.contains("code-block") }) {
                            visit(child, depth: depth + 1)
                        }
                    }
                }
            }
        }
        visit(root, depth: 0)
        cache = nextCache
        return (turns, textFrame)
    }

    // Only read the selected bubble. Inline formatting splits a paragraph into
    // multiple static text nodes. The hidden speaker label stays the scroll anchor.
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
        pinned = (section.node, Date(), nil)
        return true
    }

    func read() -> Reading? {
        guard let window = AX.get(app, "AXFocusedWindow"),
              let area = scrollArea(window as! AXUIElement),
              let viewport = AX.frame(area), viewport.height > 20,
              let (turns, textFrame) = collect(area), !turns.isEmpty else {
            scroller = nil
            lastSections = []
            markers.removeAll()
            cache.removeAll()
            return nil
        }
        scroller = area
        let readingLine = viewport.minY + min(165, viewport.height * 0.23)
        let positions = turns.map { AX.frame($0.start)?.minY ?? CGFloat.greatestFiniteMagnitude }
        let current = positions.lastIndex(where: { $0 <= readingLine }) ?? 0
        let turn = turns[current]
        markers = []
        for index in [current, current + 1] where turns.indices.contains(index) {
            if positions[index] != CGFloat.greatestFiniteMagnitude {
                markers.append((turns[index].start, positions[index]))
            }
        }
        var above: (AXUIElement, CGFloat)?
        var below: (AXUIElement, CGFloat)?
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
            if frame.minY <= readingLine {
                selected = sections.count
                above = (node, frame.minY)
            } else if below == nil {
                below = (node, frame.minY)
            }
            if let anchor = pinned, CFEqual(anchor.node, node), frame.height > 1 {
                if Date().timeIntervalSince(anchor.time) < 0.55 ||
                    abs((anchor.position ?? frame.minY) - frame.minY) <= 3 {
                    pinnedIndex = sections.count
                    pinned?.position = frame.minY
                }
            }
            sections.append(Section(title: title, depth: levels.count, node: node))
            levels.append(level)
        }
        if pinnedIndex == nil, let anchor = pinned, Date().timeIntervalSince(anchor.time) > 0.65 {
            pinned = nil
        }
        if let above { markers.append(above) }
        if let below { markers.append(below) }
        lastSections = sections
        return Reading(viewport: viewport, textFrame: textFrame, question: turn.question.map(questionText) ?? "",
                       sections: sections, selected: pinnedIndex ?? selected)
    }
}
