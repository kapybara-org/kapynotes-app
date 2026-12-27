"""Opens and stops the stand-in apps for meeting_calls_test.dart, which the
sandboxed app can't do itself: GET /open/<who> and /stop/<who> on loopback,
answered once it's done; /stop/voice and /open/voice end and start again
the speech mac_microphone.sh plays into the microphone. Started by setup.sh; its log is driver.log beside the apps."""
import http.server
import os
import subprocess
import sys

apps = sys.argv[1]
port = int(sys.argv[2])
speech = 'Kapy Notes is listening to this test.'
who = {
    'listener': ('Stand-in Listener', 'listen'),
    'a': ('Stand-in Call A', 'call'),
    'b': ('Stand-in Call B', 'call'),
}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        parts = self.path.strip('/').split('/')
        if len(parts) != 2 or parts[0] not in ('open', 'stop'):
            self.send_error(404)
            return
        if parts[1] == 'voice':
            if parts[0] == 'stop':
                subprocess.run(['pkill', '-f', speech])
            else:
                subprocess.Popen(
                    ['bash', '-c', f"while true; do say -a 'BlackHole 2ch' '{speech}'; done"],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True)
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b'ok')
            return
        if parts[1] not in who:
            self.send_error(404)
            return
        name, mode = who[parts[1]]
        app = os.path.join(apps, name + '.app')
        if parts[0] == 'open':
            done = subprocess.run(['open', '-n', app, '--args', mode]).returncode == 0
        else:
            subprocess.run(['pkill', '-f', app + '/Contents/MacOS/'])
            done = True
        self.send_response(200 if done else 500)
        self.end_headers()
        self.wfile.write(b'ok' if done else b'failed')


http.server.HTTPServer(('127.0.0.1', port), Handler).serve_forever()
