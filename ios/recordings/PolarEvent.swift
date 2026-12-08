enum PolarEvent: String, CaseIterable {
    case onDeviceFound
    case PolarDeviceState
    case onScanError
    case onScanComplete
    case PolarHrData
    case PolarHrError
    case PolarHrComplete
    case PolarAccData
    case PolarAccError
    case PolarAccComplete
    case PolarGyrData
    case PolarGyrError
    case PolarGyrComplete
    case PolarPpgData
    case PolarPpgError
    case PolarRecordingError
    case PolarOfflineDownloadProgress
    case PolarPpgComplete
    case PolarSensorStream
}
