import PolarBridge from './NativePolarBridge';
import { NativeEventEmitter, Platform } from 'react-native';

// Keep the bridge's variadic listener API across React Native versions.
type PolarEventEmitter = Omit<NativeEventEmitter, 'addListener'> & {
  addListener<Args extends unknown[]>(
    eventName: string,
    listener: (...args: Args) => unknown,
    context?: unknown
  ): ReturnType<NativeEventEmitter['addListener']>;
};

export const polarEmitter = (
  Platform.OS === 'android'
    ? new NativeEventEmitter()
    : new NativeEventEmitter(PolarBridge as any)
) as PolarEventEmitter;
