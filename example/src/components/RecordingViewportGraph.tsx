import { memo, useMemo, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import {
  visibleRecordingSeries,
  type RecordingSample,
} from '../utils/recordingSamples';

const HEIGHT = 95;
const COLORS = [
  '#1565C0',
  '#AD1457',
  '#00796B',
  '#6A1B9A',
  '#9C4900',
  '#455A64',
];

export const RecordingViewportGraph = memo(function RecordingViewportGraph({
  samples,
}: {
  samples: RecordingSample[];
}) {
  const [width, setWidth] = useState(0);
  const series = useMemo(() => visibleRecordingSeries(samples), [samples]);
  const values = series.flatMap(({ values: line }) =>
    line.filter((value) => value !== undefined)
  );
  const min = values.length ? Math.min(...values) : 0;
  const max = values.length ? Math.max(...values) : 0;
  const x = (index: number) =>
    samples.length > 1
      ? 3 + (index * (width - 6)) / (samples.length - 1)
      : width / 2;
  const y = (value: number) =>
    min === max ? HEIGHT / 2 : 3 + ((max - value) * (HEIGHT - 6)) / (max - min);
  const format = (value: number) => Number(value.toPrecision(4)).toString();

  return (
    <View style={styles.panel}>
      <Text style={styles.heading}>Visible samples</Text>
      {series.length === 0 ? (
        <Text style={styles.caption}>No graphable samples in view.</Text>
      ) : (
        <>
          <Text style={styles.caption}>
            {samples.length} samples · {format(min)} to {format(max)}
          </Text>
          <View
            style={styles.plot}
            onLayout={(event) => setWidth(event.nativeEvent.layout.width)}
            accessible
            accessibilityLabel={`Graph of ${samples.length} visible samples, range ${format(min)} to ${format(max)}`}
          >
            {width > 6 &&
              series.flatMap(({ name, values: line }, seriesIndex) => {
                const color = COLORS[seriesIndex % COLORS.length];
                return line.map((value, index) => {
                  if (value === undefined) return null;
                  const current = { x: x(index), y: y(value) };
                  const previous = line[index - 1];
                  if (previous === undefined) {
                    return (
                      <View
                        key={`${name}:${index}`}
                        style={[
                          styles.dot,
                          {
                            left: current.x - 2,
                            top: current.y - 2,
                            backgroundColor: color,
                          },
                        ]}
                      />
                    );
                  }
                  const start = { x: x(index - 1), y: y(previous) };
                  const dx = current.x - start.x;
                  const dy = current.y - start.y;
                  const length = Math.hypot(dx, dy);
                  return (
                    <View
                      key={`${name}:${index}`}
                      style={[
                        styles.segment,
                        {
                          backgroundColor: color,
                          width: length,
                          left: (start.x + current.x - length) / 2,
                          top: (start.y + current.y) / 2,
                          transform: [{ rotate: `${Math.atan2(dy, dx)}rad` }],
                        },
                      ]}
                    />
                  );
                });
              })}
          </View>
          <View style={styles.legend}>
            {series.map(({ name }, index) => (
              <Text key={name} style={{ color: COLORS[index % COLORS.length] }}>
                {name}
              </Text>
            ))}
          </View>
        </>
      )}
    </View>
  );
});

const styles = StyleSheet.create({
  panel: {
    minHeight: 165,
    paddingHorizontal: 16,
    paddingVertical: 8,
    gap: 4,
    backgroundColor: '#F3F6FA',
  },
  heading: { color: '#111', fontWeight: '600' },
  caption: { color: '#333', fontSize: 12 },
  plot: {
    height: HEIGHT,
    overflow: 'hidden',
    backgroundColor: '#FFF',
    borderRadius: 4,
  },
  dot: { position: 'absolute', width: 4, height: 4, borderRadius: 2 },
  segment: { position: 'absolute', height: 2 },
  legend: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
});
