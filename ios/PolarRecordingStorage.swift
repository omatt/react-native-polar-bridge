import Foundation
import React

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
