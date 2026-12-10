#!/usr/bin/env python3
"""Builds the KAPY-135 import fixtures. Every file is synthetic, modelled on each app's documented export."""
import base64, csv, hashlib, io, json, os, struct, sys, zipfile, zlib

out = sys.argv[1]
def w(path, data, mode="w"):
    p = os.path.join(out, path); os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, mode + ("b" if isinstance(data, bytes) else ""), **({} if isinstance(data, bytes) else {"encoding": "utf-8", "newline": ""})) as f: f.write(data)

def png(r, g, b, size=4):
    raw = b"".join(b"\x00" + bytes([r, g, b]) * size for _ in range(size))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")

PNG_A, PNG_B = png(200, 120, 40), png(40, 120, 200)
PDF = b"%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[]/Count 0>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n"

# ---------- Evernote: one .enex per notebook ----------
def res(data, mime, name):
    return (f'<resource><data encoding="base64">{base64.b64encode(data).decode()}</data><mime>{mime}</mime>'
            f'<width>4</width><height>4</height><resource-attributes><file-name>{name}</file-name></resource-attributes></resource>')
md5 = lambda b: hashlib.md5(b).hexdigest()
head = '<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE en-export SYSTEM "http://xml.evernote.com/pub/evernote-export4.dtd">\n<en-export export-date="20261201T090000Z" application="Evernote" version="10.105.4">\n'
travel = head + f"""<note><title>Lisbon trip</title><created>20240312T081500Z</created><updated>20240420T193000Z</updated><tag>travel</tag><tag>2024</tag>
<note-attributes><source-url>https://example.com/lisbon</source-url></note-attributes>
<content><![CDATA[<?xml version="1.0" encoding="UTF-8" standalone="no"?><!DOCTYPE en-note SYSTEM "http://xml.evernote.com/pub/enml2.dtd"><en-note><h1>Lisbon trip</h1><div>Flights are <b>booked</b>, hotel <i>pending</i>.</div><ul><li>Pastéis de nata</li><li>Tram 28</li></ul><div><en-todo checked="true"/>Passport</div><div><en-todo checked="false"/>Adapter</div><ul style="--en-todo:true;"><li style="--en-checked:true;"><div>Book museum</div></li><li style="--en-checked:false;"><div>Pack sunscreen</div></li></ul><div>Map: <en-media hash="{md5(PNG_A)}" type="image/png"/></div><div><en-media hash="{md5(PDF)}" type="application/pdf"/></div><table><tr><td>Day 1</td><td>Alfama</td></tr><tr><td>Day 2</td><td>Belém</td></tr></table><div><a href="https://example.com/tickets">Tickets</a></div></en-note>]]></content>
{res(PNG_A, "image/png", "map.png")}{res(PDF, "application/pdf", "itinerary.pdf")}
<task><title>Renew passport</title><created>20240312T081600Z</created><updated>20240312T081600Z</updated><taskStatus>open</taskStatus><inNote>true</inNote><taskFlag>true</taskFlag><sortWeight>A</sortWeight><noteLevelID>a1</noteLevelID><taskGroupNoteLevelID>g1</taskGroupNoteLevelID><dueDate>20261215T090000Z</dueDate><dueDateUIOption>date_only</dueDateUIOption><timeZone>Europe/Lisbon</timeZone><statusUpdated>20240312T081600Z</statusUpdated></task>
</note>
<note><title>Safe codes</title><created>20230101T100000Z</created><updated>20230101T100000Z</updated><content><![CDATA[<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE en-note SYSTEM "http://xml.evernote.com/pub/enml2.dtd"><en-note><en-crypt hint="usual" cipher="AES" length="128">RU5DMIoT...</en-crypt></en-note>]]></content></note>
<note><title></title><created>20230202T100000Z</created><updated>20230202T100000Z</updated><content><![CDATA[<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE en-note SYSTEM "http://xml.evernote.com/pub/enml2.dtd"><en-note><div><br/></div></en-note>]]></content></note>
</en-export>
"""
w("evernote/Travel.enex", travel)
w("evernote/Recipes.enex", head + """<note><title>Dal tadka</title><created>20220905T120000Z</created><updated>20250101T080000Z</updated><tag>food</tag><tag>Indian food</tag>
<content><![CDATA[<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE en-note SYSTEM "http://xml.evernote.com/pub/enml2.dtd"><en-note><div><b>Serves 4</b></div><ol><li>Rinse 1 cup toor dal</li><li>Pressure cook 3 whistles</li></ol><div>Cost: 120 + 45</div></en-note>]]></content></note>
</en-export>
""")
w("evernote/broken.enex", head + "<note><title>Cut off")

