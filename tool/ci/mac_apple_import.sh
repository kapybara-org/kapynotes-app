#!/bin/bash
# Notes and Reminders for integration_test/apple_import_test.dart on a macOS
# runner: lets the app read both, then fills them with the test library the
# test expects. GitHub's images run with SIP off, which is what lets this
# write the grants into TCC's databases, as mac_microphone.sh does. It adds
# to Notes and Reminders, so like mac_tests.sh it refuses to run anywhere but
# CI.
#
#   bash tool/ci/mac_apple_import.sh
#
# Notes ("On My Mac", as a Mac with no iCloud account keeps it):
# - Recipes / Chai: a heading, bold words, a list, a picture and "#recipes";
# - Notes / Shopping list;
# - Gone already, deleted, so it sits in Recently Deleted.
# Reminders:
# - Groceries: Bananas; Rice, done, with "the 5 kg bag" as its notes;
# - Family: Call Mum in four days at 6 pm; Book flights on a day ten days on.
set -Eeuo pipefail

if [[ ${CI:-} != true ]]; then
  echo 'mac_apple_import.sh is for CI runners: it adds to Notes and Reminders.' >&2
  exit 2
fi

now=$(date +%s)
# What macOS writes when a person allows an Apple Event: the target app's
# code requirement, compiled, as hex.
identity() {
  local app=$1 out
  out=$(mktemp)
  codesign -d -r- "$app" 2>/dev/null | sed -n 's/^designated => //p' |
    csreq -r- -b "$out"
  xxd -p "$out" | tr -d '\n'
  rm -f "$out"
}
notes_identity=$(identity /System/Applications/Notes.app) || notes_identity=
reminders_identity=$(identity /System/Applications/Reminders.app) || reminders_identity=

grant() {
  local code=NULL
  [[ -n ${6:-} ]] && code="X'$6'"
  echo "INSERT OR REPLACE INTO access
    (service, client, client_type, auth_value, auth_reason, auth_version,
     indirect_object_identifier_type, indirect_object_identifier,
     indirect_object_code_identity, flags, last_modified)
    VALUES ('$1', '$2', $3, 2, 3, 1, $4, '$5', $code, 0, $now);"
}

