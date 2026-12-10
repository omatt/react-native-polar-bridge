import { useEffect, useRef, useState } from 'react';
import {
  ActivityIndicator,
  Alert,
  Button,
  Modal,
  StyleSheet,
  Text,
  View,
} from 'react-native';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';
import {
  deleteAllOfflineRecordings,
  getOfflineRecordingStatus,
  OfflineRecordingTriggerMode,
  setPolarRecordingTrigger,
  startOfflineRecording,
  stopOfflineRecording,
} from 'react-native-polar-bridge';
import type { DeviceCapabilities } from '../utils/deviceCapabilities';
import { confirmRecordingDeletion } from '../utils/confirmRecordingDeletion';
import {
  BatchDownloadCancelled,
  downloadAllRecordingsToPhone,
  type BatchDownloadProgress,
} from '../utils/offlineRecordingDownloads';
import { ActionButton } from './ExampleScreen';

const triggerModes = [
  {
    label: 'System Start',
    mode: OfflineRecordingTriggerMode.TRIGGER_SYSTEM_START,
  },
  {
    label: 'Exercise Start',
    mode: OfflineRecordingTriggerMode.TRIGGER_EXERCISE_START,
  },
  { label: 'Disabled', mode: OfflineRecordingTriggerMode.TRIGGER_DISABLED },
] as const;

type Props = {
  deviceId: string;
  capabilities?: DeviceCapabilities;
  onBrowse: () => void;
};

export function OfflineRecordingControls({
  deviceId,
  capabilities,
  onBrowse,
}: Props) {
  const [showTriggerPicker, setShowTriggerPicker] = useState(false);
  const [checkingStatus, setCheckingStatus] = useState(false);
  const batch = useRef<AbortController | null>(null);
  const [cancelling, setCancelling] = useState(false);
  const [downloading, setDownloading] = useState(false);
  const [downloadProgress, setDownloadProgress] =
    useState<BatchDownloadProgress>();
  useEffect(
    () => () => {
      const active = batch.current;
      batch.current = null;
      active?.abort();
    },
    []
  );
  const features = capabilities?.offlineRecordingFeatures ?? [];
  const canConfigure = features.length > 0;
  if (!capabilities?.offlineRecording && !canConfigure) return null;

  const changeRecording = async (action: 'start' | 'stop') => {
    try {
      const command =
        action === 'start' ? startOfflineRecording : stopOfflineRecording;
      const result = await command(deviceId, features);
      console.log(`Polar ${action} offline recording`, result.result);
    } catch (error) {
      Alert.alert(
        `Could not ${action} offline recording`,
        (error as Error).message
      );
    }
  };

  const checkStatus = async () => {
    setCheckingStatus(true);
    try {
      const active = await getOfflineRecordingStatus(deviceId);
      Alert.alert(
        'Offline Recording Status',
        active.length
          ? `Recording in progress for ${active.join(', ')}.`
          : 'No offline recording is in progress.'
      );
    } catch (error) {
      Alert.alert(
        'Could not check offline recording status',
        (error as Error).message
      );
    } finally {
      setCheckingStatus(false);
    }
  };

  const confirmDownload = () => {
    Alert.alert(
      'Download all offline recordings?',
      `Save all offline recordings from Polar device ${deviceId} to this phone? Existing phone copies of these recordings will be replaced.`,
      [
        { text: 'Cancel', style: 'cancel' },
        {
          text: 'Download',
          onPress: () => {
            if (batch.current) return;
            const controller = new AbortController();
            batch.current = controller;
            setDownloadProgress(undefined);
            setDownloading(true);
            void downloadAllRecordingsToPhone(
              deviceId,
              setDownloadProgress,
              controller.signal
            )
              .then((count) => {
                if (batch.current === controller) {
                  Alert.alert(
                    'Offline recordings',
                    `Downloaded ${count} recording(s).`
                  );
                }
              })
              .catch((error: Error) => {
                if (batch.current === controller) {
                  Alert.alert(
                    error instanceof BatchDownloadCancelled
                      ? 'Download cancelled'
                      : 'Download interrupted',
                    error.message
                  );
                }
              })
              .finally(() => {
                if (batch.current !== controller) return;
                batch.current = null;
                setDownloading(false);
                setCancelling(false);
                setDownloadProgress(undefined);
              });
          },
        },
      ]
    );
  };

  return (
    <>
      {canConfigure && (
        <>
          <ActionButton
            title="Start Offline Recording"
            onPress={() => void changeRecording('start')}
          />
          <ActionButton
            title="Stop Offline Recording"
            onPress={() => void changeRecording('stop')}
          />
        </>
      )}
      {capabilities?.offlineRecording && (
        <>
          <ActionButton
            title={
              checkingStatus
                ? 'Checking Recording Status…'
                : 'Get Offline Recording Status'
            }
            disabled={checkingStatus}
            onPress={() => void checkStatus()}
          />
          <ActionButton
            title="Browse Offline Recordings"
            disabled={downloading}
            onPress={onBrowse}
          />
          <ActionButton
            title="Delete All Offline Recordings from Polar"
            disabled={downloading}
            onPress={() =>
              confirmRecordingDeletion(
                'Delete all from Polar',
                `Permanently remove every offline recording from Polar device ${deviceId}? Downloaded copies on this phone will be kept.`,
                () => deleteAllOfflineRecordings(deviceId)
              )
            }
          />
          <ActionButton
            title={
              downloading
                ? 'Downloading Offline Recordings…'
                : 'Download All Offline Recordings'
            }
            disabled={downloading}
            onPress={confirmDownload}
          />
          {downloading && (
            <>
              <BulkDownloadProgress progress={downloadProgress} />
              <ActionButton
                title={cancelling ? 'Cancelling download…' : 'Cancel download'}
                disabled={cancelling}
                onPress={() => {
                  setCancelling(true);
                  batch.current?.abort();
                }}
              />
            </>
          )}
        </>
      )}
      {canConfigure && (
        <>
          <ActionButton
            title="Set Recording Trigger"
            onPress={() => setShowTriggerPicker(true)}
          />
          <Modal
            visible={showTriggerPicker}
            transparent
            onRequestClose={() => setShowTriggerPicker(false)}
          >
            <SafeAreaProvider>
              <SafeAreaView style={styles.backdrop}>
                <View style={styles.panel} accessibilityViewIsModal>
                  <Text accessibilityRole="header" style={styles.heading}>
                    Polar Recording Trigger
                  </Text>
                  {triggerModes.map(({ label, mode }) => (
                    <Button
                      key={mode}
                      title={label}
                      onPress={() => {
                        setShowTriggerPicker(false);
                        setPolarRecordingTrigger(deviceId, mode, features);
                      }}
                    />
                  ))}
                  <Button
                    title="Cancel"
                    onPress={() => setShowTriggerPicker(false)}
                  />
                </View>
              </SafeAreaView>
            </SafeAreaProvider>
          </Modal>
        </>
      )}
    </>
  );
}

