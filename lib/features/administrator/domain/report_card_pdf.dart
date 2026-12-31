import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/pdf/pdf_fonts.dart';
import 'report_card_models.dart';

/// Renders an already-compiled [ReportCard] as a real, printable PDF document - on the device, from
/// data already synced locally, so this works even without a live connection. Every field here is
/// real and already reachable by whoever is allowed to see this card (apps/report_cards/visibility.py
/// on the server, mirrored by each role's own repository); nothing is invented for the document.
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
}) async {
  final doc = pw.Document(theme: await skulgenPdfTheme());
  final logoImage = pdfImageOrNull(logo);
  final passportImage = pdfImageOrNull(passport);
  // Cards compiled before the server kept CA and exam apart have only a total: print those as they always were.
  final showParts = card.subjects.any((line) => line.hasParts);

  doc.addPage(
    // Several pages when it needs them: a card with many subjects or long comments is never cut off.
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      build: (context) => [
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text(schoolName, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.Text('Term Report Card', style: const pw.TextStyle(fontSize: 12, color: PdfColors.grey700)),
            ]),
            if (logoImage != null) pw.Image(logoImage, width: 52, height: 52),
          ],
        ),
        if (card.state != ReportCardState.released) ...[
          pw.SizedBox(height: 10),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: pw.BoxDecoration(color: PdfColors.red100, borderRadius: pw.BorderRadius.circular(4)),
            child: pw.Text(
              'NOT YET RELEASED - ${reportCardStateLabel(card.state).toUpperCase()}',
              style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold, color: PdfColors.red900),
            ),
          ),
        ],
        pw.SizedBox(height: 14),
        pw.Divider(color: PdfColors.grey400),
        pw.SizedBox(height: 10),
        pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  _kv('Student', card.studentName),
                  _kv('Admission No.', card.admissionNumber),
                  _kv('Class', card.section.isEmpty ? card.className : '${card.className} (${card.section})'),
                  _kv('Term', card.term),
                  if (card.attendancePercent != null) _kv('Attendance', '${card.attendancePercent}%'),
                ],
              ),
            ),
            if (passportImage != null)
              pw.Container(
                width: 72,
                height: 96,
                margin: const pw.EdgeInsets.only(left: 12),
                decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.75)),
                child: pw.Image(passportImage, fit: pw.BoxFit.cover),
              ),
          ],
        ),
        pw.SizedBox(height: 16),
        pw.Table(
          border: pw.TableBorder.all(width: 0.5, color: PdfColors.grey500),
          columnWidths: showParts
              ? const {
                  0: pw.FlexColumnWidth(3),
                  1: pw.FlexColumnWidth(1.2),
                  2: pw.FlexColumnWidth(1.2),
                  3: pw.FlexColumnWidth(1),
                  4: pw.FlexColumnWidth(1),
                }
              : const {0: pw.FlexColumnWidth(3), 1: pw.FlexColumnWidth(1), 2: pw.FlexColumnWidth(1)},
          children: [
            pw.TableRow(
              repeat: true,
              decoration: const pw.BoxDecoration(color: PdfColors.grey300),
              children: [
                _cell('Subject', bold: true),
                if (showParts) ...[
                  _cell('CA', bold: true),
                  _cell('Exam', bold: true),
                  _cell('Total', bold: true),
                ] else
                  _cell('Score', bold: true),
                _cell('Grade', bold: true),
              ],
            ),
            for (final line in card.subjects)
              pw.TableRow(children: [
                _cell(line.subject),
                if (showParts) ...[
                  _cell(line.caLabel),
                  _cell(line.examLabel),
                  _cell(line.totalLabel),
                ] else
                  _cell(line.percent == null ? 'Not recorded' : '${line.percent!.round()}%'),
                _cell(line.grade.isEmpty ? '-' : line.grade),
              ]),
          ],
        ),
        pw.SizedBox(height: 16),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(
              'Overall average: ${card.overallAverage?.round() ?? '-'}%'
              '${card.overallGrade.isEmpty ? '' : ' (${card.overallGrade})'}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            if (card.classPosition != null) pw.Text('Position: ${card.classPosition} of ${card.classSize}'),
          ],
        ),
        if (card.classTeacherComment.isNotEmpty) ...[
          pw.SizedBox(height: 16),
          pw.Text("Class teacher's comment", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(card.classTeacherComment),
        ],
        if (card.principalComment.isNotEmpty) ...[
          pw.SizedBox(height: 12),
          pw.Text("Principal's comment", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(card.principalComment),
        ],
        if (card.releasedAt != null) ...[
          pw.SizedBox(height: 24),
          pw.Text(
            'Released ${card.releasedAt!.split('T').first}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ],
      ],
    ),
  );
  return doc.save();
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

pw.Widget _kv(String label, String value) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.SizedBox(width: 100, child: pw.Text(label, style: const pw.TextStyle(color: PdfColors.grey700))),
        pw.Expanded(child: pw.Text(value, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
      ]),
    );

pw.Widget _cell(String text, {bool bold = false}) => pw.Padding(
      padding: const pw.EdgeInsets.all(6),
      child: pw.Text(text, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
    );
