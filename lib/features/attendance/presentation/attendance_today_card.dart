import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../teacher/domain/class_register_models.dart';
import '../data/attendance_api.dart';
import '../domain/attendance_overview_models.dart';

/// For a head's dashboard: how many pupils came to school today, from the morning register, class by class.
/// Shows nothing at all without a school connection, or to someone the school's attendance is not shown to.
class AttendanceTodayCard extends StatefulWidget {
  const AttendanceTodayCard({super.key, required this.membership, required this.api, this.onOpen});

  final SchoolMembership membership;
  final AttendanceApi? api;

  /// Opens the full attendance overview.
  final VoidCallback? onOpen;

  /// How many classes the card lists before "and N more".
  static const shown = 8;

  @override
  State<AttendanceTodayCard> createState() => _AttendanceTodayCardState();
}

class _AttendanceTodayCardState extends State<AttendanceTodayCard> {
  Future<AttendanceSummary>? _future;

  @override
  void initState() {
    super.initState();
    final api = widget.api;
    if (api != null) _future = api.summary(widget.membership, DateTime.now());
  }

  @override
  Widget build(BuildContext context) {
    final future = _future;
    if (future == null) return const SizedBox.shrink();
    return FutureBuilder<AttendanceSummary>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.hasError) return const SizedBox.shrink();
        final summary = snapshot.data;
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        return Card(
          key: const ValueKey('attendance-today-card'),
          elevation: 0,
          color: scheme.surfaceContainerLow,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: summary == null
                ? const SizedBox(height: 60, child: Center(child: CircularProgressIndicator()))
                : _body(context, summary, theme, scheme),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context, AttendanceSummary summary, ThemeData theme, ColorScheme scheme) {
    final morning = summary.totals[RegisterTime.morning];
    final rows = summary.classes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(Icons.fact_check_outlined, color: scheme.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Pupils in school today',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            if (widget.onOpen != null)
              TextButton(
                key: const ValueKey('attendance-today-open'),
                onPressed: widget.onOpen,
                child: const Text('Open'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (morning == null || rows.isEmpty)
          const Text('There are no classes here to show yet.')
        else ...[
          Text(
            '${morning.inSchool} of ${summary.pupils}',
            style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          Text(
            '${morning.taken} of ${morning.classes} ${morning.classes == 1 ? 'class' : 'classes'} called the morning '
            'register${morning.absent > 0 ? ' · ${morning.absent} absent' : ''}',
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          for (final row in rows.take(AttendanceTodayCard.shown))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text(row.name, overflow: TextOverflow.ellipsis)),
                  Text(
                    switch (row.sessions[RegisterTime.morning]) {
                      final count? when count.taken => '${count.inSchool}/${row.pupils}',
                      _ => 'Not called yet',
                    },
                    style: row.sessions[RegisterTime.morning]?.taken == true
                        ? const TextStyle(fontWeight: FontWeight.w700)
                        : TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          if (rows.length > AttendanceTodayCard.shown)
            Text(
              'and ${rows.length - AttendanceTodayCard.shown} more',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
        ],
      ],
    );
  }
}
