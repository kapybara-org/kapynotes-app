# Reads what check.dart left in each folder and measures both tracks: which
# tones each holds and where, the holes, the drift between the tracks, and
# whether any off-the-record or asleep tone reached either.
import json, os, subprocess, sys
import numpy as np

RATE = 16000
WIN = 160  # 10 ms
TONES = {'others': 440, 'you': 880, 'others-off': 1320, 'you-off': 1760,
         'others2': 660, 'you2': 990}


def decode(path):
    raw = subprocess.run(['/usr/bin/ffmpeg', '-v', 'error', '-i', path, '-ac', '1', '-ar',
                          str(RATE), '-f', 'f32le', '-'], capture_output=True,
                         check=True).stdout
    return np.frombuffer(raw, '<f4')


def powers(s):
    n = len(s) // WIN
    frames = s[:n * WIN].reshape(n, WIN)
    t = np.arange(WIN) / RATE
    out = {}
    for name, f in TONES.items():
        c = frames @ np.cos(2 * np.pi * f * t)
        d = frames @ np.sin(2 * np.pi * f * t)
        out[name] = np.sqrt(c * c + d * d) * 2 / WIN
    out['rms'] = np.sqrt((frames ** 2).mean(axis=1))
    return out


def runs(mask):
    """(start, length) of each run of True, in windows."""
    result, start = [], None
    for i, v in enumerate(mask):
        if v and start is None:
            start = i
        if not v and start is not None:
            result.append((start, i - start)); start = None
    if start is not None:
        result.append((start, len(mask) - start))
    return result


def track(path, pieces, main):
    s = decode(path)
    p = powers(s)
    total = len(s) / RATE
    level = p[main]
    loud = level > 0.05
    report = {'seconds': round(total, 3), 'main': main,
              'main_amplitude': round(float(np.median(level[loud])) if loud.any() else 0, 3)}
    for name in TONES:
        report[f'peak_{name}'] = round(float(p[name].max()), 5)
    # Silent stretches inside the sound: 60 ms markers, or holes.
    quiet = p['rms'] < 0.01
    markers, holes = [], []
    first = np.argmax(~quiet)
    last = len(quiet) - np.argmax(~quiet[::-1])
    bounds, at = [], 0.0
    for _, length in pieces:
        at += length / 1000
        bounds.append(at)
    for start, length in runs(quiet):
        if start < first or start + length > last:
            continue
        ms = length * 10
        mid = (start + length / 2) * WIN / RATE
        if 40 <= ms <= 90:
            markers.append(round(mid, 3))
        else:
            holes.append([round(start * WIN / RATE, 3), ms])
    # A piece's first moments are silence while its captures start: the
    # time until their first samples, filled by the clock.
    # The last fragment a capture had in flight when it was stopped goes with
    # it. Both are a piece's edges, not holes.
    starts = [0.0] + bounds[:-1]
    report['markers'] = markers
    report['startup'] = [h for h in holes
                         if any(h[0] - 0.1 <= b <= h[0] + h[1] / 1000 + 0.03 for b in starts[1:])
                         or h[0] < 0.03]
    report['holes'] = [h for h in holes if h not in report['startup']]
    # Off-the-record and asleep tones, in 100 ms Hann windows, against the
    # track's own tone: anything above the encoder's noise is a leak.
    n = len(s) // 1600
    frames = s[:n * 1600].reshape(n, 1600) * np.hanning(1600)
    t = np.arange(1600) / RATE
    def amp(f):
        return np.abs(frames @ np.exp(-2j * np.pi * f * t)) * 4 / 1600
    own = np.median(amp(TONES[main])[amp(TONES[main]) > 0.05]) if (amp(TONES[main]) > 0.05).any() else 1
    report['leak_db'] = {name: round(float(20 * np.log10(max(amp(TONES[name]).max(), 1e-9) / own)), 1)
                         for name in ('others-off', 'you-off')}
    return report


for folder in sys.argv[1:]:
    summary_path = os.path.join(folder, 'summary.json')
    if not os.path.exists(summary_path):
        print(f'== {folder}: no summary'); continue
    summary = json.load(open(summary_path))
    print(f"== {summary['mode']}")
    print('   call pieces (at ms, length ms):', summary['callPieces'])
    print('   room pieces (at ms, length ms):', summary['roomPieces'])
    for key in ('cpuPercent', 'rssKb', 'levels', 'loudest'):
        if key in summary:
            print(f'   {key}: {summary[key]}')
    reports = {}
    for name, main in (('call', 'others'), ('room', 'you')):
        path = summary.get(name)
        if not path:
            print(f'   {name}: none'); continue
        path = path.replace('/small/', '/work/')
        r = reports[name] = track(path, summary[f'{name}Pieces'], main)
        print(f"   {name}: {r['seconds']} s, {main} at {r['main_amplitude']}")
        print('      peaks:', {k[5:]: v for k, v in r.items() if k.startswith('peak_')})
        print(f"      markers: {len(r['markers'])}, holes: {r['holes']}, piece edges (stop and start-up fill): {r['startup']}")
        if summary['mode'] in ('call', 'sleep', 'recover', 'disk'):
            print(f"      off-the-record / asleep tones, against its own (dB): {r['leak_db']}")
    if 'call' in reports and 'room' in reports:
        a, b = reports['call']['markers'], reports['room']['markers']
        pairs = [(x, min(b, key=lambda y: abs(y - x))) for x in a] if b else []
        pairs = [(x, y) for x, y in pairs if abs(x - y) < 0.3]
        if pairs:
            offsets = [round((x - y) * 1000, 1) for x, y in pairs]
            print(f'      call minus room at each marker (ms): {offsets}')
            print(f'      drift first to last: {round(offsets[-1] - offsets[0], 1)} ms over {round(pairs[-1][0] - pairs[0][0], 1)} s')
