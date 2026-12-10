import {
  RecordingSampleReader,
  visibleRecordingSeries,
} from '../../example/src/utils/recordingSamples';

it('reads sample objects that span pages and keeps the recording metadata', () => {
  const reader = new RecordingSampleReader();
  expect(reader.push('{"type":"ACC","sam')).toEqual([]);
  expect(reader.push('ples":[{"x":1,"nested":{"label":"a}\\\"')).toEqual([]);
  expect(reader.push('b"}},{"x":2}]}')).toEqual([
    { x: 1, nested: { label: 'a}"b' } },
    { x: 2 },
  ]);
  expect(reader.header).toBe('{"type":"ACC"}');
  expect(reader.finished).toBe(true);
});

it('retains the position of visible samples when a channel is missing', () => {
  expect(
    visibleRecordingSeries([
      { timeStamp: '9007199254740993', channelSamples: [10, 20] },
      { channelSamples: [11] },
      { channelSamples: [12, 21] },
    ])
  ).toEqual([
    { name: 'PPG 1', values: [10, 11, 12] },
    { name: 'PPG 2', values: [20, undefined, 21] },
  ]);
});

it('plots only measurement values in the supplied viewport', () => {
  const samples = [{ hr: 62 }, { hr: 65 }, { hr: 68, ppgQuality: 99 }];
  expect(visibleRecordingSeries(samples.slice(1))).toEqual([
    { name: 'Heart rate (bpm)', values: [65, 68] },
  ]);
});
