"""The real-calls rig's hands on GitHub's Mac (KAPY-292, KAP-1009).

The app is sandboxed and can't start Zoom, click its buttons or change TCC,
so the integration test asks this, over loopback, on 127.0.0.1:47393:

  /zoom/join      gets a test meeting from zoom.us/test and opens Zoom on it
  /zoom/yes       clicks every button named Yes in Zoom's windows
  /zoom/leave     leaves the meeting as a person would, without quitting Zoom
  /zoom/quit      quits Zoom
  /zoom/ui        lists Zoom's windows and buttons, for the log
  /say/<words>    says <words> into the microphone, BlackHole
  /tcc/reset/<service>  takes Kapy Notes' <service> grant away mid-call
  /shot/<name>    a screenshot into OUT
  /browser/far    the far side joins the MiroTalk room, playing SENTENCES
  /browser/join/<kind>  our side joins in chrome, edge, firefox or safari
  /browser/heard  both sides' WebRTC counters
  /browser/leave  our side leaves with the room's Leave button
  /browser/close  our side closes the call's tab, the browser stays open
  /browser/quit   our side's browser quits
  /output/<name>  the Mac's sound output: speaker or blackhole
  /log            everything above, as it went

Usage: python3 driver.py OUT PORT
"""

import http.cookiejar
import http.server
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
OUT = sys.argv[1]
PORT = int(sys.argv[2])
APP_ID = "com.kapybara.kapynotes"
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 "
      "(KHTML, like Gecko) Version/17.0 Safari/605.1.15")
LOG = []


def log(line):
    stamped = f"{time.strftime('%H:%M:%S')} {line}"
    LOG.append(stamped)
    print(stamped, flush=True)


def run(args, timeout=60):
    done = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    out = (done.stdout + done.stderr).strip()
    log(f"$ {' '.join(args)[:160]} -> {done.returncode} {out[:400]}")
    return done.returncode, out


def osa(script, timeout=60):
    return run(["osascript", "-e", script], timeout=timeout)


def test_meeting():
    """A fresh test meeting, as zoom.us/test's Join button asks for one."""
    jar = http.cookiejar.CookieJar()
    opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar))
    opener.addheaders = [("User-Agent", UA)]
    page = opener.open("https://zoom.us/test", timeout=30).read().decode("utf-8", "ignore")
    found = re.search(r"jmak\s*=\s*'([^']*)'", page)
    data = urllib.parse.urlencode({"jmak": found.group(1)} if found else {}).encode()
    request = urllib.request.Request(
        "https://zoom.us/test/prejoin2", data=data,
        headers={"X-Requested-With": "XMLHttpRequest", "Referer": "https://zoom.us/test"})
    answer = json.loads(opener.open(request, timeout=30).read().decode())
    url = answer["result"]["url"]
    meeting = re.search(r"/j/(\d+)", url).group(1)
    pwd = urllib.parse.parse_qs(urllib.parse.urlparse(url).query).get("pwd", [""])[0]
    return meeting, pwd


def zoom_join():
    meeting, pwd = test_meeting()
    log(f"test meeting {meeting}")
    link = ("zoommtg://zoom.us/join?action=join&confno=" + meeting +
            "&pwd=" + urllib.parse.quote(pwd) + "&uname=Kapy%20Test")
    run(["open", link])
    return meeting


BUTTONS = '''
tell application "System Events"
  if not (exists process "zoom.us") then return "no zoom.us"
  set found to {}
  tell process "zoom.us"
    repeat with w in windows
      set found to found & ("window " & (name of w as text))
      try
        repeat with b in (every button of w)
          set found to found & ("  button " & (name of b as text))
        end repeat
      end try
      try
        repeat with b in (every button of every group of w)
          set found to found & ("  button " & (name of b as text))
        end repeat
      end try
    end repeat
  end tell
  set AppleScript's text item delimiters to linefeed
  return found as text
end tell'''


PROMPTS = ("UserNotificationCenter", "CoreServicesUIAgent")


