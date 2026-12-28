#!/usr/bin/env bash
#
# Builds the shippable Kapy artifacts.
#
#   mac-direct    → build/release/KapyNotes-<version>.dmg  notarised, to ship
#   mac-unsigned  → build/release/KapyNotes-<version>-unsigned.dmg  CI only
#   mac-store     → build/release/KapyNotes-<version>-macappstore.pkg  signed,
#                   for App Store Connect; uploads nothing
#   mac-store-unsigned → build/release/KapyNotes-<version>-macappstore-unsigned.pkg
#                   CI only, to check what the Store package carries
#   ios           → build/release/kapy-ios.ipa       for App Store Connect
#   android       → build/release/kapy-android.aab   for Google Play
#   linux         → build/release/KapyNotes-<version>-linux-<arch>.tar.gz,
#                   KapyNotes-<version>-<debarch>.deb and
#                   KapyNotes-<version>-<arch>.AppImage, unsigned, for the
#                   arch of the Linux machine it runs on
#
# Usage:  packaging/release.sh [mac-direct|mac-unsigned|mac-store|mac-store-unsigned|ios|android|linux]
#
# Both mac-store builds are the Release-AppStore configuration with
# KAPYNOTES_MAC_APP_STORE=true: no Sparkle, no KapyToolRunner, no updater
# keys, AppStore.entitlements, and packaging/mac_store_check.py proves it of
# the package before the build counts. mac-store signs like the iOS build:
# with XCODE_AUTH_KEY_PATH and the rest set, Apple's cloud-managed
# distribution and installer certificates sign the export; without them, the
# certificates in this Mac's keychain do.
#
# `dmg-template` regenerates the committed DMG window layout; see
# build_dmg_template. It is a maintenance command, not a build.
#
# The Android bundle needs android/key.properties and the keystore it points
# at. See android/key.properties.example. Without them Gradle falls back to
# the debug key, and preflight_android.sh refuses the build rather than let a
# debug-signed bundle reach Play.
#
# Notarising needs a stored credential. Create it once:
#   xcrun notarytool store-credentials kapynotes-notary \
#     --apple-id <apple-id> --team-id 96V66447C6 --password <app-specific-password>
#
# CI has no keychain to store that in. Set NOTARY_KEY_PATH, NOTARY_KEY_ID and
# NOTARY_ISSUER instead and an App Store Connect API key is used. FLUTTER
# overrides the SDK path for runners that install it elsewhere.
#
# The iOS build signs with the Apple Distribution certificate in this Mac's
# keychain. CI has neither that certificate nor an Xcode account, so it sets
# XCODE_AUTH_KEY_PATH, XCODE_AUTH_KEY_ID and XCODE_AUTH_ISSUER_ID to an App
# Store Connect API key with the Admin role, and Apple signs the export with
# its cloud-managed distribution certificate instead.
#
# Set SKIP_NOTARIZE=1 to build an unnotarised DMG for local testing. Such a
# build will be blocked by Gatekeeper on any machine other than this one.
#
# Every Dart build here is obfuscated with its symbols split out, which takes
# about a sixth off the compiled Dart on each platform (Android arm64: 10.1 MB
# to 8.5 MB). The price is that a stack trace from a shipped build is
# unreadable without the symbols, so they are kept per version under
# build/release/symbols/<version>/<target>/ — keep that directory with the
# release, and read a trace with `flutter symbolize -d <that dir> -i trace`.

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
FLUTTER="${FLUTTER:-$HOME/development/flutter/bin/flutter}"
OUT="$ROOT/build/release"
ARCHIVES="$ROOT/build/archives"
NOTARY_PROFILE="${NOTARY_PROFILE:-kapynotes-notary}"
SKIP_NOTARIZE="${SKIP_NOTARIZE:-0}"
APP_NAME="Kapy Notes"
# No space in the DMG filename, so the download URL needs no %20 escaping.
DMG_NAME="KapyNotes"

# Installer window geometry. These match packaging/dmg/background.tiff, which
# tool/generate_dmg_background.swift draws at exactly WINDOW_W x WINDOW_H;
# change one and regenerate the other.
WINDOW_W=640
WINDOW_H=448
TITLE_BAR=28
ICON_SIZE=116
ICON_Y=182
APP_ICON_X=176
DROP_ICON_X=464
DEV_ID="Developer ID Application: Kapybara LLC (96V66447C6)"

