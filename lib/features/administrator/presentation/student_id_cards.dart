import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../core/media/media_upload_queue.dart';
import '../../../core/network/api_exceptions.dart';
import '../../billing/presentation/premium_capability_notice.dart';
import '../../print/data/designs_api.dart';
import '../../print/domain/design_format.dart' show maxIdCardsAtOnce;
import '../data/administrator_registration_repository.dart';
import '../domain/administrator_students_models.dart';
import '../domain/student_id_card_pdf.dart';
import 'pdf_printer.dart';
import 'student_passport.dart';

export 'pdf_printer.dart';

/// Only students currently at the school get an ID card, and only those whose
/// registration (where their name and admission number live) is known.
bool canHaveIdCard(AdministratorStudentRecord student) =>
    student.status == AdministratorStudentStatus.active && student.registrationId.isNotEmpty;

/// What goes on [student]'s ID card: their registration's name and admission
/// number, their current class, and their passport photograph from wherever
/// it is (see [loadPassportForPrint]).
Future<StudentIdCard> studentIdCardFor(
  AdministratorStudentRecord student, {
  required AdministratorRegistrationRepository registrations,
  MediaApi? api,
  MediaUploadQueue? queue,
}) async {
  final record = student.registrationId.isEmpty ? null : await registrations.stored(student.registrationId);
  final passport = await loadPassportForPrint(
    membership: registrations.activeMembership,
    api: api,
    queue: queue,
    registrationId: student.registrationId,
    studentCode: student.id,
  );
  final fullName = record?.fullName.trim() ?? '';
  return StudentIdCard(
    name: fullName.isNotEmpty ? fullName : student.name,
    className: student.className,
    admissionNumber: record?.admissionNumber ?? '',
    studentCode: student.id,
    passport: passport,
  );
}

/// Prints ID cards for [students]. With the school server ([designs], else the one in the app), the server draws
/// them in the school's published design, each with its own QR code that checks the card: first it says how many
/// pupils' cards change (their old cards stop being valid) and the person chooses A4 sheets or a card printer.
/// [replace] gives a pupil whose card was lost a new one, and the lost one says "cancelled" when scanned.
///
/// Offline, or without a published ID card design, the cards are drawn on this device as before, without a QR code
/// ([printStudentIdCardsOnDevice]).
Future<void> printStudentIdCards(
  BuildContext context, {
  required String schoolName,
  required List<AdministratorStudentRecord> students,
  required AdministratorRegistrationRepository registrations,
  PdfPrinter printer = printPdfBytes,
  String title = 'Student ID cards',
  DesignsApi? designs,
  bool replace = false,
}) async {
  if (students.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  final locked = await premiumLockReason(
    context,
    schoolId: registrations.activeMembership.schoolId,
    code: 'student_id_cards',
  );
  if (locked != null) {
    messenger.showSnackBar(SnackBar(content: Text('ID cards cannot be printed yet. $locked')));
    return;
  }
  if (!context.mounted) return;
  final server = designs ?? DesignsScope.maybeOf(context);
  final ids = [for (final student in students) student.registrationId];
  if (server != null && ids.every((id) => id.isNotEmpty)) {
    final outcome = await _printFromServer(
      context,
      server,
      registrations: registrations,
      students: students,
      printer: printer,
      title: title,
      replace: replace,
    );
    if (outcome != _ServerOutcome.useDevice || !context.mounted) return;
  } else if (replace) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Replacing a lost card needs a connection to the school server.')),
    );
    return;
  }
  await printStudentIdCardsOnDevice(
    context,
    schoolName: schoolName,
    students: students,
    registrations: registrations,
    printer: printer,
    title: title,
  );
}

enum _ServerOutcome { done, cancelled, useDevice }

