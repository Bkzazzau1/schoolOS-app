import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/pdf/pdf_fonts.dart';
import 'report_card_pdf.dart' show pdfImageOrNull;

/// What goes on one student's identity card - only what identifies them to
/// the school. Nothing about their health, family, fees or date of birth.
class StudentIdCard {
  const StudentIdCard({
    required this.name,
    required this.className,
    required this.admissionNumber,
    required this.studentCode,
    this.passport,
  });

  final String name;
  final String className;
  final String admissionNumber;

  /// The student ID the school knows them by (e.g. PRI-2026-014).
  final String studentCode;

  /// The passport photograph (JPEG or PNG bytes); a blank box to paste one
  /// into when there is none yet.
  final Uint8List? passport;
}

/// The standard bank-card size (ISO/IEC 7810 ID-1), so the cards fit ordinary
/// card holders and lanyard sleeves.
const idCardWidth = 85.6 * PdfPageFormat.mm;
const idCardHeight = 53.98 * PdfPageFormat.mm;

/// Two across, five down on an A4 sheet.
const idCardsPerPage = 10;

const _columns = 2;
const _columnGap = 6 * PdfPageFormat.mm;
const _rowGap = 3 * PdfPageFormat.mm;

const _navy = PdfColor.fromInt(0xFF091428);
const _cyan = PdfColor.fromInt(0xFF16CCE8);
const _emerald = PdfColor.fromInt(0xFF0BB88B);

/// Renders [cards] as printable student identity cards, ten to an A4 page,
/// each outlined to cut along. Built on the device from records already on it.
Future<Uint8List> buildStudentIdCardsPdf({
  required String schoolName,
  required List<StudentIdCard> cards,
  Uint8List? logo,
}) async {
  final doc = pw.Document(title: 'Student ID cards - $schoolName', theme: await skulgenPdfTheme());
  final logoImage = pdfImageOrNull(logo);
  final pageWidth = PdfPageFormat.a4.width;
  final pageHeight = PdfPageFormat.a4.height;
  const rows = idCardsPerPage ~/ _columns;
  final sideMargin = (pageWidth - _columns * idCardWidth - (_columns - 1) * _columnGap) / 2;
  final topMargin = (pageHeight - rows * idCardHeight - (rows - 1) * _rowGap) / 2;

  final pages = [
    for (var start = 0; start < cards.length; start += idCardsPerPage) cards.skip(start).take(idCardsPerPage).toList(),
  ];
  for (final page in pages.isEmpty ? [<StudentIdCard>[]] : pages) {
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: pw.EdgeInsets.symmetric(horizontal: sideMargin, vertical: topMargin),
        build: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            for (var row = 0; row * _columns < page.length; row++) ...[
              if (row > 0) pw.SizedBox(height: _rowGap),
              pw.Row(
                children: [
                  for (var column = 0; column < _columns && row * _columns + column < page.length; column++) ...[
                    if (column > 0) pw.SizedBox(width: _columnGap),
                    _card(page[row * _columns + column], schoolName, logoImage),
                  ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
  return doc.save();
}

pw.Widget _card(StudentIdCard card, String schoolName, pw.ImageProvider? logo) {
  final passport = pdfImageOrNull(card.passport);
  final showCode = card.studentCode.trim().isNotEmpty && card.studentCode.trim() != card.admissionNumber.trim();
  return pw.Container(
    width: idCardWidth,
    height: idCardHeight,
    decoration: pw.BoxDecoration(
      color: PdfColors.white,
      border: pw.Border.all(color: PdfColors.grey400, width: 0.5),
    ),
    child: pw.Column(
      children: [
        pw.Container(
          height: 34,
          color: _navy,
          padding: const pw.EdgeInsets.symmetric(horizontal: 8),
          child: pw.Row(
            children: [
              if (logo != null) ...[
                pw.Image(logo, width: 24, height: 24),
                pw.SizedBox(width: 6),
              ],
              pw.Expanded(
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      schoolName.toUpperCase(),
                      maxLines: 2,
                      style: pw.TextStyle(color: PdfColors.white, fontSize: 8, fontWeight: pw.FontWeight.bold),
                    ),
                    pw.SizedBox(height: 1.5),
                    pw.Text(
                      'STUDENT IDENTITY CARD',
                      style: pw.TextStyle(color: _cyan, fontSize: 5.5, fontWeight: pw.FontWeight.bold, letterSpacing: 0.8),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        pw.Expanded(
          child: pw.Padding(
            padding: const pw.EdgeInsets.fromLTRB(8, 7, 8, 5),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: 60,
                  height: 80,
                  decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey500, width: 0.6)),
                  alignment: pw.Alignment.center,
                  child: passport != null
                      ? pw.Image(passport, width: 60, height: 80, fit: pw.BoxFit.cover)
                      : pw.Text(
                          'PASSPORT\nPHOTOGRAPH',
                          textAlign: pw.TextAlign.center,
                          style: const pw.TextStyle(fontSize: 5, color: PdfColors.grey500),
                        ),
                ),
                pw.SizedBox(width: 9),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        card.name,
                        maxLines: 2,
                        style: pw.TextStyle(fontSize: 9.5, fontWeight: pw.FontWeight.bold, color: _navy),
                      ),
                      pw.SizedBox(height: 5),
                      _field('Class', card.className),
                      _field('Adm. No.', card.admissionNumber),
                      if (showCode) _field('Student ID', card.studentCode),
                      pw.Spacer(),
                      pw.Container(width: 70, height: 0.5, color: PdfColors.grey600),
                      pw.SizedBox(height: 1.5),
                      pw.Text('Authorised signature', style: const pw.TextStyle(fontSize: 5, color: PdfColors.grey600)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        pw.Container(
          height: 11,
          color: _emerald,
          alignment: pw.Alignment.center,
          padding: const pw.EdgeInsets.symmetric(horizontal: 8),
          child: pw.Text(
            'If found, please return to the school.',
            maxLines: 1,
            style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.white),
          ),
        ),
      ],
    ),
  );
}

pw.Widget _field(String label, String value) => pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 2.5),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(
            width: 38,
            child: pw.Text(label.toUpperCase(), style: const pw.TextStyle(fontSize: 5.5, color: PdfColors.grey700)),
          ),
          pw.Expanded(
            child: pw.Text(
              value.trim().isEmpty ? '-' : value,
              maxLines: 1,
              style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
            ),
          ),
        ],
      ),
    );
