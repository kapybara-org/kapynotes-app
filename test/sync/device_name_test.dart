import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/device_name.dart';

void main() {
  test('a Linux computer is named by its host name, without a domain', () {
    expect(linuxDeviceName('sam-thinkpad'), 'sam-thinkpad');
    expect(linuxDeviceName(' sam-thinkpad.lan\n'), 'sam-thinkpad');
    expect(linuxDeviceName('capy-dock.example.com'), 'capy-dock');
  });

  test('placeholders name nothing', () {
    for (final name in [
      '',
      '  ',
      'localhost',
      'localhost.localdomain',
      '(none)',
    ]) {
      expect(linuxDeviceName(name), isNull, reason: name);
    }
  });
}
