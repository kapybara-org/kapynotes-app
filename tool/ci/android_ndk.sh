#!/usr/bin/env bash
# Installs the Android NDK that Flutter's Gradle plugin asks for, with retries,
# before Gradle would fetch it once with none. The Ubuntu runner images carry
# NDK 27.3, 29.0 and 30.0 but not Flutter's 28.2, so every Android build
# downloads it, and on 10 Dec a corrupt download ("Error reading Zip content
# from a SeekableByteChannel") failed an attempt of Store release's android job
# (KAP-832). Run it after Flutter is set up.
set -euo pipefail

kt="$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
version=$(sed -nE 's/.*val ndkVersion: String = "([0-9.]+)".*/\1/p' "$kt" | head -1)
[ -n "$version" ] || { echo "::warning::No ndkVersion in $kt; Gradle installs the NDK itself"; exit 0; }

sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:?ANDROID_HOME is not set}}"
ndk="$sdk/ndk/$version"
manager="$sdk/cmdline-tools/latest/bin/sdkmanager"

for attempt in 0 1 2 3 4; do
  if [ -f "$ndk/source.properties" ]; then
    echo "NDK $version is in $ndk"
    exit 0
  fi
  [ "$attempt" = 4 ] && break
  [ "$attempt" = 0 ] || sleep $((attempt * 15))
  echo "Installing NDK $version, attempt $((attempt + 1))"
  rm -rf "$ndk"
  yes | "$manager" --install "ndk;$version" >/dev/null || true
done
echo "::error::NDK $version did not install after 4 attempts"
exit 1
