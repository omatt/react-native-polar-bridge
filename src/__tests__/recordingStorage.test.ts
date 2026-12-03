import { NativeModules, Platform } from 'react-native';
import { beginPolarRecording, readPolarRecording } from '../recordingStorage';

const originalOS = Platform.OS;
const originalStorage = NativeModules.PolarRecordingStorage;
const storage = {
  begin: jest.fn(),
  read: jest.fn(),
};

beforeEach(() => {
  jest.resetAllMocks();
  Platform.OS = 'ios';
  NativeModules.PolarRecordingStorage = storage;
});

afterEach(() => {
  Platform.OS = originalOS;
  NativeModules.PolarRecordingStorage = originalStorage;
});

it('uses the default cursor and page size and returns the native page', async () => {
  const page = { batches: [], nextOffset: '9007199254740993' };
  storage.read.mockResolvedValueOnce(page);

  await expect(readPolarRecording('session')).resolves.toEqual(page);
  expect(storage.read).toHaveBeenCalledWith('session', '0', 50);
});

it('forwards large byte offsets as strings', async () => {
  await readPolarRecording('session', '9007199254740993', 10);

  expect(storage.read).toHaveBeenCalledWith('session', '9007199254740993', 10);
});

it('rejects on Android even if a storage module is registered', async () => {
  Platform.OS = 'android';

  await expect(beginPolarRecording('device')).rejects.toThrow(
    'requires the iOS native module'
  );
  expect(storage.begin).not.toHaveBeenCalled();
});

it('rejects on iOS when the native module is absent', async () => {
  delete NativeModules.PolarRecordingStorage;

  await expect(beginPolarRecording('device')).rejects.toThrow(
    'requires the iOS native module'
  );
});
