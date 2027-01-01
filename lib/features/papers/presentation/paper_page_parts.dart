import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/paper_document.dart';
import '../domain/paper_models.dart';
import 'paper_text.dart';
import 'paper_text_field.dart';
import 'question_editor_page.dart';
import 'question_preview.dart';

const paperKinds = [('test', 'Test'), ('exam', 'Examination'), ('assignment', 'Assignment')];

String sectionLetterName(int index) => 'Section ${String.fromCharCode(65 + index)}';

String paperDate(DateTime? at) {
  if (at == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final hour = at.hour.toString().padLeft(2, '0');
  final minute = at.minute.toString().padLeft(2, '0');
  return '${at.day} ${months[at.month - 1]} ${at.year}, $hour:$minute';
}

String examDateText(String iso) {
  final date = DateTime.tryParse(iso);
  if (date == null) return iso;
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}

Future<bool> confirmPaperStep(BuildContext context, {required String title, required String text, required String yes}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('confirm-yes'), onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ==
    true;

/// Asks why; null when cancelled. An optional reason may come back empty.
Future<String?> askPaperReason(BuildContext context, {required String title, required String label, required String yes, bool required = true}) =>
    showDialog<String>(context: context, builder: (_) => _ReasonDialog(title: title, label: label, yes: yes, required: required));

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.label, required this.yes, required this.required});

  final String title;
  final String label;
  final String yes;
  final bool required;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = !widget.required || _text.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('reason'),
        controller: _text,
        autofocus: true,
        minLines: 2,
        maxLines: 5,
        maxLength: 1000,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: widget.label),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('reason-send'),
          onPressed: ready ? () => Navigator.pop(context, _text.text.trim()) : null,
          child: Text(widget.yes),
        ),
      ],
    );
  }
}

/// The paper's details as the teacher changes them.
class PaperDetailsEdit {
  const PaperDetailsEdit({
    required this.title,
    required this.kind,
    required this.minutes,
    required this.instructions,
    required this.examDate,
    required this.largeType,
  });

  final String title;
  final String kind;
  final int minutes;
  final String instructions;

  /// yyyy-mm-dd, or null for none.
  final String? examDate;
  final bool largeType;
}

class PaperDetailsDialog extends StatefulWidget {
  const PaperDetailsDialog({super.key, required this.paper});

  final PaperDetail paper;

  @override
  State<PaperDetailsDialog> createState() => _PaperDetailsDialogState();
}

class _PaperDetailsDialogState extends State<PaperDetailsDialog> {
  late final _title = TextEditingController(text: widget.paper.summary.title);
  late final _minutes = TextEditingController(text: '${widget.paper.minutes}');
  late String _kind = widget.paper.summary.kind;
  late String _instructions = widget.paper.instructions;
  late String? _examDate = widget.paper.summary.examDate.isEmpty ? null : widget.paper.summary.examDate;
  late bool _largeType = widget.paper.largeType;

  @override
  void dispose() {
    _title.dispose();
    _minutes.dispose();
    super.dispose();
  }

