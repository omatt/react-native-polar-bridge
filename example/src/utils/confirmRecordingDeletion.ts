import { Alert } from 'react-native';

export function confirmRecordingDeletion(
  action: string,
  message: string,
  onConfirm: () => void
) {
  Alert.alert(`${action}?`, message, [
    { text: 'Cancel', style: 'cancel' },
    { text: action, style: 'destructive', onPress: onConfirm },
  ]);
}
