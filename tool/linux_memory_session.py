#!/usr/bin/env python3
"""A scripted short session on a Linux build, measuring memory, store writes,
startup and idle CPU, so a memory regression shows before a release does.

    Xvfb :151 -screen 0 1440x900x24 -nolisten tcp &
    python3 tool/linux_memory_session.py build/linux/x64/release/bundle/kapynotes \
        --display :151 --out /tmp/session [--max-store-writes 40]

The app runs with a throwaway HOME, no keyring and no session bus, so it never
sees a real account or real notes. The store is seeded with 1,512 notes over
300 days (a table in every third, six drawings). The session launches the app,
opens two notes on each of eight earlier days with quick find, switches days on
the strip, opens a drawing, opens a note with a table, opens and closes Kapy AI,
and idles for 60 s. It needs xdotool.

It prints RSS and anonymous memory at each point, the mean and peak over the
active part (a single reading lands anywhere on the garbage collector's
sawtooth), how many times the notes file was rewritten, how long the window
took to appear, and CPU over the last 30 s of idle. With --max-store-writes it
exits 1 when the session rewrote the notes file more often than that. Every
rewrite encodes the whole store, so on a large store each one costs tens of
megabytes until the next collection (KAPY-151).
"""
import argparse, datetime, json, os, signal, subprocess, sys, threading, time

APP_ID = 'com.kapybara.kapynotes'
TABLE = '| Item | Who | Cost |\n| --- | :---: | ---: |\n' + '\n'.join(
    f'| Row {i} | Ana | {i * 37} |' for i in range(1, 25))


def seed(path, days=300, per_day=5, today_notes=12, lines=30):
    today = datetime.datetime.now().replace(hour=10, minute=0, second=0, microsecond=0)
    notes = []
    for d in range(days):
        day = today - datetime.timedelta(days=d)
        for i in range(today_notes if d == 0 else per_day):
            body = [f'W{d}x{i} day {d} note {i}'] + [
                f'Line {k} groceries {k * 3} + {k * 7} = {k * 10}  some words to make a longer note body {k}'
                for k in range(lines)]
            if i % 3 == 2:
                body += ['', 'Trip costs', '', TABLE, '', 'after the table']
            t = int((day + datetime.timedelta(minutes=i * 13)).timestamp() * 1000)
            notes.append({'id': f'seed-{d}-{i}', 'body': '\n'.join(body), 'createdAt': t, 'updatedAt': t})
    for j, name in enumerate(['zebra', 'otter', 'heron', 'bison', 'koala', 'lynx']):
        t = int((today - datetime.timedelta(days=j, hours=2)).timestamp() * 1000)
        strokes = [{'id': f'e{j}-{e}', 'k': 'pen', 'z': e, 'w': 2.0,
                    'p': [v for p in range(40) for v in (100 + e * 5 + p * 3.0, 100 + p * 2.0 + e)]}
                   for e in range(60)]
        notes.append({'id': f'draw-{j}', 'body': f'Sketch {name}', 'drawing': {'elements': strokes},
                      'createdAt': t, 'updatedAt': t})
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w') as f:
        json.dump({'notes.v2': {'notes': notes, 'tombstones': []}, 'onboarding.v1': 1,
                   'loginItemDefaulted.v1': True}, f)


