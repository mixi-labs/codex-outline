import AppKit

typealias Object = [String: Any]

// Build with OutlineStore and Transcript only. Never observe the real desktop.
final class EventMonitor {
    func renew(for process: pid_t) -> Bool { true }
    func afterJump() {}
    func updateViewport(_ frame: CGRect, for process: pid_t) {}
}

private final class Fixture: TranscriptReader {
    let lock = NSLock()
    var foreground: pid_t? = 100
    var turn = 1
    var scans = 0
    var jumps = 0
    var blockNext = false
    var open = true
    var movement: TranscriptChange = .none
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)

    var windowIsOpen: Bool { lock.withLock { open } }
    func change() -> TranscriptChange { lock.withLock { movement } }
    func read() -> Reading? {
        let (number, blocked) = lock.withLock {
            scans += 1
            defer { blockNext = false }
            return (turn, blockNext)
        }
        if blocked {
            entered.signal()
            precondition(release.wait(timeout: .now() + 9) == .success)
        }
        // Deliberately reuse the same heading node and text across different turns.
        let window = AXUIElementCreateApplication(101)
        let source = Reading.Source(window: window, area: window,
                                    path: [window, AXUIElementCreateApplication(pid_t(200 + number))])
        let item = Section(title: "Summary", depth: 0, node: window)
        return Reading(source: source, viewport: .zero, question: "Repeated question", sections: [item], selected: 0)
    }
    func jump(to section: Section) -> Bool {
        lock.withLock { jumps += 1 }
        return true
    }
}

@main
struct StoreTests {
    static func main() {
        DispatchQueue.global().async { run(); exit(0) }
        dispatchMain()
    }

    static func run() {
        let fixture = Fixture()
        let queue = DispatchQueue(label: "test.rpc")
        let store = OutlineStore(queue: queue, monitor: EventMonitor(), foreground: {
            fixture.lock.withLock { fixture.foreground }
        }, makeReader: { _ in fixture })
        var revision: String?
        func poll() -> Object {
            let result = queue.sync { store.read(knownRevision: revision) }
            if let value = result["revision"] as? String { revision = value }
            return result
        }
        func eventually(_ match: (Object) -> Bool) -> Object {
            for _ in 0..<200 {
                let data = poll()
                if match(data) { return data }
                usleep(5000)
            }
            fatalError("Snapshot did not arrive")
        }
        func id(_ result: Object) -> String? { (result["items"] as? [Object])?.first?["id"] as? String }
        func jump(_ target: String) -> Object {
            let done = DispatchSemaphore(value: 0)
            var result = Object()
            queue.sync { store.jump(id: target) { result = $0; done.signal() } }
            precondition(done.wait(timeout: .now() + 2) == .success)
            if let value = result["revision"] as? String { revision = value }
            return result
        }

        let initial = eventually { id($0) != nil }
        let old = id(initial)!
        precondition(id(jump(old)) == old)
        fixture.lock.withLock { fixture.blockNext = true }
        queue.sync { store.refreshFromEvent() }
        precondition(fixture.entered.wait(timeout: .now() + 2) == .success)
        let count = fixture.lock.withLock { fixture.scans }
        // RPCs must complete while the AX scan is still blocked.
        for _ in 0..<1000 { precondition(poll()["changed"] as? Bool == false) }
        fixture.lock.withLock { fixture.turn = 2 }
        queue.sync {
            store.refreshFromEvent(contextChanged: true)
            for _ in 0..<1000 { store.refreshFromEvent() }
        }
        precondition(poll()["status"] as? String == "detecting")
        fixture.release.signal()
        let next = eventually { id($0) != nil }
        precondition(id(next) != old)
        precondition(fixture.lock.withLock { fixture.scans == count + 1 })
        let turn = next["turn"] as! String
        precondition(turn != initial["turn"] as? String)
        precondition(jump(old)["status"] as? String == "staleHeading")
        precondition(poll()["changed"] as? Bool == false)

        // The monitor's existing lease must end a queued RPC even with AX blocked.
        fixture.lock.withLock { fixture.blockNext = true }
        queue.sync { store.refreshFromEvent() }
        precondition(fixture.entered.wait(timeout: .now() + 2) == .success)
        let done = DispatchSemaphore(value: 0)
        var replies = 0
        queue.sync {
            store.jump(id: id(next)!) { data in
                precondition(data["changed"] as? Bool == false)
                replies += 1
                done.signal()
            }
        }
        Thread.sleep(forTimeInterval: OutlineStore.lease + 0.05)
        queue.sync { store.expire() }
        precondition(done.wait(timeout: .now() + 1) == .success)
        fixture.release.signal()
        let restored = eventually { id($0) != nil }
        precondition(restored["turn"] as? String == turn && id(restored) != id(next))
        precondition(queue.sync { replies } == 1)

        // A switch with no event must also be caught by the pre-jump scan.
        fixture.lock.withLock { fixture.turn = 3 }
        let stale = jump(id(restored)!)
        precondition(stale["status"] as? String == "staleHeading" && stale["revision"] == nil)
        precondition(fixture.lock.withLock { fixture.jumps == 1 })
        let fresh = poll()
        precondition(fresh["status"] == nil && id(fresh) != nil && fresh["turn"] as? String != turn)

        // A growing answer with stable anchors must still advance to the new turn.
        fixture.lock.withLock { fixture.turn = 4; fixture.movement = .content }
        queue.sync { store.refreshFromEvent() }
        let stable = eventually { id($0) != nil }
        precondition(stable["turn"] as? String != fresh["turn"] as? String)
        // Scrolling mid-scan must not clear the panel or move the page.
        fixture.lock.withLock { fixture.movement = .moved }
        let active = id(stable)!
        precondition(jump(active)["changed"] as? Bool == false)
        precondition(fixture.lock.withLock { fixture.jumps == 1 })
        fixture.lock.withLock { fixture.movement = .none; fixture.foreground = nil }
        precondition(jump(active)["changed"] as? Bool == false)
        precondition(poll()["changed"] as? Bool == false)
        precondition(queue.sync { store.read()["question"] as? String } == "")
        fixture.lock.withLock { fixture.open = false }
        _ = eventually { $0["status"] as? String == "inactive" }
        fixture.lock.withLock { fixture.open = true; fixture.foreground = 101 }
        let resumed = eventually { id($0) != nil }
        precondition(id(resumed) != id(next))
        print("Blocked scan, merged events, lease expiry, stale jumps, streaming and resume OK")
    }
}
