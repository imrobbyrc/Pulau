import Foundation
import IOKit.ps

/// Reads the internal battery from IOKit and forwards threshold crossings.
/// Portions adapted from DynamicNotch's PowerService (GPL-3.0); see
/// THIRD_PARTY_NOTICES.md.
final class BatteryMonitor: @unchecked Sendable {
    private var runLoopSource: CFRunLoopSource?
    private var tracker = BatteryAlertTracker()
    private var hasSnapshot = false
    private var isStarted = false
    var onAlert: (@Sendable (BatteryAlert) -> Void)?

    deinit {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async {
                monitor.readAndEmit()
            }
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
        readAndEmit(establishBaseline: true)
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        runLoopSource = nil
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
        if establishBaseline && !hasSnapshot {
            hasSnapshot = true
            tracker = BatteryAlertTracker(initial: snapshot)
            return
        }
        hasSnapshot = true
        if let alert = tracker.update(snapshot) {
            onAlert?(alert)
        }
    }
}
