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

    private struct DownloadKey: Hashable {
        let deviceId: String
        let recordingPath: String
    }

    private var offlineOperation: Task<Void, Never>?
    @MainActor private var activeDownloads: [DownloadKey: Task<Void, Never>] = [:]
    @MainActor private var sensorStreams: [String: Task<Void, Never>] = [:]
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
                emitDeviceState(deviceId, state: "capabilitiesChanged")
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
                emitDeviceState(deviceId, state: "capabilitiesChanged")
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
            let chargerState = try api.getChargerState(identifier: runtime.sdkIdentifier(for: deviceId))
            NSLog("PolarBridge Charger State: \(chargerState)")
            let result: [String: Any] = ["chargerState": "\(chargerState)"]
            resolve(result)
        } catch {
            reject("POLAR_SDK_ERROR", error.localizedDescription, error)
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
            try await Self.offlineEntries(api, deviceId).map(Self.offlineEntryMap)
        }
    }

    private static func offlineEntryMap(_ entry: PolarOfflineRecordingEntry) -> [String: Any] {
        // Preserve the timestamp convention used by fetchOfflineRecordings on Android.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss"
        let components = entry.path.split(separator: "/")
        let pathDate = components.count >= 6 ? formatter.date(from: String(components[2] + components[4])) : nil
        let timestamp = (pathDate ?? entry.date).timeIntervalSince1970 * 1000
        return ["recTimestamp": timestamp.rounded(), "path": entry.path, "size": entry.size]
    }

    @objc(downloadOfflineRecording:recordingPath:destinationPath:resolver:rejecter:)
    func downloadOfflineRecording(_ deviceId: String, recordingPath: String, destinationPath: String?,
                                  resolver resolve: @escaping RCTPromiseResolveBlock,
                                  rejecter reject: @escaping RCTPromiseRejectBlock) {
        let key = DownloadKey(deviceId: deviceId, recordingPath: recordingPath)
        offlineTransfer("DOWNLOAD_RECORDING_ERROR", resolve: resolve, reject: reject, downloadKey: key) { api in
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

    @objc(cancelOfflineRecordingDownload:recordingPath:)
    func cancelOfflineRecordingDownload(_ deviceId: String, recordingPath: String) {
        DispatchQueue.main.async {
            let key = DownloadKey(deviceId: deviceId, recordingPath: recordingPath)
            self.activeDownloads[key]?.cancel()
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

    private func enqueueOfflineOperation(
        downloadKey: DownloadKey? = nil,
        onDuplicate: (() -> Void)? = nil,
        _ operation: @escaping @MainActor (PolarBleApi) async -> Void
    ) {
        // Queue bridge calls in invocation order. SDK 8.5 rejects overlapping file operations.
        DispatchQueue.main.async {
            if let downloadKey, self.activeDownloads[downloadKey] != nil {
                onDuplicate?()
                return
            }
            let previous = self.offlineOperation
            let task = Task { @MainActor in
                await previous?.value
                await operation(self.runtime.api)
                if let downloadKey { self.activeDownloads.removeValue(forKey: downloadKey) }
            }
            self.offlineOperation = task
            if let downloadKey { self.activeDownloads[downloadKey] = task }
        }
    }

    private func offlineTransfer(
        _ fallbackCode: String, resolve: @escaping RCTPromiseResolveBlock, reject: @escaping RCTPromiseRejectBlock,
        downloadKey: DownloadKey? = nil,
        operation: @escaping @MainActor (PolarBleApi) async throws -> Any
    ) {
        enqueueOfflineOperation(downloadKey: downloadKey, onDuplicate: {
            reject("DOWNLOAD_IN_PROGRESS", "This recording is already downloading", nil)
        }) { api in
            do {
                try Task.checkCancellation()
                resolve(try await operation(api))
            } catch {
                let batch = error as? OfflineBatchFailure
                let cause = batch?.cause ?? error
                let code: String
                let message: String
                switch cause {
                case _ where Task.isCancelled || cause is CancellationError:
                    code = "DOWNLOAD_CANCELLED"
                    message = "Offline recording download cancelled"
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
            if name == PolarEvent.PolarOfflineDownloadProgress.rawValue || name == PolarEvent.PolarDeviceState.rawValue { return }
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

    private enum PolarBridgeArgument: LocalizedError {
        case invalidSportId
        case invalidDataType(String)

        var errorDescription: String? {
            switch self {
            case .invalidSportId: return "sportId must be a positive signed 64-bit integer"
            case .invalidDataType(let feature): return "Unsupported data type: \(feature)"
            }
        }
    }

    private static func dataTypeName(_ type: PolarDeviceDataType) -> String {
        switch type {
        case .skinTemperature: return "SKIN_TEMPERATURE"
        default: return String(describing: type).uppercased()
        }
    }

    private func sdkRequest(
        _ deviceId: String,
        _ resolve: @escaping RCTPromiseResolveBlock,
        _ reject: @escaping RCTPromiseRejectBlock,
        serialized: Bool = true,
        _ operation: @escaping @MainActor (PolarBleApi, String) async throws -> Any?
    ) {
        let identifier = runtime.sdkIdentifier(for: deviceId)
        let perform: @MainActor (PolarBleApi) async -> Void = { api in
            do {
                resolve(try await operation(api, identifier))
            } catch {
                reject("POLAR_SDK_ERROR", error.localizedDescription, error)
            }
        }
        if serialized {
            enqueueOfflineOperation(perform)
        } else {
            let api = runtime.api
            Task { @MainActor in await perform(api) }
        }
    }

    @objc(isSdkModeEnabled:resolver:rejecter:)
    func isSdkModeEnabled(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.isSDKModeEnabled(id)
        }
    }

    @objc(isFtuDone:resolver:rejecter:)
    func isFtuDone(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.isFtuDone(id)
        }
    }

    @objc(getMultiBLEConnectionMode:resolver:rejecter:)
    func getMultiBLEConnectionMode(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getMultiBLEConnectionMode(identifier: id)
        }
    }

    @objc(getSensorInitiatedSecurityMode:resolver:rejecter:)
    func getSensorInitiatedSecurityMode(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getSensorInitiatedSecurityMode(identifier: id)
        }
    }

    @objc(isOfflineExerciseV2Supported:resolver:rejecter:)
    func isOfflineExerciseV2Supported(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.isOfflineExerciseV2Supported(identifier: id)
        }
    }

    @objc(getOfflineExerciseStatusV2:resolver:rejecter:)
    func getOfflineExerciseStatusV2(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getOfflineExerciseStatusV2(identifier: id)
        }
    }

    @objc(getSleepRecordingState:resolver:rejecter:)
    func getSleepRecordingState(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getSleepRecordingState(identifier: id)
        }
    }

    @objc(getRssiValue:resolver:rejecter:)
    func getRssiValue(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try api.getRSSIValue(id)
        }
    }

    @objc(checkIfDeviceDisconnectedDueRemovedPairing:resolver:rejecter:)
    func checkIfDeviceDisconnectedDueRemovedPairing(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try api.checkIfDeviceDisconnectedDueRemovedPairing(id)
        }
    }

    @objc(setMultiBLEConnectionMode:enabled:resolver:rejecter:)
    func setMultiBLEConnectionMode(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setMultiBLEConnectionMode(identifier: id, enable: enabled)
            return nil
        }
    }

    @objc(setSensorInitiatedSecurityMode:enabled:resolver:rejecter:)
    func setSensorInitiatedSecurityMode(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setSensorInitiatedSecurityMode(identifier: id, enable: enabled)
            return nil
        }
    }

    @objc(setUsbConnectionMode:enabled:resolver:rejecter:)
    func setUsbConnectionMode(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setUsbConnectionMode(id, enabled: enabled)
            return nil
        }
    }

    @objc(setAutomaticOHRMeasurementEnabled:enabled:resolver:rejecter:)
    func setAutomaticOHRMeasurementEnabled(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setAutomaticOHRMeasurementEnabled(id, enabled: enabled)
            return nil
        }
    }

    @objc(doRestart:resolver:rejecter:)
    func doRestart(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.doRestart(id)
            return nil
        }
    }

    @objc(setWarehouseSleep:resolver:rejecter:)
    func setWarehouseSleep(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setWarehouseSleep(id)
            return nil
        }
    }

    @objc(setHibernateMode:resolver:rejecter:)
    func setHibernateMode(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setHibernateMode(id)
            return nil
        }
    }

    @objc(turnDeviceOff:resolver:rejecter:)
    func turnDeviceOff(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.turnDeviceOff(id)
            return nil
        }
    }

    @objc(setDaylightSavingTime:resolver:rejecter:)
    func setDaylightSavingTime(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.setDaylightSavingTime(id)
            return nil
        }
    }

    @objc(waitForConnection:resolver:rejecter:)
    func waitForConnection(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject, serialized: false) { api, id in
            try await api.waitForConnection(id)
            return nil
        }
    }

    @objc(pauseExercise:resolver:rejecter:)
    func pauseExercise(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.pauseExercise(identifier: id)
            return nil
        }
    }

    @objc(resumeExercise:resolver:rejecter:)
    func resumeExercise(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.resumeExercise(identifier: id)
            return nil
        }
    }

    @objc(stopSleepRecording:resolver:rejecter:)
    func stopSleepRecording(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.stopSleepRecording(identifier: id)
            return nil
        }
    }

    @objc(stopOfflineExerciseV2:resolver:rejecter:)
    func stopOfflineExerciseV2(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.stopOfflineExerciseV2(identifier: id)
            return nil
        }
    }

    @objc(startExercise:sportId:resolver:rejecter:)
    func startExercise(_ deviceId: String, sportId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let value = Int64(sportId), value > 0 else { throw PolarBridgeArgument.invalidSportId }
            try await api.startExercise(identifier: id, sportId: UInt64(value))
            return nil
        }
    }

    @objc(stopExercise:save:resolver:rejecter:)
    func stopExercise(_ deviceId: String, save: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.stopExercise(identifier: id, save: save)
            return nil
        }
    }

    @objc(getExerciseStatus:resolver:rejecter:)
    func getExerciseStatus(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let status = try await api.getExerciseStatus(identifier: id)
            let name: String
            switch status.status {
            case .notStarted: name = "NOT_STARTED"
            case .inProgress: name = "IN_PROGRESS"
            case .paused: name = "PAUSED"
            case .stopped: name = "STOPPED"
            case .syncRequired: name = "SYNC_REQUIRED"
            @unknown default: name = "UNKNOWN"
            }
            return ["status": name, "sportId": String(status.sportId)]
        }
    }

    @objc(getAvailableOnlineStreamDataTypes:resolver:rejecter:)
    func getAvailableOnlineStreamDataTypes(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject, serialized: false) { api, id in
            try await api.getAvailableOnlineStreamDataTypes(id).map(Self.dataTypeName).sorted()
        }
    }

    @objc(getAvailableOfflineRecordingDataTypes:resolver:rejecter:)
    func getAvailableOfflineRecordingDataTypes(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getAvailableOfflineRecordingDataTypes(id).map(Self.dataTypeName).sorted()
        }
    }

    @objc(getAvailableHRServiceDataTypes:resolver:rejecter:)
    func getAvailableHRServiceDataTypes(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject, serialized: false) { api, id in
            try await api.getAvailableHRServiceDataTypes(identifier: id).map(Self.dataTypeName).sorted()
        }
    }

    @objc(requestStreamSettings:feature:resolver:rejecter:)
    func requestStreamSettings(_ deviceId: String, feature: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == feature }) else {
                throw PolarBridgeArgument.invalidDataType(feature)
            }
            let settings = try await api.requestStreamSettings(id, feature: type)
            return settings.settings.sorted { $0.key.rawValue < $1.key.rawValue }.map { setting, values in
                ["id": setting.rawValue, "values": values.sorted()] as [String: Any]
            }
        }
    }

    @objc(requestFullStreamSettings:feature:resolver:rejecter:)
    func requestFullStreamSettings(_ deviceId: String, feature: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == feature }) else {
                throw PolarBridgeArgument.invalidDataType(feature)
            }
            let settings = try await api.requestFullStreamSettings(id, feature: type)
            return settings.settings.sorted { $0.key.rawValue < $1.key.rawValue }.map { setting, values in
                ["id": setting.rawValue, "values": values.sorted()] as [String: Any]
            }
        }
    }

    @objc(requestOfflineRecordingSettings:feature:resolver:rejecter:)
    func requestOfflineRecordingSettings(_ deviceId: String, feature: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == feature }) else {
                throw PolarBridgeArgument.invalidDataType(feature)
            }
            let settings = try await api.requestOfflineRecordingSettings(id, feature: type)
            return settings.settings.sorted { $0.key.rawValue < $1.key.rawValue }.map { setting, values in
                ["id": setting.rawValue, "values": values.sorted()] as [String: Any]
            }
        }
    }

    @objc(requestFullOfflineRecordingSettings:feature:resolver:rejecter:)
    func requestFullOfflineRecordingSettings(_ deviceId: String, feature: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == feature }) else {
                throw PolarBridgeArgument.invalidDataType(feature)
            }
            let settings = try await api.requestFullOfflineRecordingSettings(id, feature: type)
            return settings.settings.sorted { $0.key.rawValue < $1.key.rawValue }.map { setting, values in
                ["id": setting.rawValue, "values": values.sorted()] as [String: Any]
            }
        }
    }

    @objc(isFeatureReady:feature:resolver:rejecter:)
    func isFeatureReady(_ deviceId: String, feature: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let sdkFeature = PolarBleSdkFeature.allCases.first(where: { String(describing: $0).uppercased() == feature }) else {
                throw PolarBridgeArgument.invalidDataType(feature)
            }
            return api.isFeatureReady(id, feature: sdkFeature)
        }
    }

    @objc(setAutomaticReconnection:enabled:resolver:rejecter:)
    func setAutomaticReconnection(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            var api = api
            api.automaticReconnection = enabled
            return nil
        }
    }

    @objc(setPolarFilter:enabled:resolver:rejecter:)
    func setPolarFilter(_ deviceId: String, enabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            api.polarFilter(enabled)
            return nil
        }
    }

    @objc(setUserDeviceLocation:location:resolver:rejecter:)
    func setUserDeviceLocation(_ deviceId: String, location: Double,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let value = Int(exactly: location), (0...255).contains(value) else {
                throw PolarBridgeArgument.invalidDataType("sensor location")
            }
            try await api.setUserDeviceLocation(id, location: value)
            return nil
        }
    }

    @objc(startH10Recording:exerciseId:intervalSeconds:sampleType:resolver:rejecter:)
    func startH10Recording(_ deviceId: String, exerciseId: String, intervalSeconds: Double, sampleType: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard (1...64).contains(exerciseId.utf16.count),
                  let seconds = Int(exactly: intervalSeconds),
                  let interval = RecordingInterval(rawValue: seconds),
                  ["HR", "RR"].contains(sampleType) else {
                throw PolarBridgeArgument.invalidDataType("H10 recording configuration")
            }
            try await api.startRecording(id, exerciseId: exerciseId, interval: interval, sampleType: sampleType == "HR" ? .hr : .rr)
            return nil
        }
    }

    @objc(stopH10Recording:resolver:rejecter:)
    func stopH10Recording(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.stopRecording(id)
            return nil
        }
    }

    @objc(getH10RecordingStatus:resolver:rejecter:)
    func getH10RecordingStatus(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let status = try await api.requestRecordingStatus(id)
            return ["ongoing": status.ongoing, "entryId": status.entryId, "supported": status.supported] as [String: Any]
        }
    }

    @objc(listH10Exercises:resolver:rejecter:)
    func listH10Exercises(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            var entries: [[String: Any]] = []
            for try await entry in api.listExercises(id) {
                entries.append(["path": entry.path, "entryId": entry.entryId, "date": entry.date.timeIntervalSince1970 * 1000])
            }
            return entries
        }
    }

    @objc(fetchH10Exercise:path:resolver:rejecter:)
    func fetchH10Exercise(_ deviceId: String, path: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            for try await entry in api.listExercises(id) where entry.path == path {
                let exercise = try await api.fetchExercise(id, entry: entry)
                return ["interval": exercise.interval, "samples": exercise.samples] as [String: Any]
            }
            throw PolarBridgeArgument.invalidDataType("exercise path was not found")
        }
    }

    @objc(removeH10Exercise:path:resolver:rejecter:)
    func removeH10Exercise(_ deviceId: String, path: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            for try await entry in api.listExercises(id) where entry.path == path {
                try await api.removeExercise(id, entry: entry)
                return nil
            }
            throw PolarBridgeArgument.invalidDataType("exercise path was not found")
        }
    }

    @objc(listOfflineExercisesV2:directoryPath:resolver:rejecter:)
    func listOfflineExercisesV2(_ deviceId: String, directoryPath: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            var entries: [[String: Any]] = []
            for try await entry in api.listOfflineExercisesV2(identifier: id, directoryPath: directoryPath) {
                entries.append(["path": entry.path, "entryId": entry.entryId, "date": entry.date.timeIntervalSince1970 * 1000])
            }
            return entries
        }
    }

    @objc(fetchOfflineExerciseV2:path:directoryPath:resolver:rejecter:)
    func fetchOfflineExerciseV2(_ deviceId: String, path: String, directoryPath: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            for try await entry in api.listOfflineExercisesV2(identifier: id, directoryPath: directoryPath) where entry.path == path {
                let exercise = try await api.fetchOfflineExerciseV2(identifier: id, entry: entry)
                return ["interval": exercise.interval, "samples": exercise.samples] as [String: Any]
            }
            throw PolarBridgeArgument.invalidDataType("exercise path was not found")
        }
    }

    @objc(removeOfflineExerciseV2:path:directoryPath:resolver:rejecter:)
    func removeOfflineExerciseV2(_ deviceId: String, path: String, directoryPath: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            for try await entry in api.listOfflineExercisesV2(identifier: id, directoryPath: directoryPath) where entry.path == path {
                try await api.removeOfflineExerciseV2(identifier: id, entry: entry)
                return nil
            }
            throw PolarBridgeArgument.invalidDataType("exercise path was not found")
        }
    }

    @objc(startOfflineExerciseV2:sportId:resolver:rejecter:)
    func startOfflineExerciseV2(_ deviceId: String, sportId: Double,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let raw = Int(exactly: sportId), let profile = PolarExerciseSession.SportProfile(rawValue: raw) else {
                throw PolarBridgeArgument.invalidSportId
            }
            let start = try await api.startOfflineExerciseV2(identifier: id, sportProfile: profile)
            return ["result": String(describing: start.result).lowercased(), "directoryPath": start.directoryPath]
        }
    }

    private static func calendarDay(_ date: Date) -> String {
        dayFormatter().string(from: date)
    }

    private static func dayFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private static func parseDateRange(_ from: String, _ to: String) throws -> (Date, Date) {
        let formatter = dayFormatter()
        guard let start = formatter.date(from: from), let end = formatter.date(from: to),
              formatter.string(from: start) == from, formatter.string(from: end) == to, start <= end else {
            throw PolarBridgeArgument.invalidDataType("expected an ordered date range in YYYY-MM-DD format")
        }
        return (start, end)
    }

    @objc(getSleepRecordingStatus:resolver:rejecter:)
    func getSleepRecordingStatus(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            String(describing: try await api.getSleepRecordingStatus(identifier: id)).uppercased()
        }
    }

    @objc(getSteps:fromDate:toDate:resolver:rejecter:)
    func getSteps(_ deviceId: String, fromDate: String, toDate: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let dates = try Self.parseDateRange(fromDate, toDate)
            let data = try await api.getSteps(identifier: id, fromDate: dates.0, toDate: dates.1)
            return data.map { ["date": Self.calendarDay($0.date), "steps": $0.steps] as [String: Any] }
        }
    }

    @objc(getDistance:fromDate:toDate:resolver:rejecter:)
    func getDistance(_ deviceId: String, fromDate: String, toDate: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let dates = try Self.parseDateRange(fromDate, toDate)
            let data = try await api.getDistance(identifier: id, fromDate: dates.0, toDate: dates.1)
            return data.map { ["date": Self.calendarDay($0.date), "distanceMeters": $0.distanceMeters] as [String: Any] }
        }
    }

    @objc(getCalories:fromDate:toDate:caloriesType:resolver:rejecter:)
    func getCalories(_ deviceId: String, fromDate: String, toDate: String, caloriesType: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let dates = try Self.parseDateRange(fromDate, toDate)
            guard let kind = CaloriesType.allCases.first(where: { $0.displayName.uppercased() == caloriesType }) else {
                throw PolarBridgeArgument.invalidDataType(caloriesType)
            }
            let data = try await api.getCalories(identifier: id, fromDate: dates.0, toDate: dates.1, caloriesType: kind)
            return data.map { ["date": Self.calendarDay($0.date), "calories": $0.calories] as [String: Any] }
        }
    }

    @objc(getOfflineRecordingTriggerSetup:resolver:rejecter:)
    func getOfflineRecordingTriggerSetup(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let trigger = try await api.getOfflineRecordingTriggerSetup(id)
            let mode: String
            switch trigger.triggerMode {
            case .triggerDisabled: mode = "TRIGGER_DISABLED"
            case .triggerSystemStart: mode = "TRIGGER_SYSTEM_START"
            case .triggerExerciseStart: mode = "TRIGGER_EXERCISE_START"
            @unknown default: mode = "UNKNOWN"
            }
            let features: [[String: Any]] = trigger.triggerFeatures
                .sorted { Self.dataTypeName($0.key) < Self.dataTypeName($1.key) }
                .map { feature, settings in
                    let values = (settings?.settings ?? [:]).sorted { $0.key.rawValue < $1.key.rawValue }
                    return ["type": Self.dataTypeName(feature),
                            "settings": values.map { ["id": $0.key.rawValue, "values": $0.value.sorted()] as [String: Any] }]
                }
            return ["mode": mode, "features": features] as [String: Any]
        }
    }

    @objc(checkFirmwareUpdate:resolver:rejecter:)
    func checkFirmwareUpdate(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            for try await result in api.checkFirmwareUpdate(id) {
                switch result {
                case let .checkFwUpdateAvailable(version, mandatory):
                    return ["status": "AVAILABLE", "version": version, "mandatory": mandatory ?? false, "details": ""] as [String: Any]
                case let .checkFwUpdateNotAvailable(details):
                    return ["status": "UNAVAILABLE", "version": "", "mandatory": false, "details": details] as [String: Any]
                case let .checkFwUpdateFailed(details):
                    return ["status": "FAILED", "version": "", "mandatory": false, "details": details] as [String: Any]
                @unknown default:
                    break
                }
            }
            throw PolarBridgeArgument.invalidDataType("firmware check returned no result")
        }
    }

    @objc(updateFirmware:firmwareUrl:resolver:rejecter:)
    func updateFirmware(_ deviceId: String, firmwareUrl: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let stream: AsyncThrowingStream<FirmwareUpdateStatus, Error>
            if firmwareUrl.isEmpty {
                stream = api.updateFirmware(id)
            } else {
                guard let url = URL(string: firmwareUrl), url.scheme != nil else {
                    throw PolarBridgeArgument.invalidDataType("firmware URL")
                }
                stream = api.updateFirmware(id, fromFirmwareURL: url)
            }
            var final: FirmwareUpdateStatus?
            for try await result in stream { final = result }
            switch final {
            case let .fwUpdateCompletedSuccessfully(details):
                return ["status": "COMPLETED", "details": details]
            case let .fwUpdateNotAvailable(details):
                return ["status": "UNAVAILABLE", "details": details]
            case let .fwUpdateFailed(details):
                return ["status": "FAILED", "details": details]
            default:
                throw PolarBridgeArgument.invalidDataType("firmware update ended before a result was received")
            }
        }
    }

    @objc(listSplitOfflineRecordings:resolver:rejecter:)
    func listSplitOfflineRecordings(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            var entries: [[String: Any]] = []
            for try await entry in api.listSplitOfflineRecordings(id) {
                entries.append(Self.offlineEntryMap(entry))
            }
            return entries
        }
    }

    @objc(downloadSplitOfflineRecording:path:destinationPath:resolver:rejecter:)
    func downloadSplitOfflineRecording(_ deviceId: String, path: String, destinationPath: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw OfflineTransferError.invalidArgument("A recording path is required")
            }
            let destination = try Self.offlineDestination(destinationPath.isEmpty ? nil : destinationPath, directory: false)
            var selected: PolarOfflineRecordingEntry?
            for try await entry in api.listSplitOfflineRecordings(id) where entry.path == path {
                selected = entry
            }
            guard let entry = selected else { throw OfflineTransferError.notFound(path) }
            let recording = try await api.getSplitOfflineRecord(id, entry: entry, secret: Self.offlineRecordingSecret())
            try await Self.saveOfflineRecording(entry, recording, to: destination)
            return destination.path
        }
    }

    @objc(getNightlyRecharge:fromDate:toDate:resolver:rejecter:)
    func getNightlyRecharge(_ deviceId: String, fromDate: String, toDate: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let dates = try Self.parseDateRange(fromDate, toDate)
            let data = try await api.getNightlyRecharge(identifier: id, fromDate: dates.0, toDate: dates.1)
            return data.map { record in
                var value: [String: Any] = ["createdTimestamp": record.createdTimestamp.timeIntervalSince1970 * 1000]
                value["modifiedTimestamp"] = record.modifiedTimestamp.map { $0.timeIntervalSince1970 * 1000 }
                value["sleepResultDate"] = record.sleepResultDate
                    .flatMap { Calendar(identifier: .gregorian).date(from: $0) }
                    .map(Self.calendarDay)
                value["ansStatus"] = record.ansStatus
                value["recoveryIndicator"] = record.recoveryIndicator
                value["recoveryIndicatorSubLevel"] = record.recoveryIndicatorSubLevel
                value["ansRate"] = record.ansRate
                value["scoreRateObsolete"] = record.scoreRateObsolete
                value["meanNightlyRecoveryRRI"] = record.meanNightlyRecoveryRRI
                value["meanNightlyRecoveryRMSSD"] = record.meanNightlyRecoveryRMSSD
                value["meanNightlyRecoveryRespirationInterval"] = record.meanNightlyRecoveryRespirationInterval
                value["meanBaselineRRI"] = record.meanBaselineRRI
                value["sdBaselineRRI"] = record.sdBaselineRRI
                value["meanBaselineRMSSD"] = record.meanBaselineRMSSD
                value["sdBaselineRMSSD"] = record.sdBaselineRMSSD
                value["meanBaselineRespirationInterval"] = record.meanBaselineRespirationInterval
                value["sdBaselineRespirationInterval"] = record.sdBaselineRespirationInterval
                value["sleepTip"] = record.sleepTip
                value["vitalityTip"] = record.vitalityTip
                value["exerciseTip"] = record.exerciseTip
                return value
            }
        }
    }

    private static func exactNonnegativeInt(_ value: Double) throws -> Int {
        guard let number = Int32(exactly: value), number >= 0 else {
            throw PolarBridgeArgument.invalidDataType("expected a nonnegative 32-bit integer")
        }
        return Int(number)
    }

    @objc(setLedConfig:sdkModeLedEnabled:ppiModeLedEnabled:resolver:rejecter:)
    func setLedConfig(_ deviceId: String, sdkModeLedEnabled: Bool, ppiModeLedEnabled: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let config = LedConfig(sdkModeLedEnabled: sdkModeLedEnabled, ppiModeLedEnabled: ppiModeLedEnabled)
            try await api.setLedConfig(id, ledConfig: config)
            return nil
        }
    }

    @objc(getWatchFaceConfig:resolver:rejecter:)
    func getWatchFaceConfig(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getWatchFaceConfig(id).enabledComplications.map(\.complicationId)
        }
    }

    @objc(setWatchFaceConfig:complicationIds:resolver:rejecter:)
    func setWatchFaceConfig(_ deviceId: String, complicationIds: [String],
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let complications = try complicationIds.map { value in
                guard let complication = PolarWatchFaceComplication.allCases.first(where: { $0.complicationId == value }) else {
                    throw PolarBridgeArgument.invalidDataType(value)
                }
                return complication
            }
            try await api.setWatchFaceConfig(id, config: PolarWatchFaceConfig(enabledComplications: complications))
            return nil
        }
    }

    @objc(exportDeviceLogs:resolver:rejecter:)
    func exportDeviceLogs(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.exportDeviceLogs(id).map { ["path": $0.path, "dataBase64": $0.data.base64EncodedString()] }
        }
    }

    @objc(requestDerivedMeasurementGroupIds:sourceType:resolver:rejecter:)
    func requestDerivedMeasurementGroupIds(_ deviceId: String, sourceType: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == sourceType }) else {
                throw PolarBridgeArgument.invalidDataType(sourceType)
            }
            return try await api.requestDerivedMeasurementGroupIds(id, sourceType: type).sorted()
        }
    }

    @objc(requestDerivedMeasurementSettingsGroup:groupId:resolver:rejecter:)
    func requestDerivedMeasurementSettingsGroup(_ deviceId: String, groupId: Double,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            let group = try await api.requestDerivedMeasurementSettingsGroup(id, groupId: Self.exactNonnegativeInt(groupId))
            return [
                "groupId": group.groupId,
                "sourceTypes": group.sourceTypes.map(Self.dataTypeName).sorted(),
                "sourceSampleRates": group.sourceSampleRates.sorted(),
                "timeWindowOptions": group.timeWindowOptions.sorted(),
                "supportedMethods": group.supportedMethods.map(\.rawValue).sorted()
            ] as [String: Any]
        }
    }

    @objc(startDerivedOfflineRecording:groupId:sourceType:sampleRate:timeWindowMs:selectedMethods:resolver:rejecter:)
    func startDerivedOfflineRecording(_ deviceId: String, groupId: Double, sourceType: String, sampleRate: Double, timeWindowMs: Double, selectedMethods: [NSNumber],
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let type = PolarDeviceDataType.allCases.first(where: { Self.dataTypeName($0) == sourceType }),
                  sampleRate > 0, timeWindowMs > 0, !selectedMethods.isEmpty else {
                throw PolarBridgeArgument.invalidDataType("derived measurement settings")
            }
            let methods = try selectedMethods.map { value in
                let raw = try Self.exactNonnegativeInt(value.doubleValue)
                guard let method = PolarDerivedMeasurementMethod(rawValue: raw) else {
                    throw PolarBridgeArgument.invalidDataType("derived measurement method \(raw)")
                }
                return method
            }
            let settings = try PolarDerivedMeasurementSettings(
                groupId: Self.exactNonnegativeInt(groupId), sourceMeasurementType: type,
                sourceSampleRate: Self.exactNonnegativeInt(sampleRate), timeWindowMs: Self.exactNonnegativeInt(timeWindowMs),
                selectedMethods: Set(methods)
            )
            try await api.startDerivedOfflineRecording(id, settings: settings, secret: Self.offlineRecordingSecret())
            return nil
        }
    }

    @objc(stopDerivedOfflineRecording:resolver:rejecter:)
    func stopDerivedOfflineRecording(_ deviceId: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.stopDerivedOfflineRecording(id)
            return nil
        }
    }

    @objc(getFileList:directoryPath:recurseDeep:resolver:rejecter:)
    func getFileList(_ deviceId: String, directoryPath: String, recurseDeep: Bool,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.getFileList(identifier: id, directoryPath: directoryPath, recurseDeep: recurseDeep)
        }
    }

    @objc(readDeviceFile:path:resolver:rejecter:)
    func readDeviceFile(_ deviceId: String, path: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.readFile(identifier: id, filePath: path)?.base64EncodedString()
        }
    }

    @objc(writeDeviceFile:path:dataBase64:resolver:rejecter:)
    func writeDeviceFile(_ deviceId: String, path: String, dataBase64: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            guard let data = Data(base64Encoded: dataBase64) else {
                throw PolarBridgeArgument.invalidDataType("expected Base64 file content")
            }
            try await api.writeFile(identifier: id, filePath: path, fileData: data)
            return nil
        }
    }

    @objc(deleteDeviceFileOrDirectory:path:resolver:rejecter:)
    func deleteDeviceFileOrDirectory(_ deviceId: String, path: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.deleteFileOrDirectory(identifier: id, filePath: path)
            return nil
        }
    }

    @objc(createDeviceFolder:path:resolver:rejecter:)
    func createDeviceFolder(_ deviceId: String, path: String,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        sdkRequest(deviceId, resolve, reject) { api, id in
            try await api.createFolder(identifier: id, folderPath: path)
            return nil
        }
    }

    @objc(startSensorStream:deviceId:sensor:)
    func startSensorStream(_ subscriptionId: String, deviceId: String, sensor: String) {
        DispatchQueue.main.async { [self] in
            guard sensorStreams[subscriptionId] == nil else { return }
            let api = runtime.api
            let identifier = runtime.sdkIdentifier(for: deviceId)
            sensorStreams[subscriptionId] = Task { @MainActor [weak self] in
                let emit: ([[String: Any]]) -> Void = { [weak self] samples in
                    guard !Task.isCancelled else { return }
                    self?.sendEvent(withName: PolarEvent.PolarSensorStream.rawValue,
                                    body: ["subscriptionId": subscriptionId, "samples": samples])
                }
                var terminal: [String: Any] = ["subscriptionId": subscriptionId, "complete": true]
                do {
                    try await Self.collectSensor(api, identifier, sensor, emit)
                } catch {
                    terminal["error"] = error.localizedDescription
                }
                guard !Task.isCancelled else { return }
                self?.sensorStreams.removeValue(forKey: subscriptionId)
                self?.sendEvent(withName: PolarEvent.PolarSensorStream.rawValue, body: terminal)
            }
        }
    }

    override func invalidate() {
        Task { @MainActor in
            for download in activeDownloads.values { download.cancel() }
            for stream in sensorStreams.values { stream.cancel() }
            sensorStreams.removeAll()
        }
        super.invalidate()
    }

    @objc(stopSensorStream:)
    func stopSensorStream(_ subscriptionId: String) {
        DispatchQueue.main.async { [self] in sensorStreams.removeValue(forKey: subscriptionId)?.cancel() }
    }

    private static func collectSensor(
        _ api: PolarBleApi, _ id: String, _ sensor: String, _ emit: ([[String: Any]]) -> Void
    ) async throws {
        if sensor == "HR_BROADCAST" {
            let ids: Set<String>? = id.isEmpty ? nil : [id]
            for try await data in api.startListenForPolarHrBroadcasts(ids) {
                emit([["deviceId": data.deviceInfo.deviceId, "hr": data.hr, "batteryStatus": data.batteryStatus]])
            }
            return
        }
        if sensor == "PPI" {
            for try await data in api.startPpiStreaming(id) {
                emit(data.samples.map {
                    ["timestamp": String($0.timeStamp), "hr": $0.hr, "ppi": $0.ppInMs,
                     "errorEstimate": $0.ppErrorEstimate, "blockerBit": $0.blockerBit != 0,
                     "skinContactStatus": $0.skinContactStatus != 0,
                     "skinContactSupported": $0.skinContactSupported != 0]
                })
            }
            return
        }

        guard let type = PolarDeviceDataType.allCases.first(where: { dataTypeName($0) == sensor }) else {
            throw PolarBridgeArgument.invalidDataType(sensor)
        }
        let settings = try await api.requestStreamSettings(id, feature: type).maxSettings()
        switch type {
        case .ecg:
            for try await data in api.startEcgStreaming(id, settings: settings) {
                emit(data.map { ["timestamp": String($0.timeStamp), "voltage": $0.voltage] })
            }
        case .magnetometer:
            for try await data in api.startMagnetometerStreaming(id, settings: settings) {
                emit(data.map { ["timestamp": String($0.timeStamp), "x": $0.x, "y": $0.y, "z": $0.z] })
            }
        case .pressure:
            for try await data in api.startPressureStreaming(id, settings: settings) {
                emit(data.samples.map { ["timestamp": String($0.timeStamp), "pressure": $0.pressure] })
            }
        case .temperature, .skinTemperature:
            let stream = type == .temperature
                ? api.startTemperatureStreaming(id, settings: settings)
                : api.startSkinTemperatureStreaming(id, settings: settings)
            for try await data in stream {
                emit(data.samples.map { ["timestamp": String($0.timeStamp), "temperature": $0.temperature] })
            }
        default:
            throw PolarBridgeArgument.invalidDataType(sensor)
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
                    if Task.isCancelled { return }
                    NSLog("PolarBridge: Device found \(polarDeviceInfo.deviceId)")

                    let device: [String: Any] = [
                        "deviceId": polarDeviceInfo.deviceId,
                        "address": polarDeviceInfo.address.uuidString,
                        "rssi": polarDeviceInfo.rssi,
                        "name": polarDeviceInfo.name,
                        "isConnectable": polarDeviceInfo.connectable
                    ]

                    self.sendEvent(withName: PolarEvent.onDeviceFound.rawValue, body: device)
                }
                if Task.isCancelled { return }
                NSLog("PolarBridge: Scan complete")
                self.sendEvent(withName: PolarEvent.onScanComplete.rawValue, body: ["message": "Scan complete"])
            } catch {
                if Task.isCancelled { return }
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
        emitDeviceState(identifier, state: "capabilitiesChanged")
    }

    fileprivate func emitDeviceState(_ deviceId: String, state: String, address: String? = nil) {
        var body = ["deviceId": deviceId, "state": state]
        body["address"] = address
        sendEvent(withName: PolarEvent.PolarDeviceState.rawValue, body: body)
    }

    fileprivate func rejectPendingConnection(_ info: PolarDeviceInfo) {
        guard let identifier = pendingConnectionID,
              identifier.caseInsensitiveCompare(info.deviceId) == .orderedSame ||
              identifier.caseInsensitiveCompare(info.address.uuidString) == .orderedSame else { return }
        pendingRejecter?("DEVICE_DISCONNECTED", "Polar device disconnected before the connection was ready", nil)
        pendingResolver = nil
        pendingRejecter = nil
        pendingConnectionID = nil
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
                .feature_polar_device_time_setup, .feature_polar_h10_exercise_recording,
                .feature_polar_training_data, .feature_polar_offline_exercise_v2,
                .feature_polar_sleep_data, .feature_polar_device_control,
                .feature_polar_features_configuration_service, .feature_polar_activity_data,
                .feature_polar_firmware_update, .feature_polar_file_transfer,
                .feature_polar_watch_faces_configuration, .feature_polar_led_animation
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
        bridge?.emitDeviceState(info.deviceId, state: "connected", address: info.address.uuidString)
        NSLog("Polar: device connected: %@", info.deviceId)
    }

    func deviceDisconnected(_ info: PolarDeviceInfo, info disconnectInfo: PolarBleDisconnectInfo) {
        if connected?.address == info.address { connected = nil }
        bridge?.rejectPendingConnection(info)
        bridge?.emitDeviceState(info.deviceId, state: "disconnected", address: info.address.uuidString)
        if let intent, matches(info, intent.deviceID) {
            recoveryConnectRequested = false
            Stream.allCases.forEach(stopManager)
        }
    }

    func bleSdkFeatureReady(_ identifier: String, feature: PolarBleSdkFeature) {
        bridge?.emitDeviceState(identifier, state: "capabilitiesChanged")
        resumeReadyStreams()
    }
}
