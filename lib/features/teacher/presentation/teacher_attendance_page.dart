import 'package:flutter/material.dart';

import '../data/teacher_attendance_repository.dart';
import '../domain/teacher_attendance_models.dart';

class TeacherAttendancePage extends StatefulWidget {
  const TeacherAttendancePage({
    super.key,
    required this.repository,
    required this.onNavigate,
    required this.onMutationQueued,
  });

  final TeacherAttendanceRepository repository;
  final ValueChanged<String> onNavigate;
  final VoidCallback onMutationQueued;

  @override
  State<TeacherAttendancePage> createState() => _TeacherAttendancePageState();
}

class _TeacherAttendancePageState extends State<TeacherAttendancePage> {
  late Future<TeacherAttendanceSnapshot> _future;
  final _searchController = TextEditingController();
  String _selectedLessonId = '';
  String _query = '';
  String? _notice;
  bool _noticeSuccess = false;

  @override
  void initState() {
    super.initState();
    _future = widget.repository.load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _reload() => setState(() {
    _future = widget.repository.load();
  });

  Future<void> _apply(
    Future<TeacherAttendanceActionResult> Function() action,
  ) async {
    final result = await action();
    if (!mounted) return;
    setState(() {
      _notice = result.message;
      _noticeSuccess = result.success;
      _future = widget.repository.load();
    });
    if (result.success) widget.onMutationQueued();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<TeacherAttendanceSnapshot>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return _ErrorState(onRetry: _reload);
        }

        final data = snapshot.requireData;
        if (data.registers.isEmpty) {
          return _EmptyState(
            canonical: data.canonical,
            onTimetable: () => widget.onNavigate('timetable'),
          );
        }

        final selected = data.registers.firstWhere(
          (item) => item.lesson.id == _selectedLessonId,
          orElse: () => data.registers.first,
        );
        final visibleEntries = selected.entries
            .where((entry) {
              final q = _query.trim().toLowerCase();
              if (q.isEmpty) return true;
              return '${entry.code} ${entry.studentId}'.toLowerCase().contains(
                q,
              );
            })
            .toList(growable: false);
        final locked =
            selected.submissionState != TeacherAttendanceSubmissionState.draft;

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            _Header(
              canonical: data.canonical,
              dateLabel: data.dateLabel,
              onTimetable: () => widget.onNavigate('timetable'),
            ),
            if (_notice != null) ...[
              const SizedBox(height: 12),
              _Notice(message: _notice!, success: _noticeSuccess),
            ],
            const SizedBox(height: 16),
            _OccurrenceSelector(
              registers: data.registers,
              selected: selected,
              onChanged: (value) {
                if (value == null) return;
                setState(() {
                  _selectedLessonId = value;
                  _query = '';
                  _searchController.clear();
                });
              },
              onTopicChanged: locked
                  ? null
                  : (topicId) => _apply(
                      () => widget.repository.setTopic(
                        lessonId: selected.lesson.id,
                        topicId: topicId ?? '',
                      ),
                    ),
            ),
            const SizedBox(height: 16),
            _Summary(register: selected),
            const SizedBox(height: 18),
            _RegisterHeader(
              register: selected,
              searchController: _searchController,
              onSearch: (value) => setState(() => _query = value),
              onMarkAllPresent: locked
                  ? null
                  : () => _apply(
                      () => widget.repository.markAllPresent(
                        lessonId: selected.lesson.id,
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            for (final entry in visibleEntries)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _StudentRow(
                  entry: entry,
                  locked: locked,
                  onStatusChanged: (status) => _apply(
                    () => widget.repository.setStatus(
                      lessonId: selected.lesson.id,
                      studentId: entry.studentId,
                      status: status,
                    ),
                  ),
                  onNote: () => _editNote(selected.lesson.id, entry),
                ),
              ),
            if (visibleEntries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'No student matches this search.',
                  textAlign: TextAlign.center,
                ),
              ),
            const SizedBox(height: 8),
            _SubmissionPanel(
              register: selected,
              onSubmit: locked
                  ? null
                  : () => _apply(
                      () => widget.repository.submit(
                        lessonId: selected.lesson.id,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _editNote(
    String lessonId,
    TeacherAttendanceStudentEntry entry,
  ) async {
    final controller = TextEditingController(text: entry.note);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Note for ${entry.code}'),
        content: TextField(
          controller: controller,
          maxLength: 500,
          minLines: 2,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: 'For example: arrived 10 minutes late',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('Save note'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    await _apply(
      () => widget.repository.setNote(
        lessonId: lessonId,
        studentId: entry.studentId,
        note: value,
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.canonical,
    required this.dateLabel,
    required this.onTimetable,
  });

  final bool canonical;
  final String dateLabel;
  final VoidCallback onTimetable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Lesson attendance',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                canonical
                    ? '$dateLabel · From your timetable'
                    : '$dateLabel · Sample data',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton.outlined(
          tooltip: 'My timetable',
          onPressed: onTimetable,
          icon: const Icon(Icons.calendar_month_outlined),
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.success});

  final String message;
  final bool success;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: success ? scheme.primaryContainer : scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(success ? Icons.check_circle_outline : Icons.info_outline),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
      ),
    );
  }
}

class _OccurrenceSelector extends StatelessWidget {
  const _OccurrenceSelector({
    required this.registers,
    required this.selected,
    required this.onChanged,
    required this.onTopicChanged,
  });

  final List<TeacherAttendanceRegister> registers;
  final TeacherAttendanceRegister selected;
  final ValueChanged<String?> onChanged;
  final ValueChanged<String?>? onTopicChanged;

  @override
  Widget build(BuildContext context) {
    final lesson = selected.lesson;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: selected.lesson.id,
              decoration: const InputDecoration(labelText: 'Lesson'),
              items: [
                for (final register in registers)
                  DropdownMenuItem(
                    value: register.lesson.id,
                    child: Text(
                      register.lesson.label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: onChanged,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                if (lesson.time.isNotEmpty)
                  _Meta(icon: Icons.schedule_outlined, text: lesson.time),
                _Meta(
                  icon: Icons.meeting_room_outlined,
                  text: lesson.room.isEmpty ? 'No room set' : lesson.room,
                ),
                _Meta(
                  icon: Icons.groups_outlined,
                  text:
                      '${selected.entries.length} '
                      '${selected.entries.length == 1 ? 'student' : 'students'}',
                ),
              ],
            ),
            if (lesson.topicOptions.isNotEmpty) ...[
              const SizedBox(height: 14),
              DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: lesson.topicId.isEmpty ? '' : lesson.topicId,
                decoration: const InputDecoration(
                  labelText: 'Topic taught (optional)',
                ),
                items: [
                  const DropdownMenuItem(value: '', child: Text('No topic')),
                  for (final topic in lesson.topicOptions)
                    DropdownMenuItem(
                      value: topic.id,
                      child: Text(topic.title, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: onTopicChanged,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Meta extends StatelessWidget {
  const _Meta({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: muted),
        const SizedBox(width: 6),
        Text(text, style: TextStyle(color: muted)),
      ],
    );
  }
}

/// How many are marked so far, and how many of each mark.
class _Summary extends StatelessWidget {
  const _Summary({required this.register});

  final TeacherAttendanceRegister register;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = register.entries.length;
    final marked = register.markedCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$marked of $total marked',
                key: const ValueKey('attendance-progress'),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (total > 0)
              Text(
                '${register.presentPercent}% present',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: total == 0 ? 0 : marked / total,
            minHeight: 6,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final status in _marks)
              _Count(status: status, value: register.count(status)),
            if (register.unmarkedCount > 0)
              _Count(
                status: TeacherAttendanceStatus.unmarked,
                value: register.unmarkedCount,
              ),
          ],
        ),
      ],
    );
  }
}

/// The marks a teacher gives; "unmarked" is only where a student starts.
const _marks = [
  TeacherAttendanceStatus.present,
  TeacherAttendanceStatus.absent,
  TeacherAttendanceStatus.late,
  TeacherAttendanceStatus.excused,
];

/// The colours of a mark (always shown with its word, never colour alone).
(Color, Color) _markColors(
  ColorScheme scheme,
  TeacherAttendanceStatus status,
) => switch (status) {
  TeacherAttendanceStatus.present => (
    scheme.primaryContainer,
    scheme.onPrimaryContainer,
  ),
  TeacherAttendanceStatus.absent => (
    scheme.errorContainer,
    scheme.onErrorContainer,
  ),
  TeacherAttendanceStatus.late => (
    scheme.tertiaryContainer,
    scheme.onTertiaryContainer,
  ),
  TeacherAttendanceStatus.excused => (
    scheme.secondaryContainer,
    scheme.onSecondaryContainer,
  ),
  TeacherAttendanceStatus.unmarked => (
    scheme.surfaceContainerHighest,
    scheme.onSurfaceVariant,
  ),
};

String _markLabel(TeacherAttendanceStatus status) =>
    status == TeacherAttendanceStatus.unmarked
    ? 'Not marked'
    : teacherAttendanceStatusLabel(status);

class _Count extends StatelessWidget {
  const _Count({required this.status, required this.value});

  final TeacherAttendanceStatus status;
  final int value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A mark nobody has is grey, so the colours point at what is there.
    final (background, foreground) = value == 0
        ? (scheme.surfaceContainerHighest, scheme.onSurfaceVariant)
        : _markColors(scheme, status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '${_markLabel(status)} $value',
        style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _RegisterHeader extends StatelessWidget {
  const _RegisterHeader({
    required this.register,
    required this.searchController,
    required this.onSearch,
    required this.onMarkAllPresent,
  });

  final TeacherAttendanceRegister register;
  final TextEditingController searchController;
  final ValueChanged<String> onSearch;
  final VoidCallback? onMarkAllPresent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stateText = switch (register.submissionState) {
      TeacherAttendanceSubmissionState.draft =>
        'Mark every student, then submit.',
      TeacherAttendanceSubmissionState.queued =>
        'Submitted from this device. Waiting for a connection.',
      TeacherAttendanceSubmissionState.submitted =>
        'Submitted. Ask for a correction to change it.',
    };
    final lesson = register.lesson;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          [
            lesson.className,
            lesson.subject,
          ].where((part) => part.isNotEmpty).join(' · '),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          stateText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: searchController,
                onChanged: onSearch,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Search',
                ),
              ),
            ),
            if (onMarkAllPresent != null && register.unmarkedCount > 0) ...[
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                key: const ValueKey('attendance-mark-all-present'),
                onPressed: onMarkAllPresent,
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: const Text('All present'),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.entry,
    required this.locked,
    required this.onStatusChanged,
    required this.onNote,
  });

  final TeacherAttendanceStudentEntry entry;
  final bool locked;
  final ValueChanged<TeacherAttendanceStatus> onStatusChanged;
  final VoidCallback onNote;

  /// "Sample Pupil - One" → "SP".
  static String initials(String name) {
    final words = name
        .split(RegExp(r'[\s\-]+'))
        .where((word) => word.isNotEmpty && RegExp(r'[A-Za-z]').hasMatch(word))
        .toList();
    if (words.isEmpty) return '?';
    return words.take(2).map((word) => word[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (avatarBackground, avatarForeground) = _markColors(
      scheme,
      entry.status,
    );
    final name = entry.code.trim().isEmpty ? entry.studentId : entry.code;
    final identity = Row(
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: avatarBackground,
          foregroundColor: avatarForeground,
          child: Text(
            initials(name),
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (entry.studentId.isNotEmpty && entry.studentId != name)
                Text(
                  entry.studentId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              if (entry.note.isNotEmpty)
                Text(
                  entry.note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontStyle: FontStyle.italic,
                  ),
                ),
            ],
          ),
        ),
        IconButton(
          key: ValueKey('attendance-note-${entry.studentId}'),
          tooltip: entry.note.isEmpty ? 'Add a note' : 'Change the note',
          onPressed: locked ? null : onNote,
          icon: Icon(
            entry.note.isEmpty
                ? Icons.sticky_note_2_outlined
                : Icons.sticky_note_2_rounded,
          ),
        ),
      ],
    );
    final marks = Row(
      children: [
        for (final status in _marks)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _MarkButton(
                key: ValueKey('attendance-${entry.studentId}-${status.name}'),
                status: status,
                selected: entry.status == status,
                onSelected: locked ? null : () => onStatusChanged(status),
              ),
            ),
          ),
      ],
    );
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: entry.status == TeacherAttendanceStatus.unmarked && !locked
              ? scheme.outline
              : scheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Side by side on a wide screen; the marks under the name on a phone.
            if (constraints.maxWidth >= 720) {
              return Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 12),
                  SizedBox(width: 400, child: marks),
                  const SizedBox(width: 8),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                identity,
                const SizedBox(height: 8),
                Padding(padding: const EdgeInsets.only(right: 8), child: marks),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// One mark a student can be given: all four share the row, so each is as wide as the others.
class _MarkButton extends StatelessWidget {
  const _MarkButton({
    super.key,
    required this.status,
    required this.selected,
    required this.onSelected,
  });

