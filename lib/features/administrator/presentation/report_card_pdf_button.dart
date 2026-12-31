import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../shared/models/school_membership.dart';
import '../../print/data/card_printing.dart';
import '../../print/data/designs_api.dart';
import '../../print/data/print_repository.dart';
import '../domain/report_card_models.dart';
import '../domain/report_card_pdf.dart';
import 'pdf_printer.dart';
import 'student_passport.dart';

/// Opens the platform's print/share/save sheet for [card] as a real PDF. Online, it is the school's official copy
/// from the server (a released card's carries the QR code that checks it); offline, it is drawn on the device from
/// data already synced locally, in the same design. With a [membership] and a school server, the student's
/// passport photograph is fetched for the device's copy; without one (offline, none taken yet) the card prints
/// without it.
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
    final bytes = await reportCardPdfBytes(
      card: widget.card,
      schoolName: widget.schoolName,
      membership: widget.membership,
      designs: DesignsScope.maybeOf(context),
      repository: PrintScope.maybeOf(context),
      media: MediaScope.maybeOf(context),
      logo: widget.logo,
    );
    if (!mounted) return;
    setState(() => _preparing = false);
    await widget.printer(bytes, reportCardFileName(widget.card));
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

/// Builds [card] as a PDF (always A4) on the device, in [designed] when given, and hands it to [printer].
Future<void> printReportCard(
  ReportCard card, {
  required String schoolName,
  Uint8List? logo,
  Uint8List? passport,
  DesignedCard? designed,
  PdfPrinter printer = printPdfBytes,
}) async =>
    printer(
      await buildReportCardPdf(
        card: card,
        schoolName: schoolName,
        logo: logo,
        passport: passport,
        design: designed?.design,
        look: designed?.look,
      ),
      reportCardFileName(card),
    );

String reportCardFileName(ReportCard card) => 'Report Card - ${card.studentName} - ${card.term}';

/// [card] as a PDF: the server's official copy when it can be had ([designs] present, the card's latest changes
/// already on the server), otherwise drawn on this device in the school's design with the pupil's passport.
Future<Uint8List> reportCardPdfBytes({
  required ReportCard card,
  required String schoolName,
  SchoolMembership? membership,
  DesignsApi? designs,
  PrintRepository? repository,
  MediaApi? media,
  Uint8List? logo,
  Duration timeout = const Duration(seconds: 40),
}) async {
  if (designs != null && membership != null && card.id.isNotEmpty && !card.pendingSync) {
    try {
      return await designs.reportCardPdf(membership, card.id).timeout(timeout);
    } catch (_) {
      // Offline, or the server cannot make PDFs just now: the device draws the same design instead.
    }
  }
  final passport = await loadPassportForPrint(membership: membership, api: media, studentCode: card.studentId);
  final designed = await designedCardFor(
    card: card,
    schoolName: schoolName,
    repository: repository,
    membership: membership,
    media: media,
    logo: logo,
  );
  return buildReportCardPdf(
    card: card,
    schoolName: schoolName,
    passport: passport,
    design: designed.design,
    look: designed.look,
  );
}
