#!/bin/bash
# KAPY-130 probe only: the ink specimen with the Mac's font smoothing as it is,
# then with AppleFontSmoothing registered as 0 for the app.
set -u
if [[ ${CI:-} != true ]]; then exit 2; fi
echo "KAPY130 global AppleFontSmoothing: $(defaults read -g AppleFontSmoothing 2>&1)"
status=0
for tag in base nosmooth; do
  if [[ $tag == nosmooth ]]; then
    perl -0pi -e 's/(override func awakeFromNib\(\) \{\n)/$1    UserDefaults.standard.register(defaults: ["AppleFontSmoothing": 0])\n    NSLog("KAPY130 smoothing=%@", String(describing: CFPreferencesCopyAppValue("AppleFontSmoothing" as CFString, kCFPreferencesCurrentApplication)))\n/' macos/Runner/MainFlutterWindow.swift
    grep -n KAPY130 -B2 macos/Runner/MainFlutterWindow.swift
  fi
  flutter drive --no-pub -d macos \
    --driver test_driver/integration_test.dart \
    --target integration_test/type_ink_test.dart \
    --dart-define=KAPYNOTES_SYNC=false --dart-define=INK_TAG=$tag \
    --timeout=600 || status=1
done
exit "$status"
