"""The sample library the Store screenshots show: the Lisbon trip from the
site's product shots (kapynotes website/scripts/capture/seed.py), with the same
words, plus what the Store set needs on top of it: folders, a finished voice
note and a finished Kapy AI chat. Nothing in it is personal, and nothing here
calls a service: the transcript, the summary and the answer are written in as
finished content, as a transcription and an answer on this device leave them.

Keys and shapes mirror lib/data/*.dart and lib/ai/kapy_ai_store.dart.
"""

import base64
import hashlib
import json
import math
import random
import shutil
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
ANCHOR = "\ufffc"  # NoteAttachmentRef.placeholder

PER_USD = {
    "USD": 1.0, "AUD": 1.53, "BRL": 5.33, "CAD": 1.4, "CHF": 0.8, "CNY": 7.11,
    "CZK": 20.9, "DKK": 6.43, "EUR": 0.86, "GBP": 0.76, "HKD": 7.78,
    "HUF": 332.0, "INR": 88.7, "JPY": 156.4, "KRW": 1465.0, "MXN": 18.4,
    "NOK": 10.1, "NZD": 1.77, "PLN": 3.65, "SEK": 9.5, "SGD": 1.3,
    "THB": 32.4, "TRY": 42.3, "ZAR": 17.3,
}

BUDGET = """Lisbon trip budget
Flights for two: €412
Hotel: 9 nights × €128
Food: €55 × 9

Total
Total in USD"""

TRIP = """Lisbon trip
Fri 11 to Sun 20 Dec. Four nights in Alfama, then five by the sea in Cascais.
Sintra on Tuesday, the 9:10 train from Rossio.

☐ Ask Ana which Sintra palace to skip
☑ Renew passport before the trip
☐ Book the Sintra train tickets

Budget
Flights: €412
Hotel: 9 nights × €128
Total"""

LIBRARY = [
    ("budget", BUDGET),
    ("trip", TRIP),
    ("arjun", "Call with Arjun\nPricing page by Friday. He wants the annual plan "
              "shown first, and the invoice split across two months so the "
              "first one is smaller.\n☐ Send the deck"),
    ("quote", "Quote for the deck\nMonthly: 40 seats × $12\n☐ Book the room"),
    ("reading", "Reading list\nThe Overstory, Piranesi, Journey to Portugal"),
    ("keys", "Spare keys\nNadia has the spare set"),
    ("pricing", "Pricing ideas\n1,799 INR a seat"),
    ("renewal", "Renewal notes\nFor the call with Acme on Friday.\n"
                "☐ Renew the domain\n☐ Renew the van insurance"),
    ("pages", "Morning pages\nThree things: the deck, the renewal, the gym"),
]

PINNED = ["budget", "reading"]

# Minutes before the shot each note was last written: the voice note first,
# then LIBRARY's order.
AGES = [7, 64, 131, 60 * 24 + 40, 60 * 25 + 10, 60 * 48 + 5, 60 * 73, 60 * 97, 60 * 121, 60 * 146]

# Folders for the folders shot, and which notes are filed in each.
FOLDERS = [
    ("travel", "Lisbon trip", ["budget", "trip", "voice"]),
    ("work", "Work", ["arjun", "quote", "pricing", "renewal"]),
    ("home", "Home", ["keys", "reading", "pages"]),
]

VOICE_SEGMENTS = [
    (0, 4400, "Okay, quick notes from the call with Ana about the Sintra day."),
    (6200, 9600, "She says do Pena Palace first thing, before the tour buses get there."),
    (11400, 13600, "And skip Monserrate if we're short on time."),
    (15400, 20300, "The train from Rossio takes about forty minutes, so the nine ten "
                   "gets us in before ten."),
    (22100, 26600, "Lunch in the old town, then Quinta da Regaleira in the afternoon, "
                   "and back in Lisbon by six."),
    (28400, 31000, "Oh, and book the train tickets tonight. They sell out at weekends."),
]
# The recording is titled as its note is, so the two read as one.
VOICE_SUMMARY = ("Call with Ana about Sintra", [
    "Pena Palace first, before the tour buses",
    "Skip Monserrate if short on time",
    "9:10 train from Rossio, about 40 minutes",
    "Book the train tickets tonight",
])

# The question and answer of the site's Kapy AI clip.
AI_QUESTION = "What’s still open here?"
AI_ANSWER = """Two things are still open in **Lisbon trip**:

- Ask Ana which Sintra palace to skip
- Book the Sintra train tickets

The passport is done, and flights and the hotel come to 1,564.00 EUR."""


def note_id(key):
    return str(uuid.uuid5(uuid.NAMESPACE_URL, "kapynotes-capture/" + key))


def ms(at):
    return int(at.timestamp() * 1000)


