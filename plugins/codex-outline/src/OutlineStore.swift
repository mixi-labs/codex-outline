import AppKit
import ApplicationServices

protocol TranscriptReader: AnyObject {
    var windowIsOpen: Bool { get }
    func change() -> TranscriptChange
    func read() -> Reading?
    func jump(to section: Section) -> Bool
}
extension Transcript: TranscriptReader {}

// Only a completed snapshot reaches the panel. IDs belong to one rendered turn.
private struct Snapshot {
    enum Status: String { case inactive, permission, detecting, noHeadings }
    // Preserve only the turn identity during detection, never its navigation IDs.
    private let turn: (source: Reading.Source, id: String)?
    let reading: Reading?
    let status: Status?
    let revision = UUID().uuidString
    let ids: [String]
    let data: Object

    init(_ status: Status?, reading: Reading? = nil, previous: Snapshot? = nil) {
        self.status = status
        self.reading = reading
        if let reading {
            turn = previous?.turn?.source == reading.source ? previous?.turn : (reading.source, revision)
        } else {
            turn = status == .detecting ? previous?.turn : nil
        }
        let items = reading?.sections ?? []
        var reusable = [Section: String]()
        if let previous, let old = previous.reading, old.source == reading?.source,
           old.question == reading?.question {
            for (section, id) in zip(old.sections, previous.ids) { reusable[section] = id }
        }
        ids = items.map { reusable[$0] ?? UUID().uuidString }
        let rows: [Object] = zip(items, ids).map { section, id in
            ["id": id, "title": section.title, "depth": section.depth]
        }
        var result: Object = ["revision": revision, "changed": true, "items": rows,
                              "question": reading?.question ?? ""]
        if let status { result["status"] = status.rawValue }
        if reading != nil { result["turn"] = turn?.id }
        if let index = reading?.selected { result["selected"] = ids[index] }
        data = result
    }
}

// State and responses belong to the MCP queue. Only the AX queue touches the
// reader. No caller on the MCP queue ever waits for an AX operation.
final class OutlineStore {
    static let lease: TimeInterval = 4
    private let queue: DispatchQueue
    private let ax = DispatchQueue(label: "local.codexoutline.ax", qos: .userInitiated)
    private let monitor: EventMonitor
    private let foreground: () -> pid_t?
    private let makeReader: (pid_t) -> TranscriptReader?
    private var reader: TranscriptReader?
    private var snapshot = Snapshot(.detecting)
    private var pid: pid_t?
    private var generation = 0
    private var running = false
    private var pending = false
    private var listening = false
    private var lastRequest: TimeInterval = 0
    private var lastScan: TimeInterval = 0
    private var retryEmptyUntil: TimeInterval = 0
    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private let trace = ProcessInfo.processInfo.environment["OUTLINE_TRACE"] == "1"

    init(queue: DispatchQueue, monitor: EventMonitor, foreground: @escaping () -> pid_t? = {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == "com.openai.codex" else { return nil }
        return app.processIdentifier
    }, makeReader: @escaping (pid_t) -> TranscriptReader? = { AXIsProcessTrusted() ? Transcript(pid: $0) : nil }) {
        self.queue = queue
        self.monitor = monitor
        self.foreground = foreground
        self.makeReader = makeReader
    }

    private struct Jump {
        let source: Reading.Source
        let question: String
        let section: Section
        let reply: (Object) -> Void
    }
    // Keep ownership until completion, including while waiting behind a scan.
    private var jumpRequest: Jump?
    private static let stale: Object = ["changed": false, "status": "staleHeading"]

    private func finishJump(_ response: Object = ["changed": false]) {
        let request = jumpRequest
        jumpRequest = nil
        request?.reply(response)
    }

    func expire() {
        if now - lastRequest >= Self.lease { invalidate(nil) }
    }

    private func invalidate(_ process: pid_t?) {
        generation += 1
        pid = process
        pending = false
        finishJump()
        lastScan = 0
        if process != nil {
            reader = nil
            snapshot = Snapshot(.detecting, previous: snapshot)
            retryEmptyUntil = now + 3
        }
    }

    func refreshFromEvent(contextChanged: Bool = false) {
        guard now - lastRequest < Self.lease else { return }
        let process = foreground()
        if contextChanged || pid != process { invalidate(process) }
        schedule(force: true)
    }

    func read(knownRevision: String? = nil) -> Object {
        let process = foreground()
        let resumed = now - lastRequest >= Self.lease
        lastRequest = now
        // A new panel has no revision and must not inherit another panel's snapshot.
        let reset = process != pid || resumed || (knownRevision == nil && process != nil)
        if reset { invalidate(process) }
        if let process {
            DispatchQueue.main.async { [self] in
                let active = monitor.renew(for: process)
                queue.async { [self] in if pid == process { listening = active } }
            }
        }
        schedule(force: reset)
        if process == nil && snapshot.status != .inactive {
            // Never send a previous panel's contents to a new background panel.
            return knownRevision == nil ? Snapshot(.inactive).data : ["changed": false]
        }
        if knownRevision == snapshot.revision { return ["changed": false, "revision": snapshot.revision] }
        return snapshot.data
    }

