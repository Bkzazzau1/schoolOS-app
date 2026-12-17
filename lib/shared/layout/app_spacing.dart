/// Shared spacing scale, so paddings and gaps read as one consistent rhythm
/// across screens instead of ad hoc numbers picked per widget.
class AppSpacing {
  AppSpacing._();

  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Shared corner-radius scale, matched to the component shapes in
/// `lib/app/theme.dart` so cards, buttons, sheets and fields round off
/// consistently wherever a screen builds its own shape.
class AppRadius {
  AppRadius._();

  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double pill = 999;
}
