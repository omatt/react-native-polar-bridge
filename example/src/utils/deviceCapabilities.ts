import {
  getAvailableOfflineRecordingDataTypes,
  getAvailableOnlineStreamDataTypes,
  getChargerState,
  isFeatureReady,
  isSdkModeEnabled,
  OfflineRecordingFeature,
} from 'react-native-polar-bridge';

const offlineTypes = [
  ['HR', OfflineRecordingFeature.OFFLINE_HR],
  ['ACC', OfflineRecordingFeature.OFFLINE_ACC],
  ['GYRO', OfflineRecordingFeature.OFFLINE_GYR],
  ['PPG', OfflineRecordingFeature.OFFLINE_PPG],
  ['MAGNETOMETER', OfflineRecordingFeature.OFFLINE_MAG],
  ['PPI', OfflineRecordingFeature.OFFLINE_PPI],
] as const;

export async function getDeviceCapabilities(deviceId: string) {
  const ready = (name: string) =>
    isFeatureReady(deviceId, name).catch(() => false);
  const [hr, online, offline, battery, clock, deviceControl, sdkModeReady] =
    await Promise.all([
      ready('FEATURE_HR'),
      ready('FEATURE_POLAR_ONLINE_STREAMING'),
      ready('FEATURE_POLAR_OFFLINE_RECORDING'),
      ready('FEATURE_BATTERY_INFO'),
      ready('FEATURE_POLAR_DEVICE_TIME_SETUP'),
      ready('FEATURE_POLAR_DEVICE_CONTROL'),
      ready('FEATURE_POLAR_SDK_MODE'),
    ]);

  const noTypes: string[] = [];
  const [onlineTypes, recordingTypes, sdkMode, charger] = await Promise.all([
    online
      ? getAvailableOnlineStreamDataTypes(deviceId).catch(() => noTypes)
      : noTypes,
    offline
      ? getAvailableOfflineRecordingDataTypes(deviceId).catch(() => noTypes)
      : noTypes,
    sdkModeReady ? isSdkModeEnabled(deviceId).catch(() => null) : null,
    battery
      ? getChargerState(deviceId)
          .then(({ chargerState }) => chargerState.toUpperCase() !== 'UNKNOWN')
          .catch(() => false)
      : false,
  ]);

  return {
    hr: hr || onlineTypes.includes('HR'),
    accelerometer: onlineTypes.includes('ACC'),
    gyroscope: onlineTypes.includes('GYRO'),
    ppg: onlineTypes.includes('PPG'),
    battery,
    charger,
    clock,
    deviceControl,
    offlineRecording: recordingTypes.length > 0,
    offlineRecordingFeatures: offlineTypes.flatMap(([type, feature]) =>
      recordingTypes.includes(type) ? [feature] : []
    ),
    sdkMode,
  };
}

export type DeviceCapabilities = Awaited<
  ReturnType<typeof getDeviceCapabilities>
>;
