import type { TurboModule } from 'react-native';
import { TurboModuleRegistry } from 'react-native';
import type {
  BatteryLevel,
  ChargerState,
  DeviceConnected,
  DeviceTime,
  DiskSpace,
  OfflineRecording,
} from './PolarDataModel';

type ExerciseStatus = { status: string; sportId: string };
type H10RecordingStatus = { ongoing: boolean; entryId: string; supported: boolean };
type ExerciseEntry = { path: string; entryId: string; date: number };
type ExerciseData = { interval: number; samples: number[] };
type OfflineExerciseStartResult = { result: string; directoryPath: string };
type SensorSetting = { id: number; values: number[] };

type DailySteps = { date: string; steps: number };
type DailyDistance = { date: string; distanceMeters: number };
type DailyCalories = { date: string; calories: number };
type OfflineTriggerFeature = { type: string; settings: SensorSetting[] };
type OfflineTriggerSetup = { mode: string; features: OfflineTriggerFeature[] };
type FirmwareUpdateCheck = { status: string; version: string; mandatory: boolean; details: string };
type FirmwareUpdateResult = { status: string; details: string };

type NightlyRecharge = {
  createdTimestamp: number;
  modifiedTimestamp?: number;
  sleepResultDate?: string;
  ansStatus?: number;
  recoveryIndicator?: number;
  recoveryIndicatorSubLevel?: number;
  ansRate?: number;
  scoreRateObsolete?: number;
  meanNightlyRecoveryRRI?: number;
  meanNightlyRecoveryRMSSD?: number;
  meanNightlyRecoveryRespirationInterval?: number;
  meanBaselineRRI?: number;
  sdBaselineRRI?: number;
  meanBaselineRMSSD?: number;
  sdBaselineRMSSD?: number;
  meanBaselineRespirationInterval?: number;
  sdBaselineRespirationInterval?: number;
  sleepTip?: string;
  vitalityTip?: string;
  exerciseTip?: string;
};

type DeviceLog = { path: string; dataBase64: string };
type DerivedMeasurementGroup = {
  groupId: number;
  sourceTypes: string[];
  sourceSampleRates: number[];
  timeWindowOptions: number[];
  supportedMethods: number[];
};

export interface Spec extends TurboModule {
  connectToDevice(deviceId: string): Promise<DeviceConnected>;
  disconnectFromDevice(deviceId: string): void;
  scanDevices(): void;

  // Sensor streams
  fetchHrData(deviceId: string, bufferMs: number | null): void;
  fetchAccData(deviceId: string, bufferMs: number | null): void;
  fetchGyrData(deviceId: string, bufferMs: number | null): void;
  fetchPpgData(deviceId: string, bufferMs: number | null): void;

  // SDK Mode
  enableSdkMode(deviceId: string): void;
  disableSdkMode(deviceId: string): void;

  // Device Info
  getDeviceTime(deviceId: string): Promise<DeviceTime>;
  setDeviceTime(deviceId: string): void;
  getDiskSpace(deviceId: string): Promise<DiskSpace>;
  getBatteryLevel(deviceId: string): Promise<BatteryLevel>;
  getChargerState(deviceId: string): Promise<ChargerState>;

  doFactoryReset(deviceId: string): void;

  // Offline recording
  startOfflineRecording(deviceId: string, features: string[]): Promise<any>;
  stopOfflineRecording(deviceId: string, features: string[]): Promise<any>;
  getOfflineRecordingStatus(deviceId: string): Promise<string[]>;
  setPolarRecordingTrigger(
    deviceId: string,
    recordingMode: number,
    features: string[]
  ): void;
  fetchOfflineRecordings(deviceId: string): Promise<OfflineRecording[]>;
  downloadOfflineRecording(
    deviceId: string,
    recordingPath: string,
    destinationPath: string | null
  ): Promise<string>;
  cancelOfflineRecordingDownload(deviceId: string, recordingPath: string): void;
  downloadAllOfflineRecordings(
    deviceId: string,
    destinationPath: string | null
  ): Promise<string[]>;
  deleteOfflineRecording(deviceId: string, recordingPath: string): Promise<void>;
  deleteAllOfflineRecordings(deviceId: string): void;

