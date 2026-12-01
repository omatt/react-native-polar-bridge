import Foundation
import PolarBleSdk
import React

class PpgStreamManager {

    weak var bridge: PolarBridge?
    private var api: PolarBleApi?

    private var ppgTask: Task<Void, Never>?
    private var isPpgStreaming = false

    private var ppgBuffer: [[String: Any]] = []
    private let ppgBufferQueue = DispatchQueue(label: "com.polarbridge.ppgBufferQueue")
    private var ppgFlushTimer: Timer?

    private let SENSOR_BUFFER_MS: TimeInterval = 10_000

    init(api: PolarBleApi?, bridge: PolarBridge? = nil) {
        self.api = api
        self.bridge = bridge
    }

    // MARK: - Public

    func fetchPpgData(_ deviceId: String, bufferMs: NSNumber?, recordingDeviceID: String? = nil,
                          resume: Bool = false) {
        NSLog("PpgStreamManager: Fetch PPG Data called on: \(deviceId) bufferMs: \(String(describing: bufferMs))")

        let resolvedBufferMs: TimeInterval
        if let number = bufferMs, !(number is NSNull) {
            resolvedBufferMs = number.doubleValue >= 0 ? number.doubleValue : SENSOR_BUFFER_MS
        } else {
            resolvedBufferMs = SENSOR_BUFFER_MS
        }

        guard let api = api else {
            NSLog("PpgStreamManager: Polar API not initialized")
            return
        }

        if isPpgStreaming {
            if recordingDeviceID != nil { return }
            disposePpgStream()

            bridge?.sendEvent(
                withName: PolarEvent.PolarPpgComplete.rawValue,
                body: ["message": "PPG Stream stopped"]
            )
            return
        }

        isPpgStreaming = true
        startPpgFlushTimer(bufferMs: resolvedBufferMs)

        ppgTask = Task { @MainActor [weak self] in
            guard let self = self else { return }

            do {
                if resume {
                    // A restored link can still have the previous process's measurement active.
                    do { try await api.stopStreaming(deviceId, type: .ppg) }
                    catch { NSLog("Polar recovery: stop previous Ppg measurement: %@", error.localizedDescription) }
                }
                try Task.checkCancellation()
                let settings = try await api.requestStreamSettings(deviceId, feature: .ppg)
                try Task.checkCancellation()
                let stream = api.startPpgStreaming(deviceId, settings: settings)

                for try await ppgData in stream {
                    if Task.isCancelled { break }

                    if ppgData.type == PpgDataType.ppg3_ambient1 {
                        self.ppgBufferQueue.async {
                            var events: [[String: Any]] = []
                            for sample in ppgData.samples {
                                var event: [String: Any] = [:]

                                event["ppg0"] = "\(sample.channelSamples[0])"
                                event["ppg1"] = "\(sample.channelSamples[1])"
                                event["ppg2"] = "\(sample.channelSamples[2])"
                                event["ambient"] = "\(sample.channelSamples[3])"

                                event["ppgTimestamp"] = Double(sample.timeStamp)

                                events.append(event)
                            }
                            do {
                                try PolarBatchStore.shared.append(deviceID: recordingDeviceID ?? deviceId,
                                    event: .PolarPpgData, samples: events)
                            } catch {
                                DispatchQueue.main.async {
                                    self.bridge?.sendEvent(withName: PolarEvent.PolarRecordingError.rawValue,
                                        body: ["deviceId": deviceId, "error": error.localizedDescription])
                                }
                            }
                            self.ppgBuffer.append(contentsOf: events)
                        }
                    }
                }

                guard !Task.isCancelled else { return }
                self.stopPpgFlushTimer()
                self.flushPpgBuffer()
                self.isPpgStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarPpgComplete.rawValue,
                    body: ["message": "PPG stream complete"]
                )

                self.ppgTask = nil
            } catch {
                guard !Task.isCancelled else { return }
                self.stopPpgFlushTimer()
                self.flushPpgBuffer()
                self.isPpgStreaming = false

                self.bridge?.sendEvent(
                    withName: PolarEvent.PolarPpgError.rawValue,
                    body: ["error": error.localizedDescription]
                )

                self.ppgTask = nil
            }
        }
    }

    func disposePpgStream() {
        isPpgStreaming = false
        ppgTask?.cancel()
        ppgTask = nil
        ppgBufferQueue.sync {} // Finish writes queued by the cancelled task.
        stopPpgFlushTimer()
        flushPpgBuffer()
    }

    // MARK: - Buffer

    private func startPpgFlushTimer(bufferMs: TimeInterval) {
        stopPpgFlushTimer()

        let intervalSeconds = bufferMs / 1000.0

        DispatchQueue.main.async {
            self.ppgFlushTimer = Timer(
                timeInterval: intervalSeconds,
                repeats: true
            ) { [weak self] _ in
                self?.flushPpgBuffer()
            }

            RunLoop.main.add(self.ppgFlushTimer!, forMode: .common)
        }
    }

    private func stopPpgFlushTimer() {
        DispatchQueue.main.async {
            self.ppgFlushTimer?.invalidate()
            self.ppgFlushTimer = nil
        }
    }

    private func flushPpgBuffer() {
        ppgBufferQueue.async {
            guard !self.ppgBuffer.isEmpty else { return }

            let events = self.ppgBuffer
            self.ppgBuffer.removeAll()

            DispatchQueue.main.async {
                for event in events {
                    self.bridge?.sendEvent(
                        withName: PolarEvent.PolarPpgData.rawValue,
                        body: event
                    )
                }
            }
        }
    }
}
