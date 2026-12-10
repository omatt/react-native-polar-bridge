import { useState } from 'react';
import { Alert, Button, Modal, StyleSheet, Text, View } from 'react-native';
import {
  deleteAllOfflineRecordings,
  downloadAllOfflineRecordings,
  getOfflineRecordingStatus,
  OfflineRecordingTriggerMode,
  setPolarRecordingTrigger,
  startOfflineRecording,
  stopOfflineRecording,
} from 'react-native-polar-bridge';
import type { DeviceCapabilities } from '../utils/deviceCapabilities';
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
          <ActionButton title="Browse Offline Recordings" onPress={onBrowse} />
          <ActionButton
            title="Delete All Offline Recordings"
            onPress={() => deleteAllOfflineRecordings(deviceId)}
          />
          <ActionButton
            title="Download All Offline Recordings"
            onPress={() => {
              void downloadAllOfflineRecordings(deviceId)
                .then((paths) =>
                  Alert.alert(
                    'Offline recordings',
                    `Downloaded ${paths.length} recording(s).`
                  )
                )
                .catch((error: Error) =>
                  Alert.alert('Download interrupted', error.message)
                );
            }}
          />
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
            <View style={styles.backdrop}>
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
            </View>
          </Modal>
        </>
      )}
    </>
  );
}

const styles = StyleSheet.create({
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
