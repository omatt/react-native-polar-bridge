export type RecordingSample = Record<string, unknown>;

// The recording writers emit one top-level object with a samples array.
export class RecordingSampleReader {
  private buffer = '';
  private readingSamples = false;
  finished = false;
  header = '';

  push(chunk: string): RecordingSample[] {
    if (this.finished) return [];
    this.buffer += chunk;
    if (!this.readingSamples) {
      const match = /"samples"\s*:\s*\[/.exec(this.buffer);
      if (!match) return [];
      this.header =
        this.buffer.slice(0, match.index).replace(/,\s*$/, '') + '}';
      this.buffer = this.buffer.slice(match.index + match[0].length);
      this.readingSamples = true;
    }

    const samples: RecordingSample[] = [];
    let cursor = 0;
    while (cursor < this.buffer.length) {
      const char = this.buffer[cursor];
      if (char === ',' || /\s/.test(char!)) {
        cursor++;
      } else if (char === ']') {
        this.finished = true;
        this.buffer = '';
        return samples;
      } else if (char === '{') {
        const end = objectEnd(this.buffer, cursor);
        if (end === undefined) break;
        samples.push(
          JSON.parse(this.buffer.slice(cursor, end)) as RecordingSample
        );
        cursor = end;
      } else {
        throw new Error('Invalid offline recording sample');
      }
    }
    this.buffer = this.buffer.slice(cursor);
    return samples;
  }
}

function objectEnd(text: string, start: number) {
  let depth = 0;
  let quoted = false;
  for (let i = start; i < text.length; i++) {
    const char = text[i];
    if (quoted) {
      if (char === '\\') i++;
      else if (char === '"') quoted = false;
    } else if (char === '"') {
      quoted = true;
    } else if (char === '{') {
      depth++;
    } else if (char === '}' && --depth === 0) {
      return i + 1;
    }
  }
  return undefined;
}

function sampleValues(sample: RecordingSample): Record<string, unknown> {
  if (Array.isArray(sample.channelSamples)) {
    return Object.fromEntries(
      sample.channelSamples.map((value, i) => [`PPG ${i + 1}`, value])
    );
  }
  if ('x' in sample || 'y' in sample || 'z' in sample) {
    return { X: sample.x, Y: sample.y, Z: sample.z };
  }
  if ('ppi' in sample) return { 'PPI (ms)': sample.ppi };
  if ('hr' in sample) return { 'Heart rate (bpm)': sample.hr };
  if ('temperature' in sample)
    return { 'Temperature (°C)': sample.temperature };
  const methods = sample.methodValues;
  return methods && typeof methods === 'object'
    ? Object.fromEntries(
        Object.entries(methods).flatMap(([name, value]) =>
          Array.isArray(value)
            ? value.map((part, i) => [`${name} ${i + 1}`, part])
            : [[name, value]]
        )
      )
    : {};
}

export function visibleRecordingSeries(samples: RecordingSample[]) {
  const values = samples.map(sampleValues);
  const names = new Set(values.flatMap(Object.keys));
  return [...names]
    .map((name) => ({
      name,
      values: values.map((sample) => {
        const value = sample[name];
        return typeof value === 'number' && Number.isFinite(value)
          ? value
          : undefined;
      }),
    }))
    .filter((series) => series.values.some((value) => value !== undefined));
}
