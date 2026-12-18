/// A change figure for the Principal's screens.
///
/// No screen compares one period with another yet, so every trend arrives as
/// zero. A dash says "nothing to compare" honestly; "0%" would read as a
/// measured result of no change.
String principalTrendLabel(num trend) {
  if (trend == 0) return '—';
  return '${trend > 0 ? '+' : ''}$trend%';
}
