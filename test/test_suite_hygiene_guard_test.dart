import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final testFiles = Directory('test')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('_test.dart'))
      .toList();

  test('no test file disables its suite with an early return in main', () {
    final earlyReturn = RegExp(
      r'void\s+main\s*\([^)]*\)\s*(?:async\s*)?\{(?:\s|//[^\n]*)*'
      r'(?:[^\n;{}]*ensureInitialized\(\);(?:\s|//[^\n]*)*)?return\s*;',
    );
    final offenders = [
      for (final file in testFiles)
        if (earlyReturn.hasMatch(file.readAsStringSync())) file.path,
    ];
    expect(offenders, isEmpty);
  });

  test('every skipped test or group states why', () {
    final emptySkip = RegExp(r'''skip:\s*(?:''|"")''');
    final boolSkip = RegExp(r'skip:\s*true\b');
    final offenders = <String>[];
    for (final file in testFiles) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (emptySkip.hasMatch(line)) offenders.add('${file.path}:${i + 1}');
        if (!boolSkip.hasMatch(line)) continue;
        final next = i + 1 < lines.length ? lines[i + 1] : '';
        final reason =
            RegExp(r'//\s*\S').hasMatch(line) ||
            RegExp(r'^\s*\)?;?\s*//\s*\S').hasMatch(next);
        if (!reason) offenders.add('${file.path}:${i + 1}');
      }
    }
    expect(offenders, isEmpty);
  });
}
