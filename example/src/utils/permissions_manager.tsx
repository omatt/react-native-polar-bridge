import { Alert, Platform } from 'react-native';
import {
  checkMultiple,
  openSettings,
  PERMISSIONS,
  requestMultiple,
  RESULTS,
  type Permission,
} from 'react-native-permissions';

const scanPermissions = Platform.select<Permission[]>({
  ios: [PERMISSIONS.IOS.BLUETOOTH],
  android:
    Number(Platform.Version) >= 31
      ? [
          PERMISSIONS.ANDROID.BLUETOOTH_SCAN,
          PERMISSIONS.ANDROID.BLUETOOTH_CONNECT,
        ]
      : [
          PERMISSIONS.ANDROID.ACCESS_COARSE_LOCATION,
          PERMISSIONS.ANDROID.ACCESS_FINE_LOCATION,
        ],
  default: [],
});

export async function checkPermission() {
  const statuses = await checkMultiple(scanPermissions);
  return (
    scanPermissions.length > 0 &&
    scanPermissions.every(
      (permission) => statuses[permission] === RESULTS.GRANTED
    )
  );
}

export async function requestPermissions() {
  if (await checkPermission()) return true;
  if (scanPermissions.length === 0) return false;

  const statuses = await requestMultiple(scanPermissions);
  if (
    scanPermissions.every(
      (permission) => statuses[permission] === RESULTS.GRANTED
    )
  ) {
    return true;
  }

  const blocked = scanPermissions.some(
    (permission) => statuses[permission] === RESULTS.BLOCKED
  );
  Alert.alert(
    'Scan permission required',
    'Allow Bluetooth access, or location access on older Android versions, to find nearby Polar devices.',
    blocked
      ? [
          { text: 'Cancel', style: 'cancel' },
          {
            text: 'Open Settings',
            onPress: () => void openSettings('application').catch(console.warn),
          },
        ]
      : [{ text: 'OK' }]
  );
  return false;
}
