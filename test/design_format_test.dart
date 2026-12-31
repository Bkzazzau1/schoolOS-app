// The design format read in the app exactly as the server reads it. Every expected answer in
// test/fixtures/designs/normalize_cases.json was made by the server's own apps/designs/format.py, and the example
// designs are the server's apps/designs/examples: a design must never print one way here and another there.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/print/domain/design_format.dart';

Object? _json(String path) => jsonDecode(File(path).readAsStringSync());

void main() {
  test('every answer is the server\'s own: the same complete design, or the same refusal', () {
    final cases = (_json('test/fixtures/designs/normalize_cases.json')! as Map)['cases']! as List;
    expect(cases.length, greaterThanOrEqualTo(50));
    for (final raw in cases) {
      final item = raw as Map;
      final name = item['name'];
      if (item['refused'] == true) {
        expect(() => normalizeDesign(item['input']), throwsA(isA<DesignRejected>()), reason: '$name');
      } else {
        expect(normalizeDesign(item['input']), item['output'], reason: '$name');
      }
    }
  });

  test('the shared examples read back as themselves and the refused ones are refused', () {
    final examples = Directory('test/fixtures/designs').listSync().whereType<File>().where((f) => f.path.endsWith('.json'))
        .where((f) => !f.path.endsWith('normalize_cases.json')).toList();
    expect(examples.length, greaterThanOrEqualTo(2));
    for (final file in examples) {
      final document = _json(file.path);
      expect(normalizeDesign(document), document, reason: file.path);
    }
    final refused = Directory('test/fixtures/designs/refused').listSync().whereType<File>().toList();
    expect(refused.length, greaterThanOrEqualTo(5));
    for (final file in refused) {
      expect(() => normalizeDesign(_json(file.path)), throwsA(isA<DesignRejected>()), reason: file.path);
    }
  });

  test('a template alone gives its starting settings, and a design never changes them', () {
    for (final key in designTemplates.keys) {
      expect(startingDesign(key)['settings'], reportCardDefaults(), reason: key);
    }
    normalizeDesign({
      'format': 1, 'product': 'report_card', 'template': 'classic',
      'settings': {'header': {'motto': true}, 'labels': {'ca': 'C.A.'}},
    });
    expect((reportCardDefaults()['header']! as Map)['motto'], isFalse);
  });

  test('a refusal says what is wrong, in words a person can act on', () {
    expect(
      () => normalizeDesign({'format': 1, 'product': 'report_card', 'template': 'classic', 'settings': {'fontSize': 6}}),
      throwsA(isA<DesignRejected>().having((e) => e.message, 'message', contains('fontSize'))),
    );
  });

  test('a complete design reads as plain values for drawing it', () {
    final design = ReportCardDesign.of(_json('test/fixtures/designs/report_card_clean_own.json'));
    expect(design.template, 'clean');
    expect(design.layout.headerLogoMm, 22);
    expect(design.label('subject'), isNotEmpty);
    expect(design.signatures.length, lessThanOrEqualTo(maxDesignSignatures));
    expect(() => ReportCardDesign.of({'format': 2}), throwsA(isA<DesignRejected>()));
  });
}
