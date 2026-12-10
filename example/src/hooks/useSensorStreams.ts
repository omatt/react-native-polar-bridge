import { useCallback, useEffect, useRef, useState } from 'react';
import { Alert } from 'react-native';
import {
  disposeAccStream,
  disposeGyrStream,
  disposeHrStream,
  disposePpgStream,
  emittedEventId,
  fetchAccData,
  fetchGyrData,
  fetchHrData,
  fetchPpgData,
  polarEmitter,
} from 'react-native-polar-bridge';
import type {
  AccData,
  GyrData,
  HrData,
  PpgData,
} from '../../../src/PolarDataModel';
import { formatPolarTimestampToUnixTimeStamp } from '../services/utils';
import {
  logAccToCSV,
  logGyroToCSV,
  logHeartRateToCSV,
  logPpgToCSV,
} from '../services/writer';

const BUFFER_MS = 250;

type Sensor<Data> = {
  code: string;
  label: string;
  events: { data: string; error: string; complete: string };
  start: (id: string, bufferMs: number) => void;
  dispose: () => void;
  format: (data: Data) => string;
  log: (data: Data) => Promise<void>;
};

const timestamp = (value: number) =>
  String(formatPolarTimestampToUnixTimeStamp(value));

const heartRate: Sensor<HrData> = {
  code: 'HR',
  label: 'Heart rate',
  events: {
    data: emittedEventId.POLAR_HR_DATA,
    error: emittedEventId.POLAR_HR_ERROR,
    complete: emittedEventId.POLAR_HR_COMPLETE,
  },
  start: fetchHrData,
  dispose: disposeHrStream,
  format: ({ hr }) => `${hr} bpm`,
  log: ({ hr }) => logHeartRateToCSV(hr),
};

const accelerometer: Sensor<AccData> = {
  code: 'ACC',
  label: 'Accelerometer',
  events: {
    data: emittedEventId.POLAR_ACC_DATA,
    error: emittedEventId.POLAR_ACC_ERROR,
    complete: emittedEventId.POLAR_ACC_COMPLETE,
  },
  start: fetchAccData,
  dispose: disposeAccStream,
  format: ({ accX, accY, accZ }) => `X ${accX}   Y ${accY}   Z ${accZ} mg`,
  log: ({ accX, accY, accZ, accTimestamp }) =>
    logAccToCSV(accX, accY, accZ, timestamp(accTimestamp)),
};

const gyroscope: Sensor<GyrData> = {
  code: 'GYR',
  label: 'Gyroscope',
  events: {
    data: emittedEventId.POLAR_GYR_DATA,
    error: emittedEventId.POLAR_GYR_ERROR,
    complete: emittedEventId.POLAR_GYR_COMPLETE,
  },
  start: fetchGyrData,
  dispose: disposeGyrStream,
  format: ({ gyrX, gyrY, gyrZ }) => `X ${gyrX}   Y ${gyrY}   Z ${gyrZ} °/s`,
  log: ({ gyrX, gyrY, gyrZ, gyrTimestamp }) =>
    logGyroToCSV(
      Number(gyrX),
      Number(gyrY),
      Number(gyrZ),
      timestamp(gyrTimestamp)
    ),
};

const ppg: Sensor<PpgData> = {
  code: 'PPG',
  label: 'PPG',
  events: {
    data: emittedEventId.POLAR_PPG_DATA,
    error: emittedEventId.POLAR_PPG_ERROR,
    complete: emittedEventId.POLAR_PPG_COMPLETE,
  },
  start: fetchPpgData,
  dispose: disposePpgStream,
  format: ({ ppg0, ppg1, ppg2, ambient }) =>
    `PPG0 ${ppg0}   PPG1 ${ppg1}   PPG2 ${ppg2}   Ambient ${ambient}`,
  log: ({ ppg0, ppg1, ppg2, ambient, ppgTimestamp }) =>
    logPpgToCSV(
      Number(ppg0),
      Number(ppg1),
      Number(ppg2),
      Number(ambient),
      timestamp(ppgTimestamp)
    ),
};

function useSensor<Data>(
  sensor: Sensor<Data>,
  deviceId: string,
  logCSV: boolean
) {
  const running = useRef(false);
  const [isRunning, setIsRunning] = useState(false);
  const [sample, setSample] = useState<Data>();

  const stop = useCallback(() => {
    if (!running.current) return;
    running.current = false;
    sensor.dispose();
    setIsRunning(false);
  }, [sensor]);

  useEffect(() => {
    const listeners = [
      polarEmitter.addListener(sensor.events.data, (data: Data) => {
        if (!running.current) return;
        setSample(data);
        if (logCSV) {
          void sensor
            .log(data)
            .catch((error) =>
              console.warn(`Could not log ${sensor.code} data`, error)
            );
        }
      }),
      polarEmitter.addListener(sensor.events.error, (error) => {
        if (!running.current) return;
        stop();
        console.warn(`${sensor.code} stream error`, error);
        Alert.alert(
          'Stream error',
          `Could not stream ${sensor.code} data. Try starting the stream again.`
        );
      }),
      polarEmitter.addListener(sensor.events.complete, stop),
    ];
    return () => listeners.forEach((listener) => listener.remove());
  }, [logCSV, sensor, stop]);

  useEffect(
    () => () => {
      if (running.current) {
        running.current = false;
        sensor.dispose();
      }
    },
    [sensor]
  );

  const toggle = () => {
    if (running.current) {
      stop();
    } else {
      setSample(undefined);
      running.current = true;
      setIsRunning(true);
      sensor.start(deviceId, BUFFER_MS);
    }
  };

  return {
    code: sensor.code,
    label: sensor.label,
    isRunning,
    reading: !isRunning
      ? 'Stopped'
      : sample
        ? sensor.format(sample)
        : 'Waiting for data',
    toggle,
    stop,
  };
}

export function useSensorStreams(deviceId: string) {
  const [logCSV, setLogCSV] = useState(false);
  const hr = useSensor(heartRate, deviceId, logCSV);
  const acc = useSensor(accelerometer, deviceId, logCSV);
  const gyr = useSensor(gyroscope, deviceId, logCSV);
  const optical = useSensor(ppg, deviceId, logCSV);

  return { hr, acc, gyr, ppg: optical, logCSV, setLogCSV };
}
