"""Browser calls for the real-calls rig (KAPY-292, KAP-1009, part A2).

MiroTalk P2P on localhost is the room. The far side is a Chrome for Testing
with a fake microphone that plays the set sentences and no sound of its own;
our side is a real browser (Chrome, Edge, Firefox or Safari) whose microphone
is the Mac's own input, BlackHole on GitHub's Mac. Driven with Selenium.

Runs on Linux too, for trying the page steps on capy-dock: there our side
is the far side's Chromium with a fake microphone as well.
"""

import os
import shutil
import sys
import tempfile
import time

from selenium import webdriver
from selenium.webdriver.common.by import By

MAC = sys.platform == "darwin"


def room_url(port, room, name):
    return (f"http://localhost:{port}/join?room={room}&name={name}"
            "&audio=1&video=0&screen=0&notify=0&chat=0")


def _chromium(options, binary=None, driver=None, args=()):
    profile = tempfile.mkdtemp(prefix="kapy-a2-")
    options.add_argument(f"--user-data-dir={profile}")
    for arg in ("--no-first-run", "--no-default-browser-check",
                "--autoplay-policy=no-user-gesture-required",
                "--use-fake-ui-for-media-stream", *args):
        options.add_argument(arg)
    if binary:
        options.binary_location = binary
    return options, profile


class Side:
    """One browser in the room."""

    def __init__(self, kind, port, room, name, *, wav=None, binary=None,
                 chromedriver=None, headless=False):
        self.kind = kind
        self.profile = None
        if kind in ("chrome", "far", "edge"):
            fake = []
            if kind == "far" or not MAC:
                fake = ["--use-fake-device-for-media-stream"]
                if wav:
                    fake.append(f"--use-file-for-fake-audio-capture={wav}")
            if kind == "far":
                fake.append("--mute-audio")
            if headless:
                fake.append("--headless=new")
            if not MAC:
                fake += ["--no-sandbox", "--disable-dev-shm-usage"]
            if kind == "edge":
                options, self.profile = _chromium(webdriver.EdgeOptions(), binary, args=fake)
                self.driver = webdriver.Edge(options=options)
            else:
                options, self.profile = _chromium(webdriver.ChromeOptions(), binary, args=fake)
                service = webdriver.ChromeService(executable_path=chromedriver) if chromedriver else None
                self.driver = webdriver.Chrome(options=options, service=service)
        elif kind == "firefox":
            options = webdriver.FirefoxOptions()
            for key, value in {
                "media.navigator.permission.disabled": True,
                "media.autoplay.default": 0,
                "media.autoplay.blocking_policy": 0,
                "media.navigator.streams.fake": not MAC,
            }.items():
                options.set_preference(key, value)
            if binary:
                options.binary_location = binary
            self.driver = webdriver.Firefox(options=options)
        elif kind == "safari":
            self.driver = webdriver.Safari()
        else:
            raise ValueError(kind)
        self.driver.set_page_load_timeout(60)
        self.call_tab = None
        self.url = room_url(port, room, name)

    def join(self):
        self.driver.get(self.url)
        self.call_tab = self.driver.current_window_handle

    def js(self, script, *args):
        return self.driver.execute_script(script, *args)

    def heard(self):
        """What this side has received and sent on the call, from WebRTC's
        own counters: peers, audio bytes in and out, and the energy heard."""
        return self.driver.execute_async_script("""
const done = arguments[arguments.length - 1];
(async () => {
  const pcs = typeof peerConnections === 'object' ? Object.values(peerConnections) : [];
  const out = {peers: pcs.length, inBytes: 0, outBytes: 0, energy: 0, states: []};
  for (const pc of pcs) {
    out.states.push(pc.connectionState);
    const stats = await pc.getStats();
    stats.forEach((s) => {
      if (s.kind !== 'audio') return;
      if (s.type === 'inbound-rtp') { out.inBytes += s.bytesReceived || 0; out.energy += s.totalAudioEnergy || 0; }
      if (s.type === 'outbound-rtp') out.outBytes += s.bytesSent || 0;
    });
  }
  const mine = typeof localAudioMediaStream !== 'undefined' && localAudioMediaStream
    ? localAudioMediaStream.getAudioTracks().map((t) => t.label + ':' + t.readyState) : [];
  out.microphone = mine;
  return out;
})().then(done, (e) => done({error: String(e)}));
""")

    def wait_connected(self, timeout=60):
        end = time.time() + timeout
        last = None
        while time.time() < end:
            try:
                last = self.heard()
            except Exception as error:  # the page is still loading
                last = {"error": str(error)[:200]}
            if "connected" in (last or {}).get("states", []):
                return last
            time.sleep(1)
        return last

    def leave(self):
        """Leaves as a person would: the room's own Leave button."""
        button = self.driver.find_element(By.ID, "leaveRoomBtn")
        self.js("arguments[0].click()", button)
        time.sleep(2)
        return self.driver.current_url

    def close_tab(self):
        """Closes the call's tab and leaves the browser open on another."""
        self.driver.switch_to.new_window("tab")
        other = self.driver.current_window_handle
        self.driver.switch_to.window(self.call_tab)
        self.driver.close()
        self.driver.switch_to.window(other)
        self.driver.get("about:blank")
        return len(self.driver.window_handles)

    def shot(self, path):
        try:
            self.driver.save_screenshot(path)
        except Exception as error:
            return str(error)[:200]
        return path

    def quit(self):
        try:
            self.driver.quit()
        finally:
            if self.profile:
                shutil.rmtree(self.profile, ignore_errors=True)
