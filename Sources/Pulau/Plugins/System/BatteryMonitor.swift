import Foundation
import IOKit.ps

/// Reads the internal battery from IOKit and forwards threshold crossings.
/// Portions adapted from DynamicNotch's PowerService (GPL-3.0); see
/// THIRD_PARTY_NOTICES.md.
final class BatteryMonitor: @unchecked Sendable {
    private final class CallbackContext: @unchecked Sendable {
        private let lock = NSLock()
        private weak var monitor: BatteryMonitor?

        init(_ monitor: BatteryMonitor) {
            self.monitor = monitor
        }

        func invalidate() {
            lock.withLock { monitor = nil }
        }

        func notify() {
            let monitor = lock.withLock { self.monitor }
            guard let monitor else { return }
            DispatchQueue.main.async { [weak monitor] in
                monitor?.readAndEmit()
            }
        }
    }

    private let lock = NSLock()
    private var runLoopSource: CFRunLoopSource?
    private var callbackContext: CallbackContext?
    private var tracker = BatteryAlertTracker()
    private var hasSnapshot = false
    private var isStarted = false
    private var _onAlert: (@Sendable (BatteryAlert) -> Void)?

    var onAlert: (@Sendable (BatteryAlert) -> Void)? {
        get { lock.withLock { _onAlert } }
        set { lock.withLock { _onAlert = newValue } }
    }

    deinit {
        let (source, contextBox) = lock.withLock { () -> (CFRunLoopSource?, CallbackContext?) in
            let current = (runLoopSource, callbackContext)
            isStarted = false
            runLoopSource = nil
            callbackContext = nil
            return current
        }
        Self.tearDown(source: source, contextBox: contextBox)
    }

    func start() {
        let shouldReadBaseline = lock.withLock { () -> Bool in
            guard !isStarted else { return false }
            isStarted = true
            let contextBox = CallbackContext(self)
            let callback: IOPowerSourceCallbackType = { context in
                guard let context else { return }
                let box = Unmanaged<CallbackContext>.fromOpaque(context).takeUnretainedValue()
                box.notify()
            }
            let context = Unmanaged.passUnretained(contextBox).toOpaque()
            if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
                CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
                runLoopSource = source
                callbackContext = contextBox
            }
            return true
        }
        if shouldReadBaseline {
            readAndEmit(establishBaseline: true)
        }
    }

    func stop() {
        let (source, contextBox) = lock.withLock { () -> (CFRunLoopSource?, CallbackContext?) in
            guard isStarted || runLoopSource != nil || callbackContext != nil else {
                return (nil, nil)
            }
            isStarted = false
            let current = (runLoopSource, callbackContext)
            runLoopSource = nil
            callbackContext = nil
            return current
        }
        Self.tearDown(source: source, contextBox: contextBox)
    }

    private static func tearDown(source: CFRunLoopSource?, contextBox: CallbackContext?) {
        contextBox?.invalidate()
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        if let contextBox, !Thread.isMainThread {
            // Keep the context box alive until any in-flight main-runloop IOKit
            // callback has finished dereferencing its raw pointer.
            DispatchQueue.main.async {
                _ = contextBox
            }
        }
    }

    /// Reads the first internal battery snapshot, if the Mac has one.
    static func currentSnapshot() -> BatterySnapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let transport = description[kIOPSTransportTypeKey as String] as? String
            guard transport == kIOPSInternalType else { continue }
            let present = description[kIOPSIsPresentKey as String] as? Bool ?? true
            let current = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
            let maximum = description[kIOPSMaxCapacityKey as String] as? Int ?? 0
            let percentage = maximum > 0
                ? Int((Double(current) / Double(maximum) * 100).rounded())
                : 0
            let state = description[kIOPSPowerSourceStateKey as String] as? String
            let isPluggedIn = state == kIOPSACPowerValue
            let isCharging = description[kIOPSIsChargingKey as String] as? Bool ?? false
            return BatterySnapshot(
                percentage: min(100, max(0, percentage)),
                isCharging: isCharging,
                isPluggedIn: isPluggedIn,
                isPresent: present
            )
        }
        return BatterySnapshot(percentage: 0, isCharging: false, isPluggedIn: false, isPresent: false)
    }

    private func readAndEmit(establishBaseline: Bool = false) {
        guard let snapshot = Self.currentSnapshot(), snapshot.isPresent else { return }
        let emission: (BatteryAlert, (@Sendable (BatteryAlert) -> Void)?)? = lock.withLock {
            guard isStarted else { return nil }
            if establishBaseline && !hasSnapshot {
                hasSnapshot = true
                tracker = BatteryAlertTracker(initial: snapshot)
                return nil
            }
            hasSnapshot = true
            guard let alert = tracker.update(snapshot) else { return nil }
            return (alert, _onAlert)
        }
        if let (alert, handler) = emission {
            handler?(alert)
        }
    }
}
