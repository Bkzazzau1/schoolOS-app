import 'package:flutter/material.dart';

import '../../app/theme.dart';
import 'school_theme.dart';

/// Near-black, for text on the school's light colours when the main colour itself is not dark enough to read.
const schoolInk = Color(0xFF15171C);

/// Warnings and "needs attention": one steady amber for every school, so a warning never takes on a school's colour
/// (it used to be a generated third colour - mauve for a navy school, teal for a red one).
const _amber = Color(0xFF7A5900);
const _onAmber = Colors.white;
const _amberContainer = Color(0xFFFFDEA6);
const _onAmberContainer = Color(0xFF271900);

/// White or near-black, whichever is easier to read on [background]; [prefer] (the school's main colour, say) when
/// it is readable enough (4.5:1, the standard for ordinary text).
Color readableOn(Color background, {Color? prefer}) {
  final bg = background.toARGB32();
  if (prefer != null && contrastRatio(prefer.toARGB32(), bg) >= 4.5) return prefer;
  return contrastRatio(0xFFFFFFFF, bg) >= contrastRatio(schoolInk.toARGB32(), bg) ? Colors.white : schoolInk;
}

/// The whole colour scheme for a school's two colours.
///
/// - The main colour is the bars (the side menu and the top bar of every role's screen) and the buttons.
/// - The accent is everything picked or highlighted: the menu item you are on, chosen chips and tabs, tonal buttons.
/// - Pale panels are a tint of the main colour itself, so two schools with different main colours look different.
/// - Greys stay grey: the neutrals keep the main colour's own colourfulness instead of having some invented.
ColorScheme schoolColorScheme({required int mainArgb, required int accentArgb}) {
  final main = Color(mainArgb), accent = Color(accentArgb);
  final base = ColorScheme.fromSeed(seedColor: main, dynamicSchemeVariant: DynamicSchemeVariant.fidelity);
  // The accent's own hue, dark enough to be text or an icon on white (the accent itself is light).
  final accentInk = ColorScheme.fromSeed(seedColor: accent, dynamicSchemeVariant: DynamicSchemeVariant.fidelity).primary;
  final mainTint = Color.lerp(main, Colors.white, 0.88)!;
  return base.copyWith(
    primary: main,
    onPrimary: readableOn(main),
    primaryContainer: mainTint,
    onPrimaryContainer: readableOn(mainTint, prefer: main),
    secondary: accentInk,
    onSecondary: readableOn(accentInk),
    secondaryContainer: accent,
    onSecondaryContainer: readableOn(accent, prefer: main),
    tertiary: _amber,
    onTertiary: _onAmber,
    tertiaryContainer: _amberContainer,
    onTertiaryContainer: _onAmberContainer,
    surfaceTint: main,
  );
}

/// The theme for the school's coloured band - a role's side menu, its mobile menu and its top bar: the main colour
/// behind, white (or near-black) words and icons on it, and the accent on whatever is picked.
ThemeData schoolChromeTheme(ThemeData theme) {
  final s = theme.colorScheme;
  final band = s.primary, on = s.onPrimary;
  final picked = s.secondaryContainer, onPicked = s.onSecondaryContainer;
  Color lift(double amount) => Color.alphaBlend(on.withValues(alpha: amount), band);
  final chrome = s.copyWith(
    surface: band,
    onSurface: on,
    onSurfaceVariant: on.withValues(alpha: 0.8),
    surfaceContainerLowest: lift(0.03),
    surfaceContainerLow: lift(0.06),
    surfaceContainer: lift(0.09),
    surfaceContainerHigh: lift(0.12),
    surfaceContainerHighest: lift(0.15),
    primary: picked,
    onPrimary: onPicked,
    primaryContainer: picked,
    onPrimaryContainer: onPicked,
    secondaryContainer: picked,
    onSecondaryContainer: onPicked,
    outline: on.withValues(alpha: 0.5),
    outlineVariant: on.withValues(alpha: 0.18),
    surfaceTint: Colors.transparent,
  );
  final built = buildSkulGenTheme(chrome);
  return built.copyWith(
    // Dialogs and menus opened from the band are ordinary light ones, as everywhere else.
    dialogTheme: theme.dialogTheme,
    popupMenuTheme: theme.popupMenuTheme,
    bottomSheetTheme: theme.bottomSheetTheme,
    listTileTheme: built.listTileTheme.copyWith(
      textColor: on,
      iconColor: on.withValues(alpha: 0.85),
      selectedColor: onPicked,
      selectedTileColor: picked,
    ),
    iconTheme: IconThemeData(color: on.withValues(alpha: 0.85)),
  );
}

/// Paints [child] - a side menu, a drawer's contents, a top bar - in the school's main colour.
class SchoolBand extends StatelessWidget {
  const SchoolBand({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final chrome = schoolChromeTheme(Theme.of(context));
    return Theme(
      data: chrome,
      child: Material(
        color: chrome.colorScheme.surface,
        textStyle: chrome.textTheme.bodyMedium,
        // Its own list-tile colours, nearer than any a drawer or page puts above it (those win over the theme's).
        child: ListTileTheme(
          data: chrome.listTileTheme,
          child: IconTheme.merge(data: chrome.iconTheme, child: child),
        ),
      ),
    );
  }

  /// A role's top bar, in the school's main colour.
  static PreferredSizeWidget appBar(BuildContext context, AppBar bar) =>
      PreferredSize(preferredSize: bar.preferredSize, child: Theme(data: schoolChromeTheme(Theme.of(context)), child: bar));
}

/// A role's side menu on a wide screen, in the school's main colour.
class SchoolSideMenu extends StatelessWidget {
  const SchoolSideMenu({super.key, required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) => SchoolBand(child: SizedBox(width: width, child: child));
}

/// A role's menu on a phone (the one that slides in), in the school's main colour.
class SchoolDrawer extends StatelessWidget {
  const SchoolDrawer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Drawer(backgroundColor: Theme.of(context).colorScheme.primary, child: SchoolBand(child: child));
}

/// The words of a role's top bar on a phone: the theme's title style, in the colour that reads on the school's main
/// colour. (A bar's own foreground colour does not reach its title when the theme gives the title a style.)
TextStyle? schoolBarTitleStyle(BuildContext context) {
  final theme = Theme.of(context);
  return theme.appBarTheme.titleTextStyle?.copyWith(color: theme.colorScheme.onPrimary);
}
