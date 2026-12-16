import Foundation
import PolarBleSdk

class SensorSettings {

    /// The SDK can report online streaming ready before PMD notifications are enabled.
    static func requestPmdStreamSettings(
        api: PolarBleApi,
        identifier: String,
        feature: PolarDeviceDataType
    ) async throws -> PolarSensorSetting {
        let maxRetries = 20
        let retryDelayNanoseconds: UInt64 = 250_000_000
        var retries = 0

        while true {
            try Task.checkCancellation()
            do {
                return try await api.requestStreamSettings(identifier, feature: feature)
            } catch PolarErrors.notificationNotEnabled where retries < maxRetries {
                retries += 1
                try await Task.sleep(nanoseconds: retryDelayNanoseconds)
            }
        }
    }

    static func requestStreamSettings(
        api: PolarBleApi?,
        identifier: String,
        feature: PolarDeviceDataType
    ) async throws -> PolarSensorSetting {

        guard let api = api else {
            throw NSError(
                domain: "SensorSettings",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Polar API not initialized"]
            )
        }

        let availableSettings = try await api.requestStreamSettings(
            identifier,
            feature: feature
        )

        let allSettings: PolarSensorSetting

        do {
            allSettings = try await api.requestFullStreamSettings(
                identifier,
                feature: feature
            )
        } catch {
            NSLog("Full stream settings NOT available for \(feature). Reason: \(error.localizedDescription)")
            allSettings = try PolarSensorSetting([:])
        }

        if availableSettings.settings.isEmpty {
            throw NSError(
                domain: "SensorSettings",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Settings are not available"]
            )
        }

        NSLog("Feature \(feature) available settings: \(availableSettings.settings)")
        NSLog("Feature \(feature) all settings: \(allSettings.settings)")

        return availableSettings
    }
}
