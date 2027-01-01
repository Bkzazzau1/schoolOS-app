import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/plan_signing_api.dart';
import '../domain/plan_signing_models.dart';
import 'my_signature.dart';

/// What a signer chose to print: a week (its Monday), one class or all of them, and whether to keep the file or
/// send it to a printer.
typedef SignerWeekChoice = ({DateTime week, SigningWeekClass? only, bool save});

/// Runs [work] behind a small "Making the PDF" box, so a long PDF never looks like a frozen screen.
Future<T> whileMakingPdf<T>(BuildContext context, Future<T> work) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var shown = true;
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: true,
    builder: (_) => const PopScope(
      canPop: false,
      child: AlertDialog(
        key: Key('making-pdf'),
        content: Row(
          children: [
            SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            SizedBox(width: 16),
            Expanded(child: Text('Making the PDF...')),
          ],
        ),
      ),
    ),
  ).whenComplete(() => shown = false);
  try {
    return await work;
  } finally {
    if (shown) navigator.pop();
  }
}

/// Asks which week and which class (or all), then fetches every plan this person signs for it, from every
/// teacher, and downloads or prints it.
Future<void> downloadSignerWeek(
  BuildContext context, {
  required SchoolMembership membership,
  required PlanSigningApi api,
  PdfPrinter printer = printPdfBytes,
  PdfSaver saver = savePdfBytes,
  DateTime? today,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  void say(String text) => messenger.showSnackBar(SnackBar(content: Text(text)));
  final List<SigningWeek> weeks;
  try {
    weeks = await api.signerWeeks(membership);
  } catch (error) {
    say(planSigningError(error));
    return;
  }
  if (!context.mounted) return;
  if (weeks.isEmpty) {
    say('There are no lesson plans for you to sign in recent weeks.');
    return;
  }
  final choice = await showDialog<SignerWeekChoice>(
    context: context,
    builder: (_) => SignerWeekDialog(weeks: weeks, today: today ?? DateTime.now()),
  );
  if (choice == null || !context.mounted) return;
  final name = 'Lesson plans - ${weekLabel(choice.week).toLowerCase()}${choice.only == null ? '' : ' - ${choice.only!.name}'}';
  try {
    final data = await whileMakingPdf(context, api.signerWeekPdf(membership, week: choice.week, classId: choice.only?.id));
    if (choice.save) {
      await saver(data, name);
    } else {
      await printer(data, name);
    }
  } catch (error) {
    say(planSigningError(error));
  }
}

class SignerWeekDialog extends StatefulWidget {
  const SignerWeekDialog({super.key, required this.weeks, required this.today});

  /// Newest first.
  final List<SigningWeek> weeks;
  final DateTime today;

  @override
  State<SignerWeekDialog> createState() => _SignerWeekDialogState();
}

class _SignerWeekDialogState extends State<SignerWeekDialog> {
  late SigningWeek _week = _startingWeek();
  SigningWeekClass? _only;

  /// This week when it has plans, or else the latest week that has begun, or else the soonest one.
  SigningWeek _startingWeek() {
    final thisMonday = mondayOf(isoDay(widget.today))!;
    for (final week in widget.weeks) {
      if (!week.monday.isAfter(thisMonday)) return week;
    }
    return widget.weeks.last;
  }

  String _plans(int count) => '$count ${count == 1 ? 'plan' : 'plans'}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final classes = _week.classes;
    return AlertDialog(
      title: const Text('Print a week of lesson plans'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Every plan you sign for that week, from every teacher, class by class. Signed plans carry the '
              'signature. The rest are stamped "Not signed yet".',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<SigningWeek>(
              key: const Key('signer-week'),
              initialValue: _week,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Week',
                border: const OutlineInputBorder(),
                helperText: '${_plans(_week.plans)} · ${_week.signed} signed',
              ),
              selectedItemBuilder: (_) => [
                for (final week in widget.weeks) Text(weekLabel(week.monday), overflow: TextOverflow.ellipsis),
              ],
              items: [
                for (final week in widget.weeks)
                  DropdownMenuItem(
                    value: week,
                    child: Row(
                      key: Key('signer-week-${isoDay(week.monday)}'),
                      children: [
                        Expanded(child: Text(weekLabel(week.monday), overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: 8),
                        Text(_plans(week.plans), style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
              ],
              onChanged: (week) {
                if (week != null) {
                  setState(() {
                    _week = week;
                    _only = null;
                  });
                }
              },
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<SigningWeekClass?>(
              key: ValueKey('signer-class-${isoDay(_week.monday)}'),
              initialValue: _only,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Class', border: OutlineInputBorder()),
              items: [
                DropdownMenuItem<SigningWeekClass?>(
                  value: null,
                  child: Text('All classes · ${_plans(_week.plans)}', key: const Key('signer-class-all')),
                ),
                for (final item in classes)
                  DropdownMenuItem<SigningWeekClass?>(
                    value: item,
                    child: Text(
                      '${item.name} · ${_plans(item.plans)}',
                      key: Key('signer-class-${item.id}'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (item) => setState(() => _only = item),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        OutlinedButton(
          key: const Key('signer-week-download'),
          onPressed: () => Navigator.pop(context, (week: _week.monday, only: _only, save: true)),
          child: const Text('Download'),
        ),
        FilledButton(
          key: const Key('signer-week-print-now'),
          onPressed: () => Navigator.pop(context, (week: _week.monday, only: _only, save: false)),
          child: const Text('Print'),
        ),
      ],
    );
  }
}
