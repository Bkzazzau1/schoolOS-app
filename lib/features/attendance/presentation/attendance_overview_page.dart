import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../teacher/domain/class_register_models.dart';
import '../data/attendance_api.dart';
import '../domain/attendance_overview_models.dart';

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String attendanceDayLabel(DateTime day, DateTime today) {
  final name = '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  if (day == today) return 'Today, $name';
  if (day == DateTime(today.year, today.month, today.day - 1)) return 'Yesterday, $name';
  return '$name ${day.year}';
}

String _time(DateTime? at) =>
    at == null ? '' : '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

/// The school's attendance for its heads, read-only: every class they see, each register of the day with
/// how many pupils came, and (for the head of a stage) how many registers a day the stage calls. The
/// Principal sees Secondary, a section head their own stage, the owner and administrator every stage.
class AttendanceOverviewPage extends StatefulWidget {
  const AttendanceOverviewPage({super.key, required this.membership, required this.api, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final SchoolMembership membership;
  final AttendanceApi? api;
  final DateTime Function() _now;

  @override
  State<AttendanceOverviewPage> createState() => _AttendanceOverviewPageState();
}

class _AttendanceOverviewPageState extends State<AttendanceOverviewPage> {
  late final DateTime _today = () {
    final now = widget._now();
    return DateTime(now.year, now.month, now.day);
  }();
  late DateTime _day = _today;
  RegisterTime _session = RegisterTime.morning;
  AttendanceSummary? _summary;
  String? _error;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = widget.api;
    if (api == null) {
      setState(() {
        _loading = false;
        _error = 'Connect to your school to see attendance.';
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final summary = await api.summary(widget.membership, _day);
      if (!mounted) return;
      setState(() {
        _summary = summary;
        _error = null;
        _loading = false;
        if (!summary.totals.containsKey(_session)) {
          _session = summary.totals.keys.isEmpty ? RegisterTime.morning : summary.totals.keys.first;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = attendanceError(error);
          _loading = false;
        });
      }
    }
  }

  Future<void> _pickDay() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: DateTime(_today.year - 1, _today.month, _today.day),
      lastDate: _today,
    );
    if (picked == null) return;
    _day = DateTime(picked.year, picked.month, picked.day);
    await _load();
  }

  Future<void> _shift(int days) async {
    final next = DateTime(_day.year, _day.month, _day.day + days);
    if (next.isAfter(_today)) return;
    _day = next;
    await _load();
  }

  Future<void> _setTimes(StageTimes stage, int times) async {
    final api = widget.api;
    if (api == null || times == stage.times || _saving) return;
    final sessions = RegisterTime.forTimes(times).map((time) => time.label.toLowerCase()).join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${stage.name}: $times ${times == 1 ? 'register' : 'registers'} a day?'),
        content: Text(
          'Class teachers in ${stage.name} will call the register in the $sessions. Their phones change when '
          'they next connect.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Change')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await api.setTimes(widget.membership, stage: stage.name, times: times);
      messenger.showSnackBar(SnackBar(content: Text('${stage.name} now calls $times a day.')));
      await _load();
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(attendanceError(error))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _open(ClassAttendanceRow row) async {
    final api = widget.api;
    if (api == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _RegisterSheet(
        future: api.register(widget.membership, classId: row.id, day: _day, session: _session),
        title: '${row.name} · ${_session.label}',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summary;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Attendance', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(
                    'Read-only. Class teachers call the register; you see how many pupils came, class by class.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 16),
                  Card(
                    elevation: 0,
                    margin: EdgeInsets.zero,
                    color: theme.colorScheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Row(
                        children: [
                          IconButton(
                            key: const ValueKey('attendance-earlier'),
                            tooltip: 'Earlier day',
                            onPressed: _loading ? null : () => _shift(-1),
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Expanded(
                            child: TextButton.icon(
                              key: const ValueKey('attendance-pick-day'),
                              onPressed: _loading ? null : _pickDay,
                              icon: const Icon(Icons.calendar_today_outlined, size: 18),
                              label: Text(attendanceDayLabel(_day, _today)),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('attendance-later'),
                            tooltip: 'Later day',
                            onPressed: _loading || _day == _today ? null : () => _shift(1),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_loading && summary == null)
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (_error != null && summary == null)
                    _Message(text: _error!, onRetry: widget.api == null ? null : _load)
                  else if (summary != null) ...[
                    if (_error != null) ...[
                      Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                      const SizedBox(height: 8),
                    ],
                    if (_loading) const LinearProgressIndicator(),
                    _Totals(summary: summary, session: _session),
                    const SizedBox(height: 16),
                    if (summary.totals.length > 1) ...[
                      SegmentedButton<RegisterTime>(
                        showSelectedIcon: false,
                        segments: [
                          for (final time in summary.totals.keys)
                            ButtonSegment(
                              value: time,
                              label: Text(time.label, key: ValueKey('attendance-session-${time.wire}')),
                            ),
                        ],
                        selected: {_session},
                        onSelectionChanged: (chosen) => setState(() => _session = chosen.first),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (summary.classes.isEmpty)
                      const _Message(text: 'There are no classes here to show yet.')
                    else
                      ..._classList(summary),
                    const SizedBox(height: 20),
                    _StageTimesCard(stages: summary.stages, saving: _saving, onChange: _setTimes),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _classList(AttendanceSummary summary) {
    final theme = Theme.of(context);
    final stages = <String>{for (final row in summary.classes) row.section};
    final widgets = <Widget>[];
    for (final stage in stages) {
      if (stages.length > 1) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
            child: Text(
              stage.isEmpty ? 'Other classes' : stage,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
        );
      }
      for (final row in summary.classes.where((row) => row.section == stage)) {
        widgets.add(_ClassRow(row: row, session: _session, onTap: () => _open(row)));
        widgets.add(const SizedBox(height: 8));
      }
    }
    return widgets;
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(24),
    child: Column(
      children: [
        Text(text, textAlign: TextAlign.center),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          FilledButton(onPressed: onRetry, child: const Text('Retry')),
        ],
      ],
    ),
  );
}

/// How many came, across every class, for the chosen register.
class _Totals extends StatelessWidget {
  const _Totals({required this.summary, required this.session});

  final AttendanceSummary summary;
  final RegisterTime session;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = summary.totals[session];
    if (total == null) return const SizedBox.shrink();
    final inClassesCalled = [
      for (final row in summary.classes)
        if (row.sessions[session]?.taken == true) row.pupils,
    ].fold<int>(0, (sum, n) => sum + n);
    final percent = inClassesCalled == 0 ? null : (total.inSchool * 100 / inClassesCalled).round();
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${session.label} register', style: TextStyle(color: scheme.onPrimaryContainer)),
            const SizedBox(height: 4),
            Text.rich(
              key: const ValueKey('attendance-in-school'),
              TextSpan(
                children: [
                  TextSpan(
                    text: '${total.inSchool}',
                    style: theme.textTheme.displaySmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  TextSpan(
                    text: ' of ${summary.pupils} pupils in school',
                    style: theme.textTheme.titleMedium?.copyWith(color: scheme.onPrimaryContainer),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              [
                '${total.taken} of ${total.classes} ${total.classes == 1 ? 'class' : 'classes'} called',
                if (percent != null) '$percent% of those pupils came',
                if (total.absent > 0) '${total.absent} absent',
                if (total.late > 0) '${total.late} late',
                if (total.excused > 0) '${total.excused} excused',
              ].join(' · '),
              style: TextStyle(color: scheme.onPrimaryContainer),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClassRow extends StatelessWidget {
  const _ClassRow({required this.row, required this.session, required this.onTap});

  final ClassAttendanceRow row;
  final RegisterTime session;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = row.sessions[session];
    final called = count?.taken == true;
    return Card(
      key: ValueKey('attendance-class-${row.id}'),
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: count == null ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(row.name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        row.classTeacher.isEmpty ? 'No class teacher' : row.classTeacher,
                        if (called && count!.at != null) 'called ${_time(count.at)}',
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (called && (count!.absent > 0 || count.late > 0 || count.excused > 0)) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          if (count.absent > 0)
                            _Pill('${count.absent} absent', scheme.errorContainer, scheme.onErrorContainer),
                          if (count.late > 0)
                            _Pill('${count.late} late', scheme.tertiaryContainer, scheme.onTertiaryContainer),
                          if (count.excused > 0)
                            _Pill('${count.excused} excused', scheme.secondaryContainer, scheme.onSecondaryContainer),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (count == null)
                Text(
                  'No ${session.label.toLowerCase()} register',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                )
              else if (!called)
                _Pill('Not called yet', scheme.surfaceContainerHighest, scheme.onSurfaceVariant)
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${count.inSchool}/${row.pupils}',
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    Text('in school', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              if (count != null) Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.background, this.foreground);

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
    child: Text(
      text,
      style: TextStyle(color: foreground, fontWeight: FontWeight.w700, fontSize: 12),
    ),
  );
}

/// How many registers a day each stage calls; its head can change it here.
class _StageTimesCard extends StatelessWidget {
  const _StageTimesCard({required this.stages, required this.saving, required this.onChange});

  final List<StageTimes> stages;
  final bool saving;
  final void Function(StageTimes stage, int times) onChange;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (stages.isEmpty) return const SizedBox.shrink();
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Registers a day', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(
              'The head of each stage decides: the morning only, morning and afternoon, or also the evening for '
              'extra lessons.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            for (final stage in stages) ...[
              const Divider(height: 24),
              Text(stage.name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                [
                  stage.sessions.map((time) => time.label).join(', '),
                  if (stage.setBy.isNotEmpty) 'set by ${stage.setBy}',
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
              if (stage.mayChange) ...[
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  key: ValueKey('attendance-times-${stage.stage}'),
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 1, label: Text('1 a day')),
                    ButtonSegment(value: 2, label: Text('2 a day')),
                    ButtonSegment(value: 3, label: Text('3 a day')),
                  ],
                  selected: {stage.times},
                  onSelectionChanged: saving ? null : (chosen) => onChange(stage, chosen.first),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// One class's register, pupil by pupil.
class _RegisterSheet extends StatelessWidget {
  const _RegisterSheet({required this.future, required this.title});

  final Future<RegisterDetail> future;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (context, controller) => FutureBuilder<RegisterDetail>(
        future: future,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(padding: const EdgeInsets.all(24), child: Text(attendanceError(snapshot.error!))),
            );
          }
          final detail = snapshot.data;
          if (detail == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: [
              Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(
                detail.taken
                    ? 'Called by ${detail.by.isEmpty ? 'the class teacher' : detail.by}'
                          '${detail.at == null ? '' : ' at ${_time(detail.at)}'}.'
                    : 'This register has not been called.',
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
              ),
              if (detail.taken) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final mark in const [DayMark.present, DayMark.late, DayMark.absent, DayMark.excused])
                      _Pill('${mark.label} ${detail.count(mark)}', scheme.surfaceContainerHighest, scheme.onSurface),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              for (final entry in detail.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(entry.studentName.isEmpty ? entry.studentId : entry.studentName),
                  trailing: _markPill(scheme, entry.mark, detail.taken),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _markPill(ColorScheme scheme, DayMark mark, bool taken) => switch (mark) {
    DayMark.present => _Pill('Present', scheme.primaryContainer, scheme.onPrimaryContainer),
    DayMark.late => _Pill('Late', scheme.tertiaryContainer, scheme.onTertiaryContainer),
    DayMark.absent => _Pill('Absent', scheme.errorContainer, scheme.onErrorContainer),
    DayMark.excused => _Pill('Excused', scheme.secondaryContainer, scheme.onSecondaryContainer),
    DayMark.unmarked => _Pill(taken ? 'Not marked' : '—', scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
  };
}
