import { memo, useCallback, useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  BackHandler,
  Button,
  FlatList,
  NativeModules,
  Platform,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import type { ComponentProps } from 'react';
import RNFS from 'react-native-fs';
import {
  deleteOfflineRecording,
  emittedEventId,
  fetchOfflineRecordings,
  polarEmitter,
} from 'react-native-polar-bridge';
import {
  decodeFileName,
  DOWNLOAD_DIRECTORY,
  downloadRecordingToPhone,
} from './utils/offlineRecordingDownloads';
import { confirmRecordingDeletion } from './utils/confirmRecordingDeletion';
import type { OfflineRecording } from '../../src/PolarDataModel';

import { RecordingViewportGraph } from './components/RecordingViewportGraph';
import { RecordingSampleReader, type RecordingSample } from './utils/recordingSamples';

const PAGE_BYTES = 4096;

type Download = {
  deviceId: string;
  recordingPath: string;
  filePath: string;
  size: number;
};

type DownloadProgress = {
  deviceId: string;
  recordingPath: string;
  stage: 'downloading' | 'saving';
  percent?: number;
};

type RecordingRow = {
  deviceId: string;
  recordingPath: string;
  polar?: OfflineRecording;
  download?: Download;
};

function recordingKey(deviceId: string, recordingPath: string) {
  return JSON.stringify([deviceId, recordingPath]);
}

async function listDownloads(): Promise<Download[]> {
  if (!(await RNFS.exists(DOWNLOAD_DIRECTORY))) {
    return [];
  }
  const directories = await RNFS.readDir(DOWNLOAD_DIRECTORY);
  const downloads = await Promise.all(
    directories
      .filter(
        (entry) => entry.isDirectory() && entry.name.startsWith('device-')
      )
      .map(async (directory) => {
        const deviceId = decodeFileName(directory.name.slice('device-'.length));
        const files = await RNFS.readDir(directory.path);
        return files
          .filter((file) => file.isFile() && file.name.endsWith('.json'))
          .map((file) => ({
            deviceId,
            recordingPath: decodeFileName(file.name.slice(0, -'.json'.length)),
            filePath: file.path,
            size: file.size,
          }));
      })
  );
  return downloads.flat();
}

function errorMessage(error: unknown) {
  return error instanceof Error ? error.message : String(error);
}

function OfflineRecordingsScreen({
  deviceId,
  onClose,
}: {
  deviceId: string | null;
  onClose: () => void;
}) {
  const [polarRecordings, setPolarRecordings] = useState<OfflineRecording[]>(
    []
  );
  const [downloads, setDownloads] = useState<Download[]>([]);
  const [downloadProgress, setDownloadProgress] = useState<DownloadProgress>();
  const [busy, setBusy] = useState(false);
  const [listErrors, setListErrors] = useState<string[]>([]);
  const [opened, setOpened] = useState<Download>();
  const operationInProgress = useRef(false);

  const runOperation = useCallback(
    async (title: string, operation: () => Promise<void>) => {
      if (operationInProgress.current) {
        return;
      }
      operationInProgress.current = true;
      setBusy(true);
      try {
        await operation();
      } catch (error) {
        Alert.alert(title, errorMessage(error));
      } finally {
        operationInProgress.current = false;
        setBusy(false);
      }
    },
    []
  );

  const refresh = useCallback(() => {
    void runOperation('Could not refresh recordings', async () => {
      const [local, polar] = await Promise.allSettled([
        listDownloads(),
        deviceId ? fetchOfflineRecordings(deviceId) : Promise.resolve([]),
      ]);
      const errors = [];
      if (local.status === 'fulfilled') {
        setDownloads(local.value);
      } else {
        errors.push(`Phone downloads: ${errorMessage(local.reason)}`);
      }
      if (polar.status === 'fulfilled') {
        setPolarRecordings(polar.value);
      } else {
        errors.push(`Polar device: ${errorMessage(polar.reason)}`);
      }
      setListErrors(errors);
    });
  }, [deviceId, runOperation]);

  useEffect(refresh, [refresh]);

  const goBack = useCallback(() => {
    if (opened) {
      setOpened(undefined);
    } else if (!operationInProgress.current) {
      onClose();
    }
  }, [opened, onClose]);

  useEffect(() => {
    const subscription = BackHandler.addEventListener(
      'hardwareBackPress',
      () => {
        goBack();
        return true;
      }
    );
    return () => subscription.remove();
  }, [goBack]);

  const saveDownload = (row: RecordingRow) => {
    void runOperation('Could not download recording', async () => {
      const { deviceId, recordingPath } = row;
      setDownloadProgress({ deviceId, recordingPath, stage: 'downloading' });
      const subscription = polarEmitter.addListener(
        emittedEventId.POLAR_OFFLINE_DOWNLOAD_PROGRESS,
        (progress: DownloadProgress) => {
          if (
            progress.deviceId === deviceId &&
            progress.recordingPath === recordingPath
          ) {
            setDownloadProgress(progress);
          }
        }
      );
      try {
        const filePath = await downloadRecordingToPhone(
          deviceId,
          recordingPath
        );
        const file = await RNFS.stat(filePath);
        setDownloads((current) => [
          ...current,
          {
            deviceId: row.deviceId,
            recordingPath: row.recordingPath,
            filePath,
            size: file.size,
          },
        ]);
      } finally {
        subscription.remove();
        setDownloadProgress(undefined);
      }
    });
  };

  const confirmDelete = (row: RecordingRow, source: 'phone' | 'Polar') => {
    const download = row.download;
    const action =
      source === 'phone' ? 'Delete from phone' : 'Delete from Polar';
    const message =
      source === 'phone'
        ? 'Remove the downloaded copy from this phone?'
        : 'Permanently remove this recording from the Polar device?';
    confirmRecordingDeletion(
      action,
      `${message}\n\n${row.recordingPath}`,
      () => {
        void runOperation('Could not delete recording', async () => {
          if (source === 'phone' && download) {
            if (await RNFS.exists(download.filePath)) {
              await RNFS.unlink(download.filePath);
            }
            setDownloads((current) =>
              current.filter((entry) => entry.filePath !== download.filePath)
            );
          } else if (source === 'Polar') {
            await deleteOfflineRecording(row.deviceId, row.recordingPath);
            setPolarRecordings((current) =>
              current.filter((entry) => entry.path !== row.recordingPath)
            );
          }
        });
      }
    );
  };

  const deleteDeviceDownloads = (downloadedDeviceId: string) => {
    const deviceDownloads = downloads.filter(
      (entry) => entry.deviceId === downloadedDeviceId
    );
    confirmRecordingDeletion(
      'Delete all from phone',
      `Remove ${deviceDownloads.length} downloaded recording(s) for ${downloadedDeviceId} from this phone? Recordings on the Polar device will be kept.`,
      () => {
        void runOperation('Could not delete all phone recordings', async () => {
          const failed: string[] = [];
          for (const download of deviceDownloads) {
            try {
              if (await RNFS.exists(download.filePath)) {
                await RNFS.unlink(download.filePath);
              }
              setDownloads((current) =>
                current.filter((entry) => entry.filePath !== download.filePath)
              );
            } catch (error) {
              failed.push(`${download.recordingPath}: ${errorMessage(error)}`);
            }
          }
          if (failed.length > 0) throw new Error(failed.join('\n'));
        });
      }
    );
  };
  const downloadedDeviceIds = [
    ...new Set(downloads.map((entry) => entry.deviceId)),
  ];

  const rows = new Map<string, RecordingRow>();
  if (deviceId) {
    for (const polar of [...polarRecordings].sort(
      (a, b) => b.recTimestamp - a.recTimestamp
    )) {
      rows.set(recordingKey(deviceId, polar.path), {
        deviceId,
        recordingPath: polar.path,
        polar,
      });
    }
  }
  for (const download of downloads) {
    const key = recordingKey(download.deviceId, download.recordingPath);
    rows.set(key, {
      deviceId: download.deviceId,
      recordingPath: download.recordingPath,
      polar: rows.get(key)?.polar,
      download,
    });
  }

  if (opened) {
    const row = rows.get(recordingKey(opened.deviceId, opened.recordingPath));
    const onDeleteFromPolar = row?.polar
      ? () => confirmDelete(row, 'Polar')
      : undefined;
    return (
      <RecordingViewer
        download={opened}
        onClose={goBack}
        onDeleteFromPolar={onDeleteFromPolar}
        busy={busy}
      />
    );
  }

  return (
    <View style={styles.screen}>
      <View style={styles.toolbar}>
        <Button title="Back" onPress={goBack} disabled={busy} />
        <Text accessibilityRole="header" style={styles.heading}>
          Offline recordings
        </Text>
        <Button title="Refresh" onPress={refresh} disabled={busy} />
      </View>
      <FlatList
        data={Array.from(rows.values())}
        keyExtractor={(row) => recordingKey(row.deviceId, row.recordingPath)}
        contentContainerStyle={styles.list}
        ListHeaderComponent={
          <View>
            {!deviceId && (
              <Text style={styles.text}>
                Connect a Polar device to browse its recordings.
              </Text>
            )}
            {downloadedDeviceIds.map((id) => (
              <Button
                key={id}
                title={`Delete all from phone (${id})`}
                disabled={busy}
                onPress={() => deleteDeviceDownloads(id)}
              />
            ))}
            {listErrors.map((error) => (
              <Text key={error} style={styles.text}>
                {error}
              </Text>
            ))}
            {busy && !downloadProgress && (
              <ActivityIndicator accessibilityLabel="Working on recordings" />
            )}
          </View>
        }
        ListEmptyComponent={
          busy || listErrors.length ? undefined : (
            <Text style={styles.text}>No offline recordings found.</Text>
          )
        }
        renderItem={({ item }) => {
          const { polar, download } = item;
          const progress =
            downloadProgress?.deviceId === item.deviceId &&
            downloadProgress.recordingPath === item.recordingPath
              ? downloadProgress
              : undefined;
          return (
            <View style={styles.row}>
              <Text style={styles.recordingName}>{item.recordingPath}</Text>
              <Text style={styles.text}>
                {item.deviceId}
                {polar && ` · ${new Date(polar.recTimestamp).toLocaleString()}`}
              </Text>
              {polar && (
                <Text style={styles.text}>
                  On Polar · {polar.size.toLocaleString()} bytes
                </Text>
              )}
              {download && (
                <Text style={styles.text}>
                  On phone · {download.size.toLocaleString()} bytes
                </Text>
              )}
              {progress && <RecordingDownloadProgress progress={progress} />}
              <View style={styles.actions}>
                {download ? (
                  <>
                    <Button
                      title="View"
                      onPress={() => setOpened(download)}
                      disabled={busy}
                    />
                    <Button
                      title="Delete from phone"
                      onPress={() => confirmDelete(item, 'phone')}
                      disabled={busy}
                    />
                  </>
                ) : (
                  polar &&
                  !progress && (
                    <Button
                      title="Download to phone"
                      onPress={() => saveDownload(item)}
                      disabled={busy}
                    />
                  )
                )}
                {polar && (
                  <Button
                    title="Delete from Polar"
                    onPress={() => confirmDelete(item, 'Polar')}
                    disabled={busy}
                  />
                )}
              </View>
            </View>
          );
        }}
      />
    </View>
  );
}

export default memo(OfflineRecordingsScreen);

function RecordingDownloadProgress({
  progress,
}: {
  progress: DownloadProgress;
}) {
  const { percent, stage } = progress;
  const label =
    stage === 'saving' ? 'Saving to phone…' : 'Downloading from Polar…';
  return (
    <View
      accessible
      accessibilityRole="progressbar"
      accessibilityLabel={label}
      accessibilityValue={
        percent === undefined ? undefined : { min: 0, max: 100, now: percent }
      }
      style={styles.downloadProgress}
    >
      {percent === undefined && <ActivityIndicator />}
      <Text style={styles.text}>
        {label}
        {percent !== undefined && ` ${percent}%`}
      </Text>
      {percent !== undefined && (
        <View style={styles.progressTrack}>
          <View style={[styles.progressFill, { width: `${percent}%` }]} />
        </View>
      )}
    </View>
  );
}

async function readRecordingPage(download: Download, page: number) {
  const offset = page * PAGE_BYTES;
  const length = Math.min(PAGE_BYTES, download.size - offset);
  if (length === 0) {
    return '';
  }

  // Read up to three extra bytes to finish a UTF-8 character crossing a page boundary.
  const readLength = Math.min(length + 3, download.size - offset);
  // RNFS declares its iOS range arguments as NSInteger pointers.
  const bytes: string =
    Platform.OS === 'ios'
      ? await NativeModules.PolarExampleFileReader.readBytes(
          download.filePath,
          readLength,
          offset
        )
      : await RNFS.read(download.filePath, readLength, offset, 'ascii');
  const isContinuation = (index: number) =>
    (bytes.charCodeAt(index) & 0xc0) === 0x80;
  let start = 0;
  while (start < length && isContinuation(start)) {
    start++;
  }
  let end = length;
  while (end < bytes.length && isContinuation(end)) {
    end++;
  }
  const escaped = bytes
    .slice(start, end)
    .replace(/[%\x80-\xff]/g, (byte) => `%${byte.charCodeAt(0).toString(16)}`);
  return decodeURIComponent(escaped);
}

function RecordingViewer({
  download,
  onClose,
  onDeleteFromPolar,
  busy,
}: {
  download: Download;
  onClose: () => void;
  onDeleteFromPolar?: () => void;
  busy: boolean;
}) {
  const reader = useRef(new RecordingSampleReader()).current;
  const [samples, setSamples] = useState<RecordingSample[]>([]);
  const [visible, setVisible] = useState<RecordingSample[]>([]);
  const [nextPage, setNextPage] = useState(0);
  const [requestedPages, setRequestedPages] = useState(1);
  const [error, setError] = useState<string>();
  const [invalidRecording, setInvalidRecording] = useState(false);
  const pageCount = Math.ceil(download.size / PAGE_BYTES);
  const hasMore = !reader.finished && nextPage < pageCount;
  const loading = error === undefined && hasMore && nextPage < requestedPages;

  useEffect(() => {
    if (!loading) return;
    let active = true;
    readRecordingPage(download, nextPage)
      .then((text) => {
        if (!active) return;
        try {
          const batch = reader.push(text);
          setSamples((current) => [...current, ...batch]);
          setNextPage(nextPage + 1);
          if (!reader.finished && nextPage + 1 === pageCount) {
            throw new Error('The recording has no complete samples array.');
          }
          if (batch.length === 0 && !reader.finished) {
            setRequestedPages((current) => Math.max(current, nextPage + 2));
          }
        } catch (cause) {
          setInvalidRecording(true);
          setError(errorMessage(cause));
        }
      })
      .catch((cause: unknown) => {
        if (active) setError(errorMessage(cause));
      });
    return () => {
      active = false;
    };
  }, [download, loading, nextPage, pageCount, reader]);

  const viewabilityConfig = useRef({ itemVisiblePercentThreshold: 1 }).current;
  const onViewableItemsChanged = useRef<
    NonNullable<ComponentProps<typeof FlatList<RecordingSample>>['onViewableItemsChanged']>
  >(
    ({ viewableItems }) => {
      setVisible(viewableItems.map(({ item }) => item));
    }
  ).current;
  const loadMore = () => {
    if (error === undefined && hasMore) {
      setRequestedPages((current) => Math.max(current, nextPage + 1));
    }
  };

  return (
    <View style={styles.screen}>
      <View style={styles.toolbar}>
        <Button title="Back" onPress={onClose} />
        <Text accessibilityRole="header" style={styles.heading}>
          Recording
        </Text>
      </View>
      <Text style={[styles.recordingName, styles.viewerPath]}>
        {download.recordingPath}
      </Text>
      {onDeleteFromPolar && (
        <View style={styles.buttonDeleteFromPolar}>
          <Button
            title="Delete from Polar"
            onPress={onDeleteFromPolar}
            disabled={busy}
          />
        </View>
      )}
      <RecordingViewportGraph samples={visible} />
      <FlatList
        data={samples}
        viewabilityConfig={viewabilityConfig}
        onViewableItemsChanged={onViewableItemsChanged}
        ListHeaderComponent={
          reader.header ? (
            <Text selectable style={styles.json}>
              {reader.header}
            </Text>
          ) : undefined
        }
        keyExtractor={(_, index) => String(index)}
        contentContainerStyle={styles.recordingContent}
        onEndReached={loadMore}
        onEndReachedThreshold={0.5}
        renderItem={({ item }) => (
          <Text selectable style={styles.json}>
            {JSON.stringify(item)}
          </Text>
        )}
        ListEmptyComponent={
          !hasMore && error === undefined ? (
            <Text style={styles.text}>This recording is empty.</Text>
          ) : undefined
        }
        ListFooterComponent={
          error !== undefined ? (
            <View>
              <Text style={styles.text}>Could not read recording. {error}</Text>
              {!invalidRecording && (
                <Button title="Retry" onPress={() => setError(undefined)} />
              )}
            </View>
          ) : loading ? (
            <ActivityIndicator accessibilityLabel="Loading recording" />
          ) : undefined
        }
      />
    </View>
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: '#FFF' },
  toolbar: {
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
    paddingHorizontal: 12,
    paddingVertical: 8,
  },
  heading: { flexShrink: 1, color: '#000', fontSize: 19, fontWeight: '600' },
  list: { padding: 16, gap: 12 },
  row: {
    borderWidth: 1,
    borderColor: '#CCC',
    borderRadius: 8,
    padding: 12,
    gap: 4,
  },
  recordingName: { color: '#000', fontWeight: '600' },
  text: { color: '#333' },
  actions: { flexDirection: 'row', flexWrap: 'wrap', gap: 4 },
  downloadProgress: {
    flexDirection: 'row',
    alignItems: 'center',
    flexWrap: 'wrap',
    gap: 8,
  },
  progressTrack: {
    width: '100%',
    height: 6,
    backgroundColor: '#DDD',
    borderRadius: 3,
    overflow: 'hidden',
  },
  progressFill: { height: '100%', backgroundColor: '#1565C0' },
  viewerPath: { marginHorizontal: 16 },
  recordingContent: { padding: 16 },
  json: { color: '#222', fontFamily: 'monospace' },
  buttonDeleteFromPolar: {marginLeft: 16, marginRight: 16}
});
