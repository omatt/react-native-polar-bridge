import Foundation
import PolarBleSdk

enum OfflineTransferError: Error {
    case invalidArgument(String)
    case notFound(String)
    case incomplete
    case file(String, Error)
}

struct OfflineBatchFailure: Error {
    let recordingPath: String
    let completedPaths: [String]
    let cause: Error
}

extension PolarBridge {
    static func offlineDestination(_ path: String?, directory: Bool) throws -> URL {
        if let path {
            guard path.hasPrefix("/"), !path.contains("\u{0}") else {
                let kind = directory ? "directory" : "file"
                throw OfflineTransferError.invalidArgument("Destination must be an absolute \(kind) path")
            }
            var isDirectory: ObjCBool = false
            if directory, FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
               !isDirectory.boolValue {
                throw OfflineTransferError.invalidArgument("Download destination is not a directory: \(path)")
            }
            return URL(fileURLWithPath: path, isDirectory: directory)
        }

        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
        let recordings = documents.appendingPathComponent("polar-recordings", isDirectory: true)
        return directory ? recordings : recordings.appendingPathComponent(UUID().uuidString + ".json", isDirectory: false)
    }

    static func saveOfflineRecording(_ entry: PolarOfflineRecordingEntry, _ recording: PolarOfflineRecordingData,
                                     to destination: URL) async throws {
        try Task.checkCancellation()
        let writer = Task.detached(priority: .utility) {
            do {
                try OfflineRecordingFile.write(entry, recording, to: destination)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw OfflineTransferError.file(destination.path, error)
            }
        }
        try await withTaskCancellationHandler {
            try await writer.value
        } onCancel: {
            writer.cancel()
        }
    }
}

private struct OfflineRecordingFile {
    private let file: FileHandle
    private var buffer = Data()

