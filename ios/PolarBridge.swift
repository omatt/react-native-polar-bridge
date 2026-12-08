import CoreBluetooth
import CryptoKit
import PolarBleSdk
import React

enum PolarBleError: Error {
    case unconfigured
}

@objc(PolarBridge)
class PolarBridge: RCTEventEmitter, ObservableObject
{
    private var api: PolarBleApi?
    private var deviceConnected = false
    private var batteryReceived = false
    private var connectionData: [String: Any] = [:]
    private var pendingConnectionID: String?
    private var pendingResolver: RCTPromiseResolveBlock?
    private var pendingRejecter: RCTPromiseRejectBlock?

    private var offlineOperation: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private let runtime: PolarStreamRuntime

    // Track whether React Native is actively listening
    private var hasListeners = false

    // Queue to hold events while React Native is disconnected/unsubscribed
    private var pendingEvents: [(name: String, body: Any)] = []
    private let queueLock = NSLock() // Ensures thread safety during queue operations

    override convenience init() {
        self.init(restoreIdentifier: nil)
    }

    init(restoreIdentifier: String?) {
        let runtime = PolarStreamRuntime.launchRuntime
            ?? PolarStreamRuntime(restoreIdentifier: restoreIdentifier ?? "PolarBleSdkRestoreId", recoveryEnabled: false)
        self.runtime = runtime
        self.api = runtime.api
        super.init()
        runtime.attach(self)
        runtime.api.deviceInfoObserver = self
    }

    // Called by React Native when a listener is added
    override func startObserving() {
        NSLog("PolarBridge: startObserving")
        queueLock.lock()
        hasListeners = true
        queueLock.unlock()
        flushPendingEvents()
    }

    // Called by React Native when all listeners are removed
    override func stopObserving() {
        NSLog("PolarBridge: stopObserving")
        queueLock.lock()
        hasListeners = false
        queueLock.unlock()
    }

    @objc(connectToDevice:resolver:rejecter:)
    func connectToDevice(
        _ identifier: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        DispatchQueue.main.async {
            guard let api = self.api else {
                reject("UNCONFIGURED", "Polar API not initialized", nil)
                return
            }
            if self.runtime.isConnected(identifier),
               let battery = try? api.getBatteryLevel(identifier: self.runtime.sdkIdentifier(for: identifier)) {
                resolve(["connectedDeviceId": identifier, "batteryLevel": battery])
                return
            }
            self.pendingResolver = resolve
            self.pendingRejecter = reject
            self.pendingConnectionID = identifier
            self.deviceConnected = false
            self.batteryReceived = false
            self.connectionData = [:]
            do {
                try self.runtime.connect(identifier)
            } catch {
                self.pendingResolver = nil
                self.pendingRejecter = nil
                self.pendingConnectionID = nil
                reject("INVALID_ARGUMENT", "Unable to connect to Polar device", error)
            }
        }
    }

    @objc(disconnectFromDevice:)
    func disconnectFromDevice(_ identifier: String) {
        DispatchQueue.main.async {
            self.runtime.disconnect(identifier)
        }
    }

    @objc(enableSdkMode:)
    func enableSdkMode(_ deviceId: String) {
        Task { @MainActor in
            do {
                try await runtime.api.enableSDKMode(runtime.sdkIdentifier(for: deviceId))
                NSLog("PolarBridge: SDK mode enabled for %@", deviceId)
            } catch {
                NSLog("PolarBridge: Failed to enable SDK mode for %@: %@", deviceId, error.localizedDescription)
            }
        }
    }

    @objc(disableSdkMode:)
    func disableSdkMode(_ deviceId: String) {
        Task { @MainActor in
            do {
                try await runtime.api.disableSDKMode(runtime.sdkIdentifier(for: deviceId))
                NSLog("PolarBridge: SDK mode disabled for %@", deviceId)
            } catch {
                NSLog("PolarBridge: Failed to disable SDK mode for %@: %@", deviceId, error.localizedDescription)
            }
        }
    }

    @objc(fetchHrData:bufferMs:)
    func fetchHrData(_ deviceId: String, bufferMs: NSNumber?) {
        DispatchQueue.main.async { self.runtime.request(.hr, deviceID: deviceId, bufferMs: bufferMs) }
    }

    @objc func disposeHrStream() {
        DispatchQueue.main.async { self.runtime.stop(.hr) }
    }

    @objc(fetchAccData:bufferMs:)
    func fetchAccData(_ deviceId: String, bufferMs: NSNumber?) {
        DispatchQueue.main.async { self.runtime.request(.acc, deviceID: deviceId, bufferMs: bufferMs) }
    }

    @objc func disposeAccStream() {
        DispatchQueue.main.async { self.runtime.stop(.acc) }
    }

