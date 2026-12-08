import {
  Text,
  View,
  StyleSheet,
  Button,
  Modal,
  Alert, ScrollView, Switch,
} from 'react-native';
import {
  connectToDevice,
  disconnectFromDevice,
  scanDevices,
  fetchHrData,
  disposeHrStream,
  emittedEventId,
  fetchAccData,
  disposeAccStream,
  disposeGyrStream,
  fetchGyrData,
  disposePpgStream,
  fetchPpgData,
  enableSdkMode,
  disableSdkMode,
  getDeviceTime,
  setDeviceTime,
  setPolarRecordingTrigger,
  OfflineRecordingTriggerMode,
  getDiskSpace,
  getOfflineRecordingStatus,
  OfflineRecordingFeature,
  deleteAllOfflineRecordings,
  downloadAllOfflineRecordings,
  startOfflineRecording,
  stopOfflineRecording,
  getChargerState,
  getBatteryLevel,
  polarEmitter,
  doFactoryReset,
} from 'react-native-polar-bridge';
import { useCallback, useEffect, useState } from 'react';
import OfflineRecordingsScreen from './OfflineRecordingsScreen';

import {
  formatDateYYYYMMDDHHMMSS,
  formatPolarTimestampToUnixTimeStamp,
} from './services/utils';
import {
  logAccToCSV,
  logGyroToCSV,
  logHeartRateToCSV,
  logPpgToCSV,
} from './services/writer';
import type {
  AccData,
  BatteryLevel,
  ChargerState,
  DeviceConnected,
  DeviceTime,
  DiskSpace,
  GyrData,
  HrData,
  PpgData,
  ScannedDevice,
} from '../../src/PolarDataModel';
import {checkPermission, requestPermissions} from "./utils/permissions_manager";
import {clearConnectedPolarDeviceId, getConnectedPolarDeviceId, setConnectedPolarDeviceId} from "./utils/storage";

const displayDialogNoConnectedDevice = () => {
  console.log('Empty Device ID or no connected Device');
  return Alert.alert('Error', 'No connected Polar device. Empty deviceId!', [
    { text: 'OK' },
  ]);
};

const recordingTriggerOptions = [
  { label: 'System Start', mode: OfflineRecordingTriggerMode.TRIGGER_SYSTEM_START },
  { label: 'Exercise Start', mode: OfflineRecordingTriggerMode.TRIGGER_EXERCISE_START },
  { label: 'Disabled', mode: OfflineRecordingTriggerMode.TRIGGER_DISABLED },
] as const;

