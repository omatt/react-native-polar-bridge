import Foundation

final class PolarBatchStore {
    static let shared = PolarBatchStore()

    private let queue = DispatchQueue(label: "com.polarbridge.recordings")
    private let activeKey = "com.polarbridge.activeRecording"
    private let chunkSize = 64 * 1024
    private let defaults: UserDefaults
    private let directory: URL?
    private var writer: FileHandle?
    private var writtenEvents = Set<String>()

    init(defaults: UserDefaults = .standard, directory: URL? = nil) {
        self.defaults = defaults
        self.directory = directory
    }

    private var active: [String: String]? {
        defaults.dictionary(forKey: activeKey) as? [String: String]
    }

    private func fileURL(_ id: String) throws -> URL {
        guard let uuid = UUID(uuidString: id) else {
            throw failure("Invalid recording session ID")
        }
        let root = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
            in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("PolarRecordings", isDirectory: true)
        return root.appendingPathComponent(uuid.uuidString).appendingPathExtension("jsonl")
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
            defaults.set(["deviceId": deviceID, "sessionId": id], forKey: activeKey)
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
            defaults.set(["deviceId": deviceID, "sessionId": sessionID], forKey: activeKey)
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
            defaults.removeObject(forKey: activeKey)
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
            var cursor = end
            var completeEnd: UInt64 = 0
            while cursor > 0 {
                let start = cursor - min(cursor, UInt64(chunkSize))
                try handle.seek(toOffset: start)
                let bytes = try handle.read(upToCount: Int(cursor - start)) ?? Data()
                if let newline = bytes.lastIndex(of: 0x0A) {
                    completeEnd = start + UInt64(newline - bytes.startIndex) + 1
                    break
                }
                cursor = start
            }
            if completeEnd < end { try handle.truncate(atOffset: completeEnd) }
            try handle.seek(toOffset: completeEnd)
            writer = handle
            return handle
        } catch {
            try? handle.close()
            throw error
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
