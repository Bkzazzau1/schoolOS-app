import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/pdf/pdf_fonts.dart';
import '../../administrator/domain/report_card_models.dart';
import 'design_format.dart';
import 'print_look.dart';

/// A report card drawn from a design, the school's look and the card's own contents: the app's copy of the server's
/// layout (schoolOS_backend apps/designs/html/report_card.html), so a card printed offline looks like the school's
/// official copy. The server's copy is still the official one: it alone carries the QR code that checks it.
///
/// What it shows comes only from the card: marks, grades, the average, the position, attendance and comments are
/// printed exactly as the card holds them. The design decides how it looks and which optional parts show.
///
/// A card synced before the server sent its session and grading key prints without the session and with
/// [standardGradingKey]. [sample] marks a preview with a made-up pupil.
Future<Uint8List> buildDesignedReportCardPdf({
  required ReportCardDesign design,
  required PrintLook look,
  required ReportCard card,
  Uint8List? passport,
  bool sample = false,
}) async {
  final session = card.session;
  final gradingKey = card.gradingKey;
  final base = await skulgenPdfTheme();
  final theme = base.copyWith(
    defaultTextStyle: base.defaultTextStyle.copyWith(fontSize: 9.5, color: _ink, lineSpacing: 1.6),
  );
  final main = PdfColor.fromInt(look.mainArgb);
  final accent = PdfColor.fromInt(look.accentArgb);
  final classic = design.template == 'classic';
  final logo = design.header('logo') ? _image(look.logo) : null;
  final photo = design.shows('photo') ? _image(passport) : null;
  final hasParts = card.subjects.any((line) => line.hasParts);
  final key = design.shows('gradingKey') ? gradingKey ?? standardGradingKey : const <(String, int)>[];

  final banner = sample
      ? "SAMPLE - not a real pupil's report card"
      : card.state == ReportCardState.released
          ? ''
          : 'NOT YET RELEASED - ${card.state.name.toUpperCase()}';
  final position = design.shows('position') && card.classPosition != null
      ? (card.classSize != null && card.classSize! > 0 ? '${card.classPosition} of ${card.classSize}' : '${card.classPosition}')
      : '';

  final doc = pw.Document(theme: theme, title: '${design.title} - ${card.studentName} - ${card.term}');
  doc.addPage(
    pw.MultiPage(
      pageTheme: pw.PageTheme(
        pageFormat: PdfPageFormat.a4,
        // Locked for every design: the page and its safe margins.
        margin: const pw.EdgeInsets.fromLTRB(14 * _mm, 14 * _mm, 14 * _mm, 10 * _mm),
        theme: theme,
        buildBackground: (context) => _watermark(design, look, main) ?? pw.SizedBox(),
      ),
      footer: (context) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 3 * _mm),
        child: pw.Text('Page ${context.pageNumber} of ${context.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: _grey)),
      ),
      build: (context) => [
        _band(design, look, card, session, logo, main, classic),
        if (banner.isNotEmpty)
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 3 * _mm),
            padding: const pw.EdgeInsets.symmetric(horizontal: 3 * _mm, vertical: 2 * _mm),
            decoration: const pw.BoxDecoration(color: _bannerBack, borderRadius: pw.BorderRadius.all(pw.Radius.circular(1.5 * _mm))),
            child: pw.Text(banner, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: _bannerInk)),
          ),
        pw.SizedBox(height: 5 * _mm),
        _pupil(design, card, session, photo),
        pw.SizedBox(height: 5 * _mm),
        if (!classic) pw.Container(height: 1.2, color: main),
        _results(design, card, hasParts, accent),
        pw.SizedBox(height: 4 * _mm),
        pw.Row(children: [
          pw.Expanded(
            child: pw.Text(
              '${design.label('average')}: ${card.overallAverage == null ? '-' : '${_whole(card.overallAverage!)}%'}'
              '${card.overallGrade.isEmpty ? '' : ' (${card.overallGrade})'}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
          if (position.isNotEmpty)
            pw.Text('${design.label('position')}: $position', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        ]),
        for (final (heading, words) in [
          (design.label('teacherComment'), card.classTeacherComment),
          (design.label('headComment'), card.principalComment),
        ])
          if (words.trim().isNotEmpty) ...[
            pw.SizedBox(height: 4 * _mm),
            // A comment stays with its heading, moving to the next page whole, as on the server; only one too long
            // for any page flows on from one page to the next.
            if (words.trim().length <= _wholeCommentLetters)
              pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text(heading, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: main)),
                pw.SizedBox(height: 0.8 * _mm),
                pw.Text(words.trim()),
              ])
            else ...[
              pw.Text(heading, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: main)),
              pw.SizedBox(height: 0.8 * _mm),
              pw.Text(words.trim()),
            ],
          ],
        if (key.isNotEmpty) ...[
          pw.SizedBox(height: 4 * _mm),
          pw.RichText(
            text: pw.TextSpan(style: const pw.TextStyle(fontSize: 8, color: _keyInk), children: [
              for (final (index, (grade, band)) in gradingKeyBands(key).indexed) ...[
                if (index > 0) const pw.TextSpan(text: ' · '),
                pw.TextSpan(text: grade, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                pw.TextSpan(text: ' $band'),
              ],
            ]),
          ),
        ],
        if (look.signatures.isNotEmpty) ...[
          pw.SizedBox(height: 8 * _mm),
          _signatures(look.signatures),
        ],
        ..._closing(design, card),
      ],
    ),
  );
  return doc.save();
}

