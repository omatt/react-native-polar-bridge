import {
  cancelOfflineRecordingDownload,
  downloadOfflineRecording,
  fetchOfflineRecordings,
  polarEmitter,
} from 'react-native-polar-bridge';
import {
  downloadAllRecordingsToPhone,
  downloadRecordingToPhone,
} from '../../example/src/utils/offlineRecordingDownloads';

jest.mock('react-native-fs', () => ({ DocumentDirectoryPath: '/documents' }), {
  virtual: true,
});
jest.mock(
  'react-native-polar-bridge',
  () => ({
    cancelOfflineRecordingDownload: jest.fn(),
    downloadOfflineRecording: jest.fn(),
    fetchOfflineRecordings: jest.fn(),
    emittedEventId: {
      POLAR_OFFLINE_DOWNLOAD_PROGRESS: 'PolarOfflineDownloadProgress',
    },
    polarEmitter: { addListener: jest.fn() },
  }),
  { virtual: true }
);

const download = jest.mocked(downloadOfflineRecording);
const list = jest.mocked(fetchOfflineRecordings);
const hr = { path: '/U/0/HR.REC', recTimestamp: 0, size: 10 };
const acc = { path: '/U/0/ACC.REC', recTimestamp: 0, size: 20 };

beforeEach(() => {
  jest.resetAllMocks();
  download.mockImplementation(async (_, __, destination) => destination!);
});

it('uses the same device directory and filenames for individual and bulk downloads', async () => {
  const deviceId = 'sensor~one';
  await downloadRecordingToPhone(deviceId, hr.path);
  list.mockResolvedValue([hr, acc, hr]);

  await expect(downloadAllRecordingsToPhone(deviceId)).resolves.toBe(2);

  const destination = '/documents/polar-example-recordings/device-sensor~7Eone';
  expect(download.mock.calls).toEqual([
    [deviceId, hr.path, `${destination}/~2FU~2F0~2FHR.REC.json`],
    [deviceId, hr.path, `${destination}/~2FU~2F0~2FHR.REC.json`],
    [deviceId, acc.path, `${destination}/~2FU~2F0~2FACC.REC.json`],
  ]);
});

it('reports completed downloads if a later recording fails', async () => {
  list.mockResolvedValue([hr, acc]);
  download
    .mockResolvedValueOnce('/phone/hr.json')
    .mockRejectedValueOnce(new Error('Disconnected'));

  await expect(downloadAllRecordingsToPhone('sensor')).rejects.toThrow(
    'Saved 1 of 2 recordings. Disconnected'
  );
});

it('reports only progress for the active recording and removes the listener', async () => {
  list.mockResolvedValue([hr, acc]);
  const addListener = jest.mocked(polarEmitter.addListener);
  const remove = jest.fn();
  addListener.mockReturnValue({ remove } as unknown as ReturnType<
    typeof addListener
  >);
  download.mockImplementation(async (deviceId, recordingPath, destination) => {
    const [, emit] = addListener.mock.calls[0]!;
    emit({
      deviceId: 'other',
      recordingPath,
      stage: 'downloading',
      percent: 43,
    });
    emit({
      deviceId,
      recordingPath: '/unrelated.REC',
      stage: 'downloading',
      percent: 37,
    });
    emit({ deviceId, recordingPath, stage: 'downloading', percent: 50 });
    emit({ deviceId, recordingPath, stage: 'saving' });
    return destination!;
  });
  const report = jest.fn();

  await expect(downloadAllRecordingsToPhone('sensor', report)).resolves.toBe(2);

  expect(
    report.mock.calls.map(([progress]) => [
      progress.completed,
      progress.total,
      progress.current?.stage,
      progress.current?.percent,
    ])
  ).toEqual([
    [0, 2, 'downloading', undefined],
    [0, 2, 'downloading', 50],
    [0, 2, 'saving', undefined],
    [1, 2, undefined, undefined],
    [1, 2, 'downloading', undefined],
    [1, 2, 'downloading', 50],
    [1, 2, 'saving', undefined],
    [2, 2, undefined, undefined],
  ]);
  expect(remove).toHaveBeenCalledTimes(1);
});

it('cancels the in-flight recording and leaves earlier downloads in place', async () => {
  list.mockResolvedValue([hr, acc, { ...acc, path: '/U/0/PPG.REC' }]);
  const controller = new AbortController();
  const cancel = jest.mocked(cancelOfflineRecordingDownload);
  download.mockResolvedValueOnce('/phone/hr.json').mockImplementationOnce(
    () =>
      new Promise((_, reject) => {
        cancel.mockImplementationOnce(() => reject(new Error('Cancelled')));
        controller.abort();
      })
  );

  await expect(
    downloadAllRecordingsToPhone('sensor', undefined, controller.signal)
  ).rejects.toMatchObject({ completed: 1 });
  expect(cancel).toHaveBeenCalledWith('sensor', acc.path);
  expect(download).toHaveBeenCalledTimes(2);
});

it('does not start any downloads if cancelled during listing', async () => {
  const controller = new AbortController();
  list.mockImplementationOnce(async () => {
    controller.abort();
    return [hr];
  });

  await expect(
    downloadAllRecordingsToPhone('sensor', undefined, controller.signal)
  ).rejects.toMatchObject({ completed: 0 });
  expect(download).not.toHaveBeenCalled();
});
