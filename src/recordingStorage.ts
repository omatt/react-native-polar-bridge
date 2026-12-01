import { NativeModules, Platform } from 'react-native';

export interface PolarRecordedBatch {
  event: 'PolarHrData' | 'PolarAccData' | 'PolarGyrData' | 'PolarPpgData';
  samples: Record<string, unknown>[];
}

export interface PolarRecordingPage {
  batches: PolarRecordedBatch[];
  nextOffset: string;
}

interface RecordingStorage {
  begin(deviceId: string): Promise<string>;
  end(sessionId: string): Promise<void>;
  remove(sessionId: string): Promise<void>;
  read(sessionId: string, offset: string, limit: number): Promise<PolarRecordingPage>;
}

function storage(): RecordingStorage {
  const module = NativeModules.PolarRecordingStorage;
  if (Platform.OS !== 'ios' || !module) {
    throw new Error('Polar recording storage requires the iOS native module');
  }
  return module;
}

export async function beginPolarRecording(deviceId: string) {
  return storage().begin(deviceId);
}

export async function endPolarRecording(sessionId: string) {
  return storage().end(sessionId);
}

export async function deletePolarRecording(sessionId: string) {
  return storage().remove(sessionId);
}

export async function readPolarRecording(
  sessionId: string,
  offset = '0',
  limit = 50
) {
  return storage().read(sessionId, offset, limit);
}
