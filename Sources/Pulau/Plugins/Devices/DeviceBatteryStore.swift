import AppKit
import Foundation
import IOKit.ps
import SystemConfiguration

/// One battery-powered device seen on this Mac (AirPods, iPhone, mouse…).
struct DeviceBattery: Identifiable, Equatable, Sendable {
    enum Kind: String, Sendable {
        case mac
        case headphones
        case phone
        case tablet
        case mouse
        case keyboard
        case trackpad
        case other

        var symbolName: String {
            switch self {
            case .mac: "laptopcomputer"
            case .headphones: "airpods"
            case .phone: "iphone"
            case .tablet: "ipad"
            case .mouse: "computermouse"
            case .keyboard: "keyboard"
            case .trackpad: "rhombus"
            case .other: "batteries.100"
            }
        }
    }

    let id: String
    let name: String
    /// 0...100, or nil when the system does not report a level.
    let percent: Int?
    let isCharging: Bool?
    let isPluggedIn: Bool?
    let kind: Kind

    init(
        id: String,
        name: String,
        percent: Int?,
        isCharging: Bool? = nil,
        isPluggedIn: Bool? = nil,
        kind: Kind
    ) {
        self.id = id
        self.name = name
        self.percent = percent
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.kind = kind
    }
}

/// Pure parsers for the two system sources of peripheral battery state:
/// `system_profiler SPBluetoothDataType -json` (Bluetooth devices) and
/// `ioreg -a -r -c AppleDeviceManagement` (USB/Wi-Fi synced iPhone/iPad).
/// Both are undocumented output shapes; parsing fails open per device so one
/// malformed entry never hides the rest.
enum DeviceBatteryParser {
    // MARK: - Bluetooth (system_profiler JSON)