export default function App() {
  const deviceId = 'D8207828';

  useEffect(() => {
    checkPermission().then((isGranted: boolean) => {
      if (!isGranted) {
        requestPermissions().then();
      }
    });
  }, []);

  const [showRecordings, setShowRecordings] = useState(false);
  const [showRecordingTriggerPicker, setShowRecordingTriggerPicker] = useState(false);
  const [isCheckingRecordingStatus, setIsCheckingRecordingStatus] = useState(false);
  const closeRecordings = useCallback(() => setShowRecordings(false), []);
  const [heartRate, setHeartRate] = useState<HrData>();
  const [accelerometer, setAccelerometer] = useState<AccData>();
  const [gyroscope, setGyroscope] = useState<GyrData>();
  const [ppg, setPpg] = useState<PpgData>();

  const [isHRStreamToggled, setIsHRStreamToggled] = useState(false);
  const toggleHRStreamStatus = () => setIsHRStreamToggled((prev) => !prev);

  const [isAccStreamToggled, setIsAccStreamToggled] = useState(false);
  const toggleAccStreamStatus = () => setIsAccStreamToggled((prev) => !prev);

  const [isGyrStreamToggled, setIsGyrStreamToggled] = useState(false);
  const toggleGyrStreamStatus = () => setIsGyrStreamToggled((prev) => !prev);

  const [isPpgStreamToggled, setIsPpgStreamToggled] = useState(false);
  const togglePpgStreamStatus = () => setIsPpgStreamToggled((prev) => !prev);

  const [isSdkModeToggled, setIsSdkModeToggled] = useState(false);
  const toggleSdkModeStatus = () => setIsSdkModeToggled((prev) => !prev);

  const [devices, setDevices] = useState<ScannedDevice[]>([]);
  const [connectedDeviceId, setConnectedDeviceId] = useState<string | null>(
    null
  );

  const [isLogCSVEnabled, setIsLogCSVEnabled] = useState(false);
  const toggleLogCSVSwitch = () => setIsLogCSVEnabled(prev => !prev);

  const offlineRecordingFeatureList = [OfflineRecordingFeature.OFFLINE_HR,
    OfflineRecordingFeature.OFFLINE_ACC,
    OfflineRecordingFeature.OFFLINE_GYR,
    OfflineRecordingFeature.OFFLINE_PPG,
    // OfflineRecordingFeature.OFFLINE_MAG,
    // OfflineRecordingFeature.OFFLINE_PPI
  ];

  /**
   * Scan Devices
   */
  useEffect(() => {
    const onDeviceFound = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_FOUND,
      (device: ScannedDevice) => {
        // console.log('Device found:', device);
        // Store device in list, update state, etc.
        setDevices((prevDevices) => {
          const exists = prevDevices.some(
            (d) => d.deviceId === device.deviceId
          );
          return exists ? prevDevices : [...prevDevices, device];
        });
      }
    );

    const onScanError = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_ERROR,
      (err) => {
        console.error('Scan error:', err.message);
      }
    );

    const onScanComplete = polarEmitter.addListener(
      emittedEventId.SCAN_DEVICE_COMPLETE,
      () => {
        console.log('Scan complete');
      }
    );

    resumeConnection().then();

    return () => {
      onDeviceFound.remove();
      onScanError.remove();
      onScanComplete.remove();
    };
  }, []);

  const resumeConnection = async () => {
    // Handle resume connection
    const connectedDeviceId = await getConnectedPolarDeviceId();
    if(connectedDeviceId){
      console.log('DEBUG', `Resume connection ${connectedDeviceId}`);
      handleConnect(connectedDeviceId);
    }
  };

  /**
   * Listen for device data stream from Android PolarBLE SDK
   */
  useEffect(() => {
    const hrListener = polarEmitter.addListener(
      emittedEventId.POLAR_HR_DATA,
      (data: HrData) => {
        setHeartRate(data);
        if(isLogCSVEnabled) {
          logHeartRateToCSV(data.hr).then();
        }
      }
    );

    const errorHrListener = polarEmitter.addListener(
      emittedEventId.POLAR_HR_ERROR,
      (error) => {
        console.log('HR stream error:', error);
        Alert.alert(
          'Error',
          'Polar device is yet to be detected. Try starting HR Stream again.',
          [
            {
              text: 'OK',
              onPress: () => {
                console.log('OK Pressed');
                setIsHRStreamToggled(false);
                disposeHrStream();
              },
            },
          ]
        );
      }
    );

    const completeHrListener = polarEmitter.addListener(
      emittedEventId.POLAR_HR_COMPLETE,
      (msg) => {
        console.log('HR stream complete:', msg);
        setIsHRStreamToggled(false);
      }
    );

    const accListener = polarEmitter.addListener(
      emittedEventId.POLAR_ACC_DATA,
      (data: AccData) => {
        setAccelerometer(data);
        if(isLogCSVEnabled) {
          logAccToCSV(data.accX, data.accY, data.accZ, `${formatPolarTimestampToUnixTimeStamp(data.accTimestamp)}`).then();
        }
      }
    );

    const errorAccListener = polarEmitter.addListener(
      emittedEventId.POLAR_ACC_ERROR,
      (error) => {
        console.log('ACC stream error:', error);
        Alert.alert(
          'Error',
          'Polar device is yet to be detected. Try starting ACC Stream again.',
          [
            {
              text: 'OK',
              onPress: () => {
                console.log('OK Pressed');
                setIsAccStreamToggled(false);
                disposeAccStream();
              },
            },
          ]
        );
      }
    );

    const completeAccListener = polarEmitter.addListener(
      emittedEventId.POLAR_ACC_COMPLETE,
      (msg) => {
        console.log('ACC stream complete:', msg);
        setIsAccStreamToggled(false);
      }
    );

    const gyrListener = polarEmitter.addListener(
      emittedEventId.POLAR_GYR_DATA,
      (data: GyrData) => {
        setGyroscope(data);
        if(isLogCSVEnabled){
          logGyroToCSV(Number(data.gyrX), Number(data.gyrY), Number(data.gyrZ), `${formatPolarTimestampToUnixTimeStamp(data.gyrTimestamp)}`).then();
        }
      }
    );

    const errorGyrListener = polarEmitter.addListener(
      emittedEventId.POLAR_GYR_ERROR,
      (error) => {
        console.log('GYR stream error:', error);
        Alert.alert(
          'Error',
          'Polar device is yet to be detected. Try starting GYR Stream again.',
          [
            {
              text: 'OK',
              onPress: () => {
                console.log('OK Pressed');
                setIsGyrStreamToggled(false);
                disposeGyrStream();
              },
            },
          ]
        );
      }
    );

    const completeGyrListener = polarEmitter.addListener(
      emittedEventId.POLAR_GYR_COMPLETE,
      (msg) => {
        console.log('GYR stream complete:', msg);
        setIsGyrStreamToggled(false);
      }
    );

    const ppgListener = polarEmitter.addListener(
      emittedEventId.POLAR_PPG_DATA,
      (data: PpgData) => {
        setPpg(data);
        if(isLogCSVEnabled) {
          logPpgToCSV(Number(data.ppg0), Number(data.ppg1), Number(data.ppg2), Number(data.ambient), `${formatPolarTimestampToUnixTimeStamp(data.ppgTimestamp)}`).then();
        }
      }
    );

    const errorPpgListener = polarEmitter.addListener(
      emittedEventId.POLAR_PPG_ERROR,
      (error) => {
        console.log('PPG stream error:', error);
        Alert.alert(
          'Error',
          'Polar device is yet to be detected. Try starting PPG Stream again.',
          [
            {
              text: 'OK',
              onPress: () => {
                console.log('OK Pressed');
                setIsPpgStreamToggled(false);
                disposePpgStream();
              },
            },
          ]
        );
      }
    );

    const completePpgListener = polarEmitter.addListener(
      emittedEventId.POLAR_PPG_COMPLETE,
      (msg) => {
        console.log('PPG stream complete:', msg);
        setIsPpgStreamToggled(false);
      }
    );

    return () => {
      hrListener.remove();
      errorHrListener.remove();
      completeHrListener.remove();
      accListener.remove();
      errorAccListener.remove();
      completeAccListener.remove();
      gyrListener.remove();
      errorGyrListener.remove();
      completeGyrListener.remove();
      ppgListener.remove();
      errorPpgListener.remove();
      completePpgListener.remove();
    };
  }, [isLogCSVEnabled]);
  //
  // useEffect(() => {
  //   const downloadOfflineRecordingListener = polarEmitter.addListener(
  //     emittedEventId.POLAR_OFFLINE_RECORDING,
  //     (offlineRecording: any) => {
  //       console.log(`${offlineRecording}`);
  //     }
  //   );
  //   return () =>{
  //     downloadOfflineRecordingListener.remove();
  //   };
  // }, []);

  const handleConnect = (deviceId: string) => {
    console.log('DEBUG ME handleConnect');
    connectToDevice(deviceId).then((device: DeviceConnected) =>{
      console.log(`DEBUG ME Connected Polar Device: ${device.connectedDeviceId} Battery Level: ${device.batteryLevel}%`);
      setConnectedDeviceId(deviceId);
      setConnectedPolarDeviceId(deviceId).then();
    });
  };
  //
  // const handleDisconnect = () => {
  //   disconnectFromDevice(deviceId);
  // };

  const BUFFER_MS = 250;

  const handleFetchHrData = () => {
    if (connectedDeviceId != null) {
      setHeartRate(undefined);
      toggleHRStreamStatus();
      fetchHrData(connectedDeviceId, BUFFER_MS);
    } else {
      displayDialogNoConnectedDevice();
    }
  };

  const handleFetchAccData = () => {
    if (connectedDeviceId != null) {
      setAccelerometer(undefined);
      toggleAccStreamStatus();
      fetchAccData(connectedDeviceId, BUFFER_MS);
    } else {
      displayDialogNoConnectedDevice();
    }
  };

  const handleFetchGyrData = () => {
    if (connectedDeviceId != null) {
      setGyroscope(undefined);
      toggleGyrStreamStatus();
      fetchGyrData(connectedDeviceId, BUFFER_MS);
    } else {
      displayDialogNoConnectedDevice();
    }
  };

  const handleFetchPpgData = () => {
    if (connectedDeviceId != null) {
      setPpg(undefined);
      togglePpgStreamStatus();
      fetchPpgData(connectedDeviceId, BUFFER_MS);
    } else {
      displayDialogNoConnectedDevice();
    }
  };

  const handleScanDevices = () => {
    setDevices([]);
    scanDevices();
  };

  const handleSdkMode = () => {
    if (connectedDeviceId != null) {
      toggleSdkModeStatus();
      if(isSdkModeToggled) {
        disableSdkMode(connectedDeviceId);
      } else {
        enableSdkMode(connectedDeviceId);
      }
    } else {
      displayDialogNoConnectedDevice();
    }
  };

  const stopAllStream = () => {
    if (isHRStreamToggled) disposeHrStream();
    if (isAccStreamToggled) disposeAccStream();
    if (isGyrStreamToggled) disposeGyrStream();
    if (isPpgStreamToggled) disposePpgStream();
    setIsHRStreamToggled(false);
    setIsAccStreamToggled(false);
    setIsGyrStreamToggled(false);
    setIsPpgStreamToggled(false);
  };

  const getPolarDeviceTime = (connectedDeviceId: string)=>{
    getDeviceTime(connectedDeviceId).then((deviceTime: DeviceTime) =>{
      const timeNowInMs = Date.now();
      console.log('Device Time', `${new Date()} ms: ${timeNowInMs} converted timeInMs: ${formatDateYYYYMMDDHHMMSS(timeNowInMs)}`)
      console.log('Polar Device Time',
        `${deviceTime.time} ms: ${deviceTime.timeMs} converted timeInMs: ${formatDateYYYYMMDDHHMMSS(deviceTime.timeMs)}`
      );
      console.log('Polar Device Time',
        `diff: ${timeNowInMs - deviceTime.timeMs}`
      );
    });
  }

  const getPolarDiskSpace = (connectedDeviceId: string)=>{
    getDiskSpace(connectedDeviceId).then((diskSpace: DiskSpace) =>{
      console.log('Polar Disk Space', `Disk space: ${diskSpace.freeSpace} / ${diskSpace.totalSpace} Bytes`);
    });
  }

  const startPolarOfflineRecording = (connectedDeviceId: string)=>{
    getPolarDiskSpace(connectedDeviceId);
    startOfflineRecording(connectedDeviceId, offlineRecordingFeatureList).then((data) =>{
      console.log('Polar Start Offline Recording', `Result: ${data.result}`);
    });
  }

  const stopPolarOfflineRecording = (connectedDeviceId: string)=>{
    getPolarDiskSpace(connectedDeviceId);
    stopOfflineRecording(connectedDeviceId, offlineRecordingFeatureList).then((data) =>{
      console.log('Polar Stop Offline Recording', `Result: ${data.result}`);
    });
  }

  const checkOfflineRecordingStatus = async () => {
    if (connectedDeviceId == null) {
      displayDialogNoConnectedDevice();
      return;
    }

    setIsCheckingRecordingStatus(true);
    try {
      const activeTypes = await getOfflineRecordingStatus(connectedDeviceId);
      Alert.alert(
        'Offline Recording Status',
        activeTypes.length > 0
          ? `Recording in progress for ${activeTypes.join(', ')}.`
          : 'No offline recording is in progress.'
      );
    } catch (error) {
      Alert.alert('Could not check offline recording status', (error as Error).message);
    } finally {
      setIsCheckingRecordingStatus(false);
    }
  };

  if (showRecordings) {
    return (
      <OfflineRecordingsScreen
        key={connectedDeviceId}
        deviceId={connectedDeviceId}
        onClose={closeRecordings}
      />
    );
  }

  return (
    <ScrollView style={styles.scrollContainer}>
      <View style={styles.container}>
        {/*<Text>Result: {result}</Text>*/}
        <View style={styles.buttonContainer}>
          <Button title={`Connect ${deviceId}`}
                  onPress={() =>{handleConnect(deviceId)}} />
        </View>
        {/*<View style={styles.buttonContainer}>*/}
        {/*  <Button title="Disconnect" onPress={handleDisconnect}/></View>*/}
        <View style={styles.buttonContainer}>
          <Button
            title={devices.length > 0 ? 'Clear Scanned Devices' : 'Scan Devices'}
            onPress={() => {
              handleScanDevices();
            }}
          />
        </View>
        {devices.length > 0 && (
          <View style={{ marginTop: 30, width: '100%' }}>
            <Text style={{ fontWeight: 'bold', marginBottom: 10 }}>
              Scanned Devices:
            </Text>
            {devices.map((device) => {
              const isConnected = connectedDeviceId === device.deviceId;
              return (
                <View key={device.deviceId} style={styles.deviceItem}>
                  <View>
                    <Text>ID: {device.deviceId}</Text>
                    <Text>Name: {device.name || 'N/A'}</Text>
                    <Text>RSSI: {device.rssi || 'N/A'}</Text>
                  </View>
                  <Button
                    title={isConnected ? 'Disconnect' : 'Connect'}
                    onPress={() => {
                      if (isConnected) {
                        // Disable SDK Mode if enabled
                        if(isSdkModeToggled) handleSdkMode();
                        stopAllStream();
                        disconnectFromDevice(device.deviceId);
                        setConnectedDeviceId(null);
                        clearConnectedPolarDeviceId().then();
                      } else {
                        if (
                          connectedDeviceId &&
                          connectedDeviceId !== device.deviceId
                        ) {
                          // Disable SDK Mode if enabled
                          if(isSdkModeToggled) handleSdkMode();
                          stopAllStream();
                          disconnectFromDevice(connectedDeviceId);
                        }
                        handleConnect(device.deviceId);
                      }
                    }}
                  />
                </View>
              );
            })}
          </View>
        )}
        <View style={styles.buttonContainer}>
          <Button
            title={isSdkModeToggled ? 'Disable SDK Mode' : 'Enable SDK Mode'}
            onPress={() => {
              // Dispose all existing streams. SDK mode enable command stops all the streams
              // but client is not informed. This is workaround for the bug.
              stopAllStream();
              handleSdkMode();
            }}
          />
        </View>
        <View style={styles.switchContainer}>
          <Switch
            trackColor={{false: '#767577', true: '#81b0ff'}}
            thumbColor={isLogCSVEnabled ? '#f5dd4b' : '#f4f3f4'}
            ios_backgroundColor="#3e3e3e"
            onValueChange={toggleLogCSVSwitch}
            value={isLogCSVEnabled}
          />
          <Text style={styles.label}>Store Stream into CSV</Text>
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title={
              isHRStreamToggled
                ? 'Stop Streaming HR Data'
                : 'Start Streaming HR Data'
            }
            onPress={() => {
              if (isHRStreamToggled) {
                toggleHRStreamStatus();
                disposeHrStream();
              } else handleFetchHrData();
            }}
          />
          <Text style={styles.reading}>
            Heart rate: {!isHRStreamToggled ? 'Stopped' : heartRate ? (
              `${heartRate.hr} bpm`
            ) : 'Waiting for data'}
          </Text>
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title={
              isAccStreamToggled
                ? 'Stop Streaming ACC Data'
                : 'Start Streaming ACC Data'
            }
            onPress={() => {
              if (isAccStreamToggled) {
                toggleAccStreamStatus();
                disposeAccStream();
              } else handleFetchAccData();
            }}
          />
          <Text style={styles.reading}>
            Accelerometer: {!isAccStreamToggled ? 'Stopped' : accelerometer ? (
              `X ${accelerometer.accX}   Y ${accelerometer.accY}   Z ${accelerometer.accZ} mg`
            ) : 'Waiting for data'}
          </Text>
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title={
              isGyrStreamToggled
                ? 'Stop Streaming GYR Data'
                : 'Start Streaming GYR Data'
            }
            onPress={() => {
              if (isGyrStreamToggled) {
                toggleGyrStreamStatus();
                disposeGyrStream();
              } else handleFetchGyrData();
            }}
          />
          <Text style={styles.reading}>
            Gyroscope: {!isGyrStreamToggled ? 'Stopped' : gyroscope ? (
              `X ${gyroscope.gyrX}   Y ${gyroscope.gyrY}   Z ${gyroscope.gyrZ} °/s`
            ) : 'Waiting for data'}
          </Text>
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title={
              isPpgStreamToggled
                ? 'Stop Streaming PPG Data'
                : 'Start Streaming PPG Data'
            }
            onPress={() => {
              if (isPpgStreamToggled) {
                togglePpgStreamStatus();
                disposePpgStream();
              } else handleFetchPpgData();
            }}
          />
          <Text style={styles.reading}>
            PPG: {!isPpgStreamToggled ? 'Stopped' : ppg ? (
              `PPG0 ${ppg.ppg0}   PPG1 ${ppg.ppg1}   PPG2 ${ppg.ppg2}   Ambient ${ppg.ambient}`
            ) : 'Waiting for data'}
          </Text>
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title="Get Battery Level"
            onPress={() => {
              if (connectedDeviceId != null) {
                getBatteryLevel(connectedDeviceId).then((result: BatteryLevel) => {
                  console.log('Polar battery level', `Result: ${result.batteryLevel}`);
                });
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title="Get Battery State"
            onPress={() => {
              if (connectedDeviceId != null) {
                getChargerState(connectedDeviceId).then((result: ChargerState) => {
                  console.log('Polar charger state', `Result: ${result.chargerState}`);
                });
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Set Device Time'
            onPress={() => {
              if (connectedDeviceId != null) {
                setDeviceTime(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Get Device Time'
            onPress={() => {
              if (connectedDeviceId != null) {
                getPolarDeviceTime(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Get Disk Space'
            onPress={() => {
              if (connectedDeviceId != null) {
                getPolarDiskSpace(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Start Offline Recording'
            onPress={() => {
              if (connectedDeviceId != null) {
                startPolarOfflineRecording(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Stop Offline Recording'
            onPress={() => {
              if (connectedDeviceId != null) {
                stopPolarOfflineRecording(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title={isCheckingRecordingStatus ? 'Checking Recording Status…' : 'Get Offline Recording Status'}
            disabled={isCheckingRecordingStatus}
            onPress={checkOfflineRecordingStatus}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title="Browse Offline Recordings"
            onPress={() => setShowRecordings(true)}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Delete All Offline Recordings'
            onPress={() => {
              if (connectedDeviceId != null) {
                deleteAllOfflineRecordings(connectedDeviceId);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title='Download All Offline Recordings'
            onPress={() => {
              if (connectedDeviceId != null) {
                downloadAllOfflineRecordings(connectedDeviceId)
                  .then((paths) => Alert.alert('Offline recordings', `Downloaded ${paths.length} recording(s).`))
                  .catch((error: Error) => Alert.alert('Download interrupted', error.message));
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <View style={styles.buttonContainer}>
          <Button
            title="Set Recording Trigger"
            onPress={() => {
              if (connectedDeviceId != null) {
                setShowRecordingTriggerPicker(true);
              } else {
                displayDialogNoConnectedDevice();
              }
            }}
          />
        </View>
        <Modal
          visible={showRecordingTriggerPicker}
          transparent
          onRequestClose={() => setShowRecordingTriggerPicker(false)}
        >
          <View style={styles.pickerBackdrop}>
            <View style={styles.pickerPanel} accessibilityViewIsModal>
              <Text style={styles.label} accessibilityRole="header">
                Polar Recording Trigger
              </Text>
              {recordingTriggerOptions.map(({ label, mode }) => (
                <Button
                  key={mode}
                  title={label}
                  onPress={() => {
                    setShowRecordingTriggerPicker(false);
                    if (connectedDeviceId != null) {
                      setPolarRecordingTrigger(connectedDeviceId, mode, offlineRecordingFeatureList);
                    } else {
                      displayDialogNoConnectedDevice();
                    }
                  }}
                />
              ))}
              <Button title="Cancel" onPress={() => setShowRecordingTriggerPicker(false)} />
            </View>
          </View>
        </Modal>
        <View style={styles.buttonContainer}>
          <Button
            title='Factory Reset'
            onPress={() => {
              Alert.alert(
                'Warning',
                'Are you sure you want to perform a factory reset on the Polar device?',
                [
                  {
                    text: 'Cancel',
                    style: 'cancel',
                  },
                  {
                    text: 'Yes',
                    style: 'destructive',
                    onPress: () => {
                      if (connectedDeviceId != null) {
                        doFactoryReset(connectedDeviceId);
                      } else {
                        displayDialogNoConnectedDevice();
                      }
                    },
                  },
                ],
                {cancelable: false},
              );
            }}
          />
        </View>
        {/*<View style={styles.buttonContainer}>*/}
        {/*  <Button title="Request Bluetooth Permission" onPress={ requestBluetoothPermissions }/></View>*/}
      </View>
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: {
    flex: 1,
    alignItems: 'center',
    justifyContent: 'center',
    padding: 20,
    backgroundColor: '#FFF',
  },

  scrollContainer: {
    flex: 1,
    backgroundColor: '#FFF'
  },

  switchContainer: {
    marginTop: 20,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
  },

  label: {
    fontSize: 16,
    color: '#000',
  },

  buttonContainer: {
    marginTop: 20,
    width: '70%',
  },

  pickerBackdrop: {
    flex: 1,
    justifyContent: 'center',
    padding: 24,
    backgroundColor: 'rgba(0, 0, 0, 0.5)',
  },

  pickerPanel: {
    alignSelf: 'center',
    width: '100%',
    maxWidth: 360,
    padding: 20,
    gap: 8,
    borderRadius: 12,
    backgroundColor: '#FFF',
  },

  reading: {
    color: '#000',
    textAlign: 'center',
    marginTop: 4,
  },

  deviceItem: {
    flexDirection: 'row',
    justifyContent: 'space-between',
    alignItems: 'center',
    marginBottom: 10,
    padding: 10,
    borderWidth: 1,
    borderColor: '#ccc',
    borderRadius: 5,
  },
});
