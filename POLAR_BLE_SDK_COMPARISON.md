# React Native Polar Bridge and Polar BLE SDK feature comparison

This comparison covers `release-0_3_8` at commit `3eff6e0` and Polar BLE SDK **8.5.0**. Android pins 8.5.0, and the iOS podspec uses `~> 8.5.0` with 8.5.0 resolved in the example app. Bridge coverage means the package exposes a JavaScript API backed by a native implementation. Actual availability depends on the Polar model, firmware, and enabled device features. This is a source review without hardware testing.

[Android dependency](android/build.gradle) · [iOS dependency](PolarBridge.podspec) · [iOS lockfile](example/ios/Podfile.lock) · [Polar SDK 8.5.0](https://github.com/polarofficial/polar-ble-sdk/tree/8.5.0) · [Polar device documentation](https://github.com/polarofficial/polar-ble-sdk/tree/8.5.0/documentation/products)

## Features available through the bridge

| Capability | Android | iOS | Bridge API and SDK differences |
| --- | --- | --- | --- |
| Discover, connect, and disconnect | Yes | Yes | `scanDevices`, `connectToDevice`, and `disconnectFromDevice`. Scan results are delivered through `polarEmitter`. The bridge does not expose the SDK’s scan filters, general lifecycle callbacks, or automatic reconnection setting as configurable JavaScript APIs. |
| Battery level and charger state | Yes | Yes | `getBatteryLevel` and `getChargerState`. Charger state depends on device support and can return `UNKNOWN`. |
| Live heart rate, accelerometer, gyroscope, and PPG | Yes | Yes | `fetchHrData`, `fetchAccData`, `fetchGyrData`, and `fetchPpgData`, with corresponding `dispose*Stream` calls and events. JavaScript controls the event batching interval. Native code handles the SDK’s sensor settings. |
| SDK mode | Yes | Yes | `enableSdkMode` and `disableSdkMode`. The SDK’s mode status query is unavailable from JavaScript. |
| Device clock | Yes | Yes | `getDeviceTime` and `setDeviceTime`. The setter uses the phone’s current time and time zone. The SDK also accepts caller-supplied values. |
| Disk space and factory reset | Yes | Yes | `getDiskSpace` and `doFactoryReset`. The bridge preserves pairing information on reset and does not return a completion promise. |
| Start, stop, and trigger device-side recording | Yes | Yes | `startOfflineRecording`, `stopOfflineRecording`, and `setPolarRecordingTrigger`. The bridge accepts HR, ACC, GYR, PPG, MAG, and PPI feature identifiers. Trigger modes include disabled, system start, and exercise start. Native code supplies recording settings and the recording secret. |
| List and download device-side recordings | Yes | Yes | `fetchOfflineRecordings`, `downloadOfflineRecording`, and `downloadAllOfflineRecordings`. Downloads write JSON to app storage and return local paths. On a BLE disconnect, the bridge waits for the service and retries from the start once. |
| Delete device-side recordings | Yes | Yes | `deleteOfflineRecording` deletes a selected path and returns a promise. `deleteAllOfflineRecordings` starts a best-effort batch delete and reports failures in native logs. |
| Bluetooth restoration and app-side sample storage | — | Yes, opt-in | The host app enables Bluetooth restoration and calls `PolarBridgeStartBluetoothRecovery()` during launch. The bridge can resume requested streams on an eligible iOS relaunch and store batches before JavaScript attaches. Use `beginPolarRecording`, `readPolarRecording`, `endPolarRecording`, and `deletePolarRecording` to manage app-local sessions. |

[JavaScript exports](src/index.tsx) · [Android implementation](android/src/main/java/com/polarbridge/PolarBridgeModule.kt) · [iOS implementation](ios/PolarBridge.swift) · [iOS recovery setup](README.md#ios-bluetooth-state-restoration) · [Recording storage exports](src/recordingStorage.ts)

The offline recording feature identifiers control which recordings the bridge can request from the sensor. An SDK recording already on the sensor can have a type outside that list, and download support depends on what the native JSON serializers can decode and write. MAG and PPI are selectable for offline recording and have no live stream API in the bridge.

[Android JSON serializer](android/src/main/java/com/polarbridge/PolarOfflineRecordingJson.kt) · [iOS JSON serializer](ios/PolarOfflineRecordingFile.swift)

## SDK capabilities without a public bridge API

| SDK capability | Coverage in Polar BLE SDK 8.5.0 |
| --- | --- |
| Additional live streams | ECG, magnetometer, PPI, pressure, temperature, and skin temperature on both native platforms. The Android SDK interface also declares location streaming. |
| Heart-rate broadcasts | Listen for advertised heart rate without opening a normal streaming connection. |
| Capability and settings discovery | Query supported stream and offline recording types, current and full sensor settings, feature readiness, and SDK mode status. The native bridge uses some of these internally. |
| Advanced device-side recording | Query active recordings and configured triggers, list and fetch split recordings, and supply custom settings and recording secrets. |
| H10 exercise recording | Dedicated H10 recording lifecycle, status, and exercise file access. This SDK API is separate from generic offline recording. |
| Workout history and training sessions | Offline Exercise V2 and training-session APIs for supported devices. |
| Activity, sleep, and temperature records | Device-dependent activity and sleep data, plus temperature history through dedicated SDK APIs. |
| Firmware and device configuration | Firmware updates, watch faces, and lower-level device settings or controls. |
| Other native APIs | Derived measurements, device-to-host notifications, device telemetry, logging, REST services, and SDK test interfaces. The Android SDK also declares a companion-device API. |

[Polar Android 8.5.0 API interfaces](https://github.com/polarofficial/polar-ble-sdk/tree/8.5.0/sources/Android/android-communications/library/src/sdk/java/com/polar/sdk/api) · [Polar iOS 8.5.0 API interfaces](https://github.com/polarofficial/polar-ble-sdk/tree/8.5.0/sources/iOS/ios-communications/Sources/PolarBleSdk/sdk/api)

## Recording terminology

- **Live streaming** delivers measurements from a connected Polar device to React Native through events.
- **Device-side offline recording** stores measurements on the Polar device for later listing, download, or deletion over BLE.
- **App-side recording storage** keeps live-stream batches in the iOS app’s storage, including batches captured before JavaScript is ready after an eligible restoration. It only stores samples the phone receives.
