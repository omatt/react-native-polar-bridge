# react-native-polar-bridge

Testing Polar SDK on React Native

## Installation

```sh
npm install react-native-polar-bridge
```

### Install from a local Git checkout

The commands below assume your React Native app and the bridge checkout are
sibling directories. From the bridge checkout root, install its build
dependencies using the Node version in `.nvmrc`.

```sh
nvm use
npm install --ignore-scripts
```

#### Install a `.tgz` package

From the bridge checkout root, build and pack the library.

```sh
npm pack
```

This runs `prepare` and packages the compiled JavaScript, TypeScript
declarations, and generated native code. Use the filename printed by
`npm pack` in the following command, run from your app root.

```sh
npm install "../react-native-polar-bridge/react-native-polar-bridge-<version>.tgz"
```

npm records the tarball as a `file:` dependency. Keep the tarball at the
recorded path for subsequent installation. After changing the bridge, pack it
again and install the new tarball. Give it a new filename if the version in
`package.json` is unchanged.

#### Link to the checkout directory

From the bridge checkout root, build the package entry points and native
codegen artifacts.

```sh
npm run prepare
```

From your app root, add the checkout directory as a local dependency.

```sh
npm install "file:../react-native-polar-bridge" --install-links=false
```

This adds `"react-native-polar-bridge": "file:../react-native-polar-bridge"`
to your app's dependencies and symlinks the sibling checkout into
`node_modules`. Keep the checkout at that relative path on any machine that
installs the app. [npm local directory installation](https://docs.npmjs.com/cli/v11/commands/npm-install/#description)

If the checkout is outside Metro's project root, add it to `watchFolders`.
In a standard app with its own `node_modules`, merge the following into your
existing `metro.config.js`. The resolver routes React and React Native imports
to the app's copies so that the linked library shares the app's runtime.

```js
const path = require('node:path');
const { getDefaultConfig, mergeConfig } = require('@react-native/metro-config');

const bridgeRoot = path.resolve(__dirname, '../react-native-polar-bridge');

module.exports = mergeConfig(getDefaultConfig(__dirname), {
  watchFolders: [bridgeRoot],
  resolver: {
    resolveRequest(context, moduleName, platform) {
      if (/^(react|react-native)(\/|$)/.test(moduleName)) {
        const appModule = path.join(__dirname, 'node_modules', moduleName);
        return context.resolveRequest(context, appModule, platform);
      }
      return context.resolveRequest(context, moduleName, platform);
    },
  },
});
```

[Metro configuration reference](https://metrobundler.dev/docs/configuration/#watchfolders)

After editing the linked bridge, run `npm run prepare` again from the checkout
to update the generated artifacts. Restart Metro after changing its configuration.

#### Link the native bridge

After either installation, run `(cd ios && pod install)` from the app root
if it uses CocoaPods. Rebuild the app for Android or iOS so React Native can
link the bridge. Rebuild again after native changes and rerun CocoaPods when
iOS native dependencies change.

## Usage

This React Native library uses the [polar-ble-sdk](https://github.com/polarofficial/polar-ble-sdk).

Supported Functions


| Polar SDK Feature          | Android | iOS |
|----------------------------|---------|-----|
|  connectToDevice           |✅|✅|
| disconnectFromDevice       |✅|✅|
| scanDevices()              |✅|✅|
| fetchHrData                |✅|✅|
| fetchAccData               |✅|✅|
| fetchGyrData               |✅|✅|
| fetchPpgData               |✅|✅|
| enableSdkMode              |✅|✅|
| disableSdkMode             |✅|✅|
| getDeviceTime              |✅|✅|
| setDeviceTime              |✅|✅|
| getDiskSpace               |✅|✅|
| startOfflineRecording      |✅|✅|
| stopOfflineRecording       |✅|✅|
| getOfflineRecordingStatus  |✅|✅|
| setPolarRecordingTrigger   |✅|✅|
| fetchOfflineRecordings     |✅|✅|
| downloadOfflineRecording   |✅|✅|
| downloadAllOfflineRecordings |✅|✅|
| deleteOfflineRecording |✅|✅|
| deleteAllOfflineRecordings |✅|✅|

✅ - Implemented ❌ - Not yet implemented ⚠️ - Not fully implemented

### Connecting to Device

```js
import { connectToDevice } from 'react-native-polar-bridge';

const deviceId = 'D8765432';

export default function App(){

  // ...

  connectToDevice(deviceId).then((device: DeviceConnected) =>{
    console.log(`Connected Polar Device: ${device.connectedDeviceId} Battery Level: ${device.batteryLevel}%`);
  });
}

```

### Disconnecting from Device

```js
disconnectFromDevice(deviceId);
```

### Scan Devices

Use `scanDevices()` to scan for nearby Polar devices

```js
scanDevices();
```

and listen for emitted events for the result using `polarEmitter`

```js
import { polarEmitter } from 'react-native-polar-bridge';

const [devices, setDevices] = useState<Device[]>([]);

useEffect(() => {
  const onDeviceFound = polarEmitter.addListener(emittedEventId.SCAN_DEVICE_FOUND, device => {
    console.log('Device found:', device);
  });

  const onScanError = polarEmitter.addListener(emittedEventId.SCAN_DEVICE_ERROR, err => {
    console.error('Scan error:', err.message);
  });

  const onScanComplete = polarEmitter.addListener(emittedEventId.SCAN_DEVICE_COMPLETE, () => {
    console.log('Scan complete');
  });

  return () => {
    onDeviceFound.remove();
    onScanError.remove();
    onScanComplete.remove();
  };
}, []);
```


### Battery Level

Returns the battery level of the Polar device.

```js
getBatteryLevel(connectedDeviceId).then((result: BatteryLevel) => {
  console.log('Polar battery level', `Result: ${result.batteryLevel}`);
});
```

### Charger State

Returns the charger state of the Polar device. Supported devices will return: CHARGING, DISCHARGING_ACTIVE, DISCHARGING_INACTIVE, else it will return [UNKNOWN](https://github.com/polarofficial/polar-ble-sdk/issues/799)

```js
getChargerState(connectedDeviceId).then((result: ChargerState) => {
  console.log('Polar charger state', `Result: ${result.chargerState}`);
});
```

### Heart Rate Data Stream

Ensure that the `deviceId` of the Polar device is connected before calling the function.

```js
fetchHrData(connectedDeviceId);
```

By default, the package sends sensor data reports every 10 seconds. The interval
can be customized by specifying the frequency (in milliseconds) in the fetch request.

```js
const BUFFER_MS = 5_000;
fetchHrData(connectedDeviceId, BUFFER_MS);
```

On Android, pass `0` to deliver HR samples as they arrive without timed batching.

Listen for emitted events of the HR data.

```js
useEffect(() => {
  const hrListener = polarEmitter.addListener(emittedEventId.POLAR_HR_DATA, (data) => {
    // Heart rate data does not have timestamp, log current timestamp
    console.log('Heart Rate:', `${data.hr} bpm ${formatDateYYYYMMDDHHMMSS(new Date())}`);
  });

  const errorListener = polarEmitter.addListener(emittedEventId.POLAR_HR_ERROR, (error) => {
    console.log('HR stream error:', error);
  });

  const completeListener = polarEmitter.addListener(emittedEventId.POLAR_HR_COMPLETE, (msg) => {
    console.log('HR stream complete:', msg);
  });

  return () => {
    hrListener.remove();
    errorListener.remove();
    completeListener.remove();
  };
}, []);
```

### Accelerometer Data Stream

Ensure that the `deviceId` of the Polar device is connected before calling the function. The default sampling rate is 52Hz and can be changed with [SDK mode enabled](https://github.com/polarofficial/polar-ble-sdk/issues/163) on the device.

```js
fetchAccData(connectedDeviceId);
```

Listen for emitted events of the Accelerometer data. The Accelerometer returns a timestamp in their own [time system](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/TimeSystemExplained.md) - which is respresented in nanoseconds since 2000-01-01 00:00:00.

```js
const accListener = polarEmitter.addListener(emittedEventId.POLAR_ACC_DATA, (data) => {
  console.log('ACC Stream:', `x: ${data.accX} y: ${data.accY} z: ${data.accZ} timestamp: ${formatPolarTimestamp(data.accTimestamp)}`);
});
```

### Gyroscope Data Stream

Ensure that the `deviceId` of the Polar device is connected before calling the function. Like the Accelerometer, the default sampling rate is 52Hz and can be changed with SDK mode enabled on the device.

```js
fetchGyrData(connectedDeviceId);
```

Listen for emitted events of the Gyroscope data. The Gyroscope also returns a timestamp in Polar time system.

```js
const gyrListener = polarEmitter.addListener(emittedEventId.POLAR_GYR_DATA, (data) => {
  console.log('GYR Stream:', `x: ${data.gyrX} y: ${data.gyrY} z: ${data.gyrZ} timestamp: ${formatPolarTimestamp(data.gyrTimestamp)}`);
});
```

### Photoplethysmogram (PPG) Data Stream

Ensure that the `deviceId` of the Polar device is connected before calling the function. The default sampling rate is 55Hz and can be changed with SDK mode enabled on the device.

```js
fetchPpgData(connectedDeviceId);
```

Listen for emitted events of the PPG data. This also returns a timestamp in Polar time system.

```js
const ppgListener = polarEmitter.addListener(emittedEventId.POLAR_PPG_DATA, (data) => {
  console.log('PPG Stream:', `ppg0: ${data.ppg0} ppg1: ${data.ppg1} ppg2: ${data.ppg2} ambient: ${data.ambient} timestamp: ${formatPolarTimestamp(data.ppgTimestamp)}`);
});
```

> ⚠️ IMPORTANT: Remove listener from the EventEmitter on disconnect. Otherwise, the event broadcast will be sent multiple times
> ```js
> hrListener.remove();
> accListener.remove();
> gyrListener.remove();
> ppgListener.remove();
> ```

### Offline Recording

Android and iOS support starting and stopping offline recordings on connected Polar devices that support offline recording. Select the sensors using `OfflineRecordingFeature` values supported by your device. Both methods resolve to `{ result: 'completed' }` when all selected sensors succeed.

Start Offline Recording

```js
startOfflineRecording(connectedDeviceId, offlineRecordingFeatureList).then((data) =>{
  console.log('Polar Start Offline Recording', `Result: ${data.result}`);
});
```

Stop Offline Recording

```js
stopOfflineRecording(connectedDeviceId, offlineRecordingFeatureList).then((data) =>{
  console.log('Polar Stop Offline Recording', `Result: ${data.result}`);
});
```

Call `getOfflineRecordingStatus(deviceId)` on a connected device once its offline recording feature is ready. The promise resolves to an array of active data types such as `['ACC', 'HR']`, including recordings started by a trigger. An empty array means no offline recording is active. The promise rejects if the status query fails.

### Offline Recording Trigger

Use `setPolarRecordingTrigger(deviceId, mode, features)` to configure the device to start recording when it powers on (`TRIGGER_SYSTEM_START`) or when an exercise starts (`TRIGGER_EXERCISE_START`). The method returns immediately and logs device errors in the native logs.

```js
// Configure features needed in the offline recording
// List of available recording feature, feature availability may depend on the Polar device
const offlineRecordingFeatureList = [OfflineRecordingFeature.OFFLINE_HR,
  OfflineRecordingFeature.OFFLINE_ACC,
  OfflineRecordingFeature.OFFLINE_GYR,
  OfflineRecordingFeature.OFFLINE_PPG,
  OfflineRecordingFeature.OFFLINE_MAG,
  OfflineRecordingFeature.OFFLINE_PPI
];

setPolarRecordingTrigger(connectedDeviceId,
  OfflineRecordingTriggerMode.TRIGGER_SYSTEM_START,
  offlineRecordingFeatureList);
```

To disable offline recording trigger, set `TRIGGER_DISABLED`

```js
setPolarRecordingTrigger(connectedDeviceId,
  OfflineRecordingTriggerMode.TRIGGER_DISABLED,
  offlineRecordingFeatureList);
```

### Fetch Offline Recordings List

`fetchOfflineRecordings(deviceId)` resolves to an array of entries with `recTimestamp` (milliseconds since the Unix epoch), `path` (the recording path on the device), and `size` (bytes).

```js
fetchOfflineRecordings(connectedDeviceId)
  .then((offlineRecordings: OfflineRecording[]) =>{
  offlineRecordings.forEach((offlineRecordingEntry: OfflineRecording) =>{
    console.log('Polar Offline Recording',
      `Recording Start: ${offlineRecordingEntry.recTimestamp} Path: ${offlineRecordingEntry.path} Size: ${offlineRecordingEntry.size}`);
  });
});
```

### Download an Offline Recording

Use `downloadOfflineRecording(deviceId, recordingPath, destinationPath?)` with the `path` returned by `fetchOfflineRecordings`. On Android and iOS, the promise resolves to the absolute path of a JSON file containing the recording metadata and samples. Pass an absolute file path writable by the app to choose the destination. By default, the bridge writes to `polar-recordings` under the app’s internal files directory on Android and under the app’s Documents directory on iOS. A successful download atomically replaces any existing file at the destination.

```js
const [recording] = await fetchOfflineRecordings(deviceId);
if (recording) {
  const localPath = await downloadOfflineRecording(deviceId, recording.path);
  console.log(localPath);
}
```

If BLE disconnects during download, the bridge waits up to 15 seconds for the offline recording service to be ready and retries the recording from the beginning once. If reconnection times out or the retry disconnects, the promise rejects with `DEVICE_DISCONNECTED`. After reconnecting, call again with the same recording path. An interrupted download leaves any existing destination file intact.

### Download All Offline Recordings

`downloadAllOfflineRecordings(deviceId, destinationPath?)` downloads each recording into a separate JSON file and resolves to their absolute paths. The optional destination is a writable absolute directory path. The default is the same `polar-recordings` directory used for single downloads. Each device and recording path maps to a stable filename. A successful download atomically replaces an existing file with the same name. An empty device list resolves to `[]`.

```js
const paths = await downloadAllOfflineRecordings(deviceId);
console.log(paths);
```

If BLE disconnects, the bridge waits up to 15 seconds for the recording service and retries the interrupted listing or recording once. Earlier downloads in the batch stay on disk. A failure during an individual recording rejects the promise with `error.userInfo.recordingPath` and `error.userInfo.completedPaths`. The current recording starts from the beginning on retry because the Polar SDK offers no byte-offset resume.

### Delete All Offline Recordings

On Android and iOS, `deleteOfflineRecording(deviceId, recordingPath)` accepts the exact `path` returned by `fetchOfflineRecordings`. The promise resolves after the device deletes the selected recording. A path that does not match a recording rejects with `RECORDING_NOT_FOUND`.

```ts
await deleteOfflineRecording(connectedDeviceId, recording.path);
```

On Android and iOS, `deleteAllOfflineRecordings(deviceId)` removes offline recordings from the connected Polar device. Download any recordings you want to keep before calling it. The method returns immediately. The bridge logs listing and deletion failures in the native logs and continues with the remaining recordings after an individual deletion fails.

```js
deleteAllOfflineRecordings(connectedDeviceId);
```

### SDK Mode

Enabling SDK mode on supported Polar devices gives more sampling rate and range options. See [Polar documentation](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/products/PolarVeritySense.md#sdk-mode-capabilities-in-polar-verity-sense) for more details.

```js
enableSdkMode(connectedDeviceId);
disableSdkMode(connectedDeviceId);
```

### Device Time

Set the time on Polar device using the current time set on the smartphone.

```js
setDeviceTime(connectedDeviceId);
```

Fetch the time on the Polar device. `data.timeMs` is in unixTime in milliseconds.

```js
getDeviceTime(connectedDeviceId).then((deviceTime: DeviceTime) =>{
  console.log('Polar Device Time',`${deviceTime.time} ms: ${deviceTime.timeMs}`);
});
```

### Disk Space

Supported Polar devices can store offline recordings on its storage and remaining storage space can be tracked using this API.

```js
getDiskSpace(connectedDeviceId).then((diskSpace: DiskSpace) =>{
  console.log('Polar Disk Space', `Disk space: ${diskSpace.freeSpace} / ${diskSpace.totalSpace} Bytes`);
});
```

## iOS Bluetooth state restoration

This feature is available in builds of the bridge that export
`PolarBridgeStartBluetoothRecovery`. On an eligible Bluetooth wake, iOS can
relaunch the host app in the background. The bridge initializes one shared Polar
SDK instance with a stable restoration identifier, reloads the active recording
and requested streams, and restarts each stream when its Polar SDK feature is
ready. Native code can save new batches before React Native has listeners.
[Apple's Bluetooth relaunch rules](https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules)

### Configure the iOS app target

1. In Xcode under **Signing & Capabilities → Background Modes**, enable **Uses
   Bluetooth LE accessories**. This adds `bluetooth-central` to
   `UIBackgroundModes` in the app target's Info.plist. Keep any existing
   background modes. Set `NSBluetoothAlwaysUsageDescription` to explain why
   your app connects to the sensor.
2. Run `npx pod-install` and rebuild the iOS app with the recovery-enabled
   bridge.
3. Call `PolarBridgeStartBluetoothRecovery()` once on the main thread at the
   beginning of the host app's `didFinishLaunchingWithOptions`. Place it
   before starting React Native or calling the inherited launch method that
   starts React Native.

#### Swift AppDelegate

Add this declaration to the **app target's** Objective-C bridging header. If
the target needs a bridging header, set **Objective-C Bridging Header**
(`SWIFT_OBJC_BRIDGING_HEADER`) in its build settings to the header's path.

```objc
void PolarBridgeStartBluetoothRecovery(void);
```

Add the call as the first line of your existing Swift launch method, before
the React Native factory or bridge setup.

```swift
func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
) -> Bool {
    PolarBridgeStartBluetoothRecovery()

    // Keep your existing React Native startup and return value here.
    return true
}
```

If your app delegate subclasses `RCTAppDelegate`, keep its existing
`override` and `super.application(...)` call.

#### Objective-C or Objective-C++ AppDelegate

Put the declaration above `@implementation AppDelegate`. The C linkage guard
supports both `AppDelegate.m` and `AppDelegate.mm`.

```objc
#ifdef __cplusplus
extern "C"
#endif
void PolarBridgeStartBluetoothRecovery(void);
```

Add the call at the beginning of your existing launch method. For an
`RCTAppDelegate` subclass, the launch method can look like this.

```objc
- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)launchOptions
{
  PolarBridgeStartBluetoothRecovery();
  // Keep your existing AppDelegate configuration here.
  return [super application:application didFinishLaunchingWithOptions:launchOptions];
}
```

### Start and stop streams from React Native

After connecting, request the streams you need from JavaScript as usual.

```ts
import {
  connectToDevice,
  fetchHrData,
  disposeHrStream,
} from 'react-native-polar-bridge';

await connectToDevice(deviceId);
fetchHrData(deviceId);

// When the user explicitly stops heart-rate streaming:
disposeHrStream();
```

With recovery enabled, the bridge saves each requested stream and starts or
reuses a native recording. Repeated start requests for the same stream are
idempotent. On relaunch, native code restarts those requests when the device
and its Polar SDK features are ready. Reattach your usual event listeners
when JavaScript initializes. Let the native streams keep running across
background transitions and listener reattachment. Use `dispose*Stream` to
stop a stream explicitly or `disconnectFromDevice(deviceId)` to end the
device session.

This branch includes basic native batch storage for recovered streams.
Applications that need to retrieve the recording can call
`beginPolarRecording(deviceId)` before starting streams to obtain the session
ID, then read it with `readPolarRecording(sessionId, offset, limit)`. That
API returns batches and an opaque `nextOffset`. The app's CSV export and
upload pipeline must explicitly consume those batches to include samples
written before JavaScript listeners attach.

### Verify restoration on a physical iPhone

1. Open the installed app from the Home Screen with the debugger detached.
   Connect a Polar sensor, start streaming, and note the process ID and session
   ID in the Mac's Console.app device logs. Look for `Polar recording: wrote`.
2. On the iPhone, enable **Settings → Developer → Fast App Termination**, if
   available. Return to the Home Screen with the sensor powered on and in
   range. Leave the app in the background while you watch the device logs.
   [Apple DTS guidance on Fast App Termination](https://developer.apple.com/forums/thread/840468)
3. A successful run shows a **new process ID**, followed by
   `Polar recovery: loaded`, `Polar recovery: restarting`, and
   `Polar recording: wrote` for the **same session ID** before you reopen
   the app. A continuing stream with the original process ID verifies
   background streaming. Turn off Fast App Termination when finished.

A user swipe from the app switcher exercises force-quit behavior, which has
separate iOS relaunch rules. Restoration can also leave sample gaps while the
phone receives no data. If you need samples across a Bluetooth outage, use
sensor-side recording where supported and sync those samples after reconnecting.
[Apple's Bluetooth relaunch rules](https://developer.apple.com/documentation/technotes/tn3115-bluetooth-state-restoration-app-relaunch-rules) ·
[Polar's offline recording documentation](https://github.com/polarofficial/polar-ble-sdk/blob/master/documentation/SdkOfflineRecordingExplained.md)

## Contributing

See the [contributing guide](CONTRIBUTING.md) to learn how to contribute to the repository and the development workflow.

## License

MIT

---

Made with [create-react-native-library](https://github.com/callstack/react-native-builder-bob)

## Additional Polar BLE SDK APIs

Android and iOS use Polar BLE SDK 8.6.0. Query a device's capabilities before starting a measurement.

```ts
import {
  getAvailableOnlineStreamDataTypes,
  subscribeToPolarSensor,
  startExercise,
  stopExercise,
} from 'react-native-polar-bridge';

const available = await getAvailableOnlineStreamDataTypes(deviceId);
if (available.includes('ECG')) {
  const ecg = subscribeToPolarSensor(deviceId, 'ECG', (samples) => {
    // Each timestamp is a decimal string in nanoseconds since 2000-01-01.
    console.log(samples);
  });
  // Call ecg.remove() when the screen unmounts or you finish recording.
}

// On a device that supports training sessions, start the running profile.
await startExercise(deviceId, '1');
await stopExercise(deviceId, true);
```

The additional sensor streams deliver one batch per SDK emission. For date-based activity queries, pass inclusive local calendar dates in `YYYY-MM-DD` format. Firmware checks and updates return a `status` field that distinguishes successful results from device-reported failures. See the [SDK feature comparison](POLAR_BLE_SDK_COMPARISON.md) for the full bridge coverage.
