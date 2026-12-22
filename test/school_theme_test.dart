import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/appearance/school_theme.dart';

void main() {
  test("SkulGen's own colours come first, then the original five keep their ids and colours, and many more are offered", () {
    expect(schoolThemePresets.first.id, 'skulgen');
    expect(schoolThemePresets.skip(1).take(5).map((theme) => theme.id).toList(), ['forest', 'ocean', 'violet', 'rose', 'amber']);
    expect(schoolThemePresets.length, greaterThanOrEqualTo(25));
    expect({for (final t in schoolThemePresets) t.id}.length, schoolThemePresets.length);

    expect(schoolThemeById('forest').darkArgb, 0xFF153D34);
    expect(schoolThemeById('forest').accentArgb, 0xFFC9F28D);
    expect(schoolThemeById('ocean').darkArgb, 0xFF152B4D);
    expect(schoolThemeById('ocean').accentArgb, 0xFFA8D7FF);
    expect(schoolThemeById('amber').darkArgb, 0xFF44301A);
    expect(schoolThemeById('amber').accentArgb, 0xFFFFDF9E);
  });

  test('every ready-made theme is readable: white text on the main colour, and an accent that stands out', () {
    for (final t in schoolThemePresets) {
      expect(colourProblem(darkArgb: t.darkArgb, accentArgb: t.accentArgb), isNull, reason: t.id);
    }
  });

  test("a school that has not chosen, or a theme this app does not know, wears SkulGen's own colours", () {
    expect(schoolThemeById(null).id, 'skulgen');
    expect(schoolThemeById('not-a-theme').id, 'skulgen');
    expect(schoolThemeFromPayload(null).id, 'skulgen');
  });

  test('theme serialization exposes stable school setting values', () {
    expect(schoolThemeById('ocean').toJson(), {
      'themeId': 'ocean',
      'name': 'Ocean',
      'darkArgb': 0xFF152B4D,
      'accentArgb': 0xFFA8D7FF,
    });
  });

  test('the owner own colours come back from a saved record, and a broken record falls back safely', () {
    final custom = schoolThemeFromPayload({'themeId': 'custom', 'primaryArgb': 0xFF112233, 'accentArgb': 0xFFEEDDCC});
    expect(custom.isCustom, isTrue);
    expect(custom.darkArgb, 0xFF112233);
    expect(custom.accentArgb, 0xFFEEDDCC);
    expect(schoolThemeFromPayload({'themeId': 'custom'}).id, 'skulgen');
  });

  test('colour codes are read with or without the hash and refuse anything else', () {
    expect(parseHexColour('#1A2B3C'), 0xFF1A2B3C);
    expect(parseHexColour('1a2b3c'), 0xFF1A2B3C);
    expect(parseHexColour(' #1A2B3C '), 0xFF1A2B3C);
    expect(parseHexColour('#12345'), isNull);
    expect(parseHexColour('red'), isNull);
    expect(hexOf(0xFF1A2B3C), '#1A2B3C');
  });

  test('a main colour too light for white words, a dark accent, or an accent too close to the main colour is explained', () {
    expect(colourProblem(darkArgb: 0xFFFFFF00, accentArgb: 0xFF000000), contains('too light'));
    // Bright red passed the old 3:1 rule, but white button words on it fall short of 4.5:1.
    expect(colourProblem(darkArgb: 0xFFE53935, accentArgb: 0xFFFFD9DE), contains('too light'));
    expect(colourProblem(darkArgb: 0xFF153D34, accentArgb: 0xFF163E35), contains('too dark'));
    expect(colourProblem(darkArgb: 0xFF000000, accentArgb: 0xFF555555), contains('too dark'));
    expect(colourProblem(darkArgb: 0xFF1769AA, accentArgb: 0xFF7FAFD6), contains('too close'));
    expect(colourProblem(darkArgb: 0xFF153D34, accentArgb: 0xFFC9F28D), isNull);
  });
}
