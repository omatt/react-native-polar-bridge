import PolarBridge from './NativePolarBridge';

export function isSdkModeEnabled(deviceId: string) {
  return PolarBridge.isSdkModeEnabled(deviceId);
}

export function isFtuDone(deviceId: string) {
  return PolarBridge.isFtuDone(deviceId);
}

export function getMultiBLEConnectionMode(deviceId: string) {
  return PolarBridge.getMultiBLEConnectionMode(deviceId);
}

export function getSensorInitiatedSecurityMode(deviceId: string) {
  return PolarBridge.getSensorInitiatedSecurityMode(deviceId);
}

export function isOfflineExerciseV2Supported(deviceId: string) {
  return PolarBridge.isOfflineExerciseV2Supported(deviceId);
}

export function getOfflineExerciseStatusV2(deviceId: string) {
  return PolarBridge.getOfflineExerciseStatusV2(deviceId);
}

export function getSleepRecordingState(deviceId: string) {
  return PolarBridge.getSleepRecordingState(deviceId);
}

export function getRssiValue(deviceId: string) {
  return PolarBridge.getRssiValue(deviceId);
}

export function checkIfDeviceDisconnectedDueRemovedPairing(deviceId: string) {
  return PolarBridge.checkIfDeviceDisconnectedDueRemovedPairing(deviceId);
}

export function setMultiBLEConnectionMode(deviceId: string, enabled: boolean) {
  return PolarBridge.setMultiBLEConnectionMode(deviceId, enabled);
}

export function setSensorInitiatedSecurityMode(
  deviceId: string,
  enabled: boolean
) {
  return PolarBridge.setSensorInitiatedSecurityMode(deviceId, enabled);
}

export function setUsbConnectionMode(deviceId: string, enabled: boolean) {
  return PolarBridge.setUsbConnectionMode(deviceId, enabled);
}

export function setAutomaticOHRMeasurementEnabled(
  deviceId: string,
  enabled: boolean
) {
  return PolarBridge.setAutomaticOHRMeasurementEnabled(deviceId, enabled);
}

export function doRestart(deviceId: string) {
  return PolarBridge.doRestart(deviceId);
}

export function setWarehouseSleep(deviceId: string) {
  return PolarBridge.setWarehouseSleep(deviceId);
}

export function setHibernateMode(deviceId: string) {
  return PolarBridge.setHibernateMode(deviceId);
}

export function turnDeviceOff(deviceId: string) {
  return PolarBridge.turnDeviceOff(deviceId);
}

export function setDaylightSavingTime(deviceId: string) {
  return PolarBridge.setDaylightSavingTime(deviceId);
}

export function waitForConnection(deviceId: string) {
  return PolarBridge.waitForConnection(deviceId);
}

export function pauseExercise(deviceId: string) {
  return PolarBridge.pauseExercise(deviceId);
}

export function resumeExercise(deviceId: string) {
  return PolarBridge.resumeExercise(deviceId);
}

export function stopSleepRecording(deviceId: string) {
  return PolarBridge.stopSleepRecording(deviceId);
}

export function stopOfflineExerciseV2(deviceId: string) {
  return PolarBridge.stopOfflineExerciseV2(deviceId);
}

export function startExercise(deviceId: string, sportId: string) {
  if (
    !/^[1-9][0-9]*$/.test(sportId) ||
    sportId.length > 19 ||
    (sportId.length === 19 && sportId > '9223372036854775807')
  ) {
    return Promise.reject(
      new RangeError('sportId must be a positive signed 64-bit integer')
    );
  }
  return PolarBridge.startExercise(deviceId, sportId);
}

export function stopExercise(deviceId: string, save: boolean) {
  return PolarBridge.stopExercise(deviceId, save);
}

export function getExerciseStatus(deviceId: string) {
  return PolarBridge.getExerciseStatus(deviceId);
}

export function getAvailableOnlineStreamDataTypes(deviceId: string) {
  return PolarBridge.getAvailableOnlineStreamDataTypes(deviceId);
}

export function getAvailableOfflineRecordingDataTypes(deviceId: string) {
  return PolarBridge.getAvailableOfflineRecordingDataTypes(deviceId);
}

export function getAvailableHRServiceDataTypes(deviceId: string) {
  return PolarBridge.getAvailableHRServiceDataTypes(deviceId);
}

export function requestStreamSettings(deviceId: string, feature: string) {
  return PolarBridge.requestStreamSettings(deviceId, feature);
}

export function requestFullStreamSettings(deviceId: string, feature: string) {
  return PolarBridge.requestFullStreamSettings(deviceId, feature);
}

export function requestOfflineRecordingSettings(
  deviceId: string,
  feature: string
) {
  return PolarBridge.requestOfflineRecordingSettings(deviceId, feature);
}

export function requestFullOfflineRecordingSettings(
  deviceId: string,
  feature: string
) {
  return PolarBridge.requestFullOfflineRecordingSettings(deviceId, feature);
}

export function isFeatureReady(deviceId: string, feature: string) {
  return PolarBridge.isFeatureReady(deviceId, feature);
}

export function setAutomaticReconnection(deviceId: string, enabled: boolean) {
  return PolarBridge.setAutomaticReconnection(deviceId, enabled);
}

export function setPolarFilter(deviceId: string, enabled: boolean) {
  return PolarBridge.setPolarFilter(deviceId, enabled);
}

export function setUserDeviceLocation(deviceId: string, location: number) {
  return PolarBridge.setUserDeviceLocation(deviceId, location);
}