  final TeacherAttendanceStatus status;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = _markColors(scheme, status);
    final label = teacherAttendanceStatusLabel(status);
    final textColor = selected
        ? foreground
        : onSelected == null
        ? scheme.onSurface.withValues(alpha: 0.38)
        : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected ? background : Colors.transparent,
        shape: StadiumBorder(
          side: BorderSide(
            color: selected ? background : scheme.outlineVariant,
          ),
        ),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onSelected,
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: textColor,
                        fontSize: 13,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubmissionPanel extends StatelessWidget {
  const _SubmissionPanel({required this.register, required this.onSubmit});

  final TeacherAttendanceRegister register;
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = register.submissionState;
    final canSubmit =
        state == TeacherAttendanceSubmissionState.draft &&
        register.unmarkedCount == 0 &&
        register.entries.isNotEmpty;
    final title = switch (state) {
      TeacherAttendanceSubmissionState.draft => 'Ready to submit?',
      TeacherAttendanceSubmissionState.queued => 'Submission queued',
      TeacherAttendanceSubmissionState.submitted =>
        register.pendingSync ? 'Submitted · sync pending' : 'Submitted',
    };
    final detail = switch (state) {
      TeacherAttendanceSubmissionState.draft =>
        register.unmarkedCount == 0
            ? 'All ${register.entries.length} students are marked.'
            : '${register.unmarkedCount} '
                  '${register.unmarkedCount == 1 ? 'student is' : 'students are'} '
                  'not marked yet.',
      TeacherAttendanceSubmissionState.queued =>
        'It is locked on this device until the school receives it.',
      TeacherAttendanceSubmissionState.submitted =>
        register.pendingSync
            ? 'It reaches the school when this device is online.'
            : 'The school has received this register.',
    };

    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            Text(detail),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: canSubmit ? onSubmit : null,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(
                state == TeacherAttendanceSubmissionState.queued
                    ? 'Waiting to send'
                    : state == TeacherAttendanceSubmissionState.submitted
                    ? 'Submitted'
                    : 'Submit attendance',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.canonical, required this.onTimetable});

  final bool canonical;
  final VoidCallback onTimetable;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 620),
      child: Card(
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.fact_check_outlined, size: 44),
              const SizedBox(height: 12),
              const Text(
                'No lesson to take attendance for yet',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              Text(
                canonical
                    ? 'A register opens for each of your timetabled lessons this term, up to today. Future and cancelled lessons do not open.'
                    : 'There is no sample attendance to show.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: onTimetable,
                icon: const Icon(Icons.calendar_month_outlined),
                label: const Text('Open timetable'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.error_outline_rounded, size: 42),
        const SizedBox(height: 8),
        const Text(
          'Could not load lesson attendance.',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Retry'),
        ),
      ],
    ),
  );
}
