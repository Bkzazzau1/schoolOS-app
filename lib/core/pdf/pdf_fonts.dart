import 'package:flutter/services.dart' show ByteData, rootBundle;
import 'package:pdf/widgets.dart' as pw;

/// The font of every document SkulGen prints: Noto Sans (assets/fonts, SIL Open Font License,
/// assets/fonts/NotoSans-OFL.txt).
///
/// The PDF library's built-in Helvetica has none of the letters of many Nigerian names - Hausa ɓ ɗ ƙ,
/// Yoruba ẹ ọ ṣ - nor the naira sign, so a pupil called Ƙasimu printed as "asimu". Noto Sans has them
/// all. Only the letters a document uses are embedded in it, so documents stay small.
///
/// Each document gets fonts of its own, made from font files read once. What is remembered is the
/// files, never a pending load: a Future belongs to the zone it was made in, and one remembered from
/// a zone that is gone (a finished widget test) would never finish for the next caller.
Future<pw.ThemeData> skulgenPdfTheme() async {
  final regular = pw.Font.ttf(_regular ??= await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
  final bold = pw.Font.ttf(_bold ??= await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  // No italic file: slanted text prints upright rather than in Helvetica without the letters.
  return pw.ThemeData.withFont(base: regular, bold: bold, italic: regular, boldItalic: bold);
}

ByteData? _regular;
ByteData? _bold;
