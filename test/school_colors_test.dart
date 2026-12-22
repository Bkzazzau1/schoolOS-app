import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/app/theme.dart';
import 'package:schoolos_app/core/appearance/school_colors.dart';
import 'package:schoolos_app/core/appearance/school_theme.dart';

double ratio(Color a, Color b) => contrastRatio(a.toARGB32(), b.toARGB32());

ColorScheme schemeOf(SchoolThemePreset t) => schoolColorScheme(mainArgb: t.darkArgb, accentArgb: t.accentArgb);

void main() {
  group('a school\'s colours become the app\'s colours', () {
    test('the main colour is the buttons and bars, the accent is whatever is picked', () {
      final navyGold = schemeOf(schoolThemeById('navy-gold'));
      expect(navyGold.primary, const Color(0xFF0F2247));
      // Gold is what a picked chip, tab, tonal button or menu item wears - before, it reached almost nothing.
      expect(navyGold.secondaryContainer, const Color(0xFFF2C94C));
    });

    test('every ready-made theme is readable everywhere its colours carry words', () {
      for (final t in schoolThemePresets) {
        final s = schemeOf(t);
        expect(ratio(s.onPrimary, s.primary), greaterThanOrEqualTo(4.5), reason: '${t.id}: words on the main colour');
        expect(ratio(s.onSecondaryContainer, s.secondaryContainer), greaterThanOrEqualTo(4.5), reason: '${t.id}: words on the accent');
        expect(ratio(s.onPrimaryContainer, s.primaryContainer), greaterThanOrEqualTo(4.5), reason: '${t.id}: words on a pale panel');
        expect(ratio(s.secondary, s.surface), greaterThanOrEqualTo(3), reason: '${t.id}: the accent as an icon on the page');
      }
    });

    test('words on a light accent are the main colour when it reads well, and near-black when it does not', () {
      expect(schemeOf(schoolThemeById('navy-gold')).onSecondaryContainer, const Color(0xFF0F2247));
      // Burnt orange on peach is only 4.1:1, so near-black is used instead.
      expect(schemeOf(schoolThemeById('sunset')).onSecondaryContainer, schoolInk);
    });

    test('schools that share a main colour still look different: their accent differs', () {
      final accents = {for (final id in ['navy-gold', 'navy-red', 'ocean', 'royal']) schemeOf(schoolThemeById(id)).secondaryContainer};
      expect(accents.length, 4);
      final panels = {for (final id in ['rose', 'crimson', 'maroon']) schemeOf(schoolThemeById(id)).primaryContainer};
      expect(panels.length, 3);
    });

    test('greys stay grey: Graphite does not turn blue', () {
      final graphite = schemeOf(schoolThemeById('graphite'));
      // How far apart its red, green and blue are: 0 is a pure grey. (Before, Graphite's pale panels were baby blue, 52.)
      int colourfulness(Color c) {
        final channels = [(c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round()];
        return channels.reduce((a, b) => a > b ? a : b) - channels.reduce((a, b) => a < b ? a : b);
      }

      for (final c in [graphite.primaryContainer, graphite.surface, graphite.outlineVariant, graphite.secondaryContainer]) {
        expect(colourfulness(c), lessThan(12), reason: '$c');
      }
    });

    test('warnings are one steady amber for every school', () {
      final tertiaries = {for (final t in schoolThemePresets) schemeOf(t).tertiary};
      expect(tertiaries.length, 1);
    });
  });

  group('the coloured menu', () {
    Future<void> pumpMenu(WidgetTester tester, String id) async {
      final t = schoolThemeById(id);
      await tester.pumpWidget(MaterialApp(
        theme: buildSkulGenTheme(schemeOf(t)),
        // A list-tile theme above the menu, as a drawer or page can have, must not win over the menu's own.
        home: ListTileTheme(
          data: const ListTileThemeData(iconColor: Colors.black, textColor: Colors.black),
          child: Scaffold(
            body: SchoolSideMenu(
              width: 280,
              child: ListView(children: const [
                ListTile(key: ValueKey('picked'), selected: true, leading: Icon(Icons.home, key: ValueKey('picked-icon')), title: Text('Home')),
                ListTile(key: ValueKey('other'), leading: Icon(Icons.payments, key: ValueKey('other-icon')), title: Text('Fees')),
              ]),
            ),
          ),
        ),
      ));
    }

    Color iconColour(WidgetTester tester, String key) =>
        tester.widget<RichText>(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(RichText))).text.style!.color!;

    Color textColour(WidgetTester tester, String text) =>
        tester.widget<RichText>(find.descendant(of: find.text(text), matching: find.byType(RichText))).text.style!.color!;

    testWidgets('is the main colour, with white words, and the picked item in the accent with readable words', (tester) async {
      await pumpMenu(tester, 'navy-gold');
      final s = schemeOf(schoolThemeById('navy-gold'));
      final band = tester.widget<Material>(find.descendant(of: find.byType(SchoolBand), matching: find.byType(Material)).first);
      expect(band.color, s.primary);
      expect(textColour(tester, 'Fees'), s.onPrimary);
      expect(iconColour(tester, 'other-icon').withValues(alpha: 1), s.onPrimary);
      expect(textColour(tester, 'Home'), s.onSecondaryContainer);
      expect(iconColour(tester, 'picked-icon'), s.onSecondaryContainer);
      final picked = tester.widget<ListTile>(find.byKey(const ValueKey('picked')));
      expect(ListTileTheme.of(tester.element(find.byKey(const ValueKey('picked')))).selectedTileColor, s.secondaryContainer);
      expect(picked.selectedTileColor, isNull); // the menu's own colour applies
    });

    testWidgets('works the same for a light-on-dark pair that needs near-black words on the accent', (tester) async {
      await pumpMenu(tester, 'sunset');
      expect(textColour(tester, 'Home'), schoolInk);
      expect(textColour(tester, 'Fees'), Colors.white);
    });
  });
}