# The window layout Finder would write, captured once and committed. Named
# without the leading dot on purpose: `.DS_Store` is in .gitignore, so the real
# filename could never be tracked.
DMG_TEMPLATE="$ROOT/packaging/dmg/DS_Store"

VERSION="$(grep -m1 '^version:' pubspec.yaml | sed 's/version: *//' | cut -d+ -f1)"
BUILD_NUMBER="$(grep -m1 '^version:' pubspec.yaml | sed 's/version: *//' | cut -d+ -f2)"

SYMBOLS="$OUT/symbols/$VERSION"

mkdir -p "$OUT" "$ARCHIVES" "$SYMBOLS"

# The flags that take the symbols out of the Dart snapshot; one directory per
# target so that a macOS and an Android build of the same version do not
# overwrite each other's.
dart_size_flags() {
  local target="$1"
  rm -rf "$SYMBOLS/$target"
  mkdir -p "$SYMBOLS/$target"
  # Kapy AI ships on from 1.35.0. A local debug build and the tests stay off
  # unless they pass the same define, so the suite still covers the off path.
  echo "--obfuscate --split-debug-info=$SYMBOLS/$target --dart-define=KAPYNOTES_KAPY_AI=true$(calendar_defines "$target")"
}

# The sign-in and calendar client IDs, from the environment, where CI puts the
# repository secrets of the same names (lib/sync/sign_in/google_sign_in.dart,
# lib/calendar/calendar_oauth.dart). Each platform gets only the ones it signs
# in with: Android signs in to Google through the web client, and reads Google
# calendars through the phone's own calendar. One left unset, as in a local
# build, leaves that provider off.
calendar_names() {
  case "$1" in
    ios) echo KAPYNOTES_GOOGLE_IOS_CLIENT_ID KAPYNOTES_MICROSOFT_CLIENT_ID ;;
    android) echo KAPYNOTES_GOOGLE_WEB_CLIENT_ID KAPYNOTES_MICROSOFT_CLIENT_ID ;;
    *) echo KAPYNOTES_GOOGLE_CLIENT_ID KAPYNOTES_GOOGLE_CLIENT_SECRET KAPYNOTES_MICROSOFT_CLIENT_ID ;;
  esac
}

calendar_defines() {
  local name
  for name in $(calendar_names "$1"); do
    if [[ -n "${!name:-}" ]]; then printf ' --dart-define=%s=%s' "$name" "${!name}"; fi
  done
}

