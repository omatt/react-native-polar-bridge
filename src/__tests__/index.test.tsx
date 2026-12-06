import nativeBridge from '../NativePolarBridge';
import {
  connectToDevice,
  downloadOfflineRecording,
  downloadAllOfflineRecordings,
  fetchOfflineRecording,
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
    downloadOfflineRecording: jest.fn(),
    downloadAllOfflineRecordings: jest.fn(),
    fetchOfflineRecordings: jest.fn(),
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

it('downloads a listed recording to the default or specified destination', async () => {
  const entry = { path: '/HR.REC', recTimestamp: 123, size: 456 };
  bridge.fetchOfflineRecordings.mockResolvedValueOnce([entry]);
  bridge.downloadOfflineRecording.mockResolvedValueOnce(
    '/private/recording.json'
  );
  bridge.downloadOfflineRecording.mockResolvedValueOnce(
    '/custom/recording.json'
  );

  await expect(fetchOfflineRecording('device')).resolves.toEqual([entry]);
  expect(bridge.fetchOfflineRecordings).toHaveBeenCalledWith('device');
  await expect(downloadOfflineRecording('device', entry.path)).resolves.toBe(
    '/private/recording.json'
  );
  await expect(
    downloadOfflineRecording('device', entry.path, '/custom/recording.json')
  ).resolves.toBe('/custom/recording.json');
  expect(bridge.downloadOfflineRecording.mock.calls).toEqual([
    ['device', entry.path, null],
    ['device', entry.path, '/custom/recording.json'],
  ]);
});

it('propagates an interrupted download rejection', async () => {
  const failure = Object.assign(new Error('Device disconnected'), {
    code: 'DEVICE_DISCONNECTED',
  });
  bridge.downloadOfflineRecording.mockRejectedValueOnce(failure);
  await expect(downloadOfflineRecording('device', '/HR.REC')).rejects.toBe(
    failure
  );
});

it('forwards the bulk download destination and returns all local paths', async () => {
  const paths = ['/recordings/first.json', '/recordings/second.json'];
  bridge.downloadAllOfflineRecordings.mockResolvedValueOnce([]);
  bridge.downloadAllOfflineRecordings.mockResolvedValueOnce(paths);
  await expect(downloadAllOfflineRecordings('device')).resolves.toEqual([]);
  await expect(
    downloadAllOfflineRecordings('device', '/recordings')
  ).resolves.toEqual(paths);
  expect(bridge.downloadAllOfflineRecordings.mock.calls).toEqual([
    ['device', null],
    ['device', '/recordings'],
  ]);
});

it('preserves the bulk download disconnect and partial results', async () => {
  const failure = Object.assign(new Error('Device disconnected'), {
    code: 'DEVICE_DISCONNECTED',
    userInfo: {
      recordingPath: '/second/HR.REC',
      completedPaths: ['/recordings/first.json'],
    },
  });
  bridge.downloadAllOfflineRecordings.mockRejectedValueOnce(failure);
  await expect(downloadAllOfflineRecordings('device')).rejects.toBe(failure);
});
