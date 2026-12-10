import { Alert } from 'react-native';
import { useCallback, useEffect, useRef, useState } from 'react';
import {
  connectToDevice,
  disconnectFromDevice,
  emittedEventId,
  getAvailableHRServiceDataTypes,
  getAvailableOnlineStreamDataTypes,
  polarEmitter,
  scanDevices,
} from 'react-native-polar-bridge';
import type { ScannedDevice } from '../../../src/PolarDataModel';
import {
  getDeviceCapabilities,
  type DeviceCapabilities,
} from '../utils/deviceCapabilities';
import {
  clearConnectedPolarDeviceId,
  getConnectedPolarDeviceId,
  setConnectedPolarDeviceId,
} from '../utils/storage';

import {
  checkPermission,
  requestPermissions,
} from '../utils/permissions_manager';

type DeviceState = {
  deviceId: string;
  address?: string;
  state: 'connected' | 'disconnected' | 'capabilitiesChanged';
};

const isSameDevice = (identifier: string, event: DeviceState) =>
  [event.deviceId, event.address].some(
    (value) => value?.toUpperCase() === identifier.toUpperCase()
  );

function useStreamingTypes(deviceId: string | null) {
  const [snapshot, setSnapshot] = useState<{
    deviceId: string;
    hr: string[];
    online: string[];
  }>();
  useEffect(() => {
    if (!deviceId) return;
    let active = true;
    const timers = new Map<string, ReturnType<typeof setTimeout>>();
    setSnapshot({ deviceId, hr: [], online: [] });

    const probe = (
      key: 'hr' | 'online',
      load: (id: string) => Promise<string[]>
    ) => {
      let pending = false;
      const refresh = async (retries = 2) => {
        if (!active || pending) return;
        clearTimeout(timers.get(key));
        pending = true;
        try {
          const types = await load(deviceId);
          if (active) {
            setSnapshot((previous) =>
              previous?.deviceId === deviceId
                ? { ...previous, [key]: types }
                : previous
            );
          }
        } catch {
          if (active && retries > 0) {
            timers.set(
              key,
              setTimeout(() => void refresh(retries - 1), 500)
            );
          }
        } finally {
          pending = false;
        }
      };
      return refresh;
    };

    const refreshHr = probe('hr', getAvailableHRServiceDataTypes);
    const refreshOnline = probe('online', getAvailableOnlineStreamDataTypes);
    const refresh = () => {
      void refreshHr();
      void refreshOnline();
    };
    const listener = polarEmitter.addListener(
      emittedEventId.POLAR_DEVICE_STATE,
      (event: DeviceState) => {
        if (
          event.state === 'capabilitiesChanged' &&
          isSameDevice(deviceId, event)
        )
          refresh();
      }
    );
    refresh();
    return () => {
      active = false;
      timers.forEach((timer) => clearTimeout(timer));
      listener.remove();
    };
  }, [deviceId]);

  return snapshot?.deviceId === deviceId ? snapshot : undefined;
}

