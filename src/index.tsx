import PolarBridge from './NativePolarBridge';

export { polarEmitter } from './polarEmitter';

export function connectToDevice(deviceId: string) {
  return PolarBridge.connectToDevice(deviceId);
}

export function disconnectFromDevice(deviceId: string) {
  return PolarBridge.disconnectFromDevice(deviceId);
}

export function scanDevices() {
  return PolarBridge.scanDevices();
}

export function fetchHrData(deviceId: string, bufferMs: number | null = null) {
  // If bufferMs is null or undefined, set it to -1
  // Workaround to handle null/optional bufferMs
  const safeBufferMs = bufferMs ?? -1;
  return PolarBridge.fetchHrData(deviceId, safeBufferMs);
}

export function fetchAccData(deviceId: string, bufferMs: number | null = null) {
  const safeBufferMs = bufferMs ?? -1;
  return PolarBridge.fetchAccData(deviceId, safeBufferMs);
}

export function fetchGyrData(deviceId: string, bufferMs: number | null = null) {
  const safeBufferMs = bufferMs ?? -1;
  return PolarBridge.fetchGyrData(deviceId, safeBufferMs);
}

export function fetchPpgData(deviceId: string, bufferMs: number | null = null) {
  const safeBufferMs = bufferMs ?? -1;
  return PolarBridge.fetchPpgData(deviceId, safeBufferMs);
}

export function getBatteryLevel(deviceId: string){
  return PolarBridge.getBatteryLevel(deviceId);
}

export function getChargerState(deviceId: string) {
  return PolarBridge.getChargerState(deviceId);
}

export function enableSdkMode(deviceId: string) {
  return PolarBridge.enableSdkMode(deviceId);
}

export function disableSdkMode(deviceId: string) {
  return PolarBridge.disableSdkMode(deviceId);
}

export function setDeviceTime(deviceId: string) {
  return PolarBridge.setDeviceTime(deviceId);
}

export function getDeviceTime(deviceId: string) {
  return PolarBridge.getDeviceTime(deviceId);
}

export function getDiskSpace(deviceId: string) {
  return PolarBridge.getDiskSpace(deviceId);
}

export function doFactoryReset(deviceId: string) {
  return PolarBridge.doFactoryReset(deviceId);
}

export function startOfflineRecording(deviceId: string, features: string[]) {
  return PolarBridge.startOfflineRecording(deviceId, features);
}

export function stopOfflineRecording(deviceId: string, features: string[]) {
  return PolarBridge.stopOfflineRecording(deviceId, features);
}

export function getOfflineRecordingStatus(deviceId: string): Promise<string[]> {
  return PolarBridge.getOfflineRecordingStatus(deviceId);
}

export function setPolarRecordingTrigger(deviceId: string, recordingMode: number, features: string[]) {
  return PolarBridge.setPolarRecordingTrigger(deviceId, recordingMode, features);
}

export function fetchOfflineRecordings(deviceId: string) {
  return PolarBridge.fetchOfflineRecordings(deviceId);
}

export const fetchOfflineRecording = fetchOfflineRecordings;

export function downloadOfflineRecording(
  deviceId: string,
  recordingPath: string,
  destinationPath?: string | null
) {
  return PolarBridge.downloadOfflineRecording(
    deviceId,
    recordingPath,
    destinationPath ?? null
  );
}

export function cancelOfflineRecordingDownload(
  deviceId: string,
  recordingPath: string
) {
  PolarBridge.cancelOfflineRecordingDownload(deviceId, recordingPath);
}

export function downloadAllOfflineRecordings(
  deviceId: string,
  destinationPath?: string | null
) {
  return PolarBridge.downloadAllOfflineRecordings(
    deviceId,
    destinationPath ?? null
  );
}

export function deleteOfflineRecording(deviceId: string, recordingPath: string) {
  return PolarBridge.deleteOfflineRecording(deviceId, recordingPath);
}

export function deleteAllOfflineRecordings(deviceId: string) {
  return PolarBridge.deleteAllOfflineRecordings(deviceId);
}

export function disposeHrStream() {
  return PolarBridge.disposeHrStream();
}

export function disposeAccStream() {
  return PolarBridge.disposeAccStream();
}

export function disposeGyrStream() {
  return PolarBridge.disposeGyrStream();
}

export function disposePpgStream() {
  return PolarBridge.disposePpgStream();
}

export const emittedEventId = Object.freeze({
  SCAN_DEVICE_FOUND: 'onDeviceFound',
  POLAR_DEVICE_STATE: 'PolarDeviceState',
  SCAN_DEVICE_ERROR: 'onScanError',
  SCAN_DEVICE_COMPLETE: 'onScanComplete',
  POLAR_DEVICE_TIME: 'PolarGetTimeData',
  POLAR_HR_DATA: 'PolarHrData',
  POLAR_HR_ERROR: 'PolarHrError',
  POLAR_HR_COMPLETE: 'PolarHrComplete',
  POLAR_ACC_DATA: 'PolarAccData',
  POLAR_ACC_ERROR: 'PolarAccError',
  POLAR_ACC_COMPLETE: 'PolarAccComplete',
  POLAR_GYR_DATA: 'PolarGyrData',
  POLAR_GYR_ERROR: 'PolarGyrError',
  POLAR_GYR_COMPLETE: 'PolarGyrComplete',
  POLAR_PPG_DATA: 'PolarPpgData',
  POLAR_PPG_ERROR: 'PolarPpgError',
  POLAR_PPG_COMPLETE: 'PolarPpgComplete',
  POLAR_DISK_SPACE: 'PolarDiskSpace',
  POLAR_OFFLINE_RECORDING : 'PolarOfflineRecording',
  POLAR_OFFLINE_DOWNLOAD_PROGRESS: 'PolarOfflineDownloadProgress',
});

export const OfflineRecordingFeature = Object.freeze({
  OFFLINE_HR : 'OfflineHR',
  OFFLINE_ACC : 'OfflineACC',
  OFFLINE_GYR : 'OfflineGYR',
  OFFLINE_PPG : 'OfflinePPG',
  OFFLINE_MAG : 'OfflineMAG',
  OFFLINE_PPI : 'OfflinePPI',
});

export const OfflineRecordingTriggerMode = Object.freeze({
  TRIGGER_DISABLED: 0,
  TRIGGER_SYSTEM_START: 1,
  TRIGGER_EXERCISE_START: 2,
});

export {
  beginPolarRecording,
  endPolarRecording,
  deletePolarRecording,
  readPolarRecording,
} from './recordingStorage';
export type { PolarRecordedBatch, PolarRecordingPage } from './recordingStorage';

export * from './sdkCommands';
export * from './sensorStreams';
