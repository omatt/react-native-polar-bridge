import RNFS from 'react-native-fs';
import {
  cancelOfflineRecordingDownload,
  downloadOfflineRecording,
  emittedEventId,
  fetchOfflineRecordings,
  polarEmitter,
} from 'react-native-polar-bridge';

export const DOWNLOAD_DIRECTORY = `${RNFS.DocumentDirectoryPath}/polar-example-recordings`;

// RNFS on Android interprets percent escapes in file URIs.
function encodeFileName(value: string) {
  return encodeURIComponent(value).replace(/~/g, '%7E').replace(/%/g, '~');
}

export function decodeFileName(value: string) {
  return decodeURIComponent(value.replace(/~/g, '%'));
}

function downloadPath(deviceId: string, recordingPath: string) {
  return `${DOWNLOAD_DIRECTORY}/device-${encodeFileName(deviceId)}/${encodeFileName(recordingPath)}.json`;
}

export function downloadRecordingToPhone(
  deviceId: string,
  recordingPath: string
) {
  return downloadOfflineRecording(
    deviceId,
    recordingPath,
    downloadPath(deviceId, recordingPath)
  );
}

type RecordingProgress = {
  deviceId: string;
  recordingPath: string;
  stage: 'downloading' | 'saving';
  percent?: number;
};

export type BatchDownloadProgress = {
  completed: number;
  total: number;
  current?: Pick<RecordingProgress, 'stage' | 'percent'>;
};

export class BatchDownloadCancelled extends Error {
  constructor(public readonly completed: number) {
    super(`Download cancelled. Saved ${completed} recording(s).`);
  }
}

export async function downloadAllRecordingsToPhone(
  deviceId: string,
  onProgress?: (progress: BatchDownloadProgress) => void,
  signal?: AbortSignal
) {
  if (signal?.aborted) throw new BatchDownloadCancelled(0);
  const recordings = await fetchOfflineRecordings(deviceId).catch(
    (error: unknown) => {
      if (signal?.aborted) throw new BatchDownloadCancelled(0);
      throw error;
    }
  );
  if (signal?.aborted) throw new BatchDownloadCancelled(0);
  const paths = new Set(recordings.map((recording) => recording.path));
  let completed = 0;
  let currentPath: string | undefined;
  const report = (current?: BatchDownloadProgress['current']) =>
    onProgress?.({ completed, total: paths.size, current });
  const listener = onProgress
    ? polarEmitter.addListener(
        emittedEventId.POLAR_OFFLINE_DOWNLOAD_PROGRESS,
        ({
          deviceId: source,
          recordingPath,
          stage,
          percent,
        }: RecordingProgress) => {
          if (source === deviceId && recordingPath === currentPath) {
            report({ stage, percent });
          }
        }
      )
    : undefined;

  const cancelCurrent = () => {
    if (currentPath !== undefined)
      cancelOfflineRecordingDownload(deviceId, currentPath);
  };
  signal?.addEventListener('abort', cancelCurrent);
  try {
    for (const path of paths) {
      report({ stage: 'downloading' });
      if (signal?.aborted) throw new BatchDownloadCancelled(completed);
      currentPath = path;
      await downloadRecordingToPhone(deviceId, path);
      currentPath = undefined;
      completed++;
      if (signal?.aborted) throw new BatchDownloadCancelled(completed);
      report();
    }
    return completed;
  } catch (error) {
    if (signal?.aborted) throw new BatchDownloadCancelled(completed);
    const reason = error instanceof Error ? error.message : String(error);
    throw new Error(
      `Saved ${completed} of ${paths.size} recordings. ${reason}`
    );
  } finally {
    signal?.removeEventListener('abort', cancelCurrent);
    listener?.remove();
  }
}
