# React Native Polar Bridge and Polar BLE SDK feature comparison

This comparison covers the `release-0.4.0` branch against the tagged Polar BLE SDK **8.6.0** sources. The bridge pins Android to 8.6.0, and CocoaPods resolves the example app to 8.6.0. Actual feature availability depends on the Polar model, firmware, and enabled device features.

[Android dependency](android/build.gradle) · [iOS dependency](PolarBridge.podspec) · [iOS lockfile](example/ios/Podfile.lock) · [Polar SDK 8.6.0](https://github.com/polarofficial/polar-ble-sdk/tree/8.6.0)

## Features available through the bridge

| Capability | Android | iOS | Bridge API and SDK differences |
| --- | --- | --- | --- |
| Discover, connect, and disconnect | Yes | Yes | `scanDevices`, `connectToDevice`, and `disconnectFromDevice`. Scan results are delivered through `polarEmitter`. SDK scan filters and general lifecycle callbacks remain unavailable through JavaScript. |
| Battery level and charger state | Yes | Yes | `getBatteryLevel` and `getChargerState`. Charger state depends on device support and can return `UNKNOWN`. |
| Live heart rate, accelerometer, gyroscope, and PPG | Yes | Yes | `fetchHrData`, `fetchAccData`, `fetchGyrData`, and `fetchPpgData`, with corresponding `dispose*Stream` calls and events. JavaScript controls the event batching interval. Native code handles the SDK’s sensor settings. |
| SDK mode | Yes | Yes | `enableSdkMode` and `disableSdkMode`. Use `isSdkModeEnabled` to query the device. |
| Device clock | Yes | Yes | `getDeviceTime` and `setDeviceTime`. The setter uses the phone’s current time and time zone. The SDK also accepts caller-supplied values. |
| Disk space and factory reset | Yes | Yes | `getDiskSpace` and `doFactoryReset`. The bridge preserves pairing information on reset and does not return a completion promise. |
| Start, stop, and trigger device-side recording | Yes | Yes | `startOfflineRecording`, `stopOfflineRecording`, and `setPolarRecordingTrigger`. The bridge accepts HR, ACC, GYR, PPG, MAG, and PPI feature identifiers. Trigger modes include disabled, system start, and exercise start. Native code supplies recording settings and the recording secret. |
| List and download device-side recordings | Yes | Yes | `fetchOfflineRecordings`, `downloadOfflineRecording`, and `downloadAllOfflineRecordings`. Downloads write JSON to app storage and return local paths. On a BLE disconnect, the bridge waits for the service and retries from the start once. |
| Delete device-side recordings | Yes | Yes | `deleteOfflineRecording` deletes a selected path and returns a promise. `deleteAllOfflineRecordings` starts a best-effort batch delete and reports failures in native logs. |
| Bluetooth restoration and app-side sample storage | — | Yes, opt-in | The host app enables Bluetooth restoration and calls `PolarBridgeStartBluetoothRecovery()` during launch. The bridge can resume requested streams on an eligible iOS relaunch and store batches before JavaScript attaches. Use `beginPolarRecording`, `readPolarRecording`, `endPolarRecording`, and `deletePolarRecording` to manage app-local sessions. |

[JavaScript exports](src/index.tsx) · [Android implementation](android/src/main/java/com/polarbridge/PolarBridgeModule.kt) · [iOS implementation](ios/PolarBridge.swift) · [iOS recovery setup](README.md#ios-bluetooth-state-restoration) · [Recording storage exports](src/recordingStorage.ts)

The offline recording feature identifiers control which recordings the bridge can request from the sensor. An SDK recording already on the sensor can have a type outside that list, and download support depends on what the native JSON serializers can decode and write. MAG and PPI are also available through `subscribeToPolarSensor` as `MAGNETOMETER` and `PPI`.

[Android JSON serializer](android/src/main/java/com/polarbridge/PolarOfflineRecordingJson.kt) · [iOS JSON serializer](ios/PolarOfflineRecordingFile.swift)

## Additional bridge coverage in 0.4.0

| Capability | Bridge API |
| --- | --- |
| Live measurements | `subscribeToPolarSensor` supports ECG, magnetometer, PPI, pressure, temperature, skin temperature, and Android location. `subscribeToPolarHrBroadcasts` listens for heart rate from BLE advertisements. |
| Discovery and controls | SDK feature readiness, available stream and recording types, current and full measurement settings, RSSI, removed pairing detection, automatic reconnection, Polar filtering, device power and connection modes. |
| Offline recording | `getOfflineRecordingStatus` and `getOfflineRecordingTriggerSetup` return active measurements and configured triggers. List and download split offline recordings. |
| H10 | Start, stop, query status, list, fetch, and remove on-device exercise recordings. |
| Offline Exercise V2 | Start, stop, query support and status, list, fetch, and remove stored exercises. |
| Training | Start by numeric sport ID, pause, resume, stop with an explicit save flag, and query exercise status and its raw sport ID. |
| Activity and sleep | Read daily steps, distance, calories, and Nightly Recharge. Read sleep-recording state or status and stop sleep recording. |
| Firmware | Check availability and request an update from Polar or a supplied firmware URL. The update promise resolves with its terminal status. |
| Derived measurements | Query groups and supported methods. Start and stop derived offline recordings using the bridge recording key. |
| Watch faces, LED, and files | Read or configure watch-face complications, set SDK and PPI LEDs, export device logs, and list, read, write, create folders, or delete files over Polar File Transfer. The SDK classifies low-level file APIs as experimental. |

## SDK APIs still missing from the bridge

- Android Companion Device Manager integration.
- Filtered scanning, automatic connection selection, and SDK callback subscriptions for connection, readiness, notifications, and exercise and sleep status.
- Caller-supplied offline recording settings and encryption secrets.
- Training-session history and transfer progress. Activity reports beyond steps, distance and calories, including sleep analysis, temperature history, and SpO₂.
- First-time setup, full user-device settings, log configuration, device telemetry, and REST services.

## Compatibility with SDK 8.6.0

- The Android SDK now leaves companion service registration to the host app. This bridge does not declare a companion service, so existing bridge connections require no manifest change.
- The exercise API accepts numeric sport IDs. The bridge sends them as decimal strings to preserve the SDK’s signed 64-bit range through JavaScript.
- The SDK changed the time-zone behavior of iOS Nightly Recharge timestamps. The new bridge method returns creation and modification times as Unix epoch milliseconds and the sleep-result date as a local calendar date.

[Polar 8.6.0 release notes](https://github.com/polarofficial/polar-ble-sdk/releases/tag/8.6.0) · [Tagged SDK source diff](https://github.com/polarofficial/polar-ble-sdk/compare/8.5.0...8.6.0)

## Recording terminology

- **Live streaming** delivers measurements from a connected Polar device to React Native through events.
- **Device-side offline recording** stores measurements on the Polar device for later listing, download, or deletion over BLE.
- **App-side recording storage** keeps live-stream batches in the iOS app’s storage, including batches captured before JavaScript is ready after an eligible restoration. It only stores samples the phone receives.