# The app reads Reminders and controls Notes. This script's osascript, run
# from bash under the runner's agents, controls Notes and Reminders to fill
# them, and Reminders lets it.
grants=$(grant kTCCServiceReminders com.kapybara.kapynotes 0 NULL UNUSED)
for client in com.kapybara.kapynotes /bin/bash /usr/bin/osascript \
  /opt/hca/hosted-compute-agent /usr/local/opt/runner/provisioner/provisioner; do
  type=1
  [[ $client == /* ]] || type=0
  grants+=$(grant kTCCServiceAppleEvents "$client" "$type" 0 com.apple.Notes "$notes_identity")
  grants+=$(grant kTCCServiceAppleEvents "$client" "$type" 0 com.apple.reminders "$reminders_identity")
  if ((type == 1)); then
    grants+=$(grant kTCCServiceReminders "$client" 1 NULL UNUSED)
  fi
done

# The user's database exists only once something has asked it a question,
# which on a fresh runner nothing may have. Asking tccd to forget the app
# makes it open one; failing that, it starts as a copy of the system's, which
# shares its schema, with none of the system's grants.
user_db="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
system_db='/Library/Application Support/com.apple.TCC/TCC.db'
if [[ ! -f $user_db ]]; then
  tccutil reset All com.kapybara.kapynotes >/dev/null 2>&1 || true
  sleep 2
fi
if [[ ! -f $user_db ]]; then
  echo "No TCC database for $USER; starting one from the system's"
  mkdir -p "$(dirname "$user_db")"
  sudo cp "$system_db" "$user_db"
  sudo chown "$USER" "$user_db"
  sqlite3 "$user_db" 'DELETE FROM access;'
fi
sqlite3 "$user_db" "$grants"
# The runner image keeps its own Apple Events grants in the system database,
# and that is where tccd honours them.
sudo sqlite3 "$system_db" "$grants"
# tccd reads the grants afresh once it starts again.
launchctl kickstart -k "gui/$(id -u)/com.apple.tccd" || true
sleep 2

# macOS has no timeout(1); an AppleScript that waits on a question nobody
# answers ends here instead of at the job's limit.
within() {
  perl -e 'alarm shift; exec @ARGV' "$@"
}

picture='iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAEElEQVR4nGPQqDgBRwzEcQA/UhaB575xBAAAAABJRU5ErkJggg=='
# Says what TCC decided, and for whom, when a fill fails: an Apple Event
# that waits on a question nobody can answer times out rather than failing.
explain() {
  echo "::group::TCC grants and decisions"
  cat "$allow_log" 2>/dev/null || true
  sqlite3 "$user_db" "SELECT service, client, auth_value, indirect_object_identifier, length(indirect_object_code_identity) FROM access WHERE service IN ('kTCCServiceAppleEvents','kTCCServiceReminders');"
  sudo sqlite3 "$system_db" "SELECT 'system', service, client, auth_value, indirect_object_identifier FROM access WHERE service = 'kTCCServiceAppleEvents';"
  ls -l "$user_db"
  launchctl print "gui/$(id -u)/com.apple.tccd" 2>&1 | grep -E 'state|pid' | head -3
  log show --last 5m --style compact --predicate 'process == "tccd"' 2>/dev/null |
    grep -E 'AppleEvents|indirect object|com.apple.Notes|osascript' | tail -60
  echo "::endgroup::"
}
trap 'explain' ERR

# On this runner the user's tccd asks rather than reading the grants above,
# and nobody is there to answer. The runner's agent may use Accessibility,
# so a small helper presses Allow on each question for the rest of the job.
allow_log="${RUNNER_TEMP:-/tmp}/allow-prompts.log"
allow_bin="${RUNNER_TEMP:-/tmp}/allow-prompts"
cat >"$allow_bin.swift" <<'SWIFT'
import AppKit
import ApplicationServices

setbuf(stdout, nil)

func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
  var out: CFTypeRef?
  AXUIElementCopyAttributeValue(element, name as CFString, &out)
  return out
}

func press(in element: AXUIElement, depth: Int = 0) -> Bool {
  guard depth < 10 else { return false }
  for child in value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
    if value(child, kAXRoleAttribute) as? String == kAXButtonRole,
      let title = value(child, kAXTitleAttribute) as? String,
      title == "OK" || title.hasPrefix("Allow")
    {
      AXUIElementPerformAction(child, kAXPressAction as CFString)
      print("\(Date()) pressed \(title)")
      return true
    }
    if press(in: child, depth: depth + 1) { return true }
  }
  return false
}

print("Accessibility trusted: \(AXIsProcessTrusted())")
let end = Date().addingTimeInterval(1800)
while Date() < end {
  for app in NSRunningApplication.runningApplications(
    withBundleIdentifier: "com.apple.UserNotificationCenter")
  {
    _ = press(in: AXUIElementCreateApplication(app.processIdentifier))
  }
  Thread.sleep(forTimeInterval: 1)
}
SWIFT
xcrun swiftc -O -o "$allow_bin" "$allow_bin.swift"
"$allow_bin" >"$allow_log" 2>&1 &
disown

# Notes opens in the background first, so its first launch is over before
# it's asked anything.
open -g -j -b com.apple.Notes
open -g -j -b com.apple.reminders
sleep 10

within 180 osascript <<EOF
tell application id "com.apple.Notes"
  set theAccount to first account
  set recipes to make new folder at theAccount with properties {name:"Recipes"}
  make new note at recipes with properties {body:"<div><h1>Chai</h1></div><div>Boil <b>water</b> with ginger</div><ul><li>Tea</li><li>Milk</li></ul><div><img src=\"data:image/png;base64,$picture\"></div><div>#recipes</div>"}
  make new note at folder "Notes" of theAccount with properties {body:"<div><h1>Shopping list</h1></div><div>Oats, lemons, coffee</div>"}
  set gone to make new note at folder "Notes" of theAccount with properties {body:"<div>Gone already</div>"}
  delete gone
  return (name of every folder of theAccount) & (name of every note)
end tell
EOF

within 180 osascript <<'EOF'
set callDay to (current date) + 4 * days
set hours of callDay to 18
set minutes of callDay to 0
set seconds of callDay to 0
set flightsDay to (current date) + 10 * days
tell application id "com.apple.reminders"
  set groceries to make new list with properties {name:"Groceries"}
  make new reminder at groceries with properties {name:"Bananas"}
  make new reminder at groceries with properties {name:"Rice", body:"the 5 kg bag", completed:true}
  set family to make new list with properties {name:"Family"}
  make new reminder at family with properties {name:"Call Mum", due date:callDay}
  make new reminder at family with properties {name:"Book flights", allday due date:flightsDay}
  return name of every reminder
end tell
EOF