    @objc(fetchGyrData:bufferMs:)
    func fetchGyrData(_ deviceId: String, bufferMs: NSNumber?) {
        DispatchQueue.main.async { self.runtime.request(.gyr, deviceID: deviceId, bufferMs: bufferMs) }
    }

    @objc func disposeGyrStream() {
        DispatchQueue.main.async { self.runtime.stop(.gyr) }
    }

    @objc(fetchPpgData:bufferMs:)
    func fetchPpgData(_ deviceId: String, bufferMs: NSNumber?) {
        DispatchQueue.main.async { self.runtime.request(.ppg, deviceID: deviceId, bufferMs: bufferMs) }
    }

    @objc func disposePpgStream() {
        DispatchQueue.main.async { self.runtime.stop(.ppg) }
    }

    @objc(getBatteryLevel:resolver:rejecter:)
    func getBatteryLevel(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        guard let api = api else {
            reject("UNCONFIGURED", "Polar API not initialized", nil)
            return
        }
        do {
            let batteryLevel = try api.getBatteryLevel(identifier: deviceId)
            NSLog("PolarBridge Battery: \(batteryLevel)%")
            let result: [String: Any] = ["batteryLevel": batteryLevel]
            resolve(result)
        } catch {
            NSLog("PolarBridge Error getting battery level: \(error.localizedDescription)")
        }

    }

    @objc(getChargerState:resolver:rejecter:)
    func getChargerState(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        guard let api = api else {
            reject("UNCONFIGURED", "Polar API not initialized", nil)
            return
        }
        do {
            let chargerState = try api.getChargerState(identifier: deviceId)
            NSLog("PolarBridge Charger State: \(chargerState)")
            let result: [String: Any] = ["chargerState": "\(chargerState)"]
            resolve(result)
        } catch {
            NSLog("PolarBridge Error getting charger state: \(error.localizedDescription)")
        }
    }

    @objc(setDeviceTime:)
    func setDeviceTime(_ deviceId: String) {
        NSLog("PolarBridge: Set device time for: \(deviceId)")

        guard let api = api else {
            NSLog("PolarBridge: Polar API not initialized")
            return
        }

        let now = Date()
        let timeZone = TimeZone.current
        NSLog("PolarBridge: Set device: \(deviceId) time to \(now)")

        Task { @MainActor in
            do {
                try await api.setLocalTime(deviceId, time: now, zone: timeZone)
                let timeSetString = "Time \(now) set to device"
                NSLog("PolarBridge: \(timeSetString)")
            } catch {
                NSLog("PolarBridge: Set time failed: \(error.localizedDescription)")
            }
        }
    }

    @objc(getDeviceTime:resolver:rejecter:)
    func getDeviceTime(
        _ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        NSLog("PolarBridge: Get device time for: \(deviceId)")

        guard let api = api else {
            reject("UNCONFIGURED", "Polar API not initialized", nil)
            return
        }

        Task { @MainActor in
            do {
                let date = try await api.getLocalTime(deviceId)
                let timeGetString = "\(date) read from the device"
                NSLog("PolarBridge: \(timeGetString)")

                let result: [String: Any] = [
                    "time": "\(date)",
                    "timeMs": Double(date.timeIntervalSince1970 * 1000)
                ]

                resolve(result)
            } catch {
                NSLog("PolarBridge: Get time failed: \(error.localizedDescription)")
                reject("GET_DEVICE_TIME_ERROR", "Failed to get device time", error)
            }
        }
    }

    @objc(getDiskSpace:resolver:rejecter:)
    func getDiskSpace(
        _ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        NSLog("PolarBridge: Get Disk Space")

        guard let api = api else {
            reject("UNCONFIGURED", "Polar API not initialized", nil)
            return
        }

        Task { @MainActor in
            do {
                let diskSpace = try await api.getDiskSpace(deviceId)
                NSLog("Disk space left: \(diskSpace.freeSpace)/\(diskSpace.totalSpace) Bytes")

                // React Native doesn't support Int64: convert to Double
                let result: [String: Any] = [
                    "freeSpace": Double(diskSpace.freeSpace),
                    "totalSpace": Double(diskSpace.totalSpace)
                ]

                resolve(result)
            } catch {
                NSLog("Get disk space failed: \(error.localizedDescription)")
                reject("GET_DISK_SPACE_ERROR", "Failed to get device disk space", error)
            }
        }
    }

    @objc(startOfflineRecording:features:resolver:rejecter:)
    func startOfflineRecording(_ deviceId: String, features: [String],
                               resolver resolve: @escaping RCTPromiseResolveBlock,
                               rejecter reject: @escaping RCTPromiseRejectBlock) {
        runRecordingCommands(features, action: "start", resolve: resolve, reject: reject) { api, type, settings in
            try await api.startOfflineRecording(deviceId, feature: type, settings: settings,
                                                secret: Self.offlineRecordingSecret())
        }
    }