/// The grades and the lowest mark of each that SkulGen grades with today (the server's
/// apps/assessments/services.py grade_bands()), for a card synced before it carried its own.
const standardGradingKey = [('A', 70), ('B', 60), ('C', 50), ('D', 45), ('E', 40), ('F', 0)];

/// "A 70-100", "B 60-69", ...: each grade with its band, as the server prints them.
List<(String, String)> gradingKeyBands(List<(String, int)> key) {
  final out = <(String, String)>[];
  var ceiling = 100;
  for (final (grade, lowest) in key) {
    out.add((grade, '$lowest-$ceiling'));
    ceiling = lowest - 1;
  }
  return out;
}

/// The subjects the design names first, in its order, then the rest as compiled or alphabetically (the server's
/// ordered_subjects).
List<ReportCardSubjectLine> orderedSubjects(List<ReportCardSubjectLine> subjects, ReportCardDesign design) {
  final rank = {for (final (position, name) in design.subjectsFirst.indexed) name.toLowerCase(): position};
  final named = subjects.where((s) => rank.containsKey(s.subject.toLowerCase())).toList()
    ..sort((a, b) => rank[a.subject.toLowerCase()]!.compareTo(rank[b.subject.toLowerCase()]!));
  final rest = subjects.where((s) => !rank.containsKey(s.subject.toLowerCase())).toList();
  if (design.subjectOrder == 'alphabetical') rest.sort((a, b) => a.subject.toLowerCase().compareTo(b.subject.toLowerCase()));
  return [...named, ...rest];
}

const _mm = PdfPageFormat.mm;

/// A comment up to this long always fits on one page with room to spare, so it is kept whole.
const _wholeCommentLetters = 1500;
const _ink = PdfColor.fromInt(0xFF1A1A1A);
const _grey = PdfColor.fromInt(0xFF555555);
const _soft = PdfColor.fromInt(0xFF333333);
const _keyInk = PdfColor.fromInt(0xFF444444);
const _rule = PdfColor.fromInt(0xFF9AA0A6);
const _bannerBack = PdfColor.fromInt(0xFFFDE7E7);
const _bannerInk = PdfColor.fromInt(0xFF8A1C1C);

int _whole(double value) => value.round();

pw.ImageProvider? _image(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  try {
    return pw.MemoryImage(bytes);
  } catch (_) {
    return null; // a picture the PDF cannot read never stops a card printing
  }
}

