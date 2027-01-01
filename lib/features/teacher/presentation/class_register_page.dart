import 'package:flutter/material.dart';

import '../../../core/sync/sync_scope.dart';
import '../../principal/domain/class_teacher_models.dart';
import '../data/class_register_repository.dart';
import '../domain/class_register_models.dart';

/// Attendance: the class teacher's register, the school's one pupil attendance. It is called in the
/// morning, the afternoon and (for extra lessons) the evening, as many a day as the head of the stage
/// decides. Each mark reaches the school once it is sent; until then it is a draft on this phone only.
class ClassRegisterPage extends StatefulWidget {
  const ClassRegisterPage({super.key, required this.repository, required this.schoolId, this.onMutationQueued});

  final ClassRegisterRepository repository;
  final String schoolId;
  final VoidCallback? onMutationQueued;

  @override
  State<ClassRegisterPage> createState() => _ClassRegisterPageState();
}

class _ClassRegisterPageState extends State<ClassRegisterPage> {
  List<MyClassTeacherLink>? _classes;
  MyClassTeacherLink? _class;
  late DateTime _day = widget.repository.today;
  RegisterTime? _session;
  List<RegisterTime> _sessions = const [RegisterTime.morning];
  ClassRegister? _register;
  Map<String, ClassRegisterState> _sent = const {};
  String? _notice;
  bool _noticeIsError = false;
  bool _busy = false;
  Object? _error;
  final _search = TextEditingController();
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final classes = await widget.repository.myClasses();
      final chosen = classes.where((item) => item.classId == _class?.classId).firstOrNull ?? classes.firstOrNull;
      ClassRegister? register;
      var sent = const <String, ClassRegisterState>{};
      var sessions = const [RegisterTime.morning];
      RegisterTime? session;
      if (chosen != null) {
        sessions = await widget.repository.sessionsFor(chosen);
        session = sessions.contains(_session) ? _session : widget.repository.likelySession(sessions);
        register = await widget.repository.open(chosen, _day, session!);
        sent = await widget.repository.sent(chosen);
      }
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _class = chosen;
        _sessions = sessions;
        _session = session;
        _register = register;
        _sent = sent;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _say(String message, {bool error = false}) => setState(() {
    _notice = message;
    _noticeIsError = error;
  });

  Future<void> _choose({MyClassTeacherLink? link, DateTime? day, RegisterTime? session}) async {
    setState(() {
      if (link != null) _class = link;
      if (day != null) _day = day;
      if (session != null) _session = session;
      _notice = null;
    });
    await _load();
  }

  Future<void> _mark(ClassRegisterEntry entry, DayMark mark) async {
    final register = _register;
    if (register == null || _busy) return;
    // Tapping the mark a pupil already has takes it off (in the evening, that leaves them out).
    final next = entry.mark == mark ? DayMark.unmarked : mark;
    final updated = await widget.repository.mark(register, entry.studentId, next);
    if (mounted) setState(() => _register = updated);
  }

  Future<void> _markRestPresent() async {
    final register = _register;
    if (register == null || _busy) return;
    final updated = await widget.repository.markRestPresent(register);
    if (mounted) setState(() => _register = updated);
  }

  Future<void> _discard() async {
    final register = _register;
    if (register == null) return;
    await widget.repository.discardDraft(register);
    _say('Changes discarded.');
    await _load();
  }

  bool get _alreadySent => _register != null && _sent.containsKey(_register!.id);

