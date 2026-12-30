import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Ways of starting the app that hand it an environment of its own, so it
/// can't see CI=true and would send usage counts (UsageCounts).
final _freshEnvironment = <String, RegExp>{
  'a container': RegExp(r'docker run'),
  'Windows activation': RegExp(r'Activate\(|shell:AppsFolder|explorer\.exe'),
  'a link Windows opens': RegExp(r'Start-Process \$\w*[Ll]ink'),
  'an Android intent': RegExp(r'am start'),
  'an iOS simulator launch': RegExp(r'simctl launch'),
};

/// Every file that starts the app one of those ways, and the test below
/// that shows its copies send nothing.
const _covered = {
  '.github/workflows/desktop-ci.yml': 'the Linux package check',
  'packaging/linux/smoke_test.sh': 'the Linux package check',
  'tool/ci/windows_msix_check.ps1': 'the Microsoft Store check',
  'tool/ci/android_release_check.sh': 'the Android release check',
  'tool/ci/meeting_linux/gnome/gnome.sh': 'the GNOME meeting check',
};

/// Files that start a container but never the app in it, and why.
const _startsNoApp = {
  '.github/workflows/desktop-release.yml':
      'installs the .deb from the apt repository and only reads its version',
  'packaging/linux/make_apt_key.sh': 'runs sq to make the apt signing key',
  'packaging/test_make_apt_key.py':
      'stands in for docker to test make_apt_key.sh',
  'tool/ci/meeting_linux/run.sh':
      'runs the Linux meeting recorder\'s check, never the app',
};

/// Files that launch an app of their own on a simulator, never Kapy Notes,
/// and why that app can't count usage.
const _startsAnotherApp = {
  'tool/ci/apple_calendar_writer.sh':
      'builds a check app from the calendar writer alone, with no Dart in it',
};

/// A line that runs the app's binary, bare, by path, or through env, sudo or
/// xvfb-run.
final _runsApp = RegExp(
  r'^\s*(?:(?:sudo|env(?:\s+\w+=\S*)*|xvfb-run(?:\s+-\S+)*)\s+)*(?:\S*/)?kapynotes(?:\s|$)',
  multiLine: true,
);

Iterable<File> _scripts() sync* {
  for (final root in ['.github/workflows', 'tool', 'packaging']) {
    for (final entity in Directory(root).listSync(recursive: true)) {
      if (entity is File &&
          RegExp(r'\.(ya?ml|sh|ps1|py|dart)$').hasMatch(entity.path)) {
        yield entity;
      }
    }
  }
}

