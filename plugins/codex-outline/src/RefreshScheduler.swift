import Foundation

// Debounce on the main run loop. OutlineStore coalesces scans from all sources.
final class RefreshScheduler {
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var firstChange: TimeInterval?
    private var lastScrollScan: TimeInterval = 0
    private var active = false
    private let submit: () -> Void

    init(submit: @escaping () -> Void) {
        self.submit = submit
        timer.setEventHandler { [weak self] in self?.flush() }
        timer.activate()
    }

    func start() {
        active = true
    }

    func stop() {
        active = false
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
        submit()
    }
}
