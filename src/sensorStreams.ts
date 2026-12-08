import PolarBridge from './NativePolarBridge';
import { polarEmitter } from './polarEmitter';

type Timestamp = { timestamp: string };
type TemperatureSample = Timestamp & { temperature: number };

type SatelliteSummary = {
  gpsNbrOfSat: number;
  gpsMaxSnr: number;
  glonassNbrOfSat: number;
  glonassMaxSnr: number;
  galileoNbrOfSat: number;
  galileoMaxSnr: number;
  beidouNbrOfSat: number;
  beidouMaxSnr: number;
  nbrOfSat: number;
  snrTop5Avg: number;
};

type LocationSample = Timestamp &
  (
    | {
        kind: 'coordinates';
        latitude: number;
        longitude: number;
        time: string;
        cumulativeDistance: number;
        speed: number;
        usedAccelerationSpeed: number;
        coordinateSpeed: number;
        accelerationSpeedFactor: number;
        course: number;
        gpsChipSpeed: number;
        fix: boolean;
        speedFlag: number;
        fusionState: number;
      }
    | {
        kind: 'satelliteDilution';
        dilution: number;
        altitude: number;
        numberOfSatellites: number;
        fix: boolean;
      }
    | {
        kind: 'satelliteSummary';
        seenSatelliteSummaryBand1: SatelliteSummary;
        usedSatelliteSummaryBand1: SatelliteSummary;
        seenSatelliteSummaryBand2: SatelliteSummary;
        usedSatelliteSummaryBand2: SatelliteSummary;
        maxSnr: number;
      }
    | {
        kind: 'nmea';
        measurementPeriod: number;
        statusFlags: number;
        nmeaMessage: string;
      }
  );

export interface PolarSensorSamples {
  ECG: Timestamp & { voltage: number; bioz?: number; status?: number };
  MAGNETOMETER: Timestamp & { x: number; y: number; z: number };
  PPI: Timestamp & {
    hr: number;
    ppi: number;
    errorEstimate: number;
    blockerBit: boolean;
    skinContactStatus: boolean;
    skinContactSupported: boolean;
  };
  /** Android only. Query the device before subscribing. */
  LOCATION: LocationSample;
  PRESSURE: Timestamp & { pressure: number };
  TEMPERATURE: TemperatureSample;
  SKIN_TEMPERATURE: TemperatureSample;
  HR_BROADCAST: { deviceId: string; hr: number; batteryStatus: boolean };
}

interface StreamEvent<S> {
  subscriptionId: string;
  samples?: S[];
  complete?: boolean;
  error?: string;
}

let nextSubscriptionId = 0;

/** Receives one batch per SDK emission. Call remove() to cancel the stream. */
export function subscribeToPolarSensor<S extends keyof PolarSensorSamples>(
  deviceId: string,
  sensor: S,
  onSamples: (samples: PolarSensorSamples[S][]) => void,
  onError?: (error: Error) => void
) {
  const subscriptionId = String(++nextSubscriptionId);
  let active = true;
  const subscription = polarEmitter.addListener(
    'PolarSensorStream',
    (event: StreamEvent<PolarSensorSamples[S]>) => {
      if (!active || event.subscriptionId !== subscriptionId) {
        return;
      }
      if (event.complete) {
        active = false;
        subscription.remove();
        if (event.error !== undefined) {
          onError?.(new Error(event.error));
        }
      } else if (event.samples) {
        onSamples(event.samples);
      }
    }
  );

  try {
    PolarBridge.startSensorStream(subscriptionId, deviceId, sensor);
  } catch (error) {
    active = false;
    subscription.remove();
    throw error;
  }

  return {
    remove() {
      if (active) {
        active = false;
        subscription.remove();
        PolarBridge.stopSensorStream(subscriptionId);
      }
    },
  };
}

/** Pass an empty device ID to listen for broadcasts from any Polar device. */
export function subscribeToPolarHrBroadcasts(
  deviceId: string,
  onSamples: (samples: PolarSensorSamples['HR_BROADCAST'][]) => void,
  onError?: (error: Error) => void
) {
  return subscribeToPolarSensor(deviceId, 'HR_BROADCAST', onSamples, onError);
}