    @objc(stopOfflineRecording:features:resolver:rejecter:)
    func stopOfflineRecording(_ deviceId: String, features: [String],
                              resolver resolve: @escaping RCTPromiseResolveBlock,
                              rejecter reject: @escaping RCTPromiseRejectBlock) {
        runRecordingCommands(features, action: "stop", resolve: resolve, reject: reject) { api, type, _ in
            try await api.stopOfflineRecording(deviceId, feature: type)
        }
    }

    private func runRecordingCommands(
        _ features: [String], action: String,
        resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock,
        command: @escaping (PolarBleApi, PolarDeviceDataType, PolarSensorSetting?) async throws -> Void
    ) {
        enqueueOfflineOperation { api in
            do {
                var firstError: Error?
                for (type, settings) in try Self.offlineSettings(features) {
                    do {
                        try await command(api, type, settings)
                    } catch {
                        NSLog("PolarBridge: Failed to \(action) offline recording for \(type): \(error)")
                        firstError = firstError ?? error
                    }
                }
                if let firstError { throw firstError }
                resolve(["result": "completed"])
            } catch {
                reject("error", "Failed to \(action) offline recording", error)
            }
        }
    }

    @objc(setPolarRecordingTrigger:recordingMode:features:)
    func setPolarRecordingTrigger(_ deviceId: String, recordingMode: Double, features: [String]) {
        enqueueOfflineOperation { api in
            do {
                let mode: PolarOfflineRecordingTriggerMode
                switch recordingMode.rounded(.towardZero) {
                case 1: mode = .triggerSystemStart
                case 2: mode = .triggerExerciseStart
                default: mode = .triggerDisabled
                }
                let settings = try Self.offlineSettings(features)
                let trigger = PolarOfflineRecordingTrigger(triggerMode: mode,
                                                           triggerFeatures: Dictionary(uniqueKeysWithValues: settings))
                try await api.setOfflineRecordingTrigger(deviceId, trigger: trigger, secret: Self.offlineRecordingSecret())
            } catch {
                NSLog("PolarBridge: Failed to set offline recording trigger: \(error)")
            }
        }
    }

    @objc(getOfflineRecordingStatus:resolve:reject:)
    func getOfflineRecordingStatus(_ deviceId: String,
                                   resolve: @escaping RCTPromiseResolveBlock,
                                   reject: @escaping RCTPromiseRejectBlock) {
        offlineTransfer("OFFLINE_RECORDING_STATUS_ERROR", resolve: resolve, reject: reject) { api in
            let status = try await api.getOfflineRecordingStatus(deviceId)
            return status.compactMap { type, isRecording -> String? in
                guard isRecording else { return nil }
                return type == .skinTemperature ? "SKIN_TEMPERATURE" : String(describing: type).uppercased()
            }.sorted()
        }
    }

    @objc(fetchOfflineRecordings:resolver:rejecter:)
    func fetchOfflineRecordings(_ deviceId: String,
                                resolver resolve: @escaping RCTPromiseResolveBlock,
                                rejecter reject: @escaping RCTPromiseRejectBlock) {
        offlineTransfer("FETCH_RECORDING_ERROR", resolve: resolve, reject: reject) { api in
            // The SDK parses path dates in the phone's time zone. Android treats them as UTC.
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMddHHmmss"
            return try await Self.offlineEntries(api, deviceId).map { entry in
                let components = entry.path.split(separator: "/")
                let pathDate = components.count >= 6 ? formatter.date(from: String(components[2] + components[4])) : nil
                let timestamp = (pathDate ?? entry.date).timeIntervalSince1970 * 1000
                return ["recTimestamp": timestamp.rounded(), "path": entry.path, "size": entry.size] as [String: Any]
            }
        }
    }

