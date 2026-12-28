import 'dart:io';

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';

/// The sources file the .deb's postinst writes, as it writes it.
String _writtenSource() {
  final postinst = File('packaging/linux/apt/postinst').readAsStringSync();
  final start = postinst.indexOf('<<SOURCES\n') + '<<SOURCES\n'.length;
  final end = postinst.indexOf('\nSOURCES\n', start);
  return postinst
      .substring(start, end)
      .replaceAll(
        r'$KEYRING',
        '/usr/share/keyrings/kapynotes-archive-keyring.asc',
      )
      .replaceAll('@ARCH@', 'amd64');
}

void main() {
  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugIsFlatpakOverride = null;
    AppPlatform.debugIsUpdatedByAptOverride = null;
  });

  test('the app reads the file the package writes', () {
    final postinst = File('packaging/linux/apt/postinst').readAsStringSync();
    expect(postinst, contains('SOURCE=${AppPlatform.aptSourcePath}\n'));
    expect(AppPlatform.aptSourceEnabled(_writtenSource()), isTrue);
  });

  test('a source apt reads as Enabled: no is off, however it is written', () {
    for (final line in [
      'Enabled: no',
      'enabled: No',
      'ENABLED:no  ',
      'Enabled: false',
      'Enabled: off',
      'Enabled: without',
      'Enabled: disable',
      'Enabled: 0',
    ]) {
      expect(
        AppPlatform.aptSourceEnabled('${_writtenSource()}\n$line\n'),
        isFalse,
        reason: line,
      );
    }
    expect(
      AppPlatform.aptSourceEnabled('${_writtenSource()}\nEnabled: yes\n'),
      isTrue,
    );
    expect(
      AppPlatform.aptSourceEnabled('${_writtenSource()}\n# Enabled: no\n'),
      isTrue,
    );
  });

  test('a missing, empty or all-comment file is no source', () {
    expect(AppPlatform.aptSourceEnabled(null), isFalse);
    expect(AppPlatform.aptSourceEnabled(''), isFalse);
    expect(
      AppPlatform.aptSourceEnabled('# Types: deb\n\n# nothing\n'),
      isFalse,
    );
  });

  test('one stanza still on is enough', () {
    const off = 'Types: deb\nURIs: https://dl.kapynotes.com\nEnabled: no\n';
    const on = 'Types: deb\nURIs: https://dl.kapynotes.com\n';
    expect(AppPlatform.aptSourceEnabled('$off\n$on'), isTrue);
    expect(AppPlatform.aptSourceEnabled('$off\n\n$off'), isFalse);
  });

  test('the system updates a .deb with its source, and the app does not', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsFlatpakOverride = false;
    AppPlatform.debugIsUpdatedByAptOverride = true;

    expect(AppPlatform.isUpdatedByApt, isTrue);
    expect(AppPlatform.isUpdatedByStore, isTrue);
    expect(AppPlatform.hasAutoUpdate, isFalse);

    AppPlatform.debugIsUpdatedByAptOverride = false;
    expect(AppPlatform.isUpdatedByStore, isFalse);
  });

  test('only Linux outside Flatpak has an apt source', () {
    AppPlatform.debugIsUpdatedByAptOverride = true;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    AppPlatform.debugIsFlatpakOverride = true;
    expect(AppPlatform.isUpdatedByApt, isFalse);
    AppPlatform.debugIsFlatpakOverride = false;
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.android,
      TargetPlatform.iOS,
    ]) {
      AppPlatform.debugTargetPlatformOverride = platform;
      expect(AppPlatform.isUpdatedByApt, isFalse, reason: '$platform');
    }
  });
}