export function usePolarDevice() {
  const [devices, setDevices] = useState<ScannedDevice[]>([]);
  const [isScanning, setIsScanning] = useState(false);
  const scanning = useRef(false);
  const requestingScanPermission = useRef(false);
  const stopScan = useCallback(() => {
    if (!scanning.current) return;
    scanning.current = false;
    setIsScanning(false);
    scanDevices(); // The bridge's scan method toggles an active scan off.
  }, []);
  const [connectedDeviceId, setConnectedDeviceId] = useState<string | null>(
    null
  );

  const [batteryLevel, setBatteryLevel] = useState<number>();
  const streamingTypes = useStreamingTypes(connectedDeviceId);
  const desiredDevice = useRef<string | null>(null);
  const connectionAttempt = useRef<object | null>(null);
  const [isConnecting, setIsConnecting] = useState(false);
  const [capabilitySnapshot, setCapabilitySnapshot] = useState<{
    deviceId: string;
    features: DeviceCapabilities;
  }>();
  const capabilities =
    capabilitySnapshot?.deviceId === connectedDeviceId
      ? capabilitySnapshot?.features
      : undefined;
  const clearConnection = useCallback(() => {
    setConnectedDeviceId(null);
    setBatteryLevel(undefined);
    setCapabilitySnapshot(undefined);
  }, []);

  const handleConnect = useCallback(
    async (deviceId: string) => {
      if (connectionAttempt.current) return;
      if (desiredDevice.current && desiredDevice.current !== deviceId) {
        disconnectFromDevice(desiredDevice.current);
      }
      const attempt = {};
      connectionAttempt.current = attempt;
      desiredDevice.current = deviceId;
      setIsConnecting(true);

      let timeout: ReturnType<typeof setTimeout> | undefined;
      try {
        const connection = await Promise.race([
          connectToDevice(deviceId),
          new Promise<never>((_, reject) => {
            timeout = setTimeout(
              () => reject(new Error('The device did not respond.')),
              15000
            );
          }),
        ]);
        if (connectionAttempt.current !== attempt) return;
        stopScan();
        setDevices([]);
        setBatteryLevel(connection.batteryLevel);
        setConnectedDeviceId(deviceId);
        void setConnectedPolarDeviceId(deviceId);
      } catch (error) {
        if (connectionAttempt.current !== attempt) return;
        desiredDevice.current = null;
        disconnectFromDevice(deviceId);
        Alert.alert(
          'Could not connect to Polar device',
          (error as Error).message
        );
      } finally {
        clearTimeout(timeout);
        if (connectionAttempt.current === attempt) {
          connectionAttempt.current = null;
          setIsConnecting(false);
        }
      }
    },
    [stopScan]
  );

  useEffect(() => {
    const listener = polarEmitter.addListener(
      emittedEventId.POLAR_DEVICE_STATE,
      (event: DeviceState) => {
        const deviceId = desiredDevice.current;
        if (!deviceId || !isSameDevice(deviceId, event)) return;
        if (event.state === 'disconnected') {
          clearConnection();
        } else if (event.state === 'connected' && !connectionAttempt.current) {
          stopScan();
          setDevices([]);
          setConnectedDeviceId(deviceId);
        }
      }
    );
    let active = true;
    void getConnectedPolarDeviceId()
      .then(async (id) => {
        if (
          id &&
          (await checkPermission()) &&
          active &&
          !desiredDevice.current
        ) {
          void handleConnect(id);
        }
      })
      .catch((error) =>
        console.warn('Could not restore the Polar connection', error)
      );

    return () => {
      active = false;
      connectionAttempt.current = null;
      listener.remove();
    };
  }, [handleConnect, clearConnection, stopScan]);

  useEffect(() => {
    if (!connectedDeviceId) return;
    let active = true;
    let timer: ReturnType<typeof setTimeout> | undefined;
    let loading = false;
    let refreshRequested = false;

    const refresh = async () => {
      if (!active) return;
      if (loading) {
        refreshRequested = true;
        return;
      }
      loading = true;
      try {
        do {
          refreshRequested = false;
          const features = await getDeviceCapabilities(connectedDeviceId);
          if (!active) return;
          setCapabilitySnapshot({ deviceId: connectedDeviceId, features });
        } while (refreshRequested);
      } catch (error) {
        console.warn('Could not read Polar device capabilities', error);
      } finally {
        loading = false;
      }
    };

    const listener = polarEmitter.addListener(
      emittedEventId.POLAR_DEVICE_STATE,
      (event: DeviceState) => {
        if (
          event.state === 'capabilitiesChanged' &&
          isSameDevice(connectedDeviceId, event)
        ) {
          clearTimeout(timer);
          timer = setTimeout(() => void refresh(), 75);
        }
      }
    );
    void refresh();
    return () => {
      active = false;
      clearTimeout(timer);
      listener.remove();
    };
  }, [connectedDeviceId]);

  /**
   * Scan Devices
   */
  useEffect(() => {
    const onDeviceFound = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_FOUND,
      (device: ScannedDevice) => {
        if (!scanning.current || (!device.deviceId && !device.address)) return;
        setDevices((previous) => {
          const index = previous.findIndex((entry) =>
            device.deviceId
              ? entry.deviceId === device.deviceId
              : entry.address === device.address
          );
          if (index < 0) return [...previous, device];
          return previous.map((entry, i) => (i === index ? device : entry));
        });
      }
    );

    const onScanError = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_ERROR,
      (err: { message?: string }) => {
        scanning.current = false;
        setIsScanning(false);
        Alert.alert(
          'Could not scan for Polar devices',
          err.message || 'Check that Bluetooth is turned on and try again.'
        );
      }
    );

    const onScanComplete = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_COMPLETE,
      () => {
        scanning.current = false;
        setIsScanning(false);
      }
    );

    return () => {
      onDeviceFound.remove();
      onScanError.remove();
      onScanComplete.remove();
    };
  }, []);

  const handleScanDevices = async () => {
    if (scanning.current) {
      stopScan();
      return;
    }
    if (requestingScanPermission.current) return;
    requestingScanPermission.current = true;
    try {
      if (!(await requestPermissions())) return;
      setDevices([]);
      scanning.current = true;
      setIsScanning(true);
      scanDevices();
    } catch (error) {
      scanning.current = false;
      setIsScanning(false);
      Alert.alert('Could not scan for Polar devices', (error as Error).message);
    } finally {
      requestingScanPermission.current = false;
    }
  };

  const handleDisconnect = () => {
    if (!connectedDeviceId) return;
    desiredDevice.current = null;
    disconnectFromDevice(connectedDeviceId);
    clearConnection();
    void clearConnectedPolarDeviceId().catch((error) =>
      console.warn('Could not clear the saved Polar device', error)
    );
  };

  return {
    devices,
    connectedDeviceId,
    batteryLevel,
    capabilities,
    streamingTypes,
    isScanning,
    isConnecting,
    scan: handleScanDevices,
    connect: handleConnect,
    disconnect: handleDisconnect,
  };
}