  isSdkModeEnabled(deviceId: string): Promise<boolean>;
  isFtuDone(deviceId: string): Promise<boolean>;
  getMultiBLEConnectionMode(deviceId: string): Promise<boolean>;
  getSensorInitiatedSecurityMode(deviceId: string): Promise<boolean>;
  isOfflineExerciseV2Supported(deviceId: string): Promise<boolean>;
  getOfflineExerciseStatusV2(deviceId: string): Promise<boolean>;
  getSleepRecordingState(deviceId: string): Promise<boolean>;
  getRssiValue(deviceId: string): Promise<number>;
  checkIfDeviceDisconnectedDueRemovedPairing(deviceId: string): Promise<boolean>;
  setMultiBLEConnectionMode(deviceId: string, enabled: boolean): Promise<void>;
  setSensorInitiatedSecurityMode(deviceId: string, enabled: boolean): Promise<void>;
  setUsbConnectionMode(deviceId: string, enabled: boolean): Promise<void>;
  setAutomaticOHRMeasurementEnabled(deviceId: string, enabled: boolean): Promise<void>;
  doRestart(deviceId: string): Promise<void>;
  setWarehouseSleep(deviceId: string): Promise<void>;
  setHibernateMode(deviceId: string): Promise<void>;
  turnDeviceOff(deviceId: string): Promise<void>;
  setDaylightSavingTime(deviceId: string): Promise<void>;
  waitForConnection(deviceId: string): Promise<void>;
  pauseExercise(deviceId: string): Promise<void>;
  resumeExercise(deviceId: string): Promise<void>;
  stopSleepRecording(deviceId: string): Promise<void>;
  stopOfflineExerciseV2(deviceId: string): Promise<void>;
  startExercise(deviceId: string, sportId: string): Promise<void>;
  stopExercise(deviceId: string, save: boolean): Promise<void>;
  getExerciseStatus(deviceId: string): Promise<ExerciseStatus>;
  getAvailableOnlineStreamDataTypes(deviceId: string): Promise<string[]>;
  getAvailableOfflineRecordingDataTypes(deviceId: string): Promise<string[]>;
  getAvailableHRServiceDataTypes(deviceId: string): Promise<string[]>;
  requestStreamSettings(deviceId: string, feature: string): Promise<SensorSetting[]>;
  requestFullStreamSettings(deviceId: string, feature: string): Promise<SensorSetting[]>;
  requestOfflineRecordingSettings(deviceId: string, feature: string): Promise<SensorSetting[]>;
  requestFullOfflineRecordingSettings(deviceId: string, feature: string): Promise<SensorSetting[]>;
  isFeatureReady(deviceId: string, feature: string): Promise<boolean>;
  setAutomaticReconnection(deviceId: string, enabled: boolean): Promise<void>;
  setPolarFilter(deviceId: string, enabled: boolean): Promise<void>;
  setUserDeviceLocation(deviceId: string, location: number): Promise<void>;
  startH10Recording(deviceId: string, exerciseId: string, intervalSeconds: number, sampleType: string): Promise<void>;
  stopH10Recording(deviceId: string): Promise<void>;
  getH10RecordingStatus(deviceId: string): Promise<H10RecordingStatus>;
  listH10Exercises(deviceId: string): Promise<ExerciseEntry[]>;
  fetchH10Exercise(deviceId: string, path: string): Promise<ExerciseData>;
  removeH10Exercise(deviceId: string, path: string): Promise<void>;
  listOfflineExercisesV2(deviceId: string, directoryPath: string): Promise<ExerciseEntry[]>;
  fetchOfflineExerciseV2(deviceId: string, path: string, directoryPath: string): Promise<ExerciseData>;
  removeOfflineExerciseV2(deviceId: string, path: string, directoryPath: string): Promise<void>;
  startOfflineExerciseV2(deviceId: string, sportId: number): Promise<OfflineExerciseStartResult>;

  getSleepRecordingStatus(deviceId: string): Promise<string>;
  getSteps(deviceId: string, fromDate: string, toDate: string): Promise<DailySteps[]>;
  getDistance(deviceId: string, fromDate: string, toDate: string): Promise<DailyDistance[]>;
  getCalories(deviceId: string, fromDate: string, toDate: string, caloriesType: string): Promise<DailyCalories[]>;
  getOfflineRecordingTriggerSetup(deviceId: string): Promise<OfflineTriggerSetup>;
  checkFirmwareUpdate(deviceId: string): Promise<FirmwareUpdateCheck>;
  updateFirmware(deviceId: string, firmwareUrl: string): Promise<FirmwareUpdateResult>;

  listSplitOfflineRecordings(deviceId: string): Promise<OfflineRecording[]>;
  downloadSplitOfflineRecording(deviceId: string, path: string, destinationPath: string): Promise<string>;
  getNightlyRecharge(deviceId: string, fromDate: string, toDate: string): Promise<NightlyRecharge[]>;

  setLedConfig(deviceId: string, sdkModeLedEnabled: boolean, ppiModeLedEnabled: boolean): Promise<void>;
  getWatchFaceConfig(deviceId: string): Promise<string[]>;
  setWatchFaceConfig(deviceId: string, complicationIds: string[]): Promise<void>;
  exportDeviceLogs(deviceId: string): Promise<DeviceLog[]>;
  requestDerivedMeasurementGroupIds(deviceId: string, sourceType: string): Promise<number[]>;
  requestDerivedMeasurementSettingsGroup(deviceId: string, groupId: number): Promise<DerivedMeasurementGroup>;
  startDerivedOfflineRecording(deviceId: string, groupId: number, sourceType: string, sampleRate: number, timeWindowMs: number, selectedMethods: number[]): Promise<void>;
  stopDerivedOfflineRecording(deviceId: string): Promise<void>;
  getFileList(deviceId: string, directoryPath: string, recurseDeep: boolean): Promise<string[]>;
  readDeviceFile(deviceId: string, path: string): Promise<string | null>;
  writeDeviceFile(deviceId: string, path: string, dataBase64: string): Promise<void>;
  deleteDeviceFileOrDirectory(deviceId: string, path: string): Promise<void>;
  createDeviceFolder(deviceId: string, path: string): Promise<void>;

  startSensorStream(
    subscriptionId: string,
    deviceId: string,
    sensor: string
  ): void;
  stopSensorStream(subscriptionId: string): void;

  disposeHrStream(): void;
  disposeAccStream(): void;
  disposeGyrStream(): void;
  disposePpgStream(): void;
}

export default TurboModuleRegistry.getEnforcing<Spec>('PolarBridge');
