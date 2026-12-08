import PolarBridge from './NativePolarBridge';
import { NativeEventEmitter, Platform } from 'react-native';

// Migrated NativeEventEmitter, maintains TurboModule support for RCTEventEmitter pattern
export const polarEmitter =
  Platform.OS === 'android'
    ? new NativeEventEmitter()
    : new NativeEventEmitter(PolarBridge as any);
