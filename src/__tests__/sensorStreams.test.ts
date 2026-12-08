import nativeBridge from '../NativePolarBridge';
import { polarEmitter } from '../polarEmitter';
import { subscribeToPolarSensor } from '../sensorStreams';

jest.mock('../NativePolarBridge', () => ({
  __esModule: true,
  default: { startSensorStream: jest.fn(), stopSensorStream: jest.fn() },
}));

jest.mock('../polarEmitter', () => ({
  polarEmitter: { addListener: jest.fn() },
}));

const bridge = jest.mocked(nativeBridge);
const addListener = jest.mocked(polarEmitter.addListener);
const remove = jest.fn();

beforeEach(() => {
  jest.clearAllMocks();
  addListener.mockReturnValue({ remove } as unknown as ReturnType<
    typeof addListener
  >);
});

it('routes batches by subscription ID and cancels exactly once', () => {
  const onSamples = jest.fn();
  const stream = subscribeToPolarSensor('H10', 'ECG', onSamples);
  const [id] = bridge.startSensorStream.mock.calls[0]!;
  const [name, emit] = addListener.mock.calls[0]!;
  const samples = [{ timestamp: '9007199254740993', voltage: 123 }];

  expect(name).toBe('PolarSensorStream');
  expect(bridge.startSensorStream).toHaveBeenCalledWith(id, 'H10', 'ECG');
  emit({ subscriptionId: 'another', samples });
  emit({ subscriptionId: id, samples });
  expect(onSamples).toHaveBeenCalledTimes(1);
  expect(onSamples).toHaveBeenCalledWith(samples);

  stream.remove();
  stream.remove();
  emit({ subscriptionId: id, samples });
  expect(remove).toHaveBeenCalledTimes(1);
  expect(onSamples).toHaveBeenCalledTimes(1);
  expect(bridge.stopSensorStream).toHaveBeenCalledTimes(1);
  expect(bridge.stopSensorStream).toHaveBeenCalledWith(id);
});

it('removes its event listener when native collection fails', () => {
  const onError = jest.fn();
  const stream = subscribeToPolarSensor('H10', 'ECG', jest.fn(), onError);
  const [id] = bridge.startSensorStream.mock.calls[0]!;
  addListener.mock.calls[0]![1]({
    subscriptionId: id,
    complete: true,
    error: 'disconnected',
  });

  expect(onError).toHaveBeenCalledWith(new Error('disconnected'));
  stream.remove();
  expect(remove).toHaveBeenCalledTimes(1);
  expect(bridge.stopSensorStream).not.toHaveBeenCalled();
});

it('cleans up the event listener if starting throws', () => {
  const error = new Error('native unavailable');
  bridge.startSensorStream.mockImplementationOnce(() => {
    throw error;
  });
  expect(() => subscribeToPolarSensor('H10', 'ECG', jest.fn())).toThrow(error);
  expect(remove).toHaveBeenCalledTimes(1);
});