pw.Widget? _watermark(ReportCardDesign design, PrintLook look, PdfColor main) {
  pw.Widget? mark;
  if (design.watermark == 'logo') {
    final logo = _image(look.logo);
    if (logo != null) mark = pw.Image(logo, width: watermarkLogoMm * _mm, height: watermarkLogoMm * _mm, fit: pw.BoxFit.contain);
  } else if (design.watermark == 'schoolName') {
    mark = pw.Padding(
      padding: const pw.EdgeInsets.only(top: 40 * _mm),
      child: pw.Transform.rotate(
        angle: math.pi / 6,
        child: pw.Text(look.schoolName,
            textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 48, fontWeight: pw.FontWeight.bold, color: main)),
      ),
    );
  }
  if (mark == null) return null;
  return pw.FullPage(
    ignoreMargins: true,
    child: pw.Padding(
      padding: const pw.EdgeInsets.only(top: 75 * _mm),
      child: pw.Align(alignment: pw.Alignment.topCenter, child: pw.Opacity(opacity: 0.07, child: mark)),
    ),
  );
}

pw.Widget _band(
  ReportCardDesign design,
  PrintLook look,
  ReportCard card,
  String session,
  pw.ImageProvider? logo,
  PdfColor main,
  bool classic,
) {
  final words = classic ? PdfColors.white : main;
  final small = classic ? PdfColors.white : _soft;
  final logoSize = design.layout.headerLogoMm * _mm;
  final contacts = design.header('contacts') ? look.contacts.join(' · ') : '';
  final row = pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
    if (logo != null)
      pw.Padding(
        padding: const pw.EdgeInsets.only(right: 4 * _mm),
        child: pw.SizedBox(width: logoSize, height: logoSize, child: pw.Image(logo, fit: pw.BoxFit.contain)),
      ),
    pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(look.schoolName, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: words)),
        if (design.header('motto') && look.motto.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 1 * _mm),
            child: pw.Text(look.motto, style: pw.TextStyle(fontSize: 9, color: small)),
          ),
        if (design.header('address') && look.address.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 0.5 * _mm),
            child: pw.Text(look.address, style: pw.TextStyle(fontSize: 8, color: small)),
          ),
        if (contacts.isNotEmpty)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 0.5 * _mm),
            child: pw.Text(contacts, style: pw.TextStyle(fontSize: 8, color: small)),
          ),
      ]),
    ),
    pw.SizedBox(
      width: 48 * _mm,
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
        pw.Text(design.title, textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold, color: words)),
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 1 * _mm),
          child: pw.Text(session.isEmpty ? card.term : '${card.term} · $session',
              textAlign: pw.TextAlign.right, style: pw.TextStyle(fontSize: 8.5, color: words)),
        ),
      ]),
    ),
  ]);
  return classic
      ? pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 5 * _mm, vertical: 4 * _mm),
          decoration: pw.BoxDecoration(color: main, borderRadius: const pw.BorderRadius.all(pw.Radius.circular(2 * _mm))),
          child: row,
        )
      : pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 3 * _mm),
          decoration: pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(color: main, width: 1.2))),
          child: row,
        );
}

pw.Widget _pupil(ReportCardDesign design, ReportCard card, String session, pw.ImageProvider? photo) {
  pw.Widget fact(String label, String value) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 0.6 * _mm),
        child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.SizedBox(width: 34 * _mm, child: pw.Text(label, style: const pw.TextStyle(color: _grey))),
          pw.Expanded(child: pw.Text(value, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
        ]),
      );
  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
    pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        fact('Student', card.studentName),
        if (design.shows('admissionNumber') && card.admissionNumber.isNotEmpty) fact('Admission No.', card.admissionNumber),
        fact('Class', card.section.isEmpty ? card.className : '${card.className} (${card.section})'),
        if (session.isNotEmpty) fact('Session', session),
        fact('Term', card.term),
        if (design.shows('attendance') && card.attendancePercent != null)
          fact(design.label('attendance'), '${card.attendancePercent}%'),
      ]),
    ),
    if (photo != null)
      pw.Container(
        width: 30 * _mm,
        height: 40 * _mm,
        margin: const pw.EdgeInsets.only(left: 2 * _mm),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: const PdfColor.fromInt(0xFF888888), width: 0.6)),
        child: pw.Image(photo, fit: pw.BoxFit.cover),
      ),
  ]);
}

