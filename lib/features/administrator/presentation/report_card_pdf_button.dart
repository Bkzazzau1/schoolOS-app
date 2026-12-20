import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/report_card_models.dart';
import '../domain/report_card_pdf.dart';
import 'pdf_printer.dart';
import 'student_passport.dart';

/// Opens the platform's print/share/save sheet for [card] as a real PDF, built
/// fresh on the device from data already synced locally - so this works
/// offline too. With a [membership] and a school server, the student's
/// passport photograph is fetched first and printed on the card; without one
/// (offline, none taken yet) the card prints without it.
class ReportCardPdfButton extends StatefulWidget {
  const ReportCardPdfButton({
    super.key,
    required this.card,
    required this.schoolName,
    this.membership,
    this.logo,
    this.label = 'Download PDF',
    this.printer = printPdfBytes,
  });

  final ReportCard card;
  final String schoolName;
  final SchoolMembership? membership;
  final Uint8List? logo;
  final String label;
  final PdfPrinter printer;

  @override
  State<ReportCardPdfButton> createState() => _ReportCardPdfButtonState();
}

class _ReportCardPdfButtonState extends State<ReportCardPdfButton> {
  bool _preparing = false;

  Future<void> _open() async {
    setState(() => _preparing = true);
    final passport = await loadPassportForPrint(
      membership: widget.membership,
      api: MediaScope.maybeOf(context),
      studentCode: widget.card.studentId,
    );
    if (!mounted) return;
    setState(() => _preparing = false);
    await printReportCard(
      widget.card,
      schoolName: widget.schoolName,
      logo: widget.logo,
      passport: passport,
      printer: widget.printer,
    );
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        key: const Key('report-card-pdf'),
        onPressed: _preparing ? null : _open,
        icon: _preparing
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.picture_as_pdf_outlined),
        label: Text(widget.label),
      );
}

/// Builds [card] as a PDF (always A4) and hands it to [printer].
Future<void> printReportCard(
  ReportCard card, {
  required String schoolName,
  Uint8List? logo,
  Uint8List? passport,
  PdfPrinter printer = printPdfBytes,
}) async =>
    printer(
      await buildReportCardPdf(card: card, schoolName: schoolName, logo: logo, passport: passport),
      'Report Card - ${card.studentName} - ${card.term}',
    );
