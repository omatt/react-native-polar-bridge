import { ConnectedDeviceScreen } from './components/ConnectedDeviceScreen';
import { ScanScreen } from './components/ScanScreen';
import { usePolarDevice } from './hooks/usePolarDevice';
export default function App() {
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
