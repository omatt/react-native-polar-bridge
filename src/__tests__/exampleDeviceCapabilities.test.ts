import {
  getAvailableOfflineRecordingDataTypes,
  getAvailableOnlineStreamDataTypes,
  getChargerState,
  isFeatureReady,
  isSdkModeEnabled,
} from 'react-native-polar-bridge';
import { getDeviceCapabilities } from '../../example/src/utils/deviceCapabilities';

jest.mock(
  'react-native-polar-bridge',
  () => ({
    getAvailableOfflineRecordingDataTypes: jest.fn(),
    getAvailableOnlineStreamDataTypes: jest.fn(),
    getChargerState: jest.fn(),
    isFeatureReady: jest.fn(),
    isSdkModeEnabled: jest.fn(),
    OfflineRecordingFeature: {
      OFFLINE_HR: 'OfflineHR',
      OFFLINE_ACC: 'OfflineACC',
      OFFLINE_GYR: 'OfflineGYR',
      OFFLINE_PPG: 'OfflinePPG',
      OFFLINE_MAG: 'OfflineMAG',
      OFFLINE_PPI: 'OfflinePPI',
    },
  }),
  { virtual: true }
);

const readiness = jest.mocked(isFeatureReady);

beforeEach(() => {
  jest.resetAllMocks();
});

it('keeps HR visible on an HR-only device and skips unsupported service calls', async () => {
  readiness.mockImplementation(async (_, feature) => feature === 'FEATURE_HR');
  await expect(getDeviceCapabilities('H10')).resolves.toMatchObject({
    hr: true,
    gyroscope: false,
    ppg: false,
    offlineRecording: false,
    offlineRecordingFeatures: [],
    sdkMode: null,
  });
  expect(getAvailableOnlineStreamDataTypes).not.toHaveBeenCalled();
  expect(getAvailableOfflineRecordingDataTypes).not.toHaveBeenCalled();
  expect(getChargerState).not.toHaveBeenCalled();
});

it('uses separate supported types for streaming and offline recording', async () => {
  readiness.mockResolvedValue(true);
  jest
    .mocked(getAvailableOnlineStreamDataTypes)
    .mockResolvedValue(['ACC', 'GYRO']);
  jest
    .mocked(getAvailableOfflineRecordingDataTypes)
    .mockResolvedValue(['ACC', 'PPI']);
  jest.mocked(isSdkModeEnabled).mockResolvedValue(false);
  jest.mocked(getChargerState).mockResolvedValue({ chargerState: 'unknown' });
  await expect(getDeviceCapabilities('sensor')).resolves.toMatchObject({
    accelerometer: true,
    gyroscope: true,
    ppg: false,
    charger: false,
    offlineRecording: true,
    offlineRecordingFeatures: ['OfflineACC', 'OfflinePPI'],
    sdkMode: false,
  });
});

it('hides unsupported SDK mode and preserves other capabilities when a probe fails', async () => {
  readiness.mockResolvedValue(true);
  jest
    .mocked(getAvailableOnlineStreamDataTypes)
    .mockRejectedValue(new Error('Unavailable'));
  jest.mocked(getAvailableOfflineRecordingDataTypes).mockResolvedValue([]);
  jest.mocked(isSdkModeEnabled).mockRejectedValue(new Error('Unsupported'));
  jest.mocked(getChargerState).mockResolvedValue({ chargerState: 'CHARGING' });
  await expect(getDeviceCapabilities('sensor')).resolves.toMatchObject({
    hr: true,
    charger: true,
    accelerometer: false,
    offlineRecording: false,
    sdkMode: null,
  });
});
