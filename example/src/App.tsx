import { Platform, StatusBar, StyleSheet } from 'react-native';
import {
  initialWindowMetrics,
  SafeAreaProvider,
  SafeAreaView,
} from 'react-native-safe-area-context';
import { ConnectedDeviceScreen } from './components/ConnectedDeviceScreen';
import { ScanScreen } from './components/ScanScreen';
import { usePolarDevice } from './hooks/usePolarDevice';
export default function App() {
  return (
    <SafeAreaProvider
      initialMetrics={initialWindowMetrics}
      style={styles.screen}
    >
      <SafeAreaView style={styles.screen}>
        {Platform.OS === 'ios' && <StatusBar barStyle="dark-content" />}
        <DeviceScreen />
      </SafeAreaView>
    </SafeAreaProvider>
  );
}

function DeviceScreen() {
  const device = usePolarDevice();

  if (device.connectedDeviceId) {
    return (
      <ConnectedDeviceScreen
        key={device.connectedDeviceId}
        deviceId={device.connectedDeviceId}
        initialBatteryLevel={device.batteryLevel}
        capabilities={device.capabilities}
        streamingTypes={device.streamingTypes}
        onDisconnect={device.disconnect}
      />
    );
  }

  return (
    <ScanScreen
      devices={device.devices}
      isScanning={device.isScanning}
      isConnecting={device.isConnecting}
      onScan={device.scan}
      onConnect={device.connect}
    />
  );
}

const styles = StyleSheet.create({
  screen: { flex: 1, backgroundColor: "#FFF" },
});