    static func parseBluetooth(_ data: Data) -> [DeviceBattery] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        var devices: [DeviceBattery] = []
        var seenIDs = Set<String>()
        for section in sections {
            for case let entry as [String: Any] in section["device_connected"] as? [[String: Any]] ?? [] {
                for (name, value) in entry {
                    guard let properties = value as? [String: Any] else { continue }
                    guard let device = device(
                        name: name,
                        properties: properties,
                        fallbackID: nil
                    ) else { continue }
                    if seenIDs.insert(device.id).inserted {
                        devices.append(device)
                    }
                }
            }
        }
        return devices
    }

    private static func device(
        name: String,
        properties: [String: Any],
        fallbackID: String?
    ) -> DeviceBattery? {
        let minorType = string(properties["device_minorType"])
        let kind = classify(name: name, minorType: minorType)
        let percent = overallBatteryPercent(in: properties)
        let isCharging = properties.first(where: { $0.key.lowercased().contains("charging") })
            .flatMap { isTruthy($0.value) }
        let id = string(properties["device_address"]) ?? fallbackID ?? name
        guard percent != nil || kind != .other || !name.isEmpty else { return nil }
        return DeviceBattery(
            id: id,
            name: name,
            percent: percent,
            isCharging: isCharging,
            kind: kind
        )
    }

    /// Battery levels for multi-cell devices (AirPods) appear as separate
    /// `device_batteryLevelLeft/Right/Case` keys. The displayed value follows
    /// the weakest working cell — the case is only a fallback so a case-only
    /// reading still shows something.
    private static func overallBatteryPercent(in properties: [String: Any]) -> Int? {
        var workingCellPercents: [Int] = []
        var casePercent: Int?
        for (key, value) in properties {
            guard key.hasPrefix("device_batteryLevel"), let percent = parsePercent(value) else { continue }
            if key.lowercased().contains("case") {
                casePercent = percent
            } else {
                workingCellPercents.append(percent)
            }
        }
        if let minimum = workingCellPercents.min() { return minimum }
        return casePercent
    }

    private static func parsePercent(_ value: Any) -> Int? {
        guard let text = string(value) else { return nil }
        let digits = text.filter(\.isNumber)
        guard let percent = Int(digits), (0...100).contains(percent) else { return nil }
        return percent
    }

    private static func isTruthy(_ value: Any) -> Bool? {
        if let bool = value as? Bool { return bool }
        guard let text = string(value)?.lowercased() else { return nil }
        if text.contains("yes") || text == "1" || text.contains("true") { return true }
        if text.contains("no") || text == "0" || text.contains("false") { return false }
        return nil
    }

    private static func string(_ value: Any) -> String? {
        switch value {
        case let text as String: return text
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }

    static func classify(name: String, minorType: String?) -> DeviceBattery.Kind {
        let minor = (minorType ?? "").lowercased()
        if minor.contains("headphone") || minor.contains("headset") || minor.contains("earphone") { return .headphones }
        if minor.contains("mouse") { return .mouse }
        if minor.contains("keyboard") { return .keyboard }
        if minor.contains("trackpad") { return .trackpad }
        if minor.contains("iphone") || minor.contains("smartphone") { return .phone }
        if minor.contains("ipad") || minor.contains("tablet") { return .tablet }

        let lowercased = name.lowercased()
        if lowercased.contains("airpods") || lowercased.contains("beats")
            || lowercased.contains("headph") || lowercased.contains("earbud") || lowercased.contains("earphone") {
            return .headphones
        }
        if lowercased.contains("iphone") { return .phone }
        if lowercased.contains("ipad") { return .tablet }
        if lowercased.contains("mouse") { return .mouse }
        if lowercased.contains("trackpad") { return .trackpad }
        if lowercased.contains("keyboard") { return .keyboard }
        return .other
    }

    // MARK: - iPhone / iPad (ioreg AppleDeviceManagement plist)

    /// `ioreg -a` may emit one XML plist per registry entry; every chunk that
    /// parses contributes its entries. Unknown shapes fail open.
    static func parseAppleDeviceManagement(_ data: Data) -> [DeviceBattery] {
        var entries: [[String: Any]] = []
        for chunk in plistChunks(in: data) {
            guard let object = try? PropertyListSerialization.propertyList(
                from: chunk, options: [], format: nil
            ) else { continue }
            collectEntries(from: object, into: &entries)
        }
        var devices: [DeviceBattery] = []
        var seenIDs = Set<String>()
        for entry in entries {
            guard let percentNumber = entry["BatteryPercent"] as? NSNumber else { continue }
            let percent = percentNumber.intValue
            guard (0...100).contains(percent) else { continue }
            let name = string(entry["DeviceName"])
                ?? string(entry["USB Product Name"])
                ?? string(entry["IORegistryEntryName"])
                ?? "iPhone"
            let isCharging = (entry["BatteryIsCharging"] as? NSNumber)?.boolValue
            let kind = classify(name: name, minorType: nil)
            let id = string(entry["SerialNumber"]) ?? name
            guard seenIDs.insert(id).inserted else { continue }
            devices.append(DeviceBattery(
                id: id,
                name: name,
                percent: percent,
                isCharging: isCharging,
                kind: kind
            ))
        }
        return devices
    }

    /// Splits concatenated plist documents on their `</plist>` terminator so
    /// each can be parsed independently.
    static func plistChunks(in data: Data) -> [Data] {
        guard !data.isEmpty else { return [] }
        let terminator = Data("</plist>".utf8)
        var chunks: [Data] = []
        var lower = data.startIndex
        while let found = data.range(of: terminator, options: [], in: lower..<data.endIndex) {
            chunks.append(data[lower..<found.upperBound])
            lower = found.upperBound
        }
        if chunks.isEmpty {
            chunks.append(data)
        } else if lower < data.endIndex {
            // Trailing document without a terminator still counts.
            chunks.append(data[lower..<data.endIndex])
        }
        return chunks
    }

    private static func collectEntries(from object: Any, into entries: inout [[String: Any]]) {
        switch object {
        case let dictionary as [String: Any]:
            if dictionary["BatteryPercent"] != nil {
                entries.append(dictionary)
            }
            for value in dictionary.values {
                collectEntries(from: value, into: &entries)
            }
        case let array as [Any]:
            for value in array {
                collectEntries(from: value, into: &entries)
            }
        default:
            break
        }
    }
}

