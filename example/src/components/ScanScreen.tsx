import { Button, StyleSheet, Text, View } from 'react-native';
import type { ScannedDevice } from '../../../src/PolarDataModel';
import { ActionButton, ExampleScreen } from './ExampleScreen';

type Props = {
  devices: ScannedDevice[];
  isScanning: boolean;
  isConnecting: boolean;
  onScan: () => void;
  onConnect: (deviceId: string) => void;
};

export function ScanScreen({
  devices,
  isScanning,
  isConnecting,
  onScan,
  onConnect,
}: Props) {
  return (
    <ExampleScreen>
      <ActionButton
        title={isScanning ? 'Stop Scan' : 'Scan Devices'}
        onPress={onScan}
      />
      {isScanning && devices.length === 0 && (
        <Text>Looking for Polar devices…</Text>
      )}
      {devices.map((device) => (
        <View key={device.deviceId || device.address} style={styles.device}>
          <View>
            <Text>ID: {device.deviceId}</Text>
            <Text>Name: {device.name || 'N/A'}</Text>
            <Text>RSSI: {device.rssi ?? 'N/A'}</Text>
            {device.isConnectable === false && (
              <Text>Not accepting connections</Text>
            )}
          </View>
          <View
            style={styles.buttonConnect}>
            <Button
              title="Connect"
              disabled={
                isConnecting || device.isConnectable === false || !device.deviceId
              }
              onPress={() => onConnect(device.deviceId)}
            />
          </View>
        </View>
      ))}
    </ExampleScreen>
  );
}

const styles = StyleSheet.create({
  device: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    marginTop: 10,
    marginBottom: 10,
    padding: 10,
    borderWidth: 1,
    borderColor: '#ccc',
    borderRadius: 5,
  },
  buttonConnect: {
    marginLeft: 10,
  }
});
