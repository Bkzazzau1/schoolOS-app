import 'dart:typed_data';

import 'package:pdf/widgets.dart' as pw;

import '../../../core/appearance/school_theme.dart';
import '../../print/domain/brand_kit.dart';
import '../../print/domain/design_format.dart';
import '../../print/domain/print_look.dart';
import '../../print/domain/report_card_design_pdf.dart';
import 'report_card_models.dart';

/// Renders an already-compiled [ReportCard] as a real, printable PDF document - on the device, from
/// data already synced locally, so this works even without a live connection. Every field here is
/// real and already reachable by whoever is allowed to see this card (apps/report_cards/visibility.py
/// on the server, mirrored by each role's own repository); nothing is invented for the document.
///
/// It is drawn with the school's published design and look when given ([design], [look]: see
/// designedCardFor in features/print), in the same layout as the server's official copy; otherwise with the
/// classic template in SkulGen's colours.
///
/// A report card that is not yet [ReportCardState.released] can still be rendered (useful for an
/// Administrator previewing one before release), but carries a visible "NOT YET RELEASED" notice so
/// it is never mistaken for the school's official copy.
///
/// [passport] is the student's passport photograph (JPEG or PNG bytes). It is printed beside their
/// details when given; a picture the PDF cannot read is left out rather than failing the card.
Future<Uint8List> buildReportCardPdf({
  required ReportCard card,
  required String schoolName,
  Uint8List? logo,
  Uint8List? passport,
  ReportCardDesign? design,
  PrintLook? look,
}) {
  final chosen = design ?? ReportCardDesign(startingDesign());
  return buildDesignedReportCardPdf(
    design: chosen,
    look: look ??
        PrintLook.of(schoolName: schoolName, design: chosen, kit: const BrandKit(), theme: skulgenSchoolTheme, logo: logo),
    card: card,
    passport: passport,
  );
}

/// [bytes] as a picture the PDF can draw, or null when there are none or they are not a JPEG or PNG
/// the PDF library can read - a missing picture must never stop a document from printing.
pw.ImageProvider? pdfImageOrNull(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  try {
    return pw.MemoryImage(bytes);
  } catch (_) {
    return null;
  }
}