/// Polls connected peripheral batteries every 30 seconds and tracks the Mac's
/// own battery in real time via IOKit power-source notifications. Reading
/// `system_profiler`/`ioreg` costs a few hundred milliseconds off the main
/// thread; when nothing is connected the island simply renders no row.
@MainActor
final class DeviceBatteryStore: ObservableObject {
    typealias SnapshotProvider = @Sendable () -> BatterySnapshot?
    typealias PeripheralFetcher = @Sendable () async -> [DeviceBattery]

    static let pollInterval: TimeInterval = 30

    private final class PowerSourceContext: @unchecked Sendable {
        private let lock = NSLock()
        private weak var store: DeviceBatteryStore?

        init(_ store: DeviceBatteryStore) {
            self.store = store
        }

        func invalidate() {
            lock.withLock { store = nil }
        }

        func notify() {
            let store = lock.withLock { self.store }
            guard let store else { return }
            Task { @MainActor [weak store] in
                store?.updateMacBattery()
            }
        }
    }

    private final class MainCleanupBox: @unchecked Sendable {
        private let timer: Timer?
        private let observer: (any NSObjectProtocol)?
        private let contextBox: PowerSourceContext?

        init(
            timer: Timer?,
            observer: (any NSObjectProtocol)?,
            contextBox: PowerSourceContext?
        ) {
            self.timer = timer
            self.observer = observer
            self.contextBox = contextBox
        }

        func perform() {
            timer?.invalidate()
            if let observer {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            _ = contextBox
        }
    }

    private final class PollingResources: @unchecked Sendable {
        private let lock = NSLock()
        private var timer: Timer?
        private var refreshTask: Task<Void, Never>?
        private var powerSource: CFRunLoopSource?
        private var powerSourceContext: PowerSourceContext?
        private var wakeObserver: (any NSObjectProtocol)?

        func install(
            timer: Timer,
            powerSource: CFRunLoopSource?,
            powerSourceContext: PowerSourceContext?,
            wakeObserver: any NSObjectProtocol
        ) {
            lock.withLock {
                self.timer = timer
                self.powerSource = powerSource
                self.powerSourceContext = powerSourceContext
                self.wakeObserver = wakeObserver
            }
        }

        func setRefreshTask(_ task: Task<Void, Never>) {
            let previous = lock.withLock { () -> Task<Void, Never>? in
                let old = refreshTask
                refreshTask = task
                return old
            }
            previous?.cancel()
        }

        func stopAll() {
            let (timer, task, source, contextBox, observer) = lock.withLock {
                () -> (Timer?, Task<Void, Never>?, CFRunLoopSource?, PowerSourceContext?, (any NSObjectProtocol)?) in
                let current = (
                    self.timer,
                    self.refreshTask,
                    self.powerSource,
                    self.powerSourceContext,
                    self.wakeObserver
                )
                self.timer = nil
                self.refreshTask = nil
                self.powerSource = nil
                self.powerSourceContext = nil
                self.wakeObserver = nil
                return current
            }

            task?.cancel()
            contextBox?.invalidate()

            if let source {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
                CFRunLoopSourceInvalidate(source)
            }

            if Thread.isMainThread {
                timer?.invalidate()
                if let observer {
                    NSWorkspace.shared.notificationCenter.removeObserver(observer)
                }
            } else {
                // `Timer.invalidate()` must run on the thread where it was added (RunLoop.main).
                // Keeping `contextBox` alive until the main queue turns also guarantees any
                // in-flight IOKit callback on the main run loop cannot dereference freed memory.
                let box = MainCleanupBox(timer: timer, observer: observer, contextBox: contextBox)
                DispatchQueue.main.async {
                    box.perform()
                }
            }
        }
    }