def voice_note(data_dir, now):
    """A finished voice note: a quiet 31 s recording (voice.m4a, made once
    with ffmpeg from brown noise; nothing plays it) in the blob store, its
    waveform peaks, its transcript and its summary (NoteVoiceRef.toJson)."""
    audio = (HERE / "voice.m4a").read_bytes()
    digest = hashlib.sha256(audio).hexdigest()
    blobs = Path(data_dir) / "images" / digest[:2]
    blobs.mkdir(parents=True, exist_ok=True)
    shutil.copy(HERE / "voice.m4a", blobs / f"{digest}.m4a")
    rng = random.Random(31)
    peaks = bytes(int(40 + 180 * abs(math.sin(i / 3.1)) * rng.uniform(0.45, 1.0)) for i in range(100))
    at = ms(now)
    body = "Call with Ana about Sintra\n" + ANCHOR
    ref = {
        "kind": "voice", "offset": body.index(ANCHOR), "hash": digest,
        "key": base64.b64encode(hashlib.sha256(b"store-shots-voice").digest()).decode(),
        "mime": "audio/mp4", "bytes": len(audio), "durationMs": 31000,
        "peaks": base64.b64encode(peaks).decode(),
        "transcript": {"lang": "en", "engine": "sherpa/parakeet-tdt-0.6b-v3", "at": at,
                       "segments": [{"s": s, "e": e, "t": t} for s, e, t in VOICE_SEGMENTS]},
        "summary": {"engine": "gemma-4-e2b-it", "at": at, "title": VOICE_SUMMARY[0],
                    "points": VOICE_SUMMARY[1]},
    }
    return ("voice", body, {"attachments": [ref]})


def folders(now):
    at = ms(now - timedelta(days=2))
    books = {"folders": [], "notes": []}
    for key, name, notes in FOLDERS:
        fid = note_id("folder/" + key)
        books["folders"].append({"key": fid, "updatedAt": at, "payload": {
            "id": fid, "kind": "folder", "name": {"v": name, "at": at},
            "parent": {"v": None, "at": at}, "deleted": {"v": False, "at": at},
            "createdAt": at}})
        for note in notes:
            nid = note_id(note)
            books["notes"].append({"key": nid, "updatedAt": at, "payload": {
                "kind": "noteFolder", "noteId": nid, "folder": {"v": fid, "at": at}}})
    return books


def chat(now, model):
    """A finished Kapy AI chat: the site clip's question about the Lisbon
    trip and its answer, which read that note."""
    asked = now - timedelta(minutes=1)
    answered = asked + timedelta(seconds=4)
    return {
        "chats": [{
            "id": note_id("chat/still-open"),
            "title": "What’s still open in Lisbon trip",
            "createdAt": ms(asked), "updatedAt": ms(answered),
            "titleAt": ms(answered), "modelAt": ms(asked), "model": model,
            "messages": [
                {"id": note_id("chat/q"), "role": "user", "text": AI_QUESTION, "at": ms(asked)},
                {"id": note_id("chat/a"), "role": "assistant", "text": AI_ANSWER, "at": ms(answered),
                 "read": [{"noteId": note_id("trip"), "title": "Lisbon trip",
                           "edited": ms(now - timedelta(minutes=60))}],
                 "model": model},
            ],
        }],
        "deleted": {},
    }


def store(data_dir, theme, open_note="trip", keys=None, now=None, window=(1280, 720)):
    """The whole kapy-notes.json for one shot, with the voice note added."""
    now = now or datetime.now()
    rows = [voice_note(data_dir, now)] + [(k, b, {}) for k, b in LIBRARY]
    # Today holds the trip, its budget and the call with Ana; the rest were
    # written on the days before, as a library in use is.
    timed = [(now - timedelta(minutes=age), row) for age, row in zip(AGES, rows)]
    notes = []
    for at, (key, body, fields) in timed:
        notes.append({"id": note_id(key), "body": body, "createdAt": ms(at),
                      "updatedAt": ms(at), **fields})
    selected = note_id(open_note)
    return {
        "notes.v2": {"notes": notes, "tombstones": []},
        "pinnedNoteIds.v1": [note_id(k) for k in PINNED],
        "folders.v1": folders(now),
        "kapyAi.chats.v1": chat(now, {"kind": "cloud", "id": "cloud", "label": "Kapy AI Cloud"}),
        "selectedNote.v1": selected,
        "recentlyOpenedNotes.v1": [selected],
        "caret.v1": {},
        "onboarding.v1": 1,
        "loginItemDefaulted.v1": True,
        "keepRunningInBackground.v1": False,
        "howTasksWorks.v1": True,
        "taskDetailsHint.v1": True,
        "appearance.v1": theme,
        "windowWidth.v1": float(window[0]),
        "windowHeight.v1": float(window[1]),
        "windowX.v1": 0.0,
        "windowY.v1": 0.0,
        "rates.v1": {"base": "USD", "date": f"{now.day} {now:%b %Y}",
                     "fetchedAt": int(time.time() * 1000), "rates": PER_USD,
                     "provider": "frankfurter"},
        "updates.v1": {"available": None, "checkedAt": now.isoformat()},
        **(keys or {}),
    }


def write(path, data):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")
