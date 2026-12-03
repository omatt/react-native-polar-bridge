import nativeBridge from '../NativePolarBridge';
import {
  connectToDevice,
  fetchAccData,
  fetchGyrData,
  fetchHrData,
  fetchPpgData,
  startOfflineRecording,
} from '../index';

jest.mock('react-native/Libraries/EventEmitter/NativeEventEmitter', () => ({
  __esModule: true,
  default: jest.fn(),
}));

jest.mock('../NativePolarBridge', () => ({
  __esModule: true,
  default: {
    connectToDevice: jest.fn(),
    fetchAccData: jest.fn(),
    fetchGyrData: jest.fn(),
    fetchHrData: jest.fn(),
    fetchPpgData: jest.fn(),
    startOfflineRecording: jest.fn(),
  },
}));

const bridge = jest.mocked(nativeBridge);

beforeEach(() => jest.clearAllMocks());

it.each([
  ['HR', fetchHrData, bridge.fetchHrData],
  ['ACC', fetchAccData, bridge.fetchAccData],
  ['GYR', fetchGyrData, bridge.fetchGyrData],
  ['PPG', fetchPpgData, bridge.fetchPpgData],
] as const)('forwards %s buffer settings', (_, fetchData, nativeFetch) => {
  fetchData('device');
  fetchData('device', null);
  fetchData('device', 0);
  fetchData('device', 1250);

  expect(nativeFetch.mock.calls).toEqual([
    ['device', -1],
    ['device', -1],
    ['device', 0],
    ['device', 1250],
  ]);
});

it('returns the native connection result', async () => {
  const result = { connectedDeviceId: 'device', batteryLevel: 72 };
  bridge.connectToDevice.mockResolvedValueOnce(result);

  await expect(connectToDevice('device')).resolves.toEqual(result);
  expect(bridge.connectToDevice).toHaveBeenCalledWith('device');
});

it('forwards recording features and propagates a native failure', async () => {
  const failure = new Error('device disconnected');
  bridge.startOfflineRecording.mockRejectedValueOnce(failure);

  await expect(
    startOfflineRecording('device', ['OfflineHR', 'OfflineACC'])
  ).rejects.toBe(failure);
  expect(bridge.startOfflineRecording).toHaveBeenCalledWith('device', [
    'OfflineHR',
    'OfflineACC',
  ]);
});