  int? get _minutesValue {
    final value = int.tryParse(_minutes.text.trim());
    return value != null && value >= 1 && value <= 600 ? value : null;
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(_examDate ?? '') ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null) {
      setState(() => _examDate =
          '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final minutes = _minutesValue;
    return AlertDialog(
      title: const Text('Paper details'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              key: const ValueKey('details-title'),
              controller: _title,
              maxLength: 200,
              decoration: InputDecoration(
                labelText: 'Title (optional)',
                hintText: '${widget.paper.summary.term} ${paperKinds.firstWhere((k) => k.$1 == _kind, orElse: () => paperKinds.first).$2}',
              ),
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('details-kind'),
              initialValue: paperKinds.any((k) => k.$1 == _kind) ? _kind : 'test',
              decoration: const InputDecoration(labelText: 'Kind of paper'),
              items: [for (final k in paperKinds) DropdownMenuItem(value: k.$1, child: Text(k.$2))],
              onChanged: (v) => setState(() => _kind = v ?? _kind),
            ),
            TextField(
              key: const ValueKey('details-minutes'),
              controller: _minutes,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Time allowed, in minutes',
                errorText: minutes == null ? 'From 1 to 600 minutes' : null,
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: Text(_examDate == null ? 'No exam date set' : 'Exam date: ${examDateText(_examDate!)}')),
              TextButton(key: const ValueKey('details-date'), onPressed: _pickDate, child: Text(_examDate == null ? 'Set' : 'Change')),
              if (_examDate != null) TextButton(onPressed: () => setState(() => _examDate = null), child: const Text('Clear')),
            ]),
            SwitchListTile(
              key: const ValueKey('details-large'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Large print'),
              subtitle: const Text('Bigger letters, for young pupils.'),
              value: _largeType,
              onChanged: (v) => setState(() => _largeType = v),
            ),
            PaperTextField(
              label: 'Instructions to candidates (optional)',
              fieldKey: const ValueKey('details-instructions'),
              value: _instructions,
              minLines: 2,
              maxLength: 2000,
              onChanged: (v) => _instructions = v,
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('details-save'),
          onPressed: minutes == null
              ? null
              : () => Navigator.pop(
                    context,
                    PaperDetailsEdit(
                      title: _title.text.trim(),
                      kind: _kind,
                      minutes: minutes,
                      instructions: _instructions.trim(),
                      examDate: _examDate,
                      largeType: _largeType,
                    ),
                  ),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// A section's title, instructions and answer rule.
typedef SectionEdit = ({String title, String instructions, int? anyCount});

class SectionDialog extends StatefulWidget {
  const SectionDialog({super.key, required this.index, this.section});

  final int index;
  final PaperSection? section;

  @override
  State<SectionDialog> createState() => _SectionDialogState();
}

class _SectionDialogState extends State<SectionDialog> {
  late final _title = TextEditingController(text: widget.section?.title ?? sectionLetterName(widget.index));
  late final _count = TextEditingController(text: '${widget.section?.anyCount ?? ''}');
  late String _instructions = widget.section?.instructions ?? '';
  late bool _any = widget.section?.anyCount != null;

  @override
  void dispose() {
    _title.dispose();
    _count.dispose();
    super.dispose();
  }

  int? get _countValue {
    final value = int.tryParse(_count.text.trim());
    return value != null && value >= 1 ? value : null;
  }

  @override
  Widget build(BuildContext context) {
    final count = _countValue;
    final ready = !_any || count != null;
    return AlertDialog(
      title: Text(widget.section == null ? 'New section' : 'Section'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              key: const ValueKey('section-title'),
              controller: _title,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Title', hintText: 'Section A: Objective'),
            ),
            PaperTextField(
              label: 'Instructions for this section (optional)',
              fieldKey: const ValueKey('section-instructions'),
              value: _instructions,
              maxLength: 2000,
              onChanged: (v) => _instructions = v,
            ),
            RadioGroup<bool>(
              groupValue: _any,
              onChanged: (v) => setState(() => _any = v ?? false),
              child: const Column(children: [
                RadioListTile<bool>(key: ValueKey('section-all'), contentPadding: EdgeInsets.zero, value: false, title: Text('Pupils answer all the questions')),
                RadioListTile<bool>(key: ValueKey('section-any'), contentPadding: EdgeInsets.zero, value: true, title: Text('Pupils answer some of them')),
              ]),
            ),
            if (_any)
              TextField(
                key: const ValueKey('section-count'),
                controller: _count,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'How many they answer',
                  errorText: count == null ? 'Enter a number' : null,
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('section-save'),
          onPressed: ready
              ? () => Navigator.pop<SectionEdit>(context, (title: _title.text.trim(), instructions: _instructions.trim(), anyCount: _any ? count : null))
              : null,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// The paper's class, term, kind, time, exam date and instructions.
class PaperDetailsCard extends StatelessWidget {
  const PaperDetailsCard({super.key, required this.paper, this.onEdit});

  final PaperDetail paper;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final s = paper.summary;
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(s.shownTitle, style: theme.textTheme.titleMedium)),
            if (onEdit != null)
              TextButton.icon(
                key: const ValueKey('paper-details-edit'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('Details'),
              ),
          ]),
          const SizedBox(height: 4),
          Text([
            '${s.className} · ${s.subject}',
            '${s.term} ${s.session}'.trim(),
            s.kindLabel,
            '${paper.minutes} minutes',
            if (s.examDate.isNotEmpty) 'Exam ${examDateText(s.examDate)}',
            if (paper.largeType) 'Large print',
          ].where((p) => p.isNotEmpty).join(' · ')),
          if (!s.mine && s.author.isNotEmpty) Text('Set by ${s.author}', style: theme.textTheme.bodySmall),
          if (paper.reviewedBy.isNotEmpty && s.state == PaperState.approved)
            Text('Approved by ${paper.reviewedBy}', style: theme.textTheme.bodySmall),
          if (paper.instructions.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            PaperText(paper.instructions, style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic)),
          ],
        ]),
      ),
    );
  }
}

enum QuestionMove { up, down, copy, delete, toSection }

