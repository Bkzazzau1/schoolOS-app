import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../core/media/media_upload_queue.dart';
import '../../billing/presentation/premium_capability_notice.dart';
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

/// Prepares ID cards for [students] - fetching passport photographs a few at a
/// time while showing how far it has got - and opens the print sheet. Says
/// afterwards how many cards went out without a photograph, so the office knows
/// which ones still need one pasted in.
Future<void> printStudentIdCards(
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
