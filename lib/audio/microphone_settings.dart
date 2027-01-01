import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/platform.dart';
import '../images/camera_capture.dart';

/// Where the snap's microphone is turned on, which it can't open itself: the
/// system's Settings, under Apps, has a switch for each snap's permissions.
const String snapMicrophoneOff =
    'Turn on the microphone for Kapy Notes in Settings, under Apps';

/// Opens the place a person picks or unmutes the microphone a recording
/// listens to: a computer's sound input settings, or on a phone, Kapy Notes'
/// own page in Settings, where its microphone is allowed. Resolves to false
/// when nothing could be opened, so the caller can say where to look.
Future<bool> openMicrophoneSettings({bool permissionDenied = false}) async {
  try {
    if (AppPlatform.isMobile) {
      await const CameraPhone().openSettings();
      return true;
    }
    if (AppPlatform.isMacOS) {
      return await launchUrl(
        Uri.parse('x-apple.systempreferences:com.apple.preference.sound?input'),
      );
    }
    if (AppPlatform.isWindows) {
      return await launchUrl(
        Uri.parse(
          permissionDenied
              ? 'ms-settings:privacy-microphone'
              : 'ms-settings:sound',
        ),
      );
    }
    if (AppPlatform.isLinux) return await _openLinuxSoundSettings();
  } catch (error) {
    debugPrint('KapyNotes: could not open microphone settings: $error');
  }
  return false;
}

/// The sound settings of whichever desktop this is, tried in turn: GNOME's,
/// KDE's, then PulseAudio's own mixer, which any desktop may have.
Future<bool> _openLinuxSoundSettings() async {
  const candidates = [
    ['gnome-control-center', 'sound'],
    ['systemsettings', 'kcm_pulseaudio'],
    ['pavucontrol', '--tab=4'],
  ];
  for (final [program, argument] in candidates) {
    try {
      await Process.start(program, [argument], mode: ProcessStartMode.detached);
      return true;
    } on ProcessException {
      continue;
    }
  }
  return false;
}