    static func write(_ entry: PolarOfflineRecordingEntry, _ recording: PolarOfflineRecordingData,
                      to destination: URL) throws {
        let manager = FileManager.default
        let parent = destination.deletingLastPathComponent()
        try manager.createDirectory(at: parent, withIntermediateDirectories: true)
        let temporary = parent.appendingPathComponent(".polar-\(UUID().uuidString).part")
        defer { try? manager.removeItem(at: temporary) }
        guard manager.createFile(atPath: temporary.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        let file = try FileHandle(forWritingTo: temporary)
        defer { try? file.close() }
        var writer = OfflineRecordingFile(file: file)
        try writer.writeRecording(entry, recording)
        try writer.flush()
        try file.close()

        try Task.checkCancellation()
        // Rename in the destination directory so readers see only complete JSON files.
        try temporary.withUnsafeFileSystemRepresentation { source in
            try destination.withUnsafeFileSystemRepresentation { target in
                guard let source, let target else { throw CocoaError(.fileWriteInvalidFileName) }
                if rename(source, target) != 0 {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }

    private mutating func writeRecording(_ entry: PolarOfflineRecordingEntry,
                                         _ recording: PolarOfflineRecordingData) throws {
        switch recording {
        case let .accOfflineRecordingData(samples, start, settings):
            try writeSamples(entry, start, settings, samples) { Self.vector($0.timeStamp, $0.x, $0.y, $0.z) }
        case let .gyroOfflineRecordingData(samples, start, settings):
            try writeSamples(entry, start, settings, samples) { Self.vector($0.timeStamp, $0.x, $0.y, $0.z) }
        case let .magOfflineRecordingData(samples, start, settings):
            try writeSamples(entry, start, settings, samples) { Self.vector($0.timeStamp, $0.x, $0.y, $0.z) }
        case let .derivedAccOfflineRecordingData(data, start, settings):
            try writeSamples(entry, start, settings, data.samples) { sample in
                let methods = sample.activeMethods.sorted { $0.rawValue < $1.rawValue }
                let values = sample.methodValues.map { (Self.derivedMethodName($0.key), $0.value) }
                return ["timeStamp": String(sample.timeStamp),
                        "activeMethods": methods.map(Self.derivedMethodName),
                        "methodValues": Dictionary(uniqueKeysWithValues: values)]
            }
        case let .hrOfflineRecordingData(samples, start):
            try writeSamples(entry, start, nil, samples) {
                ["hr": $0.hr, "correctedHr": $0.correctedHr, "ppgQuality": $0.ppgQuality,
                 "rrs": [Int](), "rrsMs": $0.rrsMs, "rrAvailable": $0.rrAvailable,
                 "contactStatus": $0.contactStatus, "contactStatusSupported": $0.contactStatusSupported]
            }
        case let .ppgOfflineRecordingData(data, start, settings):
            try writeSamples(entry, start, settings, data.samples, ppgType: Self.ppgName(data.type)) {
                ["timeStamp": String($0.timeStamp), "channelSamples": $0.channelSamples,
                 "statusBits": $0.statusBits ?? []]
            }
        case let .ppiOfflineRecordingData(data, start):
            try writeSamples(entry, start, nil, data.samples) {
                ["timeStamp": String($0.timeStamp), "ppi": $0.ppInMs, "errorEstimate": $0.ppErrorEstimate,
                 "hr": $0.hr, "blockerBit": $0.blockerBit != 0,
                 "skinContactStatus": $0.skinContactStatus != 0, "skinContactSupported": $0.skinContactSupported != 0]
            }
        case let .temperatureOfflineRecordingData(data, start), let .skinTemperatureOfflineRecordingData(data, start):
            try writeSamples(entry, start, nil, data.samples) {
                ["timeStamp": String($0.timeStamp), "temperature": $0.temperature]
            }
        case let .emptyData(start):
            try writeSamples(entry, start, nil, [[String: Any]]()) { $0 }
        }
    }

    private mutating func writeSamples<Sample>(
        _ entry: PolarOfflineRecordingEntry, _ start: Date, _ settings: PolarSensorSetting?,
        _ samples: [Sample], ppgType: String? = nil, encode: (Sample) -> [String: Any]
    ) throws {
        let formatter = ISO8601DateFormatter()
        if start.timeIntervalSince1970.rounded(.towardZero) != start.timeIntervalSince1970 {
            formatter.formatOptions.insert(.withFractionalSeconds)
        }
        var header: [String: Any] = [
            "path": entry.path, "type": Self.androidName(entry.type), "startTime": formatter.string(from: start)
        ]
        if let settings {
            let values = settings.settings.map { (Self.androidName($0.key), $0.value.sorted()) }
            header["settings"] = Dictionary(uniqueKeysWithValues: values)
        }
        header["ppgType"] = ppgType

        var metadata = try JSONSerialization.data(withJSONObject: header)
        metadata.removeLast() // Append the samples array before the closing brace.
        try append(metadata)
        try append(Data(",\"samples\":[".utf8))
        for (index, sample) in samples.enumerated() {
            if index != 0 { try append(Data([0x2C])) }
            try append(JSONSerialization.data(withJSONObject: encode(sample)))
        }
        try append(Data("]}".utf8))
    }

    private mutating func append(_ data: Data) throws {
        buffer.append(data)
        if buffer.count >= 64 * 1024 { try flush() }
    }

    private mutating func flush() throws {
        try Task.checkCancellation()
        try file.write(contentsOf: buffer)
        buffer.removeAll(keepingCapacity: true)
    }

    private static func vector<T: Numeric>(_ time: UInt64, _ x: T, _ y: T, _ z: T) -> [String: Any] {
        ["timeStamp": String(time), "x": x, "y": y, "z": z]
    }

    private static func androidName<T>(_ value: T) -> String {
        String(describing: value)
            .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1_$2", options: .regularExpression)
            .uppercased()
    }

    private static func derivedMethodName(_ method: PolarDerivedMeasurementMethod) -> String {
        switch method {
        case .downsample: return "DOWNSAMPLE"
        case .min: return "MIN"
        case .max: return "MAX"
        case .avg: return "AVG"
        case .std: return "STD"
        case .norm: return "NORM"
        case .minOfNorms: return "MIN_OF_NORMS"
        case .maxOfNorms: return "MAX_OF_NORMS"
        case .stdOfNorms: return "STD_OF_NORMS"
        case .normOfStds: return "NORM_OF_STDS"
        }
    }

    private static func ppgName(_ type: PpgDataType) -> String {
        switch type {
        case .ppg1: return "SPORT_ID"
        case .ppg3_ambient1: return "PPG3_AMBIENT1"
        case .ppg2: return "FRAME_TYPE_13"
        case .ppg3: return "FRAME_TYPE_9"
        case .ppg17: return "FRAME_TYPE_7"
        case .ppg21: return "FRAME_TYPE_10"
        case .unknown: return "UNKNOWN"
        }
    }
}