def click(names, processes=PROMPTS + ("zoom.us",), lone=False):
    """Clicks the first button with one of [names] in any window of
    [processes]: macOS's own permission prompts first, then Zoom's."""
    quoted = ", ".join('"' + n + '"' for n in names)
    lone = "yes" if lone else "no"
    for process in processes:
        code, out = osa(f'''
tell application "System Events"
  if not (exists process "{process}") then return "no {process}"
  tell process "{process}"
    repeat with w in windows
      set found to {{}}
      try
        set found to found & (every button of w)
      end try
      try
        repeat with g in (every group of w)
          set found to found & (every button of g)
        end repeat
      end try
      try
        repeat with g in (every sheet of w)
          set found to found & (every button of g)
        end repeat
      end try
      repeat with b in found
        try
          set label to ""
          try
            set label to (name of b as text)
          end try
          if label is "missing value" or label is "" then
            try
              set label to (title of b as text)
            end try
          end if
          if label is "missing value" or label is "" then
            try
              set label to (description of b as text)
            end try
          end if
          if label is in {{{quoted}}} then
            set frontmost to true
            click b
            return "clicked " & label & " in " & (name of w as text)
          end if
        end try
      end repeat
      -- Zoom's "The installation was successful" sheet: a window with no
      -- name and one unnamed button, Done.
      if "{lone}" is "yes" and (name of w as text) is "" and (count of found) is 1 then
        set frontmost to true
        click (item 1 of found)
        return "clicked the lone button in an unnamed window"
      end if
    end repeat
  end tell
  return "none here"
end tell''')
        if "clicked" in out:
            return code, f"{process}: {out}"
    return code, "none of the buttons"


def zoom_return(times=1):
    """Presses Return in Zoom: the default button of its own dialogs, such
    as Done after the installer and Yes in the speaker test, which System
    Events can't see as buttons."""
    osa('tell application "zoom.us" to activate')
    time.sleep(0.5)
    for _ in range(times):
        osa('tell application "System Events" to keystroke return')
        time.sleep(1)
    return "return x%d" % times


MENU = '''
tell application "System Events"
  tell process "zoom.us"
    set found to {}
    repeat with m in (every menu bar item of menu bar 1)
      try
        set found to found & ((name of m as text) & ": " & ((name of every menu item of menu 1 of m) as text))
      end try
    end repeat
    set AppleScript's text item delimiters to linefeed
    return found as text
  end tell
end tell'''


def menu_click(names):
    """Clicks the first menu item named one of [names] in Zoom's menu bar."""
    quoted = ", ".join('"' + n + '"' for n in names)
    return osa(f'''
tell application "System Events"
  tell process "zoom.us"
    set frontmost to true
    repeat with m in (every menu bar item of menu bar 1)
      try
        repeat with i in (every menu item of menu 1 of m)
          if (name of i as text) is in {{{quoted}}} then
            click i
            return "clicked menu " & (name of i as text)
          end if
        end repeat
      end try
    end repeat
  end tell
  return "no such menu item"
end tell''')[1]


CLOSE_MEETING = '''
tell application "System Events"
  tell process "zoom.us"
    set frontmost to true
    set seen to {}
    repeat with w in windows
      set n to (name of w as text)
      set seen to seen & n
      if n is "Zoom Meeting" or n is "" or n contains "Meeting" then
        try
          set cb to (first button of w whose subrole is "AXCloseButton")
          perform action "AXRaise" of w
          click cb
          return "closed the window named '" & n & "'"
        end try
      end if
    end repeat
    set AppleScript's text item delimiters to ", "
    return "no meeting window among: " & (seen as text)
  end tell
end tell'''


def zoom_leave():
    click(["Done", "Yes"], lone=True)
    run(["screencapture", "-x", os.path.join(OUT, "leave-before.png")])
    with open(os.path.join(OUT, "menus.txt"), "w") as menus:
        menus.write(osa(MENU)[1].replace("missing value", " | "))
    out = menu_click(["Leave Meeting", "Leave meeting", "Leave", "End Meeting", "End meeting"])
    time.sleep(2)
    if "clicked" not in out:
        out += "; " + osa(CLOSE_MEETING)[1]
        time.sleep(2)
    run(["screencapture", "-x", os.path.join(OUT, "leave-asked.png")])
    confirmed = click(["Leave Meeting", "Leave meeting", "Leave"])[1]
    out += "; " + confirmed
    if "clicked" not in confirmed:
        # The confirmation's default button is Leave.
        zoom_return()
    time.sleep(2)
    run(["screencapture", "-x", os.path.join(OUT, "leave-after.png")])
    return out


def tcc_reset(service):
    run(["tccutil", "reset", service, APP_ID])
    service_key = "kTCCService" + service
    for db in ["/Library/Application Support/com.apple.TCC/TCC.db",
               os.path.expanduser("~/Library/Application Support/com.apple.TCC/TCC.db")]:
        if os.path.exists(db):
            run(["sudo", "sqlite3", db,
                 f"DELETE FROM access WHERE service='{service_key}' AND client='{APP_ID}';"])
    run(["sudo", "killall", "tccd"])
    return "reset " + service


