# How long a sound file is and how loud: loud.py <file>. Silence reads below -60 dBFS.
import array, math, os, subprocess, sys, tempfile, wave

out = os.path.join(tempfile.mkdtemp(), "a.wav")
r = subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16", sys.argv[1], out], capture_output=True, text=True)
if r.returncode:
    print(f"{os.path.basename(sys.argv[1])} DOES NOT DECODE: {r.stderr.strip()[:120]}")
    sys.exit(0)
w = wave.open(out)
a = array.array("h", w.readframes(w.getnframes()))
rate = w.getframerate() * w.getnchannels()
def db(x):
    return 20 * math.log10(max(math.sqrt(sum(v * v for v in x) / max(1, len(x))) / 32768, 1e-9))
secs = [db(a[i:i + rate]) for i in range(0, len(a), rate)]
print(f"{os.path.basename(sys.argv[1])}: {len(a) / rate:.1f} s, level {db(a):.1f} dBFS, {sum(s > -50 for s in secs)} of {len(secs)} seconds with sound")