    @Published private(set) var devices: [DeviceBattery] = []
    /// The Mac's own battery, shown first in the device row like Atoll's
    /// battery tile. `nil` on desktop Macs without an internal battery.
    @Published private(set) var macBattery: DeviceBattery?
    @Published var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if isEnabled {
                startPolling()
            } else {
                stopPolling()
                // Hide the row immediately instead of leaving a stale list up.
                devices = []
                macBattery = nil
            }
        }
    }

    private let defaults: UserDefaults
    private let pollInterval: TimeInterval
    private let snapshotProvider: SnapshotProvider
    private let peripheralFetcher: PeripheralFetcher
    private let macName: String
    private let resources = PollingResources()

    static let enabledKey = "deviceBatteryEnabled"

    init(
        defaults: UserDefaults = .standard,
        pollInterval: TimeInterval = DeviceBatteryStore.pollInterval,
        snapshotProvider: @escaping SnapshotProvider = { BatteryMonitor.currentSnapshot() },
        peripheralFetcher: @escaping PeripheralFetcher = { await DeviceBatteryStore.fetchPeripherals() }
    ) {
        self.defaults = defaults
        self.pollInterval = pollInterval
        self.snapshotProvider = snapshotProvider
        self.peripheralFetcher = peripheralFetcher
        self.macName = Self.resolvedMacName()
        if defaults.object(forKey: Self.enabledKey) == nil {
            defaults.set(true, forKey: Self.enabledKey)
        }
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        if isEnabled {
            startPolling()
        }
    }

    deinit {
        resources.stopAll()
    }

    func refresh() {
        guard isEnabled else { return }
        updateMacBattery()
        let fetcher = peripheralFetcher
        let task = Task { [weak self] in
            let merged = await fetcher()
            guard !Task.isCancelled, let self, self.isEnabled else { return }
            self.updateMacBattery()
            if self.devices != merged {
                self.devices = merged
            }
        }
        resources.setRefreshTask(task)
    }

    private func updateMacBattery() {
        guard isEnabled else { return }
        let nextMacBattery: DeviceBattery?
        if let snapshot = snapshotProvider(), snapshot.isPresent {
            nextMacBattery = DeviceBattery(
                id: "this-mac",
                name: macName,
                percent: snapshot.percentage,
                isCharging: snapshot.isCharging,
                isPluggedIn: snapshot.isPluggedIn,
                kind: .mac
            )
        } else {
            nextMacBattery = nil
        }
        if macBattery != nextMacBattery {
            macBattery = nextMacBattery
        }
    }

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)

        let contextBox = PowerSourceContext(self)
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let box = Unmanaged<PowerSourceContext>.fromOpaque(context).takeUnretainedValue()
            box.notify()
        }
        let source = IOPSNotificationCreateRunLoopSource(
            callback,
            Unmanaged.passUnretained(contextBox).toOpaque()
        )?.takeRetainedValue()
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }

        resources.install(
            timer: timer,
            powerSource: source,
            powerSourceContext: source != nil ? contextBox : nil,
            wakeObserver: wakeObserver
        )
        refresh()
    }

    private func stopPolling() {
        resources.stopAll()
    }

    private static func resolvedMacName() -> String {
        if let cfName = SCDynamicStoreCopyComputerName(nil, nil) {
            let name = cfName as String
            if !name.isEmpty {
                return name
            }
        }
        return "This Mac"
    }

    nonisolated static func fetchPeripherals() async -> [DeviceBattery] {
        let bluetoothData = await runProcess(
            launchPath: "/usr/sbin/system_profiler",
            arguments: ["SPBluetoothDataType", "-json"]
        )
        let iOSData = await runProcess(
            launchPath: "/usr/sbin/ioreg",
            arguments: ["-a", "-r", "-c", "AppleDeviceManagement"]
        )
        var parsed = DeviceBatteryParser.parseBluetooth(bluetoothData ?? Data())
        parsed.append(contentsOf: DeviceBatteryParser.parseAppleDeviceManagement(iOSData ?? Data()))
        var seen = Set<String>()
        return parsed.filter { seen.insert($0.id).inserted }
    }

    nonisolated static func runProcess(launchPath: String, arguments: [String]) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: launchPath)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: data)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
