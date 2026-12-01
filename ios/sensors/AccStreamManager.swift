import Foundation
import PolarBleSdk
import React

class AccStreamManager {

    weak var bridge: PolarBridge?
    private var api: PolarBleApi?

    private var accTask: Task<Void, Never>?
    private var isAccStreaming = false

    private var accBuffer: [[String: Any]] = []
    private let accBufferQueue = DispatchQueue(label: "com.polarbridge.accBufferQueue")
    private var accFlushTimer: Timer?

    private let SENSOR_BUFFER_MS: TimeInterval = 10_000

    init(api: PolarBleApi?, bridge: PolarBridge? = nil) {
        self.api = api
        self.bridge = bridge
    }

    // MARK: - Public

    func fetchAccData(_ deviceId: String, bufferMs: NSNumber?, recordingDeviceID: String? = nil,
                          resume: Bool = false) {
        NSLog("AccStreamManager: Fetch ACC Data called on: \(deviceId) bufferMs: \(String(describing: bufferMs))")

        let resolvedBufferMs: TimeInterval
        if let number = bufferMs, !(number is NSNull) {
            resolvedBufferMs = number.doubleValue >= 0 ? number.doubleValue : SENSOR_BUFFER_MS
        } else {
            resolvedBufferMs = SENSOR_BUFFER_MS
        }

        guard let api = api else {
            NSLog("AccStreamManager: Polar API not initialized")
            return
        }

        if isAccStreaming {
            if recordingDeviceID != nil { return }
            disposeAccStream()

            bridge?.sendEvent(
                withName: PolarEvent.PolarAccComplete.rawValue,
                body: ["message": "ACC Stream stopped"]
            )
            return
        }

        isAccStreaming = true
        startAccFlushTimer(bufferMs: resolvedBufferMs)

        accTask = Task { @MainActor [weak self] in
            guard let self = self else { return }

            do {
                if resume {
                    // A restored link can still have the previous process's measurement active.
                    do { try await api.stopStreaming(deviceId, type: .acc) }
                    catch { NSLog("Polar recovery: stop previous Acc measurement: %@", error.localizedDescription) }
                }
                try Task.checkCancellation()
                let settings = try await api.requestStreamSettings(deviceId, feature: .acc)
                try Task.checkCancellation()
                let stream = api.startAccStreaming(deviceId, settings: settings)

                for try await accData in stream {
                    if Task.isCancelled { break }

                    self.accBufferQueue.async {
                        var events: [[String: Any]] = []
                        for sample in accData {
                            var event: [String: Any] = [:]
                            event["accX"] = sample.x
                            event["accY"] = sample.y
                            event["accZ"] = sample.z
                            event["accTimestamp"] = Double(sample.timeStamp)

                            events.append(event)
                        }
                        do {
                            try PolarBatchStore.shared.append(deviceID: recordingDeviceID ?? deviceId,
                                event: .PolarAccData, samples: events)
                        } catch {
                            DispatchQueue.main.async {
                                self.bridge?.sendEvent(withName: PolarEvent.PolarRecordingError.rawValue,
                                    body: ["deviceId": deviceId, "error": error.localizedDescription])
                            }
                        }
                        self.accBuffer.append(contentsOf: events)
                    }
                }

                guard !Task.isCancelled else { return }
                self.stopAccFlushTimer()
                self.flushAccBuffer()
                self.isAccStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarAccComplete.rawValue,
                    body: ["message": "ACC stream complete"]
                )

                self.accTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.stopAccFlushTimer()
                self.flushAccBuffer()
                self.isAccStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarAccError.rawValue,
                    body: ["error": error.localizedDescription]
                )

                self.accTask = nil
            }
        }
    }

    func disposeAccStream() {
        isAccStreaming = false
        accTask?.cancel()
        accTask = nil
        accBufferQueue.sync {} // Finish writes queued by the cancelled task.
        stopAccFlushTimer()
        flushAccBuffer()
    }

    // MARK: - Buffer

    private func startAccFlushTimer(bufferMs: TimeInterval) {
        stopAccFlushTimer()

        let intervalSeconds = bufferMs / 1000.0

        DispatchQueue.main.async {
            self.accFlushTimer = Timer(
                timeInterval: intervalSeconds,
                repeats: true
            ) { [weak self] _ in
                self?.flushAccBuffer()
            }

            RunLoop.main.add(self.accFlushTimer!, forMode: .common)
        }
    }

    private func stopAccFlushTimer() {
        DispatchQueue.main.async {
            self.accFlushTimer?.invalidate()
            self.accFlushTimer = nil
        }
    }

    private func flushAccBuffer() {
        accBufferQueue.async {
            guard !self.accBuffer.isEmpty else { return }

            let events = self.accBuffer
            self.accBuffer.removeAll()

            DispatchQueue.main.async {
                for event in events {
                    self.bridge?.sendEvent(
                        withName: PolarEvent.PolarAccData.rawValue,
                        body: event
                    )
                }
            }
        }
    }
}