export function startH10Recording(
  deviceId: string,
  exerciseId: string,
  intervalSeconds: number,
  sampleType: string
) {
  return PolarBridge.startH10Recording(
    deviceId,
    exerciseId,
    intervalSeconds,
    sampleType
  );
}

export function stopH10Recording(deviceId: string) {
  return PolarBridge.stopH10Recording(deviceId);
}

export function getH10RecordingStatus(deviceId: string) {
  return PolarBridge.getH10RecordingStatus(deviceId);
}

export function listH10Exercises(deviceId: string) {
  return PolarBridge.listH10Exercises(deviceId);
}

export function fetchH10Exercise(deviceId: string, path: string) {
  return PolarBridge.fetchH10Exercise(deviceId, path);
}

export function removeH10Exercise(deviceId: string, path: string) {
  return PolarBridge.removeH10Exercise(deviceId, path);
}

export function listOfflineExercisesV2(
  deviceId: string,
  directoryPath: string
) {
  return PolarBridge.listOfflineExercisesV2(deviceId, directoryPath);
}

export function fetchOfflineExerciseV2(
  deviceId: string,
  path: string,
  directoryPath: string
) {
  return PolarBridge.fetchOfflineExerciseV2(deviceId, path, directoryPath);
}

export function removeOfflineExerciseV2(
  deviceId: string,
  path: string,
  directoryPath: string
) {
  return PolarBridge.removeOfflineExerciseV2(deviceId, path, directoryPath);
}

export function startOfflineExerciseV2(deviceId: string, sportId: number) {
  return PolarBridge.startOfflineExerciseV2(deviceId, sportId);
}

export function getSleepRecordingStatus(deviceId: string) {
  return PolarBridge.getSleepRecordingStatus(deviceId);
}

export function getSteps(deviceId: string, fromDate: string, toDate: string) {
  return PolarBridge.getSteps(deviceId, fromDate, toDate);
}

export function getDistance(
  deviceId: string,
  fromDate: string,
  toDate: string
) {
  return PolarBridge.getDistance(deviceId, fromDate, toDate);
}

export function getCalories(
  deviceId: string,
  fromDate: string,
  toDate: string,
  caloriesType: string
) {
  return PolarBridge.getCalories(deviceId, fromDate, toDate, caloriesType);
}

export function getOfflineRecordingTriggerSetup(deviceId: string) {
  return PolarBridge.getOfflineRecordingTriggerSetup(deviceId);
}

export function checkFirmwareUpdate(deviceId: string) {
  return PolarBridge.checkFirmwareUpdate(deviceId);
}

export function updateFirmware(deviceId: string, firmwareUrl = '') {
  return PolarBridge.updateFirmware(deviceId, firmwareUrl);
}

export function listSplitOfflineRecordings(deviceId: string) {
  return PolarBridge.listSplitOfflineRecordings(deviceId);
}

export function downloadSplitOfflineRecording(
  deviceId: string,
  path: string,
  destinationPath = ''
) {
  return PolarBridge.downloadSplitOfflineRecording(
    deviceId,
    path,
    destinationPath
  );
}

export function getNightlyRecharge(
  deviceId: string,
  fromDate: string,
  toDate: string
) {
  return PolarBridge.getNightlyRecharge(deviceId, fromDate, toDate);
}

export function setLedConfig(
  deviceId: string,
  sdkModeLedEnabled: boolean,
  ppiModeLedEnabled: boolean
) {
  return PolarBridge.setLedConfig(
    deviceId,
    sdkModeLedEnabled,
    ppiModeLedEnabled
  );
}

export function getWatchFaceConfig(deviceId: string) {
  return PolarBridge.getWatchFaceConfig(deviceId);
}

export function setWatchFaceConfig(
  deviceId: string,
  complicationIds: string[]
) {
  return PolarBridge.setWatchFaceConfig(deviceId, complicationIds);
}

export function exportDeviceLogs(deviceId: string) {
  return PolarBridge.exportDeviceLogs(deviceId);
}

export function requestDerivedMeasurementGroupIds(
  deviceId: string,
  sourceType: string
) {
  return PolarBridge.requestDerivedMeasurementGroupIds(deviceId, sourceType);
}

export function requestDerivedMeasurementSettingsGroup(
  deviceId: string,
  groupId: number
) {
  return PolarBridge.requestDerivedMeasurementSettingsGroup(deviceId, groupId);
}

export function startDerivedOfflineRecording(
  deviceId: string,
  groupId: number,
  sourceType: string,
  sampleRate: number,
  timeWindowMs: number,
  selectedMethods: number[]
) {
  return PolarBridge.startDerivedOfflineRecording(
    deviceId,
    groupId,
    sourceType,
    sampleRate,
    timeWindowMs,
    selectedMethods
  );
}

export function stopDerivedOfflineRecording(deviceId: string) {
  return PolarBridge.stopDerivedOfflineRecording(deviceId);
}

export function getFileList(
  deviceId: string,
  directoryPath: string,
  recurseDeep: boolean
) {
  return PolarBridge.getFileList(deviceId, directoryPath, recurseDeep);
}

export function readDeviceFile(deviceId: string, path: string) {
  return PolarBridge.readDeviceFile(deviceId, path);
}

export function writeDeviceFile(
  deviceId: string,
  path: string,
  dataBase64: string
) {
  return PolarBridge.writeDeviceFile(deviceId, path, dataBase64);
}

export function deleteDeviceFileOrDirectory(deviceId: string, path: string) {
  return PolarBridge.deleteDeviceFileOrDirectory(deviceId, path);
}

export function createDeviceFolder(deviceId: string, path: string) {
  return PolarBridge.createDeviceFolder(deviceId, path);
}
