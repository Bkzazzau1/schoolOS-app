import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../../plan_signing/data/plan_signing_api.dart';
import '../../plan_signing/domain/plan_signing_models.dart';
import '../../plan_signing/presentation/my_signature.dart';
import '../domain/teacher_lesson_plan_models.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// The Monday of the week holding [isoDate], or null when it is not a date.
DateTime? mondayOf(String isoDate) {
  final date = DateTime.tryParse(isoDate);
  if (date == null) return null;
  final day = DateTime(date.year, date.month, date.day);
  return day.subtract(Duration(days: day.weekday - 1));
}

/// "Week of 4 Jan 2027".
String weekLabel(DateTime monday) => 'Week of ${monday.day} ${_months[monday.month - 1]} ${monday.year}';

/// One week of a teacher's plans: how many there are and how many are signed.
class LessonPlanWeek {
  const LessonPlanWeek({required this.monday, required this.plans, required this.signed});

  final DateTime monday;
  final int plans;
  final int signed;
}

/// The weeks these plans fall in, newest first.
List<LessonPlanWeek> lessonPlanWeeks(List<TeacherLessonPlan> plans) {
  final counts = <DateTime, (int, int)>{};
  for (final plan in plans) {
    final monday = mondayOf(plan.lessonDate);
    if (monday == null) continue;
    final (all, signed) = counts[monday] ?? (0, 0);
    counts[monday] = (all + 1, signed + (plan.status == TeacherLessonPlanStatus.approved ? 1 : 0));
  }
  final weeks = [
    for (final entry in counts.entries) LessonPlanWeek(monday: entry.key, plans: entry.value.$1, signed: entry.value.$2),
  ]..sort((a, b) => b.monday.compareTo(a.monday));
  return weeks;
}

/// What the teacher chose to print: one week (its Monday) or every week of the term (null), and whether to keep
/// the file or send it to a printer.
typedef LessonPlanPrintChoice = ({DateTime? week, bool save});

/// Asks which week, or all weeks, and whether to download or print; then fetches the PDF from the server and
/// hands it on. Signed plans carry the signature; the rest are stamped "Not signed yet".
Future<void> downloadTeacherLessonPlans(
  BuildContext context, {
  required SchoolMembership membership,
  required PlanSigningApi? api,
  required List<TeacherLessonPlan> plans,
  String? termId,
  DateTime? suggestedWeek,
  PdfPrinter printer = printPdfBytes,
  PdfSaver saver = savePdfBytes,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (api == null) {
    messenger.showSnackBar(const SnackBar(content: Text('Printing lesson plans needs the school server.')));
    return;
  }
  final weeks = lessonPlanWeeks(plans);
  final choice = await showDialog<LessonPlanPrintChoice>(
    context: context,
    builder: (context) => _PrintChoiceDialog(weeks: weeks, suggestedWeek: suggestedWeek),
  );
  if (choice == null) return;
  try {
    final data = await api.teacherPdf(membership, week: choice.week, termId: choice.week == null ? termId : null);
    final name = choice.week == null
        ? 'Lesson plans - all weeks'
        : 'Lesson plans - ${weekLabel(choice.week!).toLowerCase()}';
    if (choice.save) {
      await saver(data, name);
    } else {
      await printer(data, name);
    }
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(planSigningError(error))));
  }
}

class _PrintChoiceDialog extends StatefulWidget {
  const _PrintChoiceDialog({required this.weeks, this.suggestedWeek});

  final List<LessonPlanWeek> weeks;
  final DateTime? suggestedWeek;

  @override
  State<_PrintChoiceDialog> createState() => _PrintChoiceDialogState();
}

class _PrintChoiceDialogState extends State<_PrintChoiceDialog> {
  /// A week's Monday, or null for every week of the term.
  late DateTime? _week = widget.weeks.any((w) => w.monday == widget.suggestedWeek)
      ? widget.suggestedWeek
      : (widget.weeks.isEmpty ? null : widget.weeks.first.monday);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = widget.weeks.fold<int>(0, (sum, w) => sum + w.plans);
    final signed = widget.weeks.fold<int>(0, (sum, w) => sum + w.signed);
    return AlertDialog(
      title: const Text('Download or print lesson plans'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Signed plans carry the signature. The rest are stamped "Not signed yet".',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: RadioGroup<DateTime?>(
                groupValue: _week,
                onChanged: (value) => setState(() => _week = value),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    RadioListTile<DateTime?>(
                      key: const Key('print-all-weeks'),
                      value: null,
                      title: const Text('All weeks this term'),
                      subtitle: Text('$total plans · $signed signed'),
                    ),
                    for (final week in widget.weeks)
                      RadioListTile<DateTime?>(
                        key: Key('print-week-${week.monday.toIso8601String().substring(0, 10)}'),
                        value: week.monday,
                        title: Text(weekLabel(week.monday)),
                        subtitle: Text('${week.plans} ${week.plans == 1 ? 'plan' : 'plans'} · ${week.signed} signed'),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        OutlinedButton.icon(
          key: const Key('print-choice-download'),
          onPressed: () => Navigator.pop(context, (week: _week, save: true)),
          icon: const Icon(Icons.download_outlined),
          label: const Text('Download'),
        ),
        FilledButton.icon(
          key: const Key('print-choice-print'),
          onPressed: () => Navigator.pop(context, (week: _week, save: false)),
          icon: const Icon(Icons.print_outlined),
          label: const Text('Print'),
        ),
      ],
    );
  }
}

/// Where the selected plan stands with its signer: waiting, signed (by whom, when) or returned (by whom, why),
/// with a button to print it.
class TeacherPlanSignatureCard extends StatelessWidget {
  const TeacherPlanSignatureCard({super.key, required this.plan, this.onPrint});

  final TeacherLessonPlan plan;
  final VoidCallback? onPrint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color, title, text) = switch (plan.status) {
      TeacherLessonPlanStatus.approved => (
          Icons.verified_outlined,
          scheme.primaryContainer,
          'Signed',
          plan.signedBy == null
              ? 'Approved.'
              : 'Signed by ${plan.signedBy}${plan.signedTitle == null ? '' : ', ${plan.signedTitle}'}'
                  '${plan.signedAt == null ? '' : ' on ${shortDate(plan.signedAt)}'}. You can print it.',
        ),
      TeacherLessonPlanStatus.needsChanges => (
          Icons.undo,
          scheme.errorContainer,
          'Returned for changes',
          '${plan.reviewerName == null ? 'Your signer' : plan.reviewerName!} asks: ${plan.reviewComment}',
        ),
      TeacherLessonPlanStatus.submitted || TeacherLessonPlanStatus.queuedSubmission => (
          Icons.hourglass_top_rounded,
          scheme.tertiaryContainer,
          'Waiting for signature',
          'Sent to the head of your section to sign.',
        ),
      TeacherLessonPlanStatus.draft => (
          Icons.edit_note_rounded,
          scheme.surfaceContainerHighest,
          'Not sent yet',
          'Submit it when it is ready. It goes to the head of your section to sign.',
        ),
    };
    return Card(
      key: const Key('plan-signature-card'),
      elevation: 0,
      color: color,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(text),
                ],
              ),
            ),
            if (onPrint != null) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                key: const Key('plan-print-one'),
                tooltip: 'Print this plan',
                onPressed: onPrint,
                icon: const Icon(Icons.print_outlined),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