# ---------- Google Keep: Takeout zip ----------
def keep(title, created_s, edited_s, **kw):
    d = {"color": "DEFAULT", "isTrashed": False, "isPinned": False, "isArchived": False, "title": title,
         "userEditedTimestampUsec": edited_s * 1_000_000, "createdTimestampUsec": created_s * 1_000_000}
    d.update(kw); return json.dumps(d, ensure_ascii=False, indent=1)
kz = io.BytesIO()
with zipfile.ZipFile(kz, "w") as z:
    z.writestr("Takeout/archive_browser.html", "<html></html>")
    z.writestr("Takeout/Keep/Labels.txt", "Home\nWork\n")
    z.writestr("Takeout/Keep/Wifi password.json", keep("Wifi password", 1600000000, 1700000000, isPinned=True, color="YELLOW",
        textContent="Network: kapy-home\nPassword is on the router", textContentHtml="<p dir=\"ltr\"><span>Network: <b>kapy-home</b></span></p><p dir=\"ltr\"><span>Password is on the router</span></p>",
        labels=[{"name": "Home"}]))
    z.writestr("Takeout/Keep/Wifi password.html", "<html><body>Wifi password</body></html>")
    z.writestr("Takeout/Keep/Groceries.json", keep("Groceries", 1650000000, 1710000000,
        listContent=[{"text": "Milk", "isChecked": False}, {"text": "Eggs", "isChecked": True}, {"text": "Bread", "isChecked": False}],
        labels=[{"name": "Home"}], attachments=[{"filePath": "1a2b3c.png", "mimetype": "image/png"}]))
    z.writestr("Takeout/Keep/1a2b3c.png", PNG_B)
    z.writestr("Takeout/Keep/2024-01-05T10_00_00.000+05_30.json", keep("", 1704429000, 1704429000, isArchived=True,
        textContent="Call the plumber about the kitchen tap", annotations=[{"description": "", "source": "WEBLINK", "title": "Plumbers near me", "url": "https://example.com/plumbers"}],
        labels=[{"name": "Work"}]))
    z.writestr("Takeout/Keep/Old idea.json", keep("Old idea", 1500000000, 1500000000, isTrashed=True, textContent="Gone"))
    z.writestr("Takeout/Keep/Blank.json", keep("", 1500000000, 1500000000, textContent=""))
    z.writestr("Takeout/Keep/Voice memo.json", keep("Voice memo", 1690000000, 1690000000, textContent="Idea for the garden",
        attachments=[{"filePath": "memo.3gp", "mimetype": "audio/3gpp"}]))
    z.writestr("Takeout/Keep/memo.3gp", b"\x00\x00\x00\x18ftyp3gp4")
w("keep/takeout-keep.zip", kz.getvalue())

# ---------- Todoist: backup zip of project CSVs, plus one project CSV ----------
COLS = ["TYPE","CONTENT","DESCRIPTION","PRIORITY","INDENT","AUTHOR","RESPONSIBLE","DATE","DATE_LANG","TIMEZONE","DURATION","DURATION_UNIT","DEADLINE","DEADLINE_LANG"]
def tcsv(rows):
    s = io.StringIO(); cw = csv.writer(s, lineterminator="\r\n"); cw.writerow(COLS)
    for r in rows: cw.writerow([r.get(c, "") for c in COLS])
    return "\ufeff" + s.getvalue()
