# The meeting glass shots' host (KAP-1009), on a GitHub macOS runner only:
# what integration_test/meeting_glass_shots_test.dart, sandboxed, can't do
# itself, asked over loopback.
#
#   /desk               which desktop is behind: light or dark
#   /shot/<name>        the whole screen, as <desk>-<name>.png, and the
#                       control's frame, "x y w h" in points, beside it
#   /window/<name>      the app's main window, as <desk>-<name>.png
#   /film/<name>/<s>    films the whole screen for <s> seconds from now
import os
import re
import subprocess
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

OUT, STATE, POINTER = sys.argv[1], sys.argv[2], sys.argv[3]
OWNER = "Kapy Notes"


def desk():
    with open(os.path.join(STATE, "desk")) as f:
        return f.read().strip()


def pointer(*args):
    run = subprocess.run([POINTER, *args], capture_output=True, text=True, timeout=30)
    return run.stdout.strip()


class Host(BaseHTTPRequestHandler):
    def answer(self, code, body):
        data = body.encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        parts = self.path.strip("/").split("/")
        if any(not re.fullmatch(r"[a-z0-9-]+", p) for p in parts):
            return self.answer(400, "bad path")
        try:
            if parts == ["desk"]:
                return self.answer(200, desk())
            if parts[0] == "shot" and len(parts) == 2:
                name = f"{desk()}-{parts[1]}"
                frame = pointer("panel", OWNER) or "none"
                subprocess.run(["screencapture", "-x", os.path.join(OUT, name + ".png")], check=True, timeout=30)
                with open(os.path.join(OUT, name + ".txt"), "w") as f:
                    f.write(frame + "\n")
                print(f"{time.strftime('%H:%M:%S')} shot {name} {frame}", flush=True)
                return self.answer(200, frame)
            if parts[0] == "window" and len(parts) == 2:
                name = f"{desk()}-{parts[1]}"
                frame = pointer("window", OWNER)
                where = ["-R", ",".join(frame.split())] if frame != "none" else []
                subprocess.run(["screencapture", "-x", *where, os.path.join(OUT, name + ".png")], check=True, timeout=30)
                print(f"window {name} {frame}", flush=True)
                return self.answer(200, frame)
            if parts[0] == "film" and len(parts) == 3:
                name = f"{desk()}-{parts[1]}"
                subprocess.Popen(["screencapture", "-v", "-x", "-V", parts[2], os.path.join(OUT, name + ".mov")])
                print(f"film {name}", flush=True)
                return self.answer(200, name)
        except Exception as error:  # noqa: BLE001
            print(f"{self.path} failed: {error}", flush=True)
            return self.answer(500, str(error))
        return self.answer(404, "unknown")

    def log_message(self, *_):
        pass


ThreadingHTTPServer(("127.0.0.1", 47393), Host).serve_forever()
