# react-native-polar-bridge

Testing Polar SDK on React Native

## Installation

```sh
npm install react-native-polar-bridge
```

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
| enableSdkMode              |✅|❌|
| disableSdkMode             |✅|❌|
| getDeviceTime              |✅|✅|
| setDeviceTime              |✅|✅|
| getDiskSpace               |✅|✅|
| startOfflineRecording      |✅|❌|
| stopOfflineRecording       |✅|❌|
| setPolarRecordingTrigger   |✅|❌|
| fetchOfflineRecordings     |⚠️|❌|
| downloadOfflineRecordings  |⚠️|❌|
| deleteAllOfflineRecordings |✅|❌|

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

### Offline Recording Trigger

Offline recording can be initiated with `PolarBleApi.startOfflineRecording()`. With recording trigger, we can configure the Polar device to start the recording either on exercise start with `TRIGGER_EXERCISE_START` or when the Polar device has been turned on with `TRIGGER_SYSTEM_START`.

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

Fetch a list of Offline Recordings from the Polar device

```js
fetchOfflineRecordings(connectedDeviceId)
  .then((offlineRecordings: OfflineRecording[]) =>{
  offlineRecordings.forEach((offlineRecordingEntry: OfflineRecording) =>{
    console.log('Polar Offline Recording',
      `Recording Start: ${offlineRecordingEntry.recTimestamp} Path: ${offlineRecordingEntry.path} Size: ${offlineRecordingEntry.size}`);
  });
});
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

### Start recording and replay saved batches

With recovery enabled, the usual `fetch*Data` calls start or reuse a native
recording. Repeated start requests for the same stream are idempotent. Call
`beginPolarRecording` explicitly when you need the session ID before streaming,
for example to associate it with an upload queue. It reuses the active session
for the same device. The bridge supports one active recording session at a time.

```ts
import {
  beginPolarRecording,
  connectToDevice,
  fetchHrData,
} from 'react-native-polar-bridge';

await connectToDevice(deviceId);
const sessionId = await beginPolarRecording(deviceId);
// Save sessionId in your app's durable storage before starting the streams.
fetchHrData(deviceId);
```

On relaunch, native recovery uses the saved requests. React Native can
reattach its usual live listeners and read the recordings using the saved
session ID. Each batch contains an event name and its sample payloads. Treat
`nextOffset` as an opaque string and use the last durably processed offset
when reading again.

```ts
import {readPolarRecording} from 'react-native-polar-bridge';

let offset = (await loadSavedOffset(sessionId)) ?? '0';

for (;;) {
  const page = await readPolarRecording(sessionId, offset, 50);
  if (page.batches.length === 0) break;

  // Implement this in your app. Durably save the page under a stable key
  // (sessionId, offset) before advancing your checkpoint.
  await saveBatchesOnce(sessionId, offset, page.batches);
  await saveOffset(sessionId, page.nextOffset);
  offset = page.nextOffset;
}
```

For CSV or uploads, use the saved batches as the single source for persisted
sensor rows. Live events can update the UI or trigger a read. For upload
retries, keep each saved range until the server acknowledges it. Use a stable
upload ID with a server that supports idempotent requests.

Subscribe to `PolarRecordingError` on `polarEmitter` to surface write failures.
Use the corresponding `dispose*Stream` method to stop an individual stream.
Call `await finishPolarRecording(deviceId)` to disconnect and close the
recording before a final read. Closed sessions remain readable by ID.
`getPolarRecordingState(sessionId)` returns the complete-batch end offset and
whether the session is active. Call `deletePolarRecording(sessionId)` when
the closed recording is no longer needed.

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
