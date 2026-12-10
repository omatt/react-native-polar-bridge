import { useCallback, useEffect, useState } from 'react';
import { Alert, StyleSheet, Switch, Text, View } from 'react-native';
import {
  disableSdkMode,
  doFactoryReset,
  enableSdkMode,
  getBatteryLevel,
  getChargerState,
  getDeviceTime,
  getDiskSpace,
  setDeviceTime,
} from 'react-native-polar-bridge';
import type { DiskSpace } from '../../../src/PolarDataModel';
import { useSensorStreams } from '../hooks/useSensorStreams';
import OfflineRecordingsScreen from '../OfflineRecordingsScreen';
import type { DeviceCapabilities } from '../utils/deviceCapabilities';
import { ActionButton, ExampleScreen } from './ExampleScreen';
import { OfflineRecordingControls } from './OfflineRecordingControls';

type Props = {
  deviceId: string;
  initialBatteryLevel?: number;
  capabilities?: DeviceCapabilities;
  streamingTypes?: { hr: string[]; online: string[] };
  onDisconnect: () => void;
};

export function ConnectedDeviceScreen({
  deviceId,
  initialBatteryLevel,
  capabilities,
  streamingTypes,
  onDisconnect,
}: Props) {
  const [batteryLevel, setBatteryLevel] = useState(initialBatteryLevel);
  const batteryAvailable = capabilities?.battery;
  useEffect(() => {
    if (!batteryAvailable) return;
    let active = true;
    void getBatteryLevel(deviceId)
      .then(({ batteryLevel: level }) => {
        if (active && level >= 0 && level <= 100) setBatteryLevel(level);
      })
      .catch((error) =>
        console.warn('Could not read Polar battery level', error)
      );
    return () => {
      active = false;
    };
  }, [batteryAvailable, deviceId]);

  const [diskSpace, setDiskSpace] = useState<DiskSpace>();
  const [readingDiskSpace, setReadingDiskSpace] = useState(false);
  const usedSpace = diskSpace ? diskSpace.totalSpace - diskSpace.freeSpace : 0;
  const percentUsed = diskSpace ? (usedSpace / diskSpace.totalSpace) * 100 : 0;

  const readDiskSpace = async () => {
    setReadingDiskSpace(true);
    try {
      const result = await getDiskSpace(deviceId);
      const { freeSpace, totalSpace } = result;
      if (
        !Number.isFinite(totalSpace) ||
        totalSpace <= 0 ||
        !Number.isFinite(freeSpace) ||
        freeSpace < 0 ||
        freeSpace > totalSpace
      ) {
        throw new Error('The device reported invalid disk space.');
      }
      setDiskSpace(result);
    } catch (error) {
      Alert.alert('Could not read Polar disk space', (error as Error).message);
    } finally {
      setReadingDiskSpace(false);
    }
  };

  const [showRecordings, setShowRecordings] = useState(false);
  const closeRecordings = useCallback(() => setShowRecordings(false), []);
  const streams = useSensorStreams(deviceId);
  const availableStreams = [
    (streamingTypes?.hr.includes('HR') ||
      streamingTypes?.online.includes('HR')) &&
      streams.hr,
    streamingTypes?.online.includes('ACC') && streams.acc,
    streamingTypes?.online.includes('GYRO') && streams.gyr,
    streamingTypes?.online.includes('PPG') && streams.ppg,
  ].filter((stream) => stream !== undefined && stream !== false);

  const stopStreams = () => {
    [streams.hr, streams.acc, streams.gyr, streams.ppg].forEach((stream) =>
      stream.stop()
    );
  };

  const log = <Result,>(label: string, result: Promise<Result>) => {
    void result
      .then((value) => console.log(label, value))
      .catch((error) => Alert.alert(label, (error as Error).message));
  };

  const showDeviceTime = async () => {
    try {
      const { timeMs } = await getDeviceTime(deviceId);
      const phoneMs = Date.now();
      const polarMs = Math.round(timeMs);
      Alert.alert(
        'Device Time',
        [
          `Phone (UTC+0): ${new Date(phoneMs).toISOString()}`,
          `Polar (UTC+0): ${new Date(polarMs).toISOString()}`,
          `Difference (phone − Polar): ${phoneMs - polarMs} ms`,
        ].join('\n\n')
      );
    } catch (error) {
      Alert.alert('Could not read Polar device time', (error as Error).message);
    }
  };

  if (showRecordings) {
    return (
      <OfflineRecordingsScreen deviceId={deviceId} onClose={closeRecordings} />
    );
  }

  return (
    <ExampleScreen>
      <Text style={styles.label}>Connected: {deviceId}</Text>
      <Text style={styles.label}>
        Battery:{' '}
        {batteryLevel !== undefined && batteryLevel >= 0 && batteryLevel <= 100
          ? `${batteryLevel}%`
          : 'Unavailable'}
      </Text>
      <ActionButton
        title="Disconnect"
        onPress={() => {
          stopStreams();
          onDisconnect();
        }}
      />
      {capabilities?.sdkMode != null && (
        <ActionButton
          title={capabilities.sdkMode ? 'Disable SDK Mode' : 'Enable SDK Mode'}
          onPress={() => {
            stopStreams();
            const command = capabilities.sdkMode
              ? disableSdkMode
              : enableSdkMode;
            command(deviceId);
          }}
        />
      )}
      {availableStreams.length > 0 && (
        <View style={styles.switchRow}>
          <Switch
            trackColor={{ false: '#767577', true: '#81b0ff' }}
            thumbColor={streams.logCSV ? '#f5dd4b' : '#f4f3f4'}
            ios_backgroundColor="#3e3e3e"
            onValueChange={streams.setLogCSV}
            value={streams.logCSV}
          />
          <Text style={styles.label}>Store Stream into CSV</Text>
        </View>
      )}
      {availableStreams.map((stream) => (
        <View key={stream.code} style={styles.stream}>
          <ActionButton
            title={`${stream.isRunning ? 'Stop' : 'Start'} Streaming ${stream.code} Data`}
            onPress={stream.toggle}
          />
          <Text style={styles.reading}>
            {stream.label}: {stream.reading}
          </Text>
        </View>
      ))}
      {capabilities?.battery && (
        <ActionButton
          title="Get Battery Level"
          onPress={() =>
            log(
              'Polar battery level',
              getBatteryLevel(deviceId).then((result) => {
                setBatteryLevel(result.batteryLevel);
                return result;
              })
            )
          }
        />
      )}
      {capabilities?.charger && (
        <ActionButton
          title="Get Battery State"
          onPress={() => log('Polar charger state', getChargerState(deviceId))}
        />
      )}
      {capabilities?.clock && (
        <>
          <ActionButton
            title="Set Device Time"
            onPress={() => setDeviceTime(deviceId)}
          />
          <ActionButton
            title="Get Device Time"
            onPress={() => void showDeviceTime()}
          />
        </>
      )}
      {capabilities?.deviceControl && (
        <>
          {diskSpace && (
            <View style={styles.diskUsage} accessibilityLiveRegion="polite">
              <Text style={styles.reading}>
                Polar storage · {percentUsed.toFixed(1)}% used
              </Text>
              <View
                accessibilityRole="progressbar"
                accessibilityLabel="Polar storage used"
                accessibilityValue={{
                  min: 0,
                  max: 100,
                  now: Math.round(percentUsed),
                }}
                style={styles.diskTrack}
              >
                <View style={[styles.diskFill, { width: `${percentUsed}%` }]} />
              </View>
              <Text style={styles.reading}>
                {usedSpace.toLocaleString()} used ·{' '}
                {diskSpace.freeSpace.toLocaleString()} free ·{' '}
                {diskSpace.totalSpace.toLocaleString()} total (bytes)
              </Text>
            </View>
          )}
          <ActionButton
            title={readingDiskSpace ? 'Reading Disk Space…' : 'Get Disk Space'}
            disabled={readingDiskSpace}
            onPress={() => void readDiskSpace()}
          />
        </>
      )}
      <OfflineRecordingControls
        deviceId={deviceId}
        capabilities={capabilities}
        onBrowse={() => setShowRecordings(true)}
      />
      {capabilities?.deviceControl && (
        <ActionButton
          title="Factory Reset"
          onPress={() =>
            Alert.alert(
              'Warning',
              'Are you sure you want to perform a factory reset on the Polar device?',
              [
                { text: 'Cancel', style: 'cancel' },
                {
                  text: 'Yes',
                  style: 'destructive',
                  onPress: () => doFactoryReset(deviceId),
                },
              ],
              { cancelable: false }
            )
          }
        />
      )}
    </ExampleScreen>
  );
}

const styles = StyleSheet.create({
  label: { fontSize: 16, color: '#000' },
  switchRow: {
    marginTop: 20,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
  },
  diskUsage: { width: '70%', gap: 6, marginTop: 16 },
  diskTrack: {
    height: 8,
    backgroundColor: '#DDD',
    borderRadius: 4,
    overflow: 'hidden',
  },
  diskFill: { height: '100%', backgroundColor: '#1565C0' },
  stream: { width: '100%', alignItems: 'center' },
  reading: { color: '#000', textAlign: 'center', marginTop: 4 },
});