# The defines above are split on spaces, so a value with anything but the
# characters client IDs use would break the build or the flag after it. Checked
# here, outside the subshell the defines are read in, so it stops the script.
for name in KAPYNOTES_GOOGLE_CLIENT_ID KAPYNOTES_GOOGLE_CLIENT_SECRET \
  KAPYNOTES_GOOGLE_IOS_CLIENT_ID KAPYNOTES_GOOGLE_WEB_CLIENT_ID \
  KAPYNOTES_MICROSOFT_CLIENT_ID; do
  if [[ -n "${!name:-}" && ! "${!name}" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "error: $name holds characters a client ID never has" >&2
    exit 1
  fi
done

info() { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$1"; }

# notarytool credentials. Locally that is the stored keychain profile; CI has
# no keychain to store one in, so it passes an App Store Connect API key
# instead. Same submission either way.
notarize() {
  local target="$1"
  if [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
    xcrun notarytool submit "$target" \
      --key "$NOTARY_KEY_PATH" \
      --key-id "$NOTARY_KEY_ID" \
      --issuer "$NOTARY_ISSUER" \
      --wait
  else
    xcrun notarytool submit "$target" --keychain-profile "$NOTARY_PROFILE" --wait
  fi
}

# Flutter has to run first so the ephemeral xcconfig, the plugin Swift package
# and the compiled Dart kernel exist before xcodebuild archives the target.
prepare_macos() {
  # The flags land in Flutter-Generated.xcconfig, which is how the archive
  # below builds the same obfuscated, symbol-split snapshot.
  # shellcheck disable=SC2046
  "$FLUTTER" build macos --release $(dart_size_flags macos)
}

archive_macos() {
  local archive="$1"
  shift
  rm -rf "$archive"
  xcodebuild archive \
    -workspace "$ROOT/macos/Runner.xcworkspace" \
    -scheme Runner \
    -configuration Release \
    -archivePath "$archive" \
    -destination 'generic/platform=macOS' \
    "$@"
}

# The Developer ID profile is what authorises the keychain access group in
# DeveloperID.entitlements, and the archive and the export find it by name
# among the installed profiles. A profile holds no secret, so it is committed. It has to be
# regenerated when the Developer ID certificate is renewed.
install_macos_profile() {
  local profile="$ROOT/packaging/Kapy_Notes_Developer_ID.provisionprofile"
  local dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  local uuid
  uuid="$(security cms -D -i "$profile" | plutil -extract UUID raw -o - -)"
  mkdir -p "$dir"
  cp "$profile" "$dir/$uuid.provisionprofile"
}

build_mac_direct() {
  info "macOS $VERSION ($BUILD_NUMBER) → Developer ID, direct download"
  prepare_macos
  install_macos_profile
  archive_macos "$ARCHIVES/kapy-developerid.xcarchive" \
    DEVELOPMENT_TEAM=96V66447C6 \
    CODE_SIGN_STYLE=Manual \
    "CODE_SIGN_IDENTITY=Developer ID Application" \
    KAPY_ENTITLEMENTS=DeveloperID \
    "KAPY_PROFILE=Kapy Notes Developer ID"
  rm -rf "$OUT/developerid"
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVES/kapy-developerid.xcarchive" \
    -exportOptionsPlist "$ROOT/packaging/ExportOptions-macos-developerid.plist" \
    -exportPath "$OUT/developerid"

  local app="$OUT/developerid/$APP_NAME.app"
  local dmg="$OUT/$DMG_NAME-$VERSION.dmg"

  info "Verifying the exported app is signed and hardened"
  codesign --verify --strict --deep --verbose=2 "$app"
  verify_tool_runner "$app"
  # Distribution builds must not carry get-task-allow; it would fail notarisation.
  if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'get-task-allow'; then
    echo "error: get-task-allow present in a distribution build" >&2
    exit 1
  fi

  # Two notarisation passes, deliberately. Stapling only the disk image leaves
  # the copy the user drags to /Applications without a ticket of its own, so its
  # first launch needs an online Gatekeeper lookup. Notarising the app first and
  # stapling it means the installed copy validates offline; the image is then
  # notarised in turn so mounting it is trusted too.
  if [[ "$SKIP_NOTARIZE" != "1" ]]; then
    info "Pass 1 of 2 — notarising the app"
    local zip="$OUT/$DMG_NAME-app.zip"
    rm -f "$zip"
    ditto -c -k --keepParent "$app" "$zip"
    notarize "$zip"
    xcrun stapler staple "$app"
    rm -f "$zip"
  fi

  info "Building disk image"
  build_disk_image "$app" "$dmg"

  # The image is signed too, so Gatekeeper trusts it before it is opened.
  codesign --sign "$DEV_ID" --timestamp "$dmg"

  if [[ "$SKIP_NOTARIZE" == "1" ]]; then
    info "SKIP_NOTARIZE=1 — stopping before notarisation"
    echo "  → $dmg (unnotarised, will be blocked on other machines)"
    return
  fi

  info "Pass 2 of 2 — notarising the disk image"
  notarize "$dmg"
  xcrun stapler staple "$dmg"

  info "Verifying"
  xcrun stapler validate "$dmg"
  spctl -a -vvv -t open --context context:primary-signature "$dmg"
  echo "  → $dmg"
}

# Assembles what the disk image contains: the app, the drop target, the
# background art and the volume icon. Shared so that the image and the layout
# template are always staged from exactly the same contents.
stage_dmg_contents() {
  local app="$1"
  local staging="$2"
  mkdir -p "$staging/.background"
  cp -R "$app" "$staging/"
  ln -s /Applications "$staging/Applications"
  cp "$ROOT/packaging/dmg/background.tiff" "$staging/.background/background.tiff"
  cp "$ROOT/packaging/dmg/VolumeIcon.icns" "$staging/.VolumeIcon.icns"
}

# Lays out the installer window: the app on the left, a drop target on the
# right, and the artwork from packaging/dmg behind both.
#
# Only `dmg-template` calls this. Scripting Finder needs a logged-in desktop
# session and Automation permission, so it cannot run on a CI runner; the
# .DS_Store it produces is committed and installed instead.
apply_dmg_layout() {
  local volume="$1"
  osascript <<APPLESCRIPT
with timeout of 120 seconds
tell application "Finder"
  tell disk "$volume"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    -- {left, top, right, bottom}; the extra $TITLE_BAR is the title bar, so
    -- the content area matches the background image exactly.
    set the bounds of container window to {200, 160, $((200 + WINDOW_W)), $((160 + WINDOW_H + TITLE_BAR))}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to $ICON_SIZE
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "$APP_NAME.app" of container window to {$APP_ICON_X, $ICON_Y}
    set position of item "Applications" of container window to {$DROP_ICON_X, $ICON_Y}
    update without registering applications
    -- Finder writes the .DS_Store that carries all of the above when the
    -- window closes, so the image must not be detached before it does.
    delay 2
    close
  end tell
end tell
end timeout
APPLESCRIPT
}

# hdiutil on the xcode-27 runners fails now and then on a healthy image
# (KAP-575): create says "No such file or directory", attach says "no
# mountable file systems", or the volume vanishes mid-step with -43. Each
# failure is transient, so the steps below retry a few seconds apart and log
# every retry.
DMG_TRIES=3
DMG_RETRY_SECS=5

# Creates the read-write image and mounts it, as one unit: a failed attach can
# leave a bad image behind, so every try starts from a fresh create. Prints the
# mount point; progress goes to stderr.
# KAPY_DMG_FAIL_FIRST=1 makes the first try's create fail (its output folder
# does not exist), so a log shows a retry recovering.
create_and_attach_dmg() {
  local temp_dmg="$1" staging="$2" size_mb="$3"
  local attempt target mounted
  for (( attempt = 1; attempt <= DMG_TRIES; attempt++ )); do
    target="$temp_dmg"
    if [[ "${KAPY_DMG_FAIL_FIRST:-0}" == 1 && $attempt -eq 1 ]]; then
      target="$OUT/no-such-folder/$DMG_NAME-rw.dmg"
    fi
    rm -f "$temp_dmg"
    # A leftover mount from an earlier build or try owns the volume name we
    # need, and macOS would silently mount this one as "Kapy Notes 1" instead.
    if [[ -d "/Volumes/$APP_NAME" ]]; then
      echo "  detaching an already-mounted $APP_NAME volume" >&2
      hdiutil detach "/Volumes/$APP_NAME" -force >/dev/null 2>&1 || true
    fi
    mounted=""
    # Read the mount point back rather than assuming it, so a renamed volume
    # is caught here instead of silently shipping the wrong image.
    if hdiutil create \
        -volname "$APP_NAME" \
        -srcfolder "$staging" \
        -ov \
        -format UDRW \
        -fs HFS+ \
        -size "${size_mb}m" \
        "$target" >/dev/null &&
      mounted="$(hdiutil attach "$temp_dmg" -noautoopen |
        awk -F'\t' '/\/Volumes\//{print $NF}' | tail -1)" &&
      [[ "$mounted" == "/Volumes/$APP_NAME" ]]; then
      echo "$mounted"
      return 0
    fi
    if [[ -n "$mounted" ]]; then
      hdiutil detach "$mounted" -force >/dev/null 2>&1 || true
    fi
    if (( attempt < DMG_TRIES )); then
      echo "  hdiutil create/attach failed (try $attempt of $DMG_TRIES); retrying in ${DMG_RETRY_SECS}s" >&2
      sleep "$DMG_RETRY_SECS"
    fi
  done
  echo "error: hdiutil could not create and mount the image after $DMG_TRIES tries" >&2
  return 1
}

# Spotlight or a stray Finder window can still be holding the volume, and a
# volume that is already gone counts as detached.
detach_dmg() {
  local mounted="$1" attempt
  for (( attempt = 1; attempt <= DMG_TRIES; attempt++ )); do
    hdiutil detach "$mounted" >/dev/null 2>&1 && return 0
    [[ -d "$mounted" ]] || return 0
    echo "  hdiutil detach failed (try $attempt of $DMG_TRIES); retrying in ${DMG_RETRY_SECS}s" >&2
    sleep "$DMG_RETRY_SECS"
  done
  hdiutil detach "$mounted" -force >/dev/null || [[ ! -d "$mounted" ]]
}

# Converts the read-write image into the shipped one. Every try starts from a
# clean output path, so a partial file from a failed try cannot block the next.
# KAPY_DMG_FAIL_FIRST=1 fails the first try here too.
convert_dmg() {
  local temp_dmg="$1" dmg="$2"
  local attempt target
  for (( attempt = 1; attempt <= DMG_TRIES; attempt++ )); do
    target="$dmg"
    if [[ "${KAPY_DMG_FAIL_FIRST:-0}" == 1 && $attempt -eq 1 ]]; then
      target="$OUT/no-such-folder/$(basename "$dmg")"
    fi
    rm -f "$dmg"
    if hdiutil convert "$temp_dmg" -format ULMO -o "$target" >/dev/null; then
      return 0
    fi
    if (( attempt < DMG_TRIES )); then
      echo "  hdiutil convert failed (try $attempt of $DMG_TRIES); retrying in ${DMG_RETRY_SECS}s" >&2
      sleep "$DMG_RETRY_SECS"
    fi
  done
  echo "error: hdiutil could not convert the image after $DMG_TRIES tries" >&2
  return 1
}

build_disk_image() {
  local app="$1"
  local dmg="$2"
  local staging temp_dmg mounted size_mb

  if [[ ! -f "$DMG_TEMPLATE" ]]; then
    echo "error: $DMG_TEMPLATE is missing — the image would open with Finder's" >&2
    echo "       default window instead of the Kapy layout. Regenerate it on a" >&2
    echo "       Mac with a desktop session: packaging/release.sh dmg-template" >&2
    exit 1
  fi

  rm -f "$dmg"
  staging="$(mktemp -d)"
  stage_dmg_contents "$app" "$staging"
  # hdiutil copies dotfiles from the source folder, so the layout is present
  # the moment the volume first mounts. Nothing has to drive Finder.
  cp "$DMG_TEMPLATE" "$staging/.DS_Store"

  # A read-write image with room to spare. It stays read-write only long
  # enough to flag the custom volume icon, which needs a mounted volume.
  size_mb=$(( $(du -sm "$staging" | cut -f1) + 60 ))
  temp_dmg="$OUT/$DMG_NAME-rw.dmg"
  mounted="$(create_and_attach_dmg "$temp_dmg" "$staging" "$size_mb")"
  rm -rf "$staging"

  # Marks the volume as having a custom icon, so .VolumeIcon.icns is used.
  SetFile -a C "$mounted" 2>/dev/null || true
  sync

  detach_dmg "$mounted"
  # LZMA rather than zlib: a sixth smaller for the same app (42 MB became
  # 35 MB), which is what every download and every Sparkle update moves.
  # Needs macOS 10.15 to mount, and the app needs 12.
  convert_dmg "$temp_dmg" "$dmg"
  rm -f "$temp_dmg"
}

build_ios() {
  info "iOS $VERSION ($BUILD_NUMBER) → App Store"
  "$ROOT/packaging/preflight_ios.sh" --archive
  if [[ -n "${XCODE_AUTH_KEY_PATH:-}" ]]; then
    build_ios_cloud_signed
  else
    # shellcheck disable=SC2046
    "$FLUTTER" build ipa \
      --release \
      $(dart_size_flags ios) \
      --export-options-plist="$ROOT/packaging/ExportOptions-ios-appstore.plist"
  fi
  cp "$ROOT/build/ios/ipa/"*.ipa "$OUT/kapy-ios.ipa"
  # Before anything uploads it: every app and extension in the IPA must be
  # signed with each entitlement its target asks for (KAP-982).
  python3 "$ROOT/packaging/ios_entitlements.py" check "$OUT/kapy-ios.ipa"
  echo "  → $OUT/kapy-ios.ipa"
}

# flutter build ipa has no way to hand xcodebuild an API key, so Flutter only
# writes the build configuration (the size flags included) and xcodebuild does
# the rest. The archive is left unsigned on purpose: automatic signing would
# sign it for development, and on a fresh runner that mints a new Apple
# Development certificate every time until the team hits Apple's limit. The
# export then signs everything for the App Store with the cloud-managed
# distribution certificate and the profiles Xcode creates through the key.
#
# The export keeps only the entitlements already in a signature, and an
# unsigned archive has none, so Sign in with Apple never reached a store build
# (KAP-982). ios_entitlements.py sign gives each bundle in the archive an ad
# hoc signature with its own entitlements first, which needs no certificate.
build_ios_cloud_signed() {
  local archive="$ROOT/build/ios/archive/Runner.xcarchive"
  # shellcheck disable=SC2046
  "$FLUTTER" build ios --release --config-only --no-codesign $(dart_size_flags ios)
  rm -rf "$archive" "$ROOT/build/ios/ipa"
  xcodebuild archive \
    -workspace "$ROOT/ios/Runner.xcworkspace" \
    -scheme Runner \
    -configuration Release \
    -destination 'generic/platform=iOS' \
    -archivePath "$archive" \
    CODE_SIGNING_ALLOWED=NO
  python3 "$ROOT/packaging/ios_entitlements.py" sign "$archive"
  xcodebuild -exportArchive \
    -archivePath "$archive" \
    -exportOptionsPlist "$ROOT/packaging/ExportOptions-ios-appstore.plist" \
    -exportPath "$ROOT/build/ios/ipa" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$XCODE_AUTH_KEY_PATH" \
    -authenticationKeyID "$XCODE_AUTH_KEY_ID" \
    -authenticationKeyIssuerID "$XCODE_AUTH_ISSUER_ID"
}

# KapyToolRunner.xpc runs Codex and Claude Code for the sandboxed app, so
# it is the one piece of the app with no sandbox. It must be signed by our
# team with the hardened runtime, and must not claim any entitlement.
verify_tool_runner() {
  local helper="$1/Contents/XPCServices/KapyToolRunner.xpc"
  if [[ ! -d "$helper" ]]; then
    echo "error: $helper missing from the Developer ID build" >&2
    exit 1
  fi
  codesign --verify --strict --verbose=2 "$helper"
  local details
  details="$(codesign -d --verbose=2 "$helper" 2>&1)"
  if ! grep -q 'TeamIdentifier=96V66447C6' <<<"$details" ||
    ! grep -q 'flags=.*runtime' <<<"$details"; then
    echo "error: $helper is not signed by our team with the hardened runtime" >&2
    exit 1
  fi
  if codesign -d --entitlements - --xml "$helper" 2>/dev/null | grep -q '<key>'; then
    echo "error: $helper claims entitlements; it must claim none" >&2
    exit 1
  fi
}

build_android() {
  info "Android $VERSION ($BUILD_NUMBER) → Google Play"
  "$ROOT/packaging/preflight_android.sh" --archive
  # A release build must not compile a registrant that `flutter test` left
  # behind: that one lists dev-only plugins (integration_test) which the
  # release Gradle graph deliberately excludes, and the build fails in
  # javac. The tool skips regenerating a registrant it thinks is up to date,
  # so remove it and let this build write the release one. Never run
  # `flutter test` in this tree while this build is running, for the same
  # reason.
  rm -f "$ROOT/android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java"
  # shellcheck disable=SC2046
  "$FLUTTER" build appbundle --release $(dart_size_flags android)
  cp "$ROOT/build/app/outputs/bundle/release/app-release.aab" "$OUT/kapy-android.aab"
  # Re-check the copied artifact, so what ships is what was verified.
  "$ROOT/packaging/preflight_android.sh" --bundle "$OUT/kapy-android.aab"
  echo "  → $OUT/kapy-android.aab"
}

# Regenerates the committed window layout by letting Finder write one, then
# lifting the .DS_Store off the mounted volume.
#
# Run it on a Mac with a desktop session — answering yes to the Automation
# prompt — after changing any geometry constant above or the background art,
# and commit the result. Every build afterwards, local or CI, reuses it.
build_dmg_template() {
  local app staging temp_dmg mounted size_mb

  # Finder keys the layout on filenames, so any recent export will do.
  app="$OUT/developerid/$APP_NAME.app"
  [[ -d "$app" ]] || app="$ROOT/build/macos/Build/Products/Release/$APP_NAME.app"
  if [[ ! -d "$app" ]]; then
    echo "error: no $APP_NAME.app to lay out. Build one first:" >&2
    echo "       flutter build macos --release" >&2
    exit 1
  fi

  info "Capturing the DMG window layout"
  staging="$(mktemp -d)"
  stage_dmg_contents "$app" "$staging"
  size_mb=$(( $(du -sm "$staging" | cut -f1) + 60 ))
  temp_dmg="$OUT/$DMG_NAME-template.dmg"
  mounted="$(create_and_attach_dmg "$temp_dmg" "$staging" "$size_mb")"
  rm -rf "$staging"

  if ! apply_dmg_layout "$APP_NAME"; then
    echo "error: could not script Finder. Grant Automation permission to this" >&2
    echo "       terminal under System Settings > Privacy & Security." >&2
    hdiutil detach "$mounted" -force >/dev/null 2>&1 || true
    exit 1
  fi
  sync

  if [[ ! -f "$mounted/.DS_Store" ]]; then
    echo "error: Finder scripted cleanly but wrote no .DS_Store to $mounted" >&2
    hdiutil detach "$mounted" -force >/dev/null 2>&1 || true
    exit 1
  fi
  cp "$mounted/.DS_Store" "$DMG_TEMPLATE"

  detach_dmg "$mounted"
  rm -f "$temp_dmg"
  echo "  → $DMG_TEMPLATE ($(stat -f%z "$DMG_TEMPLATE") bytes) — commit this"
}

# An installable-looking image built without any certificate, for CI to hand
# back on every push. Gatekeeper will refuse it on any machine but the one that
# built it — the point is to see the app and the installer window, not to ship.
# The Mac App Store's copy, built as Release-AppStore from Dart compiled with
# the Store's define. Flutter writes only the configuration, which the
# archive reads.
prepare_mac_store() {
  # shellcheck disable=SC2046
  "$FLUTTER" build macos --release --config-only $(dart_size_flags macos-appstore) \
    --dart-define=KAPYNOTES_MAC_APP_STORE=true
}

archive_mac_store() {
  local archive="$1"
  shift
  rm -rf "$archive"
  xcodebuild archive \
    -workspace "$ROOT/macos/Runner.xcworkspace" \
    -scheme Runner \
    -configuration Release-AppStore \
    -archivePath "$archive" \
    -destination 'generic/platform=macOS' \
    "$@"
}

# Like the iOS build, the archive is left unsigned, so a fresh runner never
# mints a development certificate, and given an ad hoc signature with the
# entitlements each bundle asks for, which the export keeps (KAP-982). The
# export then signs it all for the Store and wraps it in a signed installer.
build_mac_store() {
  info "macOS $VERSION ($BUILD_NUMBER) → Mac App Store package"
  prepare_mac_store
  local archive="$ARCHIVES/kapy-macappstore.xcarchive"
  archive_mac_store "$archive" CODE_SIGNING_ALLOWED=NO
  sign_mac_store_ad_hoc "$archive/Products/Applications/$APP_NAME.app"
  local export="$OUT/macappstore"
  rm -rf "$export"
  local auth=()
  if [[ -n "${XCODE_AUTH_KEY_PATH:-}" ]]; then
    auth=(-allowProvisioningUpdates
      -authenticationKeyPath "$XCODE_AUTH_KEY_PATH"
      -authenticationKeyID "$XCODE_AUTH_KEY_ID"
      -authenticationKeyIssuerID "$XCODE_AUTH_ISSUER_ID")
  fi
  xcodebuild -exportArchive \
    -archivePath "$archive" \
    -exportOptionsPlist "$ROOT/packaging/ExportOptions-macos-appstore.plist" \
    -exportPath "$export" \
    ${auth[@]+"${auth[@]}"}
  local pkg="$OUT/$DMG_NAME-$VERSION-macappstore.pkg"
  cp "$export/$APP_NAME.pkg" "$pkg"
  python3 "$ROOT/packaging/mac_store_check.py" "$pkg"
  echo "  → $pkg (not uploaded)"
}

# What mac-store makes, with no certificate: the same archive, signed ad hoc
# with the Store's entitlements and put in an unsigned installer, so CI can
# prove what the package carries before the account has a Mac certificate.
build_mac_store_unsigned() {
  info "macOS $VERSION ($BUILD_NUMBER) → Mac App Store package, unsigned, to check"
  prepare_mac_store
  local archive="$ARCHIVES/kapy-macappstore-unsigned.xcarchive"
  archive_mac_store "$archive" CODE_SIGNING_ALLOWED=NO
  local app="$archive/Products/Applications/$APP_NAME.app"
  sign_mac_store_ad_hoc "$app"
  local pkg="$OUT/$DMG_NAME-$VERSION-macappstore-unsigned.pkg"
  rm -f "$pkg"
  productbuild --component "$app" /Applications "$pkg"
  python3 "$ROOT/packaging/mac_store_check.py" "$pkg" --unsigned
  echo "  → $pkg (unsigned — for the check only)"
}

# Inside out: each nested framework and library first, then the app with
# AppStore.entitlements, so the export carries them and the check reads them.
# codesign keeps the file's text as it is, and the export fills in only
# $(AppIdentifierPrefix), so the variables are filled in here as Xcode would.
sign_mac_store_ad_hoc() {
  local app="$1"
  local bundle_id entitlements
  bundle_id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")"
  entitlements="$(mktemp -t kapy-appstore-entitlements)"
  sed -e 's/\$(AppIdentifierPrefix)/96V66447C6./g' \
    -e 's/\$(PRODUCT_BUNDLE_IDENTIFIER)/'"$bundle_id"'/g' \
    "$ROOT/macos/Runner/AppStore.entitlements" > "$entitlements"
  if grep -q '\$(' "$entitlements"; then
    echo "error: AppStore.entitlements uses a variable release.sh doesn't fill in" >&2
    exit 1
  fi
  find "$app/Contents/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) \
    -exec codesign --force --sign - --timestamp=none {} \;
  codesign --force --sign - --timestamp=none --entitlements "$entitlements" "$app"
  rm -f "$entitlements"
}

build_mac_unsigned() {
  info "macOS $VERSION ($BUILD_NUMBER) → unsigned, for testing only"
  prepare_macos
  local app="$ROOT/build/macos/Build/Products/Release/$APP_NAME.app"
  if [[ ! -d "$app" ]]; then
    echo "error: $app missing after a successful build" >&2
    exit 1
  fi
  local dmg="$OUT/$DMG_NAME-$VERSION-unsigned.dmg"
  build_disk_image "$app" "$dmg"
  echo "  → $dmg (unsigned — will not open on another Mac)"
}

# The three Linux downloads for this machine's arch. Every package ships an
# ffmpeg in libexec/ for voice notes, built after the app (so a compile error
# in the app shows first) or reused from build/linux/ffmpeg;
# packaging/linux/package.sh explains the layout and which libraries the
# portable packages carry.
build_linux() {
  local arch flutter_arch
  arch="$(uname -m)"
  case "$arch" in
    x86_64) flutter_arch=x64 ;;
    aarch64) flutter_arch=arm64 ;;
    *) echo "error: no Linux build for $arch" >&2; exit 1 ;;
  esac
  info "Linux $VERSION ($BUILD_NUMBER) → tar.gz, .deb and AppImage for $arch, unsigned"
  # shellcheck disable=SC2046
  "$FLUTTER" build linux --release $(dart_size_flags "linux-$arch")
  "$ROOT/packaging/linux/build_ffmpeg.sh"
  "$ROOT/packaging/linux/package.sh" \
    "$ROOT/build/linux/$flutter_arch/release/bundle" "$VERSION" "$OUT"
}

case "${1:-mac-direct}" in
  mac-direct)   build_mac_direct ;;
  ios)          build_ios ;;
  mac-unsigned) build_mac_unsigned ;;
  mac-store)    build_mac_store ;;
  mac-store-unsigned) build_mac_store_unsigned ;;
  android)      build_android ;;
  dmg-template) build_dmg_template ;;
  linux)        build_linux ;;
  *)            echo "Usage: $0 [mac-direct|mac-unsigned|mac-store|mac-store-unsigned|ios|android|linux|dmg-template]" >&2; exit 1 ;;
esac

info "Done"
