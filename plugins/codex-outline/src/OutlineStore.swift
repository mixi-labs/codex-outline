import AppKit
import ApplicationServices

// Only the serial work queue accesses the reader, element IDs and snapshots.
// A revision is opaque so a restarted server cannot match an old iframe cache.
final class OutlineStore {
    private enum Reason: String { case event, jump, resume, poll }
    private let monitor: EventMonitor
    private var reader: Transcript?
    private var pid: pid_t?
    private var ids = [AXUIElement: String]()
    private var sections = [Section]()
    private var selected: Int?
    private var question = ""
    // Cache the state, not translated prose. A language switch does not
    // require a new accessibility scan or a different revision.
    private enum Status: String { case inactive, permission, chooseQuestion, staleHeading, noHeadings }
    private var status: Status?
    private var revision = UUID().uuidString
    private var cached: Object = [:]
    private var lastScan: TimeInterval = 0
    private var lastRequest: TimeInterval = 0
    private let trace = ProcessInfo.processInfo.environment["OUTLINE_TRACE"] == "1"

    init(monitor: EventMonitor) {
        self.monitor = monitor
    }

    private func publish(_ newSections: [Section], question newQuestion: String = "", selected index: Int?, status newStatus: Status?) {
        guard cached.isEmpty || sections != newSections || question != newQuestion || selected != index || status != newStatus else { return }
        question = newQuestion
        sections = newSections
        selected = index
        status = newStatus
        revision = UUID().uuidString
        var next = [AXUIElement: String]()
        let rows: [Object] = sections.map { section in
            let id = ids[section.node] ?? UUID().uuidString
            next[section.node] = id
            return ["id": id, "title": section.title, "depth": section.depth]
        }
        ids = next
        cached = ["revision": revision, "changed": true, "items": rows, "question": question]
        if let status { cached["status"] = status.rawValue }
        if let selected { cached["selected"] = rows[selected]["id"] }
    }

    private func unavailable(_ reason: Status) {
        reader = nil
        pid = nil
        lastScan = 0
        publish([], selected: nil, status: reason)
    }

    func refreshFromEvent() {
        guard ProcessInfo.processInfo.systemUptime - lastRequest < 4 else { return }
        refresh(reason: .event)
    }

    func read(knownRevision: String? = nil, jump: String? = nil) -> Object {
        let now = ProcessInfo.processInfo.systemUptime
        let resumed = now - lastRequest >= 4
        lastRequest = now
        let reason: Reason = jump != nil ? .jump : (resumed ? .resume : .poll)
        refresh(reason: reason, jump: jump)
        if jump == nil && knownRevision == revision {
            return ["changed": false, "revision": revision]
        }
        return cached
    }

    private func refresh(reason: Reason, jump: String? = nil) {
        guard let host = NSWorkspace.shared.frontmostApplication, host.bundleIdentifier == "com.openai.codex" else {
            unavailable(.inactive)
            return
        }
        let process = host.processIdentifier
        if pid != process || reader == nil {
            guard AXIsProcessTrusted() else {
                unavailable(.permission)
                return
            }
            reader = Transcript(pid: process)
            pid = process
            ids.removeAll()
            lastScan = 0
        }
        let listening = reason == .event || DispatchQueue.main.sync { monitor.renew(for: process) }
        let now = ProcessInfo.processInfo.systemUptime
        // Visible panels renew once per second. Check the watchdog here so
        // hidden panels never trigger fallback scans. Without a tap use every poll.
        guard let reader else { return }
        if reason == .poll, listening, lastScan > 0, now - lastScan < 10,
           !reader.positionChanged() { return }
        lastScan = now
        if trace { fputs("scan \(reason.rawValue) t=\(now) listening=\(listening)\n", stderr) }
        let reading = reader.read()
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == process else {
            unavailable(.inactive)
            return
        }
        DispatchQueue.main.async { [monitor] in
            monitor.updateViewport(reading?.viewport ?? .zero, for: process)
        }
        guard let reading else {
            publish([], selected: nil, status: .chooseQuestion)
            return
        }
        let items = reading.sections
        if let jump {
            // Resolve only against a fresh scan. An old button may outlive a turn.
            guard let target = items.firstIndex(where: { ids[$0.node] == jump }), reader.jump(to: items[target]) else {
                publish(items, question: reading.question, selected: nil, status: .staleHeading)
                lastScan = 0
                return
            }
            publish(items, question: reading.question, selected: target, status: nil)
            DispatchQueue.main.async { [monitor] in monitor.afterJump() }
            return
        }
        publish(items, question: reading.question, selected: reading.selected, status: items.isEmpty ? .noHeadings : nil)
    }
}
