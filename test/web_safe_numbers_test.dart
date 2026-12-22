import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The web app runs on JavaScript numbers, where `1 << 32` is 0, not 4294967296.
/// `Random().nextInt(1 << 32)` then throws "max must be in range 0 < max ≤ 2^32, was 0",
/// which stopped owners adding staff in the browser. Tests run on the Dart VM, where the
/// same code works, so this guard looks for the pattern in the source instead.
void main() {
  test('no shift by 32 or more bits, which is 0 on the web', () {
    final offenders = <String>[];
    final shift = RegExp(r'<<\s*(3[2-9]|[4-9]\d)\b');
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (shift.hasMatch(lines[i])) offenders.add('${file.path}:${i + 1}: ${lines[i].trim()}');
      }
    }
    expect(offenders, isEmpty, reason: 'Use a literal such as 0x7fffffff instead.');
  });
}