  Future<void> _send() async {
    final register = _register;
    if (register == null || _busy) return;
    final absent = register.count(DayMark.absent);
    final who = switch (register.session) {
      _ when _alreadySent => 'Only the parents of pupils whose mark changed will be told.',
      RegisterTime.morning => 'Every pupil\'s parents will be told how their child was marked.',
      _ =>
        absent == 0
            ? 'Nobody is absent, so no parent is told anything.'
            : 'The parents of the $absent absent ${absent == 1 ? 'pupil are' : 'pupils are'} told.',
    };
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Send the ${register.session.label.toLowerCase()} register?'),
        content: Text(
          [
            '${register.className}: ${register.count(DayMark.present)} present, ${register.count(DayMark.late)} late, '
                '$absent absent, ${register.count(DayMark.excused)} excused.',
            who,
          ].join('\n\n'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Not yet')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Send')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final result = await widget.repository.send(register);
      if (!mounted) return;
      if (!result.success) {
        _say(result.message, error: true);
        return;
      }
      widget.onMutationQueued?.call();
      _say(result.message);
      final confirm = ServerConfirmScope.maybeOf(context);
      if (confirm != null) {
        try {
          await confirm.afterQueued(widget.schoolId, ClassRegisterRepository.registerType, register.id);
          if (mounted) _say('Register received by the school.');
        } on StateError catch (refused) {
          await widget.repository.keepAsDraft(register);
          if (mounted) _say(refused.message, error: true);
        }
      }
      await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _timesText {
    final names = _sessions.map((time) => time.label.toLowerCase()).toList();
    final list = names.length == 1
        ? names.single
        : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
    return 'Call the register in the $list. Parents see how their child was marked in the morning, and hear '
        'about every absence.';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not open the register.'),
            const SizedBox(height: 10),
            FilledButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    final classes = _classes;
    if (classes == null) return const Center(child: CircularProgressIndicator());
    final register = _register;

    return ListView(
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
                  classes.isEmpty ? 'The class teacher calls the register for their class.' : _timesText,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                if (_notice != null) ...[_Notice(message: _notice!, error: _noticeIsError), const SizedBox(height: 12)],
                if (classes.isEmpty)
                  const Card(
                    elevation: 0,
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'You are not the class teacher of any class yet. The Principal or Administrator makes '
                        'class teachers; once you are one, your class\'s register appears here.',
                      ),
                    ),
                  )
                else ...[
                  if (classes.length > 1) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final link in classes)
                          ChoiceChip(
                            key: ValueKey('class-register-class-${link.classId}'),
                            label: Text(link.className),
                            selected: link.classId == _class?.classId,
                            onSelected: (_) => _choose(link: link),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  _Picker(
                    className: _class?.className ?? '',
                    day: _day,
                    repository: widget.repository,
                    sessions: _sessions,
                    session: _session ?? RegisterTime.morning,
                    sent: _sent,
                    classId: _class?.classId ?? '',
                    onDay: (day) => _choose(day: day),
                    onSession: (session) => _choose(session: session),
                  ),
                  const SizedBox(height: 16),
                  if (register != null)
                    _RegisterView(
                      register: register,
                      alreadySent: _alreadySent,
                      busy: _busy,
                      search: _search,
                      query: _query,
                      onSearch: (value) => setState(() => _query = value.trim().toLowerCase()),
                      onMark: _mark,
                      onMarkRestPresent: _markRestPresent,
                      onDiscard: _discard,
                      onSend: _send,
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.error});

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: error ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            error ? Icons.error_outline : Icons.check_circle_outline,
            color: error ? scheme.onErrorContainer : scheme.onSecondaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: error ? scheme.onErrorContainer : scheme.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}

const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _dayLabel(DateTime day, DateTime today) {
  final name = '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  if (day == today) return 'Today, $name';
  if (day == DateTime(today.year, today.month, today.day - 1)) return 'Yesterday, $name';
  return name;
}

/// The class, the day (with arrows back through the last 14 days) and which of the day's registers.
class _Picker extends StatelessWidget {
  const _Picker({
    required this.className,
    required this.day,
    required this.repository,
    required this.sessions,
    required this.session,
    required this.sent,
    required this.classId,
    required this.onDay,
    required this.onSession,
  });

  final String className;
  final DateTime day;
  final ClassRegisterRepository repository;
  final List<RegisterTime> sessions;
  final RegisterTime session;
  final Map<String, ClassRegisterState> sent;
  final String classId;
  final ValueChanged<DateTime> onDay;
  final ValueChanged<RegisterTime> onSession;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = repository.allowedDays;
    final index = days.indexOf(day);
    final state = sent[registerIdFor(classId, isoDay(day), session)];
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('class-register-earlier'),
                  tooltip: 'Earlier day',
                  onPressed: index >= 0 && index < days.length - 1 ? () => onDay(days[index + 1]) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        className,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      Text(_dayLabel(day, repository.today), textAlign: TextAlign.center),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('class-register-later'),
                  tooltip: 'Later day',
                  onPressed: index > 0 ? () => onDay(days[index - 1]) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            if (sessions.length > 1) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: SegmentedButton<RegisterTime>(
                  showSelectedIcon: false,
                  segments: [
                    for (final time in sessions)
                      ButtonSegment(
                        value: time,
                        icon: sent.containsKey(registerIdFor(classId, isoDay(day), time))
                            ? const Icon(Icons.check_circle, size: 18)
                            : null,
                        label: Text(time.label, key: ValueKey('class-register-session-${time.wire}')),
                      ),
                  ],
                  selected: {session},
                  onSelectionChanged: (chosen) => onSession(chosen.first),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              switch (state) {
                ClassRegisterState.received => '${session.label} register received by the school',
                ClassRegisterState.waiting => '${session.label} register waiting to be sent',
                _ => '${session.label} register not sent yet',
              },
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// The marks a teacher gives, in the order they are offered.
const _marks = [DayMark.present, DayMark.absent, DayMark.late, DayMark.excused];

/// The colours of a mark (always shown with its word, never colour alone).
(Color, Color) _markColors(ColorScheme scheme, DayMark mark) => switch (mark) {
  DayMark.present => (scheme.primaryContainer, scheme.onPrimaryContainer),
  DayMark.absent => (scheme.errorContainer, scheme.onErrorContainer),
  DayMark.late => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
  DayMark.excused => (scheme.secondaryContainer, scheme.onSecondaryContainer),
  DayMark.unmarked => (scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
};

class _RegisterView extends StatelessWidget {
  const _RegisterView({
    required this.register,
    required this.alreadySent,
    required this.busy,
    required this.search,
    required this.query,
    required this.onSearch,
    required this.onMark,
    required this.onMarkRestPresent,
    required this.onDiscard,
    required this.onSend,
  });

  final ClassRegister register;
  final bool alreadySent;
  final bool busy;
  final TextEditingController search;
  final String query;
  final ValueChanged<String> onSearch;
  final void Function(ClassRegisterEntry entry, DayMark mark) onMark;
  final VoidCallback onMarkRestPresent;
  final VoidCallback onDiscard;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (register.entries.isEmpty) {
      return const Card(
        elevation: 0,
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No pupils are listed in this class yet. Once the school enrols pupils into it, they appear here.',
          ),
        ),
      );
    }
    final editing = register.state == ClassRegisterState.draft;
    final status = switch (register.state) {
      ClassRegisterState.received => 'Received by the school. You can still correct a mark.',
      ClassRegisterState.waiting => 'Sent from this phone and waiting for a connection.',
      ClassRegisterState.draft =>
        alreadySent
            ? 'You are correcting a register already sent. Nothing changes until you send the changes.'
            : 'Not sent yet. Parents are told nothing until you send it.',
    };
    final shown = [
      for (final entry in register.entries)
        if (query.isEmpty ||
            entry.studentName.toLowerCase().contains(query) ||
            entry.studentId.toLowerCase().contains(query))
          entry,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Summary(register: register),
        const SizedBox(height: 10),
        Text(
          status,
          key: const ValueKey('class-register-status'),
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        if (!register.marksEveryone) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.tertiaryContainer.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.nightlight_outlined),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Extra lessons: mark only the pupils who should be here. Pupils you leave '
                    'unmarked are not recorded.',
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: search,
                onChanged: onSearch,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Search',
                ),
              ),
            ),
            if (register.marksEveryone && register.unmarked > 0) ...[
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                key: const ValueKey('class-register-rest-present'),
                onPressed: busy ? null : onMarkRestPresent,
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: Text(register.unmarked == register.entries.length ? 'All present' : 'Rest present'),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        for (final entry in shown) ...[
          _PupilRow(entry: entry, locked: busy, owed: register.marksEveryone, onMark: (mark) => onMark(entry, mark)),
          const SizedBox(height: 8),
        ],
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('No pupil matches "$query".', textAlign: TextAlign.center),
          ),
        const SizedBox(height: 8),
        if (editing)
          Card(
            elevation: 0,
            margin: EdgeInsets.zero,
            color: theme.colorScheme.surfaceContainerLow,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    register.readyToSend ? 'Ready to send' : 'Not ready yet',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    register.marksEveryone
                        ? (register.everyoneMarked
                              ? 'All ${register.entries.length} pupils are marked.'
                              : 'Mark every pupil to send the register: ${register.unmarked} '
                                    '${register.unmarked == 1 ? 'is' : 'are'} not marked yet.')
                        : (register.marked == 0
                              ? 'Mark the pupils at extra lessons to send the register.'
                              : '${register.marked} ${register.marked == 1 ? 'pupil' : 'pupils'} marked.'),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          key: const ValueKey('class-register-send'),
                          onPressed: busy || !register.readyToSend ? null : onSend,
                          icon: const Icon(Icons.send_rounded, size: 18),
                          label: Text(alreadySent ? 'Send changes' : 'Send register'),
                        ),
                      ),
                      if (alreadySent) ...[
                        const SizedBox(width: 8),
                        TextButton(onPressed: busy ? null : onDiscard, child: const Text('Discard changes')),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// How many are marked so far, and how many of each mark.
class _Summary extends StatelessWidget {
  const _Summary({required this.register});

  final ClassRegister register;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = register.entries.length;
    final marked = register.marked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$marked of $total marked',
                key: const ValueKey('class-register-progress'),
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (marked > 0)
              Text(
                '${register.presentPercent}% present',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(value: total == 0 ? 0 : marked / total, minHeight: 6),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mark in _marks) _Count(mark: mark, value: register.count(mark)),
            if (register.unmarked > 0) _Count(mark: DayMark.unmarked, value: register.unmarked),
          ],
        ),
      ],
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.mark, required this.value});

  final DayMark mark;
  final int value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // A mark nobody has is grey, so the colours point at what is there.
    final (background, foreground) = value == 0
        ? (scheme.surfaceContainerHighest, scheme.onSurfaceVariant)
        : _markColors(scheme, mark);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(999)),
      child: Text(
        '${mark.label} $value',
        style: TextStyle(color: foreground, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _PupilRow extends StatelessWidget {
  const _PupilRow({required this.entry, required this.locked, required this.owed, required this.onMark});

  final ClassRegisterEntry entry;
  final bool locked;

  /// Whether every pupil must be marked (not the evening), so an unmarked one stands out.
  final bool owed;
  final ValueChanged<DayMark> onMark;

  /// "Ada Obi" → "AO".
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
    final (avatarBackground, avatarForeground) = _markColors(scheme, entry.mark);
    final name = entry.studentName.trim().isEmpty ? entry.studentId : entry.studentName;
    final identity = Row(
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: avatarBackground,
          foregroundColor: avatarForeground,
          child: Text(initials(name), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
    final marks = Row(
      children: [
        for (final mark in _marks)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _MarkButton(
                key: ValueKey('class-register-${entry.studentId}-${mark.wire}'),
                mark: mark,
                selected: entry.mark == mark,
                onSelected: locked ? null : () => onMark(mark),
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
          color: owed && entry.mark == DayMark.unmarked && !locked ? scheme.outline : scheme.outlineVariant,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // Side by side on a wide screen; the marks under the name on a phone.
            if (constraints.maxWidth >= 720) {
              return Row(
                children: [
                  Expanded(child: identity),
                  const SizedBox(width: 12),
                  SizedBox(width: 400, child: marks),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [identity, const SizedBox(height: 8), marks],
            );
          },
        ),
      ),
    );
  }
}

/// One mark a pupil can be given: all four share the row, so each is as wide as the others.
class _MarkButton extends StatelessWidget {
  const _MarkButton({super.key, required this.mark, required this.selected, required this.onSelected});

  final DayMark mark;
  final bool selected;
  final VoidCallback? onSelected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (background, foreground) = _markColors(scheme, mark);
    final textColor = selected
        ? foreground
        : onSelected == null
        ? scheme.onSurface.withValues(alpha: 0.38)
        : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: mark.label,
      excludeSemantics: true,
      child: Material(
        color: selected ? background : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: selected ? background : scheme.outlineVariant)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onSelected,
          child: SizedBox(
            height: 36,
            child: Center(
              child: Text(
                mark.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: textColor,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