function BulkDownloadProgress({
  progress,
}: {
  progress?: BatchDownloadProgress;
}) {
  const percent = progress?.current?.percent;
  const status = !progress
    ? 'Finding offline recordings…'
    : `${progress.completed} of ${progress.total} recordings saved`;
  const current = progress?.current;
  return (
    <View
      accessible
      accessibilityRole="progressbar"
      accessibilityLabel={status}
      accessibilityValue={
        percent === undefined ? undefined : { min: 0, max: 100, now: percent }
      }
      style={styles.bulkProgress}
    >
      <Text style={styles.label}>{status}</Text>
      {current && (
        <Text style={styles.label}>
          {current.stage === 'saving'
            ? 'Saving to phone…'
            : 'Downloading from Polar…'}
          {percent === undefined ? '' : ` ${percent}%`}
        </Text>
      )}
      {percent === undefined ? (
        <ActivityIndicator />
      ) : (
        <View style={styles.progressTrack}>
          <View style={[styles.progressFill, { width: `${percent}%` }]} />
        </View>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  bulkProgress: { width: '70%', gap: 6, marginTop: 8 },
  label: { color: '#333', textAlign: 'center' },
  progressTrack: {
    height: 6,
    borderRadius: 3,
    backgroundColor: '#DDD',
    overflow: 'hidden',
  },
  progressFill: { height: '100%', backgroundColor: '#1565C0' },
  backdrop: {
    flex: 1,
    justifyContent: 'center',
    padding: 24,
    backgroundColor: 'rgba(0, 0, 0, 0.5)',
  },
  panel: {
    alignSelf: 'center',
    width: '100%',
    maxWidth: 360,
    padding: 20,
    gap: 8,
    borderRadius: 12,
    backgroundColor: '#FFF',
  },
  heading: { color: '#000', fontSize: 16 },
});