home = tcsv([
    {"TYPE": "meta", "CONTENT": "view_style=list"},
    {"TYPE": "task", "CONTENT": "Pay electricity bill @bills", "PRIORITY": "1", "INDENT": "1", "AUTHOR": "Asha (100)", "DATE": "2026-12-10", "DATE_LANG": "en", "TIMEZONE": "Asia/Kolkata"},
    {"TYPE": "note", "CONTENT": "Account no. is on the last bill [[file https://files.todoist.com/abc/bill.pdf]]", "AUTHOR": "Asha (100)"},
    {"TYPE": "task", "CONTENT": "Water plants", "PRIORITY": "4", "INDENT": "1", "DATE": "every sat", "DATE_LANG": "en", "TIMEZONE": "Asia/Kolkata"},
    {"TYPE": "section", "CONTENT": "Repairs"},
    {"TYPE": "task", "CONTENT": "Fix the tap", "DESCRIPTION": "Kitchen, left side", "PRIORITY": "2", "INDENT": "1", "DATE": "2026-12-06 18:30", "DATE_LANG": "en", "TIMEZONE": "Asia/Kolkata", "DURATION": "30", "DURATION_UNIT": "minute"},
    {"TYPE": "task", "CONTENT": "Buy washer", "PRIORITY": "4", "INDENT": "2"},
    {"TYPE": "task", "CONTENT": "Paint the gate", "PRIORITY": "3", "INDENT": "1", "DEADLINE": "2027-01-31", "DEADLINE_LANG": "en"},
])
work = tcsv([{"TYPE": "task", "CONTENT": "Send the Q4 report", "PRIORITY": "1", "INDENT": "1", "DATE": "Dec 12", "DATE_LANG": "en"}])
tz = io.BytesIO()
with zipfile.ZipFile(tz, "w") as z:
    z.writestr("Home [2203306141].csv", home)
    z.writestr("Work [2203306142].csv", work)
    z.writestr("Inbox [2203306140].csv", tcsv([]))
w("todoist/Todoist backup 2026-12-01.zip", tz.getvalue())
w("todoist/Home.csv", home)

# ---------- TickTick: backup CSV ----------
TT = ["Folder Name","List Name","Title","Kind","Tags","Content","Is Check list","Start Date","Due Date","Reminder","Repeat","Priority","Status","Created Time","Completed Time","Order","Timezone","Is All Day","Is Floating","Column Name","Column Order","View Mode","taskId","parentId"]
s = io.StringIO()
s.write('"Date: 2026-12-01+0000"\n"Version: 7.1"\n"Status: \n0 Normal\n1 Completed\n2 Archived"\n')
cw = csv.writer(s, quoting=csv.QUOTE_ALL, lineterminator="\n"); cw.writerow(TT)
def tt(**k): cw.writerow([k.get(c, "") for c in TT])
tt(**{"Folder Name": "Personal", "List Name": "Errands", "Title": "Pick up dry cleaning", "Kind": "TEXT", "Tags": "town", "Is Check list": "N", "Due Date": "2026-12-05T00:00:00+0000", "Priority": "3", "Status": "0", "Created Time": "2026-11-20T10:00:00+0000", "Order": "-1099511627776", "Timezone": "Asia/Kolkata", "Is All Day": "true", "taskId": "1", "parentId": ""})
tt(**{"Folder Name": "Personal", "List Name": "Errands", "Title": "Bring receipt", "Kind": "TEXT", "Is Check list": "N", "Status": "0", "Created Time": "2026-11-20T10:01:00+0000", "taskId": "2", "parentId": "1"})
tt(**{"Folder Name": "Personal", "List Name": "Errands", "Title": "Packing list", "Kind": "CHECKLIST", "Tags": "travel,town", "Content": "▪Charger\n▫Toothbrush\n▫Book", "Is Check list": "Y", "Due Date": "2026-12-20T03:30:00+0000", "Status": "0", "Created Time": "2026-11-21T09:00:00+0000", "Timezone": "Asia/Kolkata", "Is All Day": "false", "taskId": "3"})
tt(**{"Folder Name": "", "List Name": "Inbox", "Title": "Renew gym", "Kind": "TEXT", "Is Check list": "N", "Status": "2", "Created Time": "2026-10-01T09:00:00+0000", "Completed Time": "2026-10-02T09:00:00+0000", "taskId": "4"})
tt(**{"Folder Name": "", "List Name": "Ideas", "Title": "Garden layout", "Kind": "NOTE", "Content": "Beds along the **south** wall\nCompost by the gate", "Is Check list": "N", "Status": "0", "Created Time": "2026-09-01T09:00:00+0000", "taskId": "5"})
w("ticktick/TickTick-backup-2026-12-01.csv", s.getvalue())