pw.Widget _results(ReportCardDesign design, ReportCard card, bool hasParts, PdfColor accent) {
  pw.Widget cell(String text, {bool head = false, bool centre = false}) => pw.Padding(
        padding: pw.EdgeInsets.symmetric(horizontal: 2 * _mm, vertical: (head ? 1.6 : 1.4) * _mm),
        child: pw.Text(text,
            textAlign: centre ? pw.TextAlign.center : pw.TextAlign.left,
            style: head ? pw.TextStyle(fontWeight: pw.FontWeight.bold, color: _ink) : null),
      );
  final number = pw.FixedColumnWidth(18 * _mm);
  final widths = <int, pw.TableColumnWidth>{
    0: const pw.FlexColumnWidth(),
    if (hasParts) ...{1: number, 2: number, 3: number, 4: pw.FixedColumnWidth(15 * _mm)}
    else ...{1: number, 2: pw.FixedColumnWidth(15 * _mm)},
  };
  final rows = orderedSubjects(card.subjects, design);
  return pw.Table(
    border: pw.TableBorder.all(color: _rule, width: 0.5),
    columnWidths: widths,
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: accent),
        children: [
          cell(design.label('subject'), head: true),
          if (hasParts) ...[cell(design.label('ca'), head: true, centre: true), cell(design.label('exam'), head: true, centre: true)],
          cell(design.label('total'), head: true, centre: true),
          cell(design.label('grade'), head: true, centre: true),
        ],
      ),
      if (rows.isEmpty)
        pw.TableRow(children: [
          cell('No subjects on this report card yet.'),
          if (hasParts) ...[cell(''), cell('')],
          cell(''),
          cell(''),
        ]),
      for (final line in rows)
        pw.TableRow(children: [
          cell(line.subject),
          if (hasParts) ...[cell(line.caLabel, centre: true), cell(line.examLabel, centre: true)],
          cell(
            hasParts ? line.totalLabel : (line.percent == null ? 'Not recorded' : '${_whole(line.percent!)}%'),
            centre: true,
          ),
          cell(line.grade.isEmpty ? '-' : line.grade, centre: true),
        ]),
    ],
  );
}

pw.Widget _signatures(List<PrintSignature> signatures) {
  return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
    for (final signature in signatures)
      pw.Expanded(
        child: pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 4 * _mm),
          child: pw.Column(children: [
            pw.SizedBox(
              height: 16 * _mm,
              width: 45 * _mm,
              child: _image(signature.picture) == null
                  ? pw.SizedBox()
                  : pw.Image(_image(signature.picture)!, fit: pw.BoxFit.contain),
            ),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.only(top: 1 * _mm),
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: _soft, width: 0.6))),
              child: pw.Text(signature.caption, textAlign: pw.TextAlign.center, style: const pw.TextStyle(fontSize: 8.5)),
            ),
          ]),
        ),
      ),
  ]);
}

List<pw.Widget> _closing(ReportCardDesign design, ReportCard card) {
  final released = card.state == ReportCardState.released ? releasedOn(card.releasedAt) : '';
  if (design.footer.isEmpty && released.isEmpty) return const [];
  return [
    pw.SizedBox(height: 6 * _mm),
    if (design.footer.isNotEmpty) pw.Text(design.footer, style: const pw.TextStyle(fontSize: 8.5, color: _soft)),
    if (released.isNotEmpty)
      pw.Padding(
        padding: const pw.EdgeInsets.only(top: 2 * _mm),
        child: pw.Text('Released $released', style: const pw.TextStyle(fontSize: 8, color: PdfColor.fromInt(0xFF666666))),
      ),
  ];
}

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// "18 December 2026", on Nigerian time (West Africa Time, UTC+1, no summer time), as the server prints it.
String releasedOn(String? iso) {
  if (iso == null || iso.isEmpty) return '';
  final when = DateTime.tryParse(iso);
  if (when == null) return iso.length >= 10 ? iso.substring(0, 10) : iso;
  final local = when.isUtc || iso.endsWith('Z') || RegExp(r'[+-]\d\d:\d\d$').hasMatch(iso)
      ? when.toUtc().add(const Duration(hours: 1))
      : when;
  return '${local.day} ${_months[local.month - 1]} ${local.year}';
}