/// One section: its name, marks, answer rule and questions, each shown as it will print with its answers.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.section,
    required this.index,
    required this.sectionCount,
    this.editable = false,
    this.load,
    this.onEdit,
    this.onSectionMenu,
    this.onQuestion,
    this.onQuestionMenu,
    this.onAdd,
  });

  final PaperSection section;
  final int index;
  final int sectionCount;
  final bool editable;
  final PictureLoader? load;
  final VoidCallback? onEdit;
  final void Function(String action)? onSectionMenu;
  final void Function(int question)? onQuestion;
  final void Function(int question, QuestionMove move)? onQuestionMenu;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final marks = section.totalMarks;
    final name = section.title.trim().isEmpty ? sectionLetterName(index) : section.title;
    return Card(
      key: ValueKey('section-$index'),
      elevation: 0,
      shape: RoundedRectangleBorder(side: BorderSide(color: theme.colorScheme.outlineVariant), borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text('$name${marks == null ? '' : '  [${marksText(marks)}]'}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
            if (editable)
              PopupMenuButton<String>(
                key: ValueKey('section-menu-$index'),
                tooltip: 'Section',
                onSelected: (v) => v == 'edit' ? onEdit?.call() : onSectionMenu?.call(v),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Title and instructions')),
                  if (index > 0) const PopupMenuItem(value: 'up', child: Text('Move up')),
                  if (index < sectionCount - 1) const PopupMenuItem(value: 'down', child: Text('Move down')),
                  const PopupMenuItem(value: 'delete', child: Text('Delete the section')),
                ],
              ),
          ]),
          Text(
            section.anyCount == null
                ? 'Answer all the questions in this section.'
                : 'Answer any ${section.anyCount} of the ${section.questions.length} questions.',
            style: theme.textTheme.bodySmall,
          ),
          if (section.instructions.trim().isNotEmpty) PaperText(section.instructions, style: theme.textTheme.bodySmall),
          const SizedBox(height: 4),
          for (var i = 0; i < section.questions.length; i++) _QuestionTile(
            key: ValueKey('question-$index-$i'),
            question: section.questions[i],
            number: i + 1,
            count: section.questions.length,
            sectionCount: sectionCount,
            editable: editable,
            load: load,
            onTap: onQuestion == null ? null : () => onQuestion!(i),
            onMenu: onQuestionMenu == null ? null : (move) => onQuestionMenu!(i, move),
          ),
          if (section.questions.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No questions in this section yet.', style: theme.textTheme.bodyMedium),
            ),
          if (editable && onAdd != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('section-add-$index'),
                onPressed: onAdd,
                icon: const Icon(Icons.add),
                label: const Text('Add a question'),
              ),
            ),
        ]),
      ),
    );
  }
}

class _QuestionTile extends StatelessWidget {
  const _QuestionTile({
    super.key,
    required this.question,
    required this.number,
    required this.count,
    required this.sectionCount,
    required this.editable,
    this.load,
    this.onTap,
    this.onMenu,
  });

  final PaperQuestion question;
  final int number;
  final int count;
  final int sectionCount;
  final bool editable;
  final PictureLoader? load;
  final VoidCallback? onTap;
  final void Function(QuestionMove move)? onMenu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = question;
    return InkWell(
      onTap: editable ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 28, child: Text('$number.', style: const TextStyle(fontWeight: FontWeight.w700))),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              QuestionPreview(question: q, load: load),
              const SizedBox(height: 4),
              Text(
                [q.type.label, marksLabel(q.totalMarks), if (q.hasParts) '${q.parts.length} parts'].join(' · '),
                style: theme.textTheme.labelSmall?.copyWith(color: q.totalMarks == null ? theme.colorScheme.error : null),
              ),
            ]),
          ),
          if (editable && onMenu != null)
            PopupMenuButton<QuestionMove>(
              tooltip: 'Question $number',
              onSelected: onMenu,
              itemBuilder: (_) => [
                if (number > 1) const PopupMenuItem(value: QuestionMove.up, child: Text('Move up')),
                if (number < count) const PopupMenuItem(value: QuestionMove.down, child: Text('Move down')),
                if (sectionCount > 1) const PopupMenuItem(value: QuestionMove.toSection, child: Text('Move to another section')),
                const PopupMenuItem(value: QuestionMove.copy, child: Text('Make a copy')),
                const PopupMenuItem(value: QuestionMove.delete, child: Text('Delete')),
              ],
            )
          else
            const SizedBox(width: 8),
        ]),
      ),
    );
  }
}

/// What happened to the paper, newest first.
class PaperHistory extends StatelessWidget {
  const PaperHistory({super.key, required this.events});

  final List<PaperEvent> events;

  @override
  Widget build(BuildContext context) {
    if (events.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: const ValueKey('paper-history'),
      tilePadding: EdgeInsets.zero,
      title: const Text('History'),
      children: [
        for (final e in events)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(e.label),
            subtitle: Text([paperDate(e.at), e.by, if (e.reason.isNotEmpty) '"${e.reason}"'].where((p) => p.isNotEmpty).join(' · ')),
          ),
      ],
    );
  }
}