# ---------- Markdown folder (Obsidian / Bear / Notion / Simplenote / Joplin style) ----------
w("markdown/Vault/Projects/Kapy launch.md", "---\ntags: [launch, work]\ncreated: 2025-06-01T09:00:00Z\nupdated: 2025-06-03T18:00:00Z\n---\n# Kapy launch\n\nShip **1.0** by *Friday*.\n\n- [x] Write changelog\n- [ ] Record demo\n\n![[cover.png]]\n\nSee [[Meeting notes]] and #urgent.\n")
w("markdown/Vault/Projects/cover.png", PNG_A)
w("markdown/Vault/Meeting notes.md", "## Meeting notes\n\n1. Budget\n2. Hiring\n\n![diagram](attachments/diagram%20one.png)\n")
w("markdown/Vault/attachments/diagram one.png", PNG_B)
w("markdown/Vault/plain.txt", "Just a text file\nsecond line\n")
w("markdown/Vault/.obsidian/workspace.json", "{}")
w("markdown/Vault/empty.md", "\n\n")
w("markdown/Notion Export/Roadmap 3f2a9c0d1e2b4a5c8d7e6f5a4b3c2d1e.md", "# Roadmap\n\nStatus: In progress\n\n| Item | Owner |\n| --- | --- |\n| Import | Kapy |\n")

# ---------- Apple Notes: the Mac/iPhone Markdown export of one note ----------
w("apple-notes/Shopping.md", "# Shopping\n\n- [ ] Oat milk\n- [x] Coffee\n\n**Remember** the bags\n")

# ---------- Apple Notes over Apple Events, and Reminders over EventKit, as the platform channel hands them to Dart ----------
w("apple-notes/apple-events.json", json.dumps({"folders": [
    {"id": "x-coredata://F/ICFolder/p1", "name": "Notes", "parent": None},
    {"id": "x-coredata://F/ICFolder/p2", "name": "Recipes", "parent": "x-coredata://F/ICFolder/p1"},
    {"id": "x-coredata://F/ICFolder/p9", "name": "Recently Deleted", "parent": None, "trash": True}],
  "notes": [
    {"id": "x-coredata://F/ICNote/p10", "folder": "x-coredata://F/ICFolder/p2", "name": "Chai", "locked": False,
     "created": "2025-02-01T07:00:00Z", "modified": "2025-11-02T07:00:00Z",
     "body": "<div><h1>Chai</h1></div><div>Boil <b>water</b> with ginger</div><ul><li>Tea</li><li>Milk</li></ul><div><img src=\"data:image/png;base64," + base64.b64encode(PNG_B).decode() + "\"></div><div>#recipes</div>",
     "attachments": [{"name": "Chai.png", "kind": "image"}, {"name": "Menu.pdf", "kind": "file"}]},
    {"id": "x-coredata://F/ICNote/p11", "folder": "x-coredata://F/ICFolder/p1", "name": "Bank", "locked": True,
     "created": "2024-01-01T07:00:00Z", "modified": "2024-01-01T07:00:00Z", "body": None, "attachments": []},
    {"id": "x-coredata://F/ICNote/p12", "folder": "x-coredata://F/ICFolder/p9", "name": "Deleted thing", "locked": False,
     "created": "2024-01-01T07:00:00Z", "modified": "2024-01-01T07:00:00Z", "body": "<div>gone</div>", "attachments": []}]}, indent=1))
w("reminders/eventkit.json", json.dumps({"lists": [{"id": "L1", "title": "Groceries"}, {"id": "L2", "title": "Family"}],
  "reminders": [
    {"id": "R1", "list": "L1", "title": "Bananas", "notes": None, "completed": False, "due": None, "priority": 0, "created": "2026-11-28T08:00:00Z", "modified": "2026-11-28T08:00:00Z", "url": None},
    {"id": "R2", "list": "L1", "title": "Rice", "notes": "the 5 kg bag", "completed": True, "completionDate": "2026-11-29T08:00:00Z", "due": None, "priority": 0, "created": "2026-11-28T08:01:00Z", "modified": "2026-11-29T08:00:00Z", "url": None},
    {"id": "R3", "list": "L2", "title": "Call Mum", "notes": None, "completed": False, "due": {"year": 2026, "month": 12, "day": 7, "hour": 18, "minute": 0, "timeZone": "Asia/Kolkata"}, "priority": 1, "recurrence": "weekly", "created": "2026-11-01T08:00:00Z", "modified": "2026-11-01T08:00:00Z", "url": None},
    {"id": "R4", "list": "L2", "title": "Book flights", "notes": None, "completed": False, "due": {"year": 2026, "month": 12, "day": 15}, "priority": 5, "created": "2026-11-02T08:00:00Z", "modified": "2026-11-02T08:00:00Z", "url": "https://example.com/flights"},
    {"id": "R5", "list": "L2", "title": "", "notes": None, "completed": False, "due": None, "priority": 0, "created": "2026-11-02T08:00:00Z", "modified": "2026-11-02T08:00:00Z", "url": None}]}, indent=1))
print("ok")