MIROTALK_PORT = int(os.environ.get("MIROTALK_PORT", "47394"))
ROOM = "kapy-a2"
SIDES = {}
BROWSER_APPS = {"chrome": "Google Chrome", "edge": "Microsoft Edge",
                "firefox": "Firefox", "safari": "Safari"}


def browser(parts):
    import browser_call  # only the browser calls need Selenium
    action = parts[1]
    if action == "far":
        if "far" not in SIDES:
            SIDES["far"] = browser_call.Side(
                "far", MIROTALK_PORT, ROOM, "Far", wav=os.environ["SENTENCES"],
                binary=os.environ.get("FAR_CHROME"),
                chromedriver=os.environ.get("FAR_CHROMEDRIVER"), headless=True)
            SIDES["far"].join()
        return "far joined"
    if action == "join":
        kind = parts[2]
        side = SIDES.get("ours")
        if side is None or side.kind != kind:
            if side is not None:
                side.quit()
            side = SIDES["ours"] = browser_call.Side(
                kind, MIROTALK_PORT, ROOM, "Kapy", binary=os.environ.get("OUR_BINARY"))
        if browser_call.MAC:
            # macOS's own microphone question, should a grant not hold,
            # and Safari's for the page.
            import threading
            def allow():
                for _ in range(25):
                    out = click(["Allow", "Allow While Visiting", "OK"],
                                processes=PROMPTS + (("Safari",) if kind == "safari" else ()))[1]
                    if "clicked" in out:
                        log(f"allowed: {out}")
                    time.sleep(1)
            threading.Thread(target=allow, daemon=True).start()
        side.join()
        if browser_call.MAC:
            osa(f'tell application "{BROWSER_APPS[kind]}" to activate')
        return json.dumps({"ours": side.wait_connected(40), "far": SIDES["far"].heard()})
    if action == "heard":
        return json.dumps({name: side.heard() for name, side in SIDES.items()})
    side = SIDES.get("ours")
    if side is None:
        return "no browser of ours"
    if action == "leave":
        return "left to " + side.leave()
    if action == "close":
        return f"closed the tab, {side.close_tab()} left"
    if action == "quit":
        SIDES.pop("ours").quit()
        return "quit"
    return "no such step"


def output(name):
    devices = run(["SwitchAudioSource", "-a", "-t", "output"])[1].splitlines()
    if name == "blackhole":
        device = "BlackHole 2ch"
    else:
        device = next((d for d in devices if "BlackHole" not in d), None)
    if device is None:
        return "no output but BlackHole"
    run(["SwitchAudioSource", "-t", "output", "-s", device])
    return "output " + device


LOCK = __import__("threading").Lock()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        parts = [urllib.parse.unquote(p) for p in self.path.strip("/").split("/")]
        try:
            if parts[0] == "log":
                body = "\n".join(LOG)
            elif parts[:2] == ["zoom", "join"]:
                body = zoom_join()
            elif parts[:2] == ["zoom", "yes"]:
                body = click(["Allow", "Yes", "Join with Computer Audio",
                              "Join Audio", "Join", "Got it", "OK", "Done"],
                             lone=True)[1]
            elif parts[:2] == ["zoom", "leave"]:
                body = zoom_leave()
            elif parts[:2] == ["zoom", "quit"]:
                osa('tell application "zoom.us" to quit')
                time.sleep(5)
                run(["pkill", "-x", "zoom.us"])
                body = "quit"
            elif parts[:2] == ["zoom", "ui"]:
                body = "\n".join(osa(BUTTONS.replace('"zoom.us"', f'"{p}"'))[1]
                                  for p in PROMPTS + ("zoom.us",)) + "\n" + osa(MENU)[1]
            elif parts[0] == "say":
                subprocess.Popen(["say", "-a", "BlackHole 2ch", parts[1]])
                log(f"says: {parts[1]}")
                body = "saying"
            elif parts[:2] == ["tcc", "reset"]:
                body = tcc_reset(parts[2])
            elif parts[0] == "browser":
                with LOCK:
                    body = browser(parts)
                log(f"browser {'/'.join(parts[1:])}: {body[:600]}")
            elif parts[0] == "output":
                body = output(parts[1])
            elif parts[0] == "shot":
                run(["screencapture", "-x", os.path.join(OUT, parts[1] + ".png")])
                body = "shot"
            else:
                body = "rig up"
            self.send_response(200)
        except Exception as error:  # the test reads the failure from the log
            log(f"{self.path} failed: {error!r}")
            body = repr(error)
            self.send_response(500)
        self.end_headers()
        self.wfile.write(str(body).encode())


os.makedirs(OUT, exist_ok=True)
log(f"driver on 127.0.0.1:{PORT}")
http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