    @objc(downloadOfflineRecording:recordingPath:destinationPath:resolver:rejecter:)
    func downloadOfflineRecording(_ deviceId: String, recordingPath: String, destinationPath: String?,
                                  resolver resolve: @escaping RCTPromiseResolveBlock,
                                  rejecter reject: @escaping RCTPromiseRejectBlock) {
        offlineTransfer("DOWNLOAD_RECORDING_ERROR", resolve: resolve, reject: reject) { api in
            guard !recordingPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw OfflineTransferError.invalidArgument("A recording path is required")
            }
            let destination = try Self.offlineDestination(destinationPath, directory: false)
            func emitProgress(_ stage: String, percent: Int? = nil) {
                var body: [String: Any] = ["deviceId": deviceId, "recordingPath": recordingPath, "stage": stage]
                if let percent { body["percent"] = percent }
                self.sendEvent(withName: PolarEvent.PolarOfflineDownloadProgress.rawValue, body: body)
            }
            let (entry, recording) = try await Self.retryOfflineTransfer(api, deviceId) {
                emitProgress("downloading")
                let entries = try await Self.offlineEntries(api, deviceId)
                guard let entry = entries.first(where: { $0.path == recordingPath }) else {
                    throw OfflineTransferError.notFound(recordingPath)
                }
                let secret = try Self.offlineRecordingSecret()
                var lastPercent = -1
                for try await update in api.getOfflineRecordWithProgress(deviceId, entry: entry, secret: secret) {
                    switch update {
                    case .progress(let progress):
                        let percent = min(99, progress.progressPercent)
                        if progress.totalBytes > 0, percent > lastPercent {
                            lastPercent = percent
                            emitProgress("downloading", percent: percent)
                        }
                    case .complete(let recording):
                        return (entry, recording)
                    }
                }
                throw OfflineTransferError.incomplete
            }
            emitProgress("saving")
            try await Self.saveOfflineRecording(entry, recording, to: destination)
            return destination.path
        }
    }

    @objc(downloadAllOfflineRecordings:destinationPath:resolver:rejecter:)
    func downloadAllOfflineRecordings(_ deviceId: String, destinationPath: String?,
                                      resolver resolve: @escaping RCTPromiseResolveBlock,
                                      rejecter reject: @escaping RCTPromiseRejectBlock) {
        offlineTransfer("DOWNLOAD_RECORDING_ERROR", resolve: resolve, reject: reject) { api in
            let directory = try Self.offlineDestination(destinationPath, directory: true)
            let entries = try await Self.retryOfflineTransfer(api, deviceId) {
                try await Self.offlineEntries(api, deviceId)
            }
            var completed: [String] = []
            var seen = Set<String>()
            for entry in entries where seen.insert(entry.path).inserted {
                do {
                    let recording = try await Self.retryOfflineTransfer(api, deviceId) {
                        try await api.getOfflineRecord(deviceId, entry: entry, secret: Self.offlineRecordingSecret())
                    }
                    let identity = Data("\(deviceId)\u{0}\(entry.path)".utf8)
                    let name = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
                    let destination = directory.appendingPathComponent(name + ".json", isDirectory: false)
                    try await Self.saveOfflineRecording(entry, recording, to: destination)
                    completed.append(destination.path)
                } catch {
                    throw OfflineBatchFailure(recordingPath: entry.path, completedPaths: completed, cause: error)
                }
            }
            return completed
        }
    }

    @objc(deleteOfflineRecording:recordingPath:resolve:reject:)
    func deleteOfflineRecording(_ deviceId: String, recordingPath: String,
                                resolver resolve: @escaping RCTPromiseResolveBlock,
                                rejecter reject: @escaping RCTPromiseRejectBlock) {
        offlineTransfer("DELETE_RECORDING_ERROR", resolve: resolve, reject: reject) { api in
            guard !recordingPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw OfflineTransferError.invalidArgument("A recording path is required")
            }
            let entries = try await Self.offlineEntries(api, deviceId)
            guard let entry = entries.first(where: { $0.path == recordingPath }) else {
                throw OfflineTransferError.notFound(recordingPath)
            }
            try await api.removeOfflineRecord(deviceId, entry: entry)
            return NSNull()
        }
    }

    @objc(deleteAllOfflineRecordings:)
    func deleteAllOfflineRecordings(_ deviceId: String) {
        enqueueOfflineOperation { api in
            do {
                let entries = try await Self.offlineEntries(api, deviceId)
                var deleted = 0
                for entry in entries {
                    do {
                        try await api.removeOfflineRecord(deviceId, entry: entry)
                        deleted += 1
                    } catch {
                        NSLog("PolarBridge: Failed to delete offline recording \(entry.path): \(error)")
                    }
                }
                NSLog("PolarBridge: Deleted \(deleted) of \(entries.count) offline recordings")
            } catch {
                NSLog("PolarBridge: Failed to list offline recordings for deletion: \(error)")
            }
        }
    }

    private func enqueueOfflineOperation(_ operation: @escaping @MainActor (PolarBleApi) async -> Void) {
        // Queue bridge calls in invocation order. SDK 8.5 rejects overlapping file operations.
        DispatchQueue.main.async {
            let previous = self.offlineOperation
            self.offlineOperation = Task { @MainActor in
                await previous?.value
                await operation(self.runtime.api)
            }
        }
    }

    private func offlineTransfer(
        _ fallbackCode: String, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock,
        operation: @escaping @MainActor (PolarBleApi) async throws -> Any
    ) {
        enqueueOfflineOperation { api in
            do {
                resolve(try await operation(api))
            } catch {
                let batch = error as? OfflineBatchFailure
                let cause = batch?.cause ?? error
                let code: String
                let message: String
                switch cause {
                case _ where Self.isOfflineDisconnect(cause):
                    code = "DEVICE_DISCONNECTED"
                    message = "Polar device disconnected. Reconnect and retry the offline recording operation."
                case OfflineTransferError.invalidArgument(let reason), PolarErrors.invalidArgument(let reason):
                    code = "INVALID_ARGUMENT"
                    message = reason
                case OfflineTransferError.notFound(let path):
                    code = "RECORDING_NOT_FOUND"
                    message = "Offline recording was not found on the device: \(path)"
                case OfflineTransferError.incomplete:
                    code = fallbackCode
                    message = "The Polar device did not finish sending the recording."
                case OfflineTransferError.file(let path, let failure):
                    code = "DOWNLOAD_FILE_ERROR"
                    message = "Could not save offline recording to \(path): \(failure.localizedDescription)"
                default:
                    code = fallbackCode
                    message = String(describing: cause)
                }
                if let batch {
                    let details = NSError(domain: "PolarBridge", code: 0, userInfo: [
                        "recordingPath": batch.recordingPath, "completedPaths": batch.completedPaths,
                        NSUnderlyingErrorKey: cause as NSError
                    ])
                    reject(code, message, details)
                } else {
                    reject(code, message, cause)
                }
            }
        }
    }

    private static func offlineSettings(_ features: [String]) throws -> [(PolarDeviceDataType, PolarSensorSetting?)] {
        var seen = Set<String>()
        return try features.filter { seen.insert($0).inserted }.compactMap { feature in
            switch feature {
            case "OfflineHR": return (.hr, nil)
            case "OfflinePPI": return (.ppi, nil)
            case "OfflineACC":
                return (.acc, try PolarSensorSetting([.sampleRate: 52, .resolution: 16, .range: 8, .channels: 3]))
            case "OfflineGYR":
                return (.gyro, try PolarSensorSetting([.sampleRate: 52, .resolution: 16, .range: 2000, .channels: 3]))
            case "OfflinePPG":
                return (.ppg, try PolarSensorSetting([.sampleRate: 55, .resolution: 22, .channels: 4]))
            case "OfflineMAG":
                return (.magnetometer, try PolarSensorSetting([.sampleRate: 10, .resolution: 16, .range: 50, .channels: 3]))
            default: return nil
            }
        }
    }

    private static func offlineRecordingSecret() throws -> PolarRecordingSecret {
        // Use the same key as Android so recordings can be downloaded from either platform.
        try PolarRecordingSecret(key: Data([1, 2, 3, 4, 5, 6, 7, 8, 9, 1, 2, 3, 4, 5, 6, 7]))
    }

    private static func offlineEntries(_ api: PolarBleApi, _ deviceId: String) async throws -> [PolarOfflineRecordingEntry] {
        var entries: [PolarOfflineRecordingEntry] = []
        for try await entry in api.listOfflineRecordings(deviceId) { entries.append(entry) }
        return entries
    }

    private static func isOfflineDisconnect(_ error: Error) -> Bool {
        switch error {
        case PolarErrors.deviceNotConnected, BleGattException.gattDisconnected: return true
        default: return false
        }
    }

    @MainActor
    private static func retryOfflineTransfer<T>(_ api: PolarBleApi, _ deviceId: String,
                                                operation: () async throws -> T) async throws -> T {
        do {
            return try await operation()
        } catch where isOfflineDisconnect(error) {
            for _ in 0..<60 {
                if api.isFeatureReady(deviceId, feature: .feature_polar_offline_recording) {
                    return try await operation()
                }
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            throw error
        }
    }

    @objc(doFactoryReset:)
    func doFactoryReset(_ deviceId: String) {
        NSLog("PolarBridge: do factory reset for: \(deviceId)")

        guard let api = api else {
            NSLog("PolarBridge: Polar API not initialized")
            return
        }

        Task { @MainActor in
            do {
                try await api.doFactoryReset(deviceId, preservePairingInformation: true)
                NSLog("PolarBridge: send do factory reset to device")
            } catch {
                NSLog("PolarBridge: do factory reset failed: \(error.localizedDescription)")
            }
        }
    }

    // Returns promise for connecting to the device
    private func maybeResolve() {
        if deviceConnected && batteryReceived {
            pendingResolver?(connectionData)
            pendingResolver = nil
            pendingRejecter = nil
            pendingConnectionID = nil
        }
    }

    /// Helper method to safely invoke super.sendEvent on instance
    private func emitToSuper(name: String, body: Any) {
        super.sendEvent(withName: name, body: body)
    }

    /// Overridden sendEvent to intercept events when JS isn't listening
    override func sendEvent(withName name: String!, body: Any!) {
        queueLock.lock()
        defer { queueLock.unlock() }

        if hasListeners {
            super.sendEvent(withName: name, body: body)
        } else {
            if name == PolarEvent.PolarOfflineDownloadProgress.rawValue { return }
            if runtime.recoveryEnabled,
               [PolarEvent.PolarHrData, .PolarAccData, .PolarGyrData, .PolarPpgData].contains(where: { $0.rawValue == name }) {
                return // Recovery sessions already write sensor data to disk.
            }
            NSLog("PolarBridge: Buffer queued event '\(name ?? "")' (JS listener inactive)")
            pendingEvents.append((name: name, body: body))
        }
    }

    /// Flushes queued events once React Native subscribes
    private func flushPendingEvents() {
        queueLock.lock()
        let eventsToFlush = pendingEvents
        pendingEvents.removeAll()
        queueLock.unlock()

        guard !eventsToFlush.isEmpty else { return }

        NSLog("PolarBridge: Flushing \(eventsToFlush.count) buffered events to JS")

        // Dispatch to main queue to safely emit to React Native bridge
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.queueLock.lock()
            let listening = self.hasListeners
            self.queueLock.unlock()
            guard listening else { return }
            for event in eventsToFlush {
                self.emitToSuper(name: event.name, body: event.body)
            }
        }
    }

    override func supportedEvents() -> [String]! {
        return PolarEvent.allCases.map { $0.rawValue }
    }

    override static func requiresMainQueueSetup() -> Bool {
        return true
    }

    @objc func scanDevices() {
        NSLog("PolarBridge: Scan Devices triggered")

        // If already scanning, stop and complete
        if scanTask != nil {
            scanTask?.cancel()
            scanTask = nil
            NSLog("PolarBridge: Scan stopped")
            sendEvent(withName: PolarEvent.onScanComplete.rawValue, body: ["message": "Scan stopped"])
            return
        } else {
            // scanDisposable is nil
            NSLog("PolarBridge: No active scan")
        }

        guard let api = api else {
            NSLog("PolarBridge API not initialized")
            return
        }

        // Start scanning using Swift Concurrency Task
        scanTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                for try await polarDeviceInfo in api.searchForDevice() {
//                     if Task.isCancelled { break }
                    NSLog("PolarBridge: Device found \(polarDeviceInfo.deviceId)")

                    let device: [String: Any] = [
                        "deviceId": polarDeviceInfo.deviceId,
                        "address": polarDeviceInfo.address,
                        "rssi": polarDeviceInfo.rssi,
                        "name": polarDeviceInfo.name,
                        "isConnectable": polarDeviceInfo.connectable
                    ]

                    self.sendEvent(withName: PolarEvent.onDeviceFound.rawValue, body: device)
                }
                NSLog("PolarBridge: Scan complete")
                self.sendEvent(withName: PolarEvent.onScanComplete.rawValue, body: ["message": "Scan complete"])
            } catch {
                NSLog("PolarBridge: Scan failed \(error.localizedDescription)")
                self.sendEvent(withName: PolarEvent.onScanError.rawValue, body: ["message": error.localizedDescription])
            }
            self.scanTask = nil
        }
    }
}