/// The server's cards. Says [_ServerOutcome.useDevice] when they should be drawn on this device instead (offline,
/// no design yet, or no SkulGen Print for this person), after saying why.
Future<_ServerOutcome> _printFromServer(
  BuildContext context,
  DesignsApi server, {
  required AdministratorRegistrationRepository registrations,
  required List<AdministratorStudentRecord> students,
  required PdfPrinter printer,
  required String title,
  required bool replace,
}) async {
  final membership = registrations.activeMembership;
  final messenger = ScaffoldMessenger.of(context);
  // Each class's cards together, at most [maxIdCardsAtOnce] a file.
  final batches = <List<AdministratorStudentRecord>>[];
  for (final student in students) {
    if (batches.isEmpty || batches.last.length >= maxIdCardsAtOnce) batches.add([]);
    batches.last.add(student);
  }
  IdCardCheck? check;
  try {
    final checks = [
      for (final batch in batches) await server.idCardCheck(membership, [for (final s in batch) s.registrationId]),
    ];
    check = IdCardCheck(
      cards: checks.fold(0, (sum, c) => sum + c.cards),
      same: checks.fold(0, (sum, c) => sum + c.same),
      changed: checks.fold(0, (sum, c) => sum + c.changed),
      added: checks.fold(0, (sum, c) => sum + c.added),
      withoutPhoto: checks.fold(0, (sum, c) => sum + c.withoutPhoto),
      expiresOn: {for (final c in checks) ...c.expiresOn}.toList()..sort(),
    );
  } on ApiOfflineException {
    // A card drawn here would not cancel the lost one: a replacement needs the server.
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          replace
              ? 'Replacing a lost card needs a connection to the school server. Try again when you are online.'
              : 'No connection to the school server: printing the cards without a QR code.',
        ),
      ),
    );
    return replace ? _ServerOutcome.cancelled : _ServerOutcome.useDevice;
  } on ApiException catch (error) {
    if (!context.mounted) return _ServerOutcome.cancelled;
    if (replace) {
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
      return _ServerOutcome.cancelled;
    }
    if (error.statusCode == 403) return _ServerOutcome.useDevice;
    return await _offerDevice(context, error.message) ? _ServerOutcome.useDevice : _ServerOutcome.cancelled;
  }
  if (!context.mounted) return _ServerOutcome.cancelled;
  final layout = await _confirmIdCards(context, check, replace: replace, parts: batches.length);
  if (layout == null || !context.mounted) return _ServerOutcome.cancelled;

  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = ValueNotifier<int>(0);
  var preparing = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _PreparingDialog(total: students.length, progress: progress),
  );
  void closePreparing() {
    if (!preparing) return;
    preparing = false;
    navigator.pop();
  }

  var issued = 0, replaced = 0, withoutPhoto = 0;
  try {
    for (final (index, batch) in batches.indexed) {
      final made = await server.idCardPdf(
        membership,
        [for (final s in batch) s.registrationId],
        layout: layout,
        replace: replace,
      );
      issued += made.issued;
      replaced += made.replaced;
      withoutPhoto += made.withoutPhoto;
      progress.value += batch.length;
      if (index == batches.length - 1) closePreparing();
      await printer(made.pdf, batches.length == 1 ? title : '$title (part ${index + 1} of ${batches.length})');
    }
  } on ApiOfflineException catch (error) {
    closePreparing();
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return _ServerOutcome.done;
  } on ApiException catch (error) {
    closePreparing();
    messenger.showSnackBar(SnackBar(content: Text(error.message)));
    return _ServerOutcome.done;
  }
  closePreparing();
  final said = [
    if (issued > 0) '$issued new card${issued == 1 ? '' : 's'}',
    if (replaced > 0) '$replaced old card${replaced == 1 ? '' : 's'} ${replace ? 'cancelled' : 'replaced'}',
    if (withoutPhoto > 0) '$withoutPhoto without a passport photograph (a box to paste one in)',
  ];
  if (said.isNotEmpty) messenger.showSnackBar(SnackBar(content: Text('ID cards ready: ${said.join(', ')}.')));
  return _ServerOutcome.done;
}

/// Whether to print the cards on this device after all, when the server cannot give cards with a QR code (no
/// published design with an expiry date, say).
Future<bool> _offerDevice(BuildContext context, String why) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('id-cards-server-refused'),
        title: const Text('ID cards with a QR code'),
        content: Text('$why\n\nYou can print them on this device without a QR code instead.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('id-cards-on-device'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Print without a QR code'),
          ),
        ],
      ),
    ) ??
    false;

/// What printing does to the pupils' cards, and the layout: "sheet" (A4 to cut out) or "single" (a card printer).
/// Null when cancelled.
Future<String?> _confirmIdCards(BuildContext context, IdCardCheck check, {required bool replace, required int parts}) {
  var layout = 'sheet';
  String plural(int n, String one, String many) => n == 1 ? one : many;
  final lines = <String>[
    if (replace)
      "The pupil's present card stops being valid: scanning it will say it was cancelled. Only hand out the new one."
    else ...[
      if (check.same > 0)
        '${check.same} ${plural(check.same, 'card is', 'cards are')} the same as the pupil\'s present card.',
      if (check.changed > 0)
        '${check.changed} ${plural(check.changed, "pupil's card has", "pupils' cards have")} changed: '
            '${plural(check.changed, 'it gets', 'they get')} a new card, and the old one will say "replaced" when scanned.',
      if (check.added > 0) '${check.added} ${plural(check.added, 'pupil gets', 'pupils get')} a card for the first time.',
    ],
    if (check.withoutPhoto > 0)
      '${check.withoutPhoto} ${plural(check.withoutPhoto, 'pupil has', 'pupils have')} no passport photograph yet: '
          'the card has a box to paste one in.',
    if (check.expiresOn.isNotEmpty) 'Valid until ${check.expiresOn.map(_longDate).join(' or ')}.',
    if (parts > 1) 'They come in $parts files of at most $maxIdCardsAtOnce cards.',
  ];
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        key: const ValueKey('id-cards-confirm'),
        title: Text(replace ? 'Replace a lost card' : 'Print ${check.cards} ID card${check.cards == 1 ? '' : 's'}'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in lines)
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(line)),
              RadioGroup<String>(
                groupValue: layout,
                onChanged: (value) => setState(() => layout = value ?? layout),
                child: const Column(
                  children: [
                    RadioListTile<String>(
                      key: ValueKey('id-cards-layout-sheet'),
                      value: 'sheet',
                      contentPadding: EdgeInsets.zero,
                      title: Text('A4 sheets to cut out'),
                      subtitle: Text('Ten a page. Print both sides, flipping on the long edge.'),
                    ),
                    RadioListTile<String>(
                      key: ValueKey('id-cards-layout-single'),
                      value: 'single',
                      contentPadding: EdgeInsets.zero,
                      title: Text('A card printer'),
                      subtitle: Text('One side a page, with bleed.'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('id-cards-print'),
            onPressed: () => Navigator.of(context).pop(layout),
            child: Text(replace ? 'Replace and print' : 'Print'),
          ),
        ],
      ),
    ),
  );
}

