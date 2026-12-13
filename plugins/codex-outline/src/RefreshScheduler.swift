import Foundation

// All event sources run on the main run loop. Keep at most one scan queued
// behind a slow AX request and one trailing refresh for the final position.
final class RefreshScheduler {
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var firstChange: TimeInterval?
    private var lastScrollScan: TimeInterval = 0
    private var outstanding = false
    private var pending = false
    private var active = false
    private let submit: (@escaping () -> Void) -> Void

    init(submit: @escaping (@escaping () -> Void) -> Void) {
        self.submit = submit
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.activate()
    }

    func start() {
        active = true
    }

    func stop() {
        active = false
        pending = false
        firstChange = nil
        timer.schedule(deadline: .distantFuture)
    }

    func changed(scrolling: Bool = false) {
        guard active else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if scrolling && now - lastScrollScan >= 0.15 {
            lastScrollScan = now
            flush()
        }
        // Even a continuous stream of layout changes must eventually be read.
        let first = firstChange ?? now
        firstChange = first
        let delay = min(scrolling ? 0.25 : 0.16, max(0, first + 0.65 - now))
        timer.schedule(deadline: .now() + delay, leeway: .milliseconds(15))
    }

    private func flush() {
        guard active else { return }
        firstChange = nil
        if outstanding {
            pending = true
            return
        }
        outstanding = true
        submit { [weak self] in
            guard let self else { return }
            self.outstanding = false
            if self.pending {
                self.pending = false
                self.flush()
            }
        }
    }
}