void main() {
  test('a release build CI launches on a device sends no usage count', () {
    // The emulator's app does not see CI=true, so UsageCounts cannot tell it
    // is on CI: the build itself has to say so.
    final phones = File('.github/workflows/phones.yml').readAsStringSync();
    final builds = RegExp(
      r'^\s*flags=\(--release[^\n]*\)',
      multiLine: true,
    ).allMatches(phones).map((match) => match[0]!).toList();
    expect(builds, isNotEmpty);
    for (final flags in builds) {
      expect(flags, contains('--dart-define=KAPYNOTES_USAGE=false'));
    }
  });

  test(
    'the Linux package check tells the app it is on CI, in a container too',
    () {
      final script = File('packaging/linux/smoke_test.sh').readAsStringSync();
      final runApp = RegExp(
        r'^run_app\(\) \{\n(.*?)^\}',
        multiLine: true,
        dotAll: true,
      ).firstMatch(script)![1]!;
      final starts = RegExp(
        r'^[ \t]*((?:[^\n]*\\\n)*[^\n]*"\$@")',
        multiLine: true,
      ).allMatches(runApp).map((match) => match[1]!.trimLeft()).toList();
      expect(starts, hasLength(1));
      expect(starts.single, startsWith('env CI=true '));
      // Every package it checks starts through run_app.
      expect(
        RegExp(r'^\s*run_app ', multiLine: true).allMatches(script).length,
        greaterThanOrEqualTo(3),
      );
    },
  );

  test('the Microsoft Store check turns usage counts off before any start', () {
    final script = File('tool/ci/windows_msix_check.ps1').readAsStringSync();
    final seed = script.indexOf(
      RegExp(r'''WriteAllText\(\$store, '\{"shareUsageCounts\.v1":false\}'''),
    );
    expect(seed, greaterThan(0));
    final starts = RegExp(
      r'\[KapyMsix\]::Activate\(|Start-Process \$\w*[Ll]ink',
    ).allMatches(script).toList();
    expect(starts, isNotEmpty);
    for (final start in starts) {
      expect(start.start, greaterThan(seed), reason: start[0]);
    }
    final wipes = RegExp(
      r'Remove-Item \$(?:dir|data)\b',
    ).allMatches(script).map((match) => match.start);
    for (final wipe in wipes) {
      expect(wipe, lessThan(seed));
    }
    expect(script, contains("Check 'sends no usage count from CI'"));
    expect(script, contains("Check 'no copy it started sent a usage count'"));
  });

  test(
    'the GNOME meeting check tells the app it is on CI before any start',
    () {
      final script = File(
        'tool/ci/meeting_linux/gnome/gnome.sh',
      ).readAsStringSync();
      final told = script.indexOf(RegExp(r'^export CI=true$', multiLine: true));
      expect(told, greaterThan(0));
      final starts = RegExp(
        r'/app/kapynotes\b(?!\.desktop)',
      ).allMatches(script);
      expect(starts, isNotEmpty);
      for (final start in starts) {
        final line = script.substring(
          script.lastIndexOf('\n', start.start) + 1,
          script.indexOf('\n', start.start),
        );
        if (line.trimLeft().startsWith('#') || line.contains("sed 's|")) {
          continue;
        }
        expect(start.start, greaterThan(told), reason: line);
        expect(line, isNot(contains('env -i')), reason: line);
      }
    },
  );

  test('no other script starts the app where CI=true cannot reach it', () {
    final found = <String, String>{};
    for (final file in _scripts()) {
      final path = file.path.replaceAll(r'\', '/');
      final text = file.readAsStringSync();
      for (final MapEntry(key: how, value: pattern)
          in _freshEnvironment.entries) {
        if (pattern.hasMatch(text)) {
          found[path] = how;
        }
      }
    }
    final uncovered = {
      for (final MapEntry(key: path, value: how) in found.entries)
        if (!_covered.containsKey(path) &&
            !_startsNoApp.containsKey(path) &&
            !_startsAnotherApp.containsKey(path))
          path: how,
    };
    expect(
      uncovered,
      isEmpty,
      reason:
          'These start the app through something that does not pass CI=true '
          'on. Keep their copies from sending usage counts, then add them to '
          '_covered with a test that shows it.',
    );
  });

  test('a file listed as launching its own app never launches Kapy Notes', () {
    final bundle = RegExp(r'^bundle=(\S+)$', multiLine: true);
    for (final MapEntry(key: path, value: why) in _startsAnotherApp.entries) {
      final text = File(path).readAsStringSync();
      final launched = bundle.allMatches(text).map((match) => match[1]);
      expect(launched, hasLength(1), reason: '$path names no one bundle');
      expect(
        launched.single,
        isNot(anyOf('com.kapybara.kapynotes', r'$bundle')),
        reason: '$path is listed because it $why',
      );
      expect(
        RegExp(r'simctl launch[^\n]*"\$bundle"').hasMatch(text),
        isTrue,
        reason: '$path launches something other than its own bundle',
      );
      expect(text, isNot(contains('Runner.app')), reason: path);
      expect(text, isNot(contains('flutter ')), reason: path);
    }
  });

  test('a file listed as starting no app runs none', () {
    expect(_runsApp.hasMatch('kapynotes --version'), isTrue);
    expect(_runsApp.hasMatch('  env CI=true /usr/bin/kapynotes'), isTrue);
    expect(_runsApp.hasMatch('xvfb-run -a kapynotes'), isTrue);
    expect(_runsApp.hasMatch('apt-get install -y kapynotes'), isFalse);
    for (final MapEntry(key: path, value: why) in _startsNoApp.entries) {
      final text = File(path).readAsStringSync();
      expect(
        text,
        contains('docker'),
        reason: '$path is listed but has no container',
      );
      expect(
        _runsApp.allMatches(text).map((match) => match[0]),
        isEmpty,
        reason: '$path is listed because it $why',
      );
    }
  });
}
