import 'package:flutter/material.dart';

import '../../../core/sync/sync_scope.dart';
import '../../principal/domain/class_teacher_models.dart';
import '../data/class_register_repository.dart';
import '../domain/class_register_models.dart';

/// The class teacher's daily register. Each mark reaches the pupil's parents once it is sent;
/// until then it is a draft on this phone only.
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
  ClassRegister? _register;
  Map<String, ClassRegisterState> _sentDays = const {};
  String? _notice;
  bool _noticeIsError = false;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final classes = await widget.repository.myClasses();
      final chosen = classes.where((item) => item.classId == _class?.classId).firstOrNull ?? classes.firstOrNull;
      ClassRegister? register;
      var sentDays = const <String, ClassRegisterState>{};
      if (chosen != null) {
        register = await widget.repository.open(chosen, _day);
        sentDays = await widget.repository.sentDays(chosen);
      }
      if (!mounted) return;
      setState(() {
        _classes = classes;
        _class = chosen;
        _register = register;
        _sentDays = sentDays;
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

  Future<void> _chooseClass(MyClassTeacherLink link) async {
    setState(() {
      _class = link;
      _notice = null;
    });
    await _load();
  }

  Future<void> _chooseDay(DateTime day) async {
    setState(() {
      _day = day;
      _notice = null;
    });
    await _load();
  }

  Future<void> _mark(ClassRegisterEntry entry, DayMark mark) async {
    final register = _register;
    if (register == null || _busy) return;
    final updated = await widget.repository.mark(register, entry.studentId, mark);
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

  Future<void> _send() async {
    final register = _register;
    if (register == null || _busy) return;
    final absent = register.count(DayMark.absent);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Send ${register.className}\'s register?'),
        content: Text(
          [
            '${register.count(DayMark.present)} present, ${register.count(DayMark.late)} late, '
                '$absent absent, ${register.count(DayMark.excused)} excused.',
            register.state == ClassRegisterState.draft && _sentDays.containsKey(register.date)
                ? 'Only the parents of pupils whose mark changed will be told.'
                : 'Every pupil\'s parents will be told how their child was marked.',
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
          if (mounted) _say('Register received by the school. Parents are being told.');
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not open the class register.'),
            const SizedBox(height: 10),
            FilledButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    final classes = _classes;
    if (classes == null) return const Center(child: CircularProgressIndicator());

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Class Register', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const Text(
          'Mark each pupil once a day. When you send the register, every pupil\'s parents see the mark '
          'in their app, and parents of absent pupils are also emailed.',
        ),
        const SizedBox(height: 16),
        if (_notice != null) ...[
          _Notice(message: _notice!, error: _noticeIsError),
          const SizedBox(height: 12),
        ],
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
                    onSelected: (_) => _chooseClass(link),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ] else
            Text(_class?.className ?? '', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _DayPicker(
            day: _day,
            repository: widget.repository,
            sentDays: _sentDays,
            onChanged: _chooseDay,
          ),
          const SizedBox(height: 12),
          if (_register != null) _RegisterView(
            register: _register!,
            alreadySent: _sentDays.containsKey(_register!.date),
            busy: _busy,
            onMark: _mark,
            onMarkRestPresent: _markRestPresent,
            onDiscard: _discard,
            onSend: _send,
          ),
        ],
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
      child: Text(
        message,
        style: TextStyle(color: error ? scheme.onErrorContainer : scheme.onSecondaryContainer),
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

class _DayPicker extends StatelessWidget {
  const _DayPicker({required this.day, required this.repository, required this.sentDays, required this.onChanged});

  final DateTime day;
  final ClassRegisterRepository repository;
  final Map<String, ClassRegisterState> sentDays;
  final ValueChanged<DateTime> onChanged;

  @override
  Widget build(BuildContext context) {
    final days = repository.allowedDays;
    final today = repository.today;
    final index = days.indexOf(day);
    final sent = sentDays[isoDay(day)];
    return Row(
      children: [
        IconButton(
          key: const ValueKey('class-register-earlier'),
          tooltip: 'Earlier day',
          onPressed: index >= 0 && index < days.length - 1 ? () => onChanged(days[index + 1]) : null,
          icon: const Icon(Icons.chevron_left_rounded),
        ),
        Expanded(
          child: Column(
            children: [
              Text(_dayLabel(day, today), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
              Text(
                switch (sent) {
                  ClassRegisterState.received => 'Register received by the school',
                  ClassRegisterState.waiting => 'Register waiting to be sent',
                  _ => 'Register not sent yet',
                },
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        IconButton(
          key: const ValueKey('class-register-later'),
          tooltip: 'Later day',
          onPressed: index > 0 ? () => onChanged(days[index - 1]) : null,
          icon: const Icon(Icons.chevron_right_rounded),
        ),
      ],
    );
  }
}

class _RegisterView extends StatelessWidget {
  const _RegisterView({
    required this.register,
    required this.alreadySent,
    required this.busy,
    required this.onMark,
    required this.onMarkRestPresent,
    required this.onDiscard,
    required this.onSend,
  });

  final ClassRegister register;
  final bool alreadySent;
  final bool busy;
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
      ClassRegisterState.received => 'Received by the school. Parents have been told. You can still correct a mark.',
      ClassRegisterState.waiting => 'Sent from this phone and waiting for a connection. Parents are told once it arrives.',
      ClassRegisterState.draft => alreadySent
          ? 'You are correcting a register already sent. Parents are only told once you send the changes.'
          : 'Not sent yet. Parents are told nothing until you send the register.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(status, key: const ValueKey('class-register-status')),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mark in DayMark.values.skip(1)) _Count(label: mark.label, value: register.count(mark)),
            if (register.unmarked > 0) _Count(label: 'Not marked', value: register.unmarked, highlight: true),
          ],
        ),
        const SizedBox(height: 10),
        if (register.unmarked > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('class-register-rest-present'),
              onPressed: busy ? null : onMarkRestPresent,
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: Text(register.unmarked == register.entries.length ? 'Mark everyone present' : 'Mark the rest present'),
            ),
          ),
        const SizedBox(height: 8),
        for (final entry in register.entries)
          Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 8),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.studentName.isEmpty ? entry.studentId : entry.studentName,
                    style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final mark in DayMark.values.skip(1))
                        ChoiceChip(
                          key: ValueKey('class-register-${entry.studentId}-${mark.wire}'),
                          label: Text(mark.label),
                          selected: entry.mark == mark,
                          selectedColor: mark == DayMark.absent ? theme.colorScheme.errorContainer : null,
                          onSelected: busy ? null : (_) => onMark(entry, mark),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        if (editing)
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('class-register-send'),
                  onPressed: busy || !register.everyoneMarked ? null : onSend,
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
        if (editing && !register.everyoneMarked)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Mark every pupil to send the register.',
              style: theme.textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _Count extends StatelessWidget {
  const _Count({required this.label, required this.value, this.highlight = false});

  final String label;
  final int value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: highlight ? scheme.tertiaryContainer : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text('$label $value', style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }
}