// MARK: - PolarBleApiDeviceInfoObserver
extension PolarBridge: PolarBleApiDeviceInfoObserver {
    func disInformationReceivedWithKeysAsStrings(_ identifier: String, key: String, value: String) {
//         NSLog("Polar: disInfoKeys: \(identifier) value: \(key)")
    }

    func disInformationReceived(_ identifier: String, uuid: CBUUID, value: String) {
//         NSLog("Polar: dis info: \(uuid.uuidString) value: \(value)")
    }

    func batteryLevelReceived(_ identifier: String, batteryLevel: UInt) {
        NSLog("Polar: Battery for \(identifier): \(batteryLevel)%")
        guard let pendingConnectionID,
              runtime.sdkIdentifier(for: pendingConnectionID).caseInsensitiveCompare(identifier) == .orderedSame
                || pendingConnectionID.caseInsensitiveCompare(identifier) == .orderedSame else { return }
        connectionData["batteryLevel"] = Int(batteryLevel)
        connectionData["connectedDeviceId"] = pendingConnectionID
        deviceConnected = true
        batteryReceived = true
        maybeResolve()
    }

    func batteryChargingStatusReceived(_ identifier: String, chargingStatus: BleBasClient.ChargeState) {
        NSLog("Polar: Battery Charging status for \(identifier): \(chargingStatus)")
    }
}

