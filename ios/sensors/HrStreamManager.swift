import Foundation
import PolarBleSdk
import React

class HrStreamManager {

    weak var bridge: PolarBridge?
    private var api: PolarBleApi?

    private var hrTask: Task<Void, Never>?
    private var isHrStreaming = false

    private var hrBuffer: [[String: Any]] = []
    private let hrBufferQueue = DispatchQueue(label: "com.polarbridge.hrBufferQueue")
    private var hrFlushTimer: Timer?

    private let SENSOR_BUFFER_MS: TimeInterval = 10_000

    init(api: PolarBleApi?, bridge: PolarBridge? = nil) {
        self.api = api
        self.bridge = bridge
    }

    // MARK: - Public API

    func fetchHrData(_ deviceId: String, bufferMs: NSNumber?, recordingDeviceID: String? = nil,
                          resume: Bool = false) {
        NSLog("HrStreamManager: Fetch HR Data called on: \(deviceId) bufferMs: \(String(describing: bufferMs))")

        let resolvedBufferMs: TimeInterval
        if let number = bufferMs, !(number is NSNull) {
            resolvedBufferMs = number.doubleValue >= 0 ? number.doubleValue : SENSOR_BUFFER_MS
        } else {
            resolvedBufferMs = SENSOR_BUFFER_MS
        }

        guard let api = api else {
            NSLog("HrStreamManager: Polar API not initialized")
            return
        }

        // Stop if already running
        if isHrStreaming {
            if recordingDeviceID != nil { return }
            disposeHrStream()

            bridge?.sendEvent(
                withName: PolarEvent.PolarHrComplete.rawValue,
                body: ["message": "HR Stream stopped"]
            )
            return
        }

        isHrStreaming = true
        startHrFlushTimer(bufferMs: resolvedBufferMs)

        hrTask = Task { @MainActor [weak self] in
            guard let self = self else { return }

            do {
                let stream = api.startHrStreaming(deviceId)

                for try await hrData in stream {
                    if Task.isCancelled { break }

                    self.hrBufferQueue.async {
                        var events: [[String: Any]] = []
                        for sample in hrData {
                            NSLog("PolarBridge HR bpm: \(sample.hr), \(Date().formatted(.iso8601))")
                            var event: [String: Any] = [:]
                            event["hr"] = sample.hr
                            event["rrsMs"] = sample.rrsMs
                            event["rrAvailable"] = sample.rrAvailable
                            event["contactStatus"] = sample.contactStatus
                            event["contactStatusSupported"] = sample.contactStatusSupported
                            event["timestamp"] = Date().timeIntervalSince1970 * 1000

                            events.append(event)
                        }
                        do {
                            try PolarBatchStore.shared.append(deviceID: recordingDeviceID ?? deviceId,
                                event: .PolarHrData, samples: events)
                        } catch {
                            DispatchQueue.main.async {
                                self.bridge?.sendEvent(withName: PolarEvent.PolarRecordingError.rawValue,
                                    body: ["deviceId": deviceId, "error": error.localizedDescription])
                            }
                        }
                        self.hrBuffer.append(contentsOf: events)
                    }
                }

                guard !Task.isCancelled else { return }
                self.stopHrFlushTimer()
                self.flushHrBuffer()
                self.isHrStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarHrComplete.rawValue,
                    body: ["message": "HR stream complete"]
                )

                self.hrTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.stopHrFlushTimer()
                self.flushHrBuffer()
                self.isHrStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarHrError.rawValue,
                    body: ["error": error.localizedDescription]
                )

                self.hrTask = nil
            }
        }
    }

    func disposeHrStream() {
        isHrStreaming = false
        hrTask?.cancel()
        hrTask = nil
        hrBufferQueue.sync {} // Finish writes queued by the cancelled task.
        stopHrFlushTimer()
        flushHrBuffer()
    }

    // MARK: - Buffer

    private func startHrFlushTimer(bufferMs: TimeInterval) {
        stopHrFlushTimer()

        let intervalSeconds = bufferMs / 1000.0

        DispatchQueue.main.async {
            self.hrFlushTimer = Timer(
                timeInterval: intervalSeconds,
                repeats: true
            ) { [weak self] _ in
                self?.flushHrBuffer()
            }

            RunLoop.main.add(self.hrFlushTimer!, forMode: .common)
        }
    }

    private func stopHrFlushTimer() {
        DispatchQueue.main.async {
            self.hrFlushTimer?.invalidate()
            self.hrFlushTimer = nil
        }
    }

    private func flushHrBuffer() {
        hrBufferQueue.async {
            guard !self.hrBuffer.isEmpty else { return }

            let events = self.hrBuffer
            self.hrBuffer.removeAll()

            DispatchQueue.main.async {
                for event in events {
                    self.bridge?.sendEvent(
                        withName: PolarEvent.PolarHrData.rawValue,
                        body: event
                    )
                }
            }
        }
    }
}
