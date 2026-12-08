import nativeBridge from '../NativePolarBridge';
import {
  getExerciseStatus,
  requestFullStreamSettings,
  startExercise,
  startH10Recording,
  stopExercise,
} from '../sdkCommands';

jest.mock('../NativePolarBridge', () => ({
  __esModule: true,
  default: {
    getExerciseStatus: jest.fn(),
    requestFullStreamSettings: jest.fn(),
    startExercise: jest.fn(),
    startH10Recording: jest.fn(),
    stopExercise: jest.fn(),
  },
}));

const bridge = jest.mocked(nativeBridge);

beforeEach(() => jest.clearAllMocks());

it.each(['1', '9007199254740993', '9223372036854775807'])(
  'forwards sport ID %s without loss of precision',
  async (sportId) => {
    bridge.startExercise.mockResolvedValueOnce(undefined);
    await expect(startExercise('sensor', sportId)).resolves.toBeUndefined();
    expect(bridge.startExercise).toHaveBeenCalledWith('sensor', sportId);
  }
);

it.each([
  '',
  '0',
  '-1',
  '+1',
  '1.5',
  '7e2',
  ' 7 ',
  '08',
  '9223372036854775808',
])('rejects invalid sport ID %s before calling native', async (sportId) => {
  await expect(startExercise('sensor', sportId)).rejects.toThrow(RangeError);
  expect(bridge.startExercise).not.toHaveBeenCalled();
});

it('returns the raw sport ID for a running exercise', async () => {
  const status = { status: 'IN_PROGRESS', sportId: '9007199254740993' };
  bridge.getExerciseStatus.mockResolvedValueOnce(status);
  await expect(getExerciseStatus('sensor')).resolves.toEqual(status);
});

it('forwards the stop save flag and propagates the native rejection', async () => {
  const error = new Error('device disconnected');
  bridge.stopExercise.mockRejectedValueOnce(error);
  await expect(stopExercise('sensor', false)).rejects.toBe(error);
  expect(bridge.stopExercise).toHaveBeenCalledWith('sensor', false);
});

it('preserves setting IDs and supported values', async () => {
  const settings = [{ id: 0, values: [25, 50, 100] }];
  bridge.requestFullStreamSettings.mockResolvedValueOnce(settings);
  await expect(requestFullStreamSettings('sensor', 'ECG')).resolves.toEqual(
    settings
  );
  expect(bridge.requestFullStreamSettings).toHaveBeenCalledWith(
    'sensor',
    'ECG'
  );
});

it('forwards the H10 exercise ID, interval and sample type', () => {
  startH10Recording('sensor', 'morning', 5, 'RR');
  expect(bridge.startH10Recording).toHaveBeenCalledWith(
    'sensor',
    'morning',
    5,
    'RR'
  );
});