    func jump(id: String, reply: @escaping (Object) -> Void) {
        guard pid != nil, foreground() == pid else {
            reply(["changed": false])
            return
        }
        guard now - lastRequest < Self.lease,
              let reading = snapshot.reading, let index = snapshot.ids.firstIndex(of: id),
              jumpRequest == nil else {
            reply(Self.stale)
            return
        }
        jumpRequest = Jump(source: reading.source, question: reading.question,
                           section: reading.sections[index], reply: reply)
        schedule(force: true)
    }

    private func schedule(force: Bool) {
        guard !running else { pending = pending || force; return }
        if pid == nil && reader == nil { return }
        let epoch = generation
        let process = pid
        let jump = jumpRequest
        let full = force || !listening || lastScan == 0 || now - lastScan >= 10 ||
            snapshot.status == .detecting || (snapshot.status == .noHeadings && now < retryEmptyUntil)
        running = true
        ax.async { [self, reader] in
            let start = now
            let result = autoreleasepool {
                scan(process, reader: reader, full: full, jump: jump, epoch: epoch)
            }
            queue.async { [self] in
                running = false
                expire()
                let valid = generation == epoch && foreground() == process
                if trace {
                    fputs("outline epoch=\(epoch) ms=\(Int((now-start)*1000)) valid=\(valid) result=\(result.label)\n", stderr)
                }
                if valid { accept(result, process: process) }
                if jump != nil && generation == epoch {
                    if valid, case .scanned(_, _, let stale) = result {
                        finishJump(stale ? Self.stale : snapshot.data)
                    } else { finishJump() }
                }
                if pending {
                    pending = false
                    schedule(force: true)
                }
            }
        }
    }

    private enum Result {
        case unchanged, moving
        case unavailable(Snapshot.Status)
        case scanned(TranscriptReader, Reading?, stale: Bool = false)
        var status: Snapshot.Status? {
            guard case .scanned(_, let reading, _) = self else { return nil }
            guard let reading else { return .detecting }
            return reading.sections.isEmpty ? .noHeadings : nil
        }
        var label: String {
            switch self {
            case .unchanged: return "unchanged"
            case .moving: return "moving"
            case .unavailable(let status): return status.rawValue
            case .scanned(_, _, let stale): return stale ? "staleHeading" : status?.rawValue ?? "ready"
            }
        }
    }

    private func scan(_ process: pid_t?, reader: TranscriptReader?, full: Bool, jump: Jump?, epoch: Int) -> Result {
        guard let process else { return reader?.windowIsOpen == true ? .unchanged : .unavailable(.inactive) }
        guard foreground() == process else { return .unchanged }
        guard let reader = reader ?? makeReader(process) else { return .unavailable(.permission) }
        if !full && reader.change() == .none { return .unchanged }
        guard var reading = reader.read() else { return .scanned(reader, nil) }
        // The host can replace the transcript while its children are being read.
        guard foreground() == process else { return .unchanged }
        switch reader.change() {
        case .replaced: return .scanned(reader, nil)
        case .moved: return .moving
        case .none, .content: break
        }
        if let jump {
            guard reading.source == jump.source, reading.question == jump.question,
                  let index = reading.sections.firstIndex(of: jump.section),
                  queue.sync(execute: { generation == epoch && now - lastRequest < Self.lease }),
                  foreground() == process, reader.jump(to: reading.sections[index]) else {
                return .scanned(reader, reading, stale: true)
            }
            reading.selected = index
            DispatchQueue.main.async { [monitor] in monitor.afterJump() }
        }
        return .scanned(reader, reading)
    }

    private func accept(_ result: Result, process: pid_t?) {
        switch result {
        case .unchanged: return
        case .moving: lastScan = 0
        case .unavailable(let status):
            reader = nil
            if snapshot.status != status { snapshot = Snapshot(status) }
        case .scanned(let current, let reading, _):
            reader = current
            let status = result.status
            lastScan = now
            if let process {
                DispatchQueue.main.async { [monitor] in
                    monitor.updateViewport(reading?.viewport ?? .zero, for: process)
                }
            }
            let old = snapshot.reading
            guard old?.source != reading?.source || old?.question != reading?.question ||
                  old?.sections != reading?.sections || old?.selected != reading?.selected ||
                  snapshot.status != status else { return }
            snapshot = Snapshot(status, reading: reading, previous: snapshot)
        }
    }
}