String _longDate(String iso) {
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November',
    'December',
  ];
  final day = DateTime.tryParse(iso);
  return day == null ? iso : '${day.day} ${months[day.month - 1]} ${day.year}';
}

/// Prepares ID cards for [students] on this device, without a QR code - fetching passport photographs a few at a
/// time while showing how far it has got - and opens the print sheet. Says afterwards how many cards went out
/// without a photograph, so the office knows which ones still need one pasted in.
Future<void> printStudentIdCardsOnDevice(
  BuildContext context, {
  required String schoolName,
  required List<AdministratorStudentRecord> students,
  required AdministratorRegistrationRepository registrations,
  PdfPrinter printer = printPdfBytes,
  String title = 'Student ID cards',
}) async {
  if (students.isEmpty) return;
  final api = MediaScope.maybeOf(context);
  final queue = MediaScope.queueOf(context);
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context, rootNavigator: true);
  final progress = ValueNotifier<int>(0);
  var preparing = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _PreparingDialog(total: students.length, progress: progress),
  );
  void closePreparing() {
    if (!preparing) return;
    preparing = false;
    navigator.pop();
  }

  try {
    final cards = <StudentIdCard>[];
    const together = 6;
    for (var start = 0; start < students.length; start += together) {
      cards.addAll(await Future.wait(students.skip(start).take(together).map(
            (student) => studentIdCardFor(student, registrations: registrations, api: api, queue: queue),
          )));
      progress.value = cards.length;
    }
    final pdf = await buildStudentIdCardsPdf(schoolName: schoolName, cards: cards);
    closePreparing();
    await printer(pdf, title);
    final withoutPhoto = cards.where((card) => card.passport == null).length;
    if (withoutPhoto > 0) {
      messenger.showSnackBar(SnackBar(
        content: Text(
          cards.length == 1
              ? 'This card has no passport photograph yet - there is a box on it to paste one in.'
              : '$withoutPhoto of ${cards.length} cards have no passport photograph yet - each has a box to paste one in.',
        ),
      ));
    }
  } catch (error) {
    closePreparing();
    messenger.showSnackBar(SnackBar(content: Text('The ID cards could not be prepared: $error')));
  }
  // [progress] is not disposed here: the closing dialog may still be listening to it.
}

class _PreparingDialog extends StatelessWidget {
  const _PreparingDialog({required this.total, required this.progress});

  final int total;
  final ValueNotifier<int> progress;

  @override
  Widget build(BuildContext context) => AlertDialog(
        key: const ValueKey('id-cards-preparing'),
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (context, done, _) => Row(
            children: [
              const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
              const SizedBox(width: 18),
              Expanded(
                child: Text(total == 1 ? 'Preparing the ID card…' : 'Preparing ID cards… $done of $total'),
              ),
            ],
          ),
        ),
      );
}

/// Asks which class to print ID cards for. Returns the class name, an empty
/// string for every class, or null when cancelled.
Future<String?> chooseIdCardClass(BuildContext context, List<AdministratorStudentRecord> students) {
  final counts = <String, int>{};
  for (final student in students) {
    counts[student.className] = (counts[student.className] ?? 0) + 1;
  }
  final classes = counts.keys.toList()..sort();
  return showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Print ID cards for'),
      children: [
        SimpleDialogOption(
          key: const ValueKey('id-cards-all'),
          onPressed: () => Navigator.of(context).pop(''),
          child: Text('Every class (${students.length})'),
        ),
        for (final name in classes)
          SimpleDialogOption(
            key: ValueKey('id-cards-class-$name'),
            onPressed: () => Navigator.of(context).pop(name),
            child: Text('$name (${counts[name]})'),
          ),
      ],
    ),
  );
}