def kb(path, key):
    with open(path) as f:
        for line in f:
            if line.startswith(key):
                return int(line.split()[1])
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('binary')
    ap.add_argument('--display', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--max-store-writes', type=int)
    args = ap.parse_args()
    binary = os.path.abspath(args.binary)
    out = os.path.abspath(args.out)
    home = os.path.join(out, 'home')
    subprocess.run(['rm', '-rf', home], check=True)
    store = os.path.join(home, '.local/share', APP_ID, 'kapy-notes.json')
    seed(store)

    env = {'HOME': home, 'DISPLAY': args.display, 'PATH': '/usr/bin:/bin', 'LANG': 'en_US.UTF-8',
           'XDG_DATA_HOME': f'{home}/.local/share', 'XDG_CONFIG_HOME': f'{home}/.config',
           'XDG_CACHE_HOME': f'{home}/.cache', 'NO_AT_BRIDGE': '1'}
    xenv = dict(os.environ, DISPLAY=args.display)

    def x(*a):
        subprocess.run(['xdotool', *a], env=xenv, check=True)

    t0 = time.time()
    log = open(os.path.join(out, 'app.log'), 'w')
    app = subprocess.Popen(['nice', '-n', '10', binary], env=env, cwd=home, stdout=log, stderr=log)
    pid = app.pid
    writes, samples, phase, points = [0], [], {}, []

    def watch():
        last = None
        while app.poll() is None:
            try:
                ino = os.stat(store).st_ino
                if last is not None and ino != last:
                    writes[0] += 1
                last = ino
                samples.append((time.time() - t0, kb(f'/proc/{pid}/smaps_rollup', 'Anonymous:') / 1024,
                                kb(f'/proc/{pid}/status', 'VmRSS:') / 1024))
            except (FileNotFoundError, ProcessLookupError):
                pass
            time.sleep(0.05)

    threading.Thread(target=watch, daemon=True).start()

    def measure(label):
        p = {'point': label, 't': round(time.time() - t0, 1), 'storeWrites': writes[0],
             'rssMB': round(kb(f'/proc/{pid}/status', 'VmRSS:') / 1024, 1),
             'anonMB': round(kb(f'/proc/{pid}/smaps_rollup', 'Anonymous:') / 1024, 1)}
        points.append(p)
        print(json.dumps(p), flush=True)

    def find(word):
        x('mousemove', '800', '420')
        x('key', 'ctrl+shift+f'); time.sleep(0.8)
        x('type', '--delay', '25', word); time.sleep(0.8)
        x('key', 'Return'); time.sleep(2)

    try:
        window = None
        for _ in range(120):
            found = subprocess.run(['xdotool', 'search', '--pid', str(pid), '--onlyvisible'],
                                   env=xenv, capture_output=True, text=True).stdout.split()
            if found:
                window = found[0]
                break
            time.sleep(0.25)
        if window is None:
            sys.exit('the window never appeared')
        window_seconds = round(time.time() - t0, 2)
        x('windowmove', window, '0', '0'); x('windowsize', window, '1280', '800')
        time.sleep(12)
        measure('launch')
        phase['start'] = time.time() - t0
        for d in range(1, 9):
            find(f'w{d}x0'); find(f'w{d}x1')
        for strip_x in ['621', '567', '508', '674']:
            x('mousemove', strip_x, '26', 'click', '1'); time.sleep(2)
        measure('days')
        x('mousemove', '800', '420'); x('key', 'alt+3'); time.sleep(2)
        find('zebra'); time.sleep(1)
        x('key', 'alt+1'); time.sleep(2)
        measure('drawings')
        find('w9x2')
        x('mousemove', '700', '500'); x('click', '4'); x('click', '4'); x('click', '4'); time.sleep(2)
        measure('table')
        x('mousemove', '800', '420'); x('key', 'ctrl+j'); time.sleep(4)
        measure('kapy-ai')
        x('key', 'ctrl+j')
        phase['end'] = time.time() - t0
        time.sleep(30)

        def ticks():
            with open(f'/proc/{pid}/stat') as f:
                fields = f.read().rsplit(')', 1)[1].split()
            return int(fields[11]) + int(fields[12])

        before = ticks(); time.sleep(30); after = ticks()
        measure('idle')
    finally:
        app.send_signal(signal.SIGTERM)
        try:
            app.wait(10)
        except subprocess.TimeoutExpired:
            app.kill()

    active = [s for s in samples if phase['start'] <= s[0] <= phase['end']]
    result = {
        'windowSeconds': window_seconds,
        'idleCpuPercent': round((after - before) / os.sysconf('SC_CLK_TCK') / 30 * 100, 2),
        'activeMeanAnonMB': round(sum(s[1] for s in active) / len(active), 1),
        'activePeakAnonMB': round(max(s[1] for s in active), 1),
        'activeMeanRssMB': round(sum(s[2] for s in active) / len(active), 1),
        'activePeakRssMB': round(max(s[2] for s in active), 1),
        'storeWrites': writes[0],
        'points': points,
    }
    with open(os.path.join(out, 'result.json'), 'w') as f:
        json.dump(result, f, indent=1)
    print(json.dumps({k: v for k, v in result.items() if k != 'points'}))
    if args.max_store_writes is not None and writes[0] > args.max_store_writes:
        sys.exit(f'the notes file was rewritten {writes[0]} times, more than {args.max_store_writes}')


if __name__ == '__main__':
    main()
