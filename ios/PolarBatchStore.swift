import Foundation
import React

final class PolarBatchStore {
    static let shared = PolarBatchStore()

    private let queue = DispatchQueue(label: "com.polarbridge.recordings")
    private let activeKey = "com.polarbridge.activeRecording"
    private let chunkSize = 64 * 1024
    private var writer: FileHandle?
    private var writtenEvents = Set<String>()

    private var active: [String: String]? {
        UserDefaults.standard.dictionary(forKey: activeKey) as? [String: String]
    }

    private func fileURL(_ id: String) throws -> URL {
        guard let uuid = UUID(uuidString: id) else {
            throw failure("Invalid recording session ID")
        }
        let root = try FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
        return root.appendingPathComponent("PolarRecordings", isDirectory: true)
            .appendingPathComponent(uuid.uuidString).appendingPathExtension("jsonl")
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "PolarBatchStore", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    func begin(deviceID: String) throws -> String {
        try queue.sync {
            if let active {
                guard active["deviceId"] == deviceID, let id = active["sessionId"] else {
                    throw failure("Stop the active recording before starting another")
                }
                return id
            }
            let id = UUID().uuidString
            let url = try fileURL(id)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try Data().write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            UserDefaults.standard.set(["deviceId": deviceID, "sessionId": id], forKey: activeKey)
            return id
        }
    }

    func resume(sessionID: String, deviceID: String) throws {
        try queue.sync {
            let url = try fileURL(sessionID)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw failure("Recording file is missing")
            }
            if let active, active["sessionId"] != sessionID || active["deviceId"] != deviceID {
                throw failure("Another recording session is active")
            }
            UserDefaults.standard.set(["deviceId": deviceID, "sessionId": sessionID], forKey: activeKey)
        }
    }

    func activeSession(for deviceID: String) -> String? {
        queue.sync {
            guard let active, active["deviceId"] == deviceID else { return nil }
            return active["sessionId"]
        }
    }

    func end(sessionID: String) throws {
        try queue.sync {
            guard active?["sessionId"] == sessionID else { return }
            if let writer {
                try writer.synchronize()
                self.writer = nil
                try writer.close()
            }
            writtenEvents.removeAll()
            UserDefaults.standard.removeObject(forKey: activeKey)
        }
    }

    func remove(sessionID: String) throws {
        try queue.sync {
            let url = try fileURL(sessionID)
            guard active?["sessionId"] != url.deletingPathExtension().lastPathComponent else {
                throw failure("Stop the recording before deleting it")
            }
            try FileManager.default.removeItem(at: url)
        }
    }

    func append(deviceID: String, event: PolarEvent, samples: [[String: Any]]) throws {
        try queue.sync {
            guard !samples.isEmpty, let active, active["deviceId"] == deviceID,
                  let id = active["sessionId"] else { return }
            var line = try JSONSerialization.data(withJSONObject: [
                "event": event.rawValue, "samples": samples
            ])
            line.append(0x0A)
            let handle = try openWriter(sessionID: id)
            let start = try handle.offset()
            do {
                try handle.write(contentsOf: line)
                if writtenEvents.insert(event.rawValue).inserted {
                    NSLog("Polar recording: wrote %@ to session %@", event.rawValue, id)
                }
            } catch {
                try? handle.truncate(atOffset: start)
                try? handle.close()
                writer = nil
                throw error
            }
        }
    }

    private func openWriter(sessionID: String) throws -> FileHandle {
        if let writer { return writer }
        let handle = try FileHandle(forUpdating: fileURL(sessionID))
        do {
            let end = try handle.seekToEnd()
            let completeEnd = try completeOffset(handle, end: end)
            if completeEnd < end { try handle.truncate(atOffset: completeEnd) }
            try handle.seek(toOffset: completeEnd)
            writer = handle
            return handle
        } catch {
            try? handle.close()
            throw error
        }
    }

    private func completeOffset(_ handle: FileHandle, end: UInt64) throws -> UInt64 {
        var cursor = end
        while cursor > 0 {
            let start = cursor - min(cursor, UInt64(chunkSize))
            try handle.seek(toOffset: start)
            let bytes = try handle.read(upToCount: Int(cursor - start)) ?? Data()
            if let newline = bytes.lastIndex(of: 0x0A) {
                return start + UInt64(newline - bytes.startIndex) + 1
            }
            cursor = start
        }
        return 0
    }

