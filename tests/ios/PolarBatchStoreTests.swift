import Foundation
import XCTest
@testable import PolarRecordings

final class PolarBatchStoreTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var defaults: UserDefaults!
    private var store: PolarBatchStore!

    override func setUpWithError() throws {
        let id = UUID().uuidString
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        suite = "PolarBatchStoreTests.\(id)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store = PolarBatchStore(defaults: defaults, directory: directory)
    }

    override func tearDownWithError() throws {
        store = nil
        defaults.removePersistentDomain(forName: suite)
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    func testReadsBatchesInOrderAcrossPages() throws {
        let id = try store.begin(deviceID: "device")
        try store.append(deviceID: "device", event: .PolarHrData, samples: [["hr": 72]])
        try store.append(deviceID: "another-device", event: .PolarHrData, samples: [["hr": 99]])
        try store.append(deviceID: "device", event: .PolarHrData, samples: [["hr": 74]])
        try store.end(sessionID: id)

        let first = try store.read(sessionID: id, offset: 0, limit: 1)
        let nextOffset = try XCTUnwrap(UInt64(try XCTUnwrap(first["nextOffset"] as? String)))
        let second = try store.read(sessionID: id, offset: nextOffset, limit: 10)

        XCTAssertEqual(heartRates(in: first), [72])
        XCTAssertEqual(heartRates(in: second), [74])
        XCTAssertThrowsError(try store.read(sessionID: id, offset: 1, limit: 1))
    }

    func testResumedRecordingDiscardsIncompleteTail() throws {
        let id = try store.begin(deviceID: "device")
        try store.append(deviceID: "device", event: .PolarHrData, samples: [["hr": 72]])
        try store.end(sessionID: id)

        let url = directory.appendingPathComponent(id).appendingPathExtension("jsonl")
        let writer = try FileHandle(forWritingTo: url)
        try writer.seekToEnd()
        try writer.write(contentsOf: Data("{\"event\":".utf8))
        try writer.close()

        let restarted = PolarBatchStore(defaults: defaults, directory: directory)
        try restarted.resume(sessionID: id, deviceID: "device")
        try restarted.append(deviceID: "device", event: .PolarHrData, samples: [["hr": 75]])
        try restarted.end(sessionID: id)

        let page = try restarted.read(sessionID: id, offset: 0, limit: 10)
        XCTAssertEqual(heartRates(in: page), [72, 75])
    }

    func testActiveSessionRejectsAnotherDeviceAndCannotBeDeleted() throws {
        let id = try store.begin(deviceID: "device")
        XCTAssertEqual(try store.begin(deviceID: "device"), id)
        XCTAssertThrowsError(try store.begin(deviceID: "another-device"))
        XCTAssertThrowsError(try store.remove(sessionID: id))

        try store.end(sessionID: id)
        try store.remove(sessionID: id)
        XCTAssertThrowsError(try store.resume(sessionID: id, deviceID: "device"))
    }

    private func heartRates(in page: [String: Any]) -> [Int] {
        let batches = page["batches"] as? [[String: Any]] ?? []
        return batches.flatMap { batch in
            let samples = batch["samples"] as? [[String: Any]] ?? []
            return samples.compactMap { $0["hr"] as? Int }
        }
    }
}
