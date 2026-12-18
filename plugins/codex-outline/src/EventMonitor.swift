import AppKit
import ApplicationServices

// Bound to the main run loop. It never reads conversation text or performs
// synchronous accessibility calls from a scroll callback.
final class EventMonitor {
    private let scheduler: RefreshScheduler
    private var observer: AXObserver?
    private var tap: CFMachPort?
    private var wheelSource: CFRunLoopSource?
    private var pid: pid_t?
    private var viewport = CGRect.zero
    private let activityObserver: NSKeyValueObservation
    private let expiry = DispatchSource.makeTimerSource(queue: .main)

    private let contextChanged: () -> Void

    init(scheduler: RefreshScheduler, contextChanged: @escaping () -> Void, expired: @escaping () -> Void) {
        self.contextChanged = contextChanged
        self.scheduler = scheduler
        // Keep the workspace's foreground value current even when the first
        // read is in the background or the AX lease has expired.
        activityObserver = NSWorkspace.shared.observe(\.frontmostApplication) { _, _ in
            contextChanged()
        }
        expiry.setEventHandler { [weak self] in
            self?.stop()
            expired()
        }
        expiry.activate()
    }

    // A closed, hidden or disconnected panel stops renewing this lease.
    func renew(for process: pid_t) -> Bool {
        expiry.schedule(deadline: .now() + OutlineStore.lease)
        if pid != process {
            stop()
            pid = process
            scheduler.start()
            observeAccessibility(process)
            observeWheel()
        }
        return observer != nil && tap != nil
    }

    func afterJump() {
        scheduler.changed()
    }

    func updateViewport(_ frame: CGRect, for process: pid_t) {
        if pid == process { viewport = frame }
    }

    func stop() {
        scheduler.stop()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        if let wheelSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), wheelSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        observer = nil
        wheelSource = nil
        tap = nil
        pid = nil
        viewport = .zero
    }

    private func observeAccessibility(_ process: pid_t) {
        var handle: AXObserver?
        let result = AXObserverCreate(process, { _, _, name, context in
            guard let context else { return }
            let monitor = Unmanaged<EventMonitor>.fromOpaque(context).takeUnretainedValue()
            if name as String == "AXFocusedWindowChanged" { monitor.contextChanged() }
            else { monitor.scheduler.changed() }
        }, &handle)
        guard result == .success, let handle else { return }
        let app = AXUIElementCreateApplication(process)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let events = ["AXTitleChanged", "AXValueChanged", "AXLayoutChanged", "AXFocusedWindowChanged",
                      "AXSelectedChildrenChanged", "AXFocusedUIElementChanged", "AXWindowResized",
                      "AXWindowMoved", "AXUIElementDestroyed"]
        var registered = false
        for event in events {
            if AXObserverAddNotification(handle, app, event as CFString, context) == .success {
                registered = true
            }
        }
        guard registered else { return }
        observer = handle
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(handle), .commonModes)
    }

    private func observeWheel() {
        let mask = CGEventMask(1) << CGEventType.scrollWheel.rawValue
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                let monitor = Unmanaged<EventMonitor>.fromOpaque(context).takeUnretainedValue()
                monitor.handleWheel(type, event)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        tap = port
        wheelSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), wheelSource, .commonModes)
    }

    private func handleWheel(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard type == .scrollWheel, viewport.contains(event.location),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return }
        scheduler.changed(scrolling: true)
    }
}