    func state(sessionID: String) throws -> [String: Any] {
        try queue.sync {
            let url = try fileURL(sessionID)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            return [
                "endOffset": String(try completeOffset(handle, end: end)),
                "active": active?["sessionId"] == url.deletingPathExtension().lastPathComponent
            ]
        }
    }

    func read(sessionID: String, offset: UInt64, limit: Int) throws -> [String: Any] {
        try queue.sync {
            let handle = try FileHandle(forReadingFrom: fileURL(sessionID))
            defer { try? handle.close() }
            guard offset <= (try handle.seekToEnd()) else {
                throw failure("Recording cursor is past the end of the file")
            }
            if offset > 0 {
                try handle.seek(toOffset: offset - 1)
                guard try handle.read(upToCount: 1) == Data([0x0A]) else {
                    throw failure("Recording cursor must follow a complete batch")
                }
            }
            try handle.seek(toOffset: offset)
            var cursor = offset
            var pending = Data()
            var batches: [Any] = []
            while batches.count < limit, let chunk = try handle.read(upToCount: chunkSize),
                  !chunk.isEmpty {
                pending.append(chunk)
                var start = pending.startIndex
                while batches.count < limit, let newline = pending[start...].firstIndex(of: 0x0A) {
                    batches.append(try JSONSerialization.jsonObject(with: pending[start..<newline]))
                    cursor += UInt64(newline - start) + 1
                    start = newline + 1
                }
                pending.removeSubrange(..<start)
            }
            return ["batches": batches, "nextOffset": String(cursor)]
        }
    }
}

@objc(PolarRecordingStorage)
class PolarRecordingStorage: NSObject {
    @objc static func requiresMainQueueSetup() -> Bool { false }

    @objc(begin:resolver:rejecter:)
    func begin(_ deviceID: String, resolver: RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
        respond(resolver, rejecter) { try PolarBatchStore.shared.begin(deviceID: deviceID) }
    }

    @objc(end:resolver:rejecter:)
    func end(_ sessionID: String, resolver: RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
        respond(resolver, rejecter) {
            try PolarBatchStore.shared.end(sessionID: sessionID)
            return nil
        }
    }

    @objc(remove:resolver:rejecter:)
    func remove(_ sessionID: String, resolver: RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
        respond(resolver, rejecter) {
            try PolarBatchStore.shared.remove(sessionID: sessionID)
            return nil
        }
    }

    @objc(state:resolver:rejecter:)
    func state(_ sessionID: String, resolver: RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
        respond(resolver, rejecter) { try PolarBatchStore.shared.state(sessionID: sessionID) }
    }

    @objc(finish:resolver:rejecter:)
    func finish(_ deviceID: String, resolver: @escaping RCTPromiseResolveBlock,
                rejecter: @escaping RCTPromiseRejectBlock) {
        DispatchQueue.main.async {
            do {
                try PolarBluetoothRecovery.finishRecording(deviceID)
                resolver(nil)
            } catch {
                rejecter("POLAR_RECORDING", error.localizedDescription, error)
            }
        }
    }

    @objc(read:offset:limit:resolver:rejecter:)
    func read(_ sessionID: String, offset: String, limit: NSNumber,
              resolver: RCTPromiseResolveBlock, rejecter: RCTPromiseRejectBlock) {
        guard let cursor = UInt64(offset), (1...100).contains(limit.intValue),
              Double(limit.intValue) == limit.doubleValue else {
            rejecter("POLAR_RECORDING", "Invalid recording cursor or page limit", nil)
            return
        }
        respond(resolver, rejecter) {
            try PolarBatchStore.shared.read(sessionID: sessionID, offset: cursor, limit: limit.intValue)
        }
    }

    private func respond(_ resolve: RCTPromiseResolveBlock, _ reject: RCTPromiseRejectBlock,
                         _ operation: () throws -> Any?) {
        do { resolve(try operation()) }
        catch { reject("POLAR_RECORDING", error.localizedDescription, error) }
    }
}