/// Process-wide Polar owner created by the host before React Native starts.
@objc(PolarBluetoothRecovery)
public final class PolarBluetoothRecovery: NSObject {
    @objc public static func start() {
        guard PolarStreamRuntime.launchRuntime == nil else { return }
        PolarStreamRuntime.launchRuntime = PolarStreamRuntime(
            restoreIdentifier: "PolarBleSdkRestoreId", recoveryEnabled: true)
    }
}

private final class PolarStreamRuntime: PolarBleApiObserver, PolarBleApiDeviceFeaturesObserver,
                                        PolarBleApiPowerStateObserver {
    enum Stream: String, CaseIterable {
        case hr, acc, gyr, ppg

        var feature: PolarBleSdkFeature {
            self == .hr ? .feature_hr : .feature_polar_online_streaming
        }
    }

    static var launchRuntime: PolarStreamRuntime?
    private struct Intent: Codable {
        let deviceID: String
        var address: UUID?
        let sessionID: String
        var buffers: [String: Double]
    }

    var api: PolarBleApi
    let recoveryEnabled: Bool
    private var intent: Intent?
    private var coldStreams = Set<Stream>()
    private var connected: PolarDeviceInfo?
    private var recoveryConnectRequested = false
    private let hr: HrStreamManager
    private let acc: AccStreamManager
    private let gyr: GyrStreamManager
    private let ppg: PpgStreamManager
    private weak var bridge: PolarBridge?

    init(restoreIdentifier: String, recoveryEnabled: Bool) {
        self.recoveryEnabled = recoveryEnabled
        if recoveryEnabled {
            do {
                let data = try Data(contentsOf: Self.intentURL())
                let saved = try JSONDecoder().decode(Intent.self, from: data)
                try PolarBatchStore.shared.resume(sessionID: saved.sessionID, deviceID: saved.deviceID)
                intent = saved
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                // There is no recording to recover.
            } catch {
                NSLog("Polar recovery: could not read intent: %@", error.localizedDescription)
            }
        }
        let api = PolarBleApiDefaultImpl.polarImplementation(
            DispatchQueue.main,
            features: [
                .feature_hr, .feature_polar_sdk_mode, .feature_battery_info, .feature_device_info,
                .feature_polar_online_streaming, .feature_polar_offline_recording,
                .feature_polar_device_time_setup, .feature_polar_h10_exercise_recording
            ],
            restoreIdentifier: restoreIdentifier
        )
        self.api = api
        hr = HrStreamManager(api: api)
        acc = AccStreamManager(api: api)
        gyr = GyrStreamManager(api: api)
        ppg = PpgStreamManager(api: api)
        if let intent {
            coldStreams = Set(intent.buffers.keys.compactMap(Stream.init(rawValue:)))
            NSLog("Polar recovery: loaded %d stream intents for session %@", coldStreams.count, intent.sessionID)
        }
        self.api.observer = self
        self.api.deviceFeaturesObserver = self
        self.api.powerStateObserver = self
    }

    func attach(_ bridge: PolarBridge) {
        self.bridge = bridge
        hr.bridge = bridge
        acc.bridge = bridge
        gyr.bridge = bridge
        ppg.bridge = bridge
    }

    private func matches(_ identifier: String, _ other: String) -> Bool {
        identifier.caseInsensitiveCompare(other) == .orderedSame
    }

    private func matches(_ info: PolarDeviceInfo, _ identifier: String) -> Bool {
        matches(info.deviceId, identifier) || matches(info.address.uuidString, identifier)
            || (intent.map { matches($0.deviceID, identifier) && $0.address == info.address } ?? false)
    }

    func isConnected(_ identifier: String) -> Bool {
        connected.map { matches($0, identifier) } ?? false
    }

    func sdkIdentifier(for identifier: String) -> String {
        if let connected, matches(connected, identifier) { return connected.deviceId }
        return identifier
    }

    func connect(_ identifier: String) throws {
        if let intent, !matches(intent.deviceID, identifier), !isConnected(identifier) {
            disconnect(intent.deviceID)
        }
        if !isConnected(identifier) {
            if let intent, matches(intent.deviceID, identifier), recoveryConnectRequested { return }
            try api.connectToDevice(identifier)
        }
    }

    func disconnect(_ identifier: String) {
        let sdkID = sdkIdentifier(for: identifier)
        if let intent, matches(intent.deviceID, identifier) || matches(sdkID, self.sdkIdentifier(for: intent.deviceID)) {
            Stream.allCases.forEach(stop)
            recoveryConnectRequested = false
        } else if !recoveryEnabled {
            Stream.allCases.forEach(stopManager)
        }
        do { try api.disconnectFromDevice(sdkID) }
        catch { NSLog("Polar: disconnect failed: %@", error.localizedDescription) }
    }

    func request(_ stream: Stream, deviceID: String, bufferMs: NSNumber?) {
        guard recoveryEnabled else {
            start(stream, sdkID: deviceID, bufferMs: bufferMs)
            return
        }
        if let intent, !matches(intent.deviceID, deviceID) { disconnect(intent.deviceID) }
        do {
            if intent == nil {
                let sessionID = try PolarBatchStore.shared.begin(deviceID: deviceID)
                intent = Intent(deviceID: deviceID, address: isConnected(deviceID) ? connected?.address : nil,
                                sessionID: sessionID, buffers: [:])
            }
            let interval = bufferMs?.doubleValue ?? -1
            intent?.buffers[stream.rawValue] = interval.isFinite ? interval : -1
            saveIntent()
            resumeReadyStreams()
        } catch {
            report(error, deviceID: deviceID)
            // Recording failure should still allow foreground streaming.
            start(stream, sdkID: sdkIdentifier(for: deviceID), bufferMs: bufferMs, recordingID: deviceID)
        }
    }

    func stop(_ stream: Stream) {
        stopManager(stream)
        coldStreams.remove(stream)
        guard var current = intent else { return }
        current.buffers.removeValue(forKey: stream.rawValue)
        if current.buffers.isEmpty {
            intent = nil
            saveIntent()
            do { try PolarBatchStore.shared.end(sessionID: current.sessionID) }
            catch { report(error, deviceID: current.deviceID) }
        } else {
            intent = current
            saveIntent()
        }
    }

    private static func intentURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
            .appendingPathComponent("PolarStreamRecovery.json")
    }

    private func saveIntent() {
        do {
            let url = try Self.intentURL()
            if let intent {
                let data = try JSONEncoder().encode(intent)
                try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            } else if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        } catch { report(error, deviceID: intent?.deviceID ?? "") }
    }

    private func report(_ error: Error, deviceID: String) {
        NSLog("Polar recovery: %@", error.localizedDescription)
        bridge?.sendEvent(withName: PolarEvent.PolarRecordingError.rawValue,
                          body: ["deviceId": deviceID, "error": error.localizedDescription])
    }

    private func resumeReadyStreams() {
        guard let current = intent, let connected, matches(connected, current.deviceID) else { return }
        let sdkID = connected.deviceId
        for stream in Stream.allCases {
            guard let interval = current.buffers[stream.rawValue],
                  api.isFeatureReady(sdkID, feature: stream.feature) else { continue }
            let cold = coldStreams.remove(stream) != nil
            if cold { NSLog("Polar recovery: restarting %@ for session %@", stream.rawValue, current.sessionID) }
            start(stream, sdkID: sdkID, bufferMs: NSNumber(value: interval),
                  recordingID: current.deviceID, resume: cold)
        }
    }

    private func start(_ stream: Stream, sdkID: String, bufferMs: NSNumber?,
                       recordingID: String? = nil, resume: Bool = false) {
        switch stream {
        case .hr: hr.fetchHrData(sdkID, bufferMs: bufferMs, recordingDeviceID: recordingID, resume: resume)
        case .acc: acc.fetchAccData(sdkID, bufferMs: bufferMs, recordingDeviceID: recordingID, resume: resume)
        case .gyr: gyr.fetchGyrData(sdkID, bufferMs: bufferMs, recordingDeviceID: recordingID, resume: resume)
        case .ppg: ppg.fetchPpgData(sdkID, bufferMs: bufferMs, recordingDeviceID: recordingID, resume: resume)
        }
    }

    private func stopManager(_ stream: Stream) {
        switch stream {
        case .hr: hr.disposeHrStream()
        case .acc: acc.disposeAccStream()
        case .gyr: gyr.disposeGyrStream()
        case .ppg: ppg.disposePpgStream()
        }
    }

    func blePowerOn() {
        // The SDK restores connected peripherals before issuing this callback.
        guard let intent, !isConnected(intent.deviceID), !recoveryConnectRequested else { return }
        do {
            try api.connectToDevice(intent.address?.uuidString ?? intent.deviceID)
            recoveryConnectRequested = true
        } catch { report(error, deviceID: intent.deviceID) }
    }

    func blePowerOff() { recoveryConnectRequested = false }

    func deviceConnecting(_ info: PolarDeviceInfo) {}

    func deviceConnected(_ info: PolarDeviceInfo) {
        connected = info
        recoveryConnectRequested = false
        if let current = intent, matches(info, current.deviceID), current.address != info.address {
            intent?.address = info.address
            saveIntent()
        }
        NSLog("Polar: device connected: %@", info.deviceId)
    }

    func deviceDisconnected(_ info: PolarDeviceInfo, info disconnectInfo: PolarBleDisconnectInfo) {
        if connected?.address == info.address { connected = nil }
        if let intent, matches(info, intent.deviceID) {
            recoveryConnectRequested = false
            Stream.allCases.forEach(stopManager)
        }
    }

    func bleSdkFeatureReady(_ identifier: String, feature: PolarBleSdkFeature) {
        resumeReadyStreams()
    }
}
