import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/papers_api.dart';
import '../domain/paper_cbt.dart';
import '../domain/paper_document.dart';
import '../domain/paper_models.dart';
import 'paper_page.dart';
import 'paper_page_parts.dart';

/// Question Papers: a teacher's own papers and a new one; for a reviewer (the owner, the principal, a section head,
/// or whoever holds papers.approve), the papers waiting for review and the approved ones. The server decides who sees
/// which, and checks again on every step.
class QuestionPapersPage extends StatefulWidget {
  const QuestionPapersPage({
    super.key,
    required this.membership,
    required this.api,
    this.cbt,
    this.printer = printPdfBytes,
    this.pickFile = pickPaperPicture,
    this.initialView,
  });

  final SchoolMembership membership;
  final PapersApi? api;
  final PaperCbtBridge? cbt;
  final PdfPrinter printer;
  final PaperFilePicker pickFile;

  /// `mine`, `review` or `approved`: the tab to open on.
  final String? initialView;

  @override
  State<QuestionPapersPage> createState() => _QuestionPapersPageState();
}

class _QuestionPapersPageState extends State<QuestionPapersPage> {
  PaperChoices? _choices;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = widget.api;
    if (api == null) return;
    setState(() => _problem = null);
    try {
      final choices = await api.choices(widget.membership);
      if (mounted) setState(() => _choices = choices);
    } catch (error) {
      if (mounted) setState(() => _problem = paperError(error).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    if (api == null) {
      return const _Message(
        key: ValueKey('papers-no-server'),
        icon: Icons.cloud_off_outlined,
        text: "Question papers need your school's server. Connect this app to it to set and review papers.",
      );
    }
    final choices = _choices;
    if (choices == null) {
      return _problem == null
          ? const Center(child: CircularProgressIndicator())
          : _Message(key: const ValueKey('papers-problem'), icon: Icons.error_outline, text: _problem!, onRetry: _load);
    }
    final views = [
      if (choices.canSet) ('mine', 'My papers'),
      if (choices.canReview) ...[('review', 'To review'), ('approved', 'Approved')],
    ];
    if (views.isEmpty) {
      return const _Message(
        key: ValueKey('papers-none'),
        icon: Icons.lock_outline,
        text: 'Question papers are for teachers who set them and for those who review them. Nothing here is open to you.',
      );
    }
    final lists = [
      for (final v in views)
        _PaperList(
          key: ValueKey('papers-${v.$1}'),
          view: v.$1,
          membership: widget.membership,
          api: api,
          choices: choices,
          cbt: widget.cbt,
          printer: widget.printer,
          pickFile: widget.pickFile,
        ),
    ];
    if (views.length == 1) return lists.single;
    final start = views.indexWhere((v) => v.$1 == widget.initialView);
    return DefaultTabController(
      length: views.length,
      initialIndex: start < 0 ? 0 : start,
      child: Column(children: [
        TabBar(tabs: [for (final v in views) Tab(key: ValueKey('papers-tab-${v.$1}'), text: v.$2)]),
        Expanded(child: TabBarView(children: lists)),
      ]),
    );
  }
}

class _PaperList extends StatefulWidget {
  const _PaperList({
    super.key,
    required this.view,
    required this.membership,
    required this.api,
    required this.choices,
    required this.printer,
    required this.pickFile,
    this.cbt,
  });

  final String view;
  final SchoolMembership membership;
  final PapersApi api;
  final PaperChoices choices;
  final PaperCbtBridge? cbt;
  final PdfPrinter printer;
  final PaperFilePicker pickFile;

  @override
  State<_PaperList> createState() => _PaperListState();
}

class _PaperListState extends State<_PaperList> with AutomaticKeepAliveClientMixin {
  List<PaperSummary>? _papers;
  String? _problem;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final papers = await widget.api.papers(widget.membership, widget.view);
      if (mounted) {
        setState(() {
          _papers = papers;
          _problem = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _problem = paperError(error).message);
    }
  }

  Future<void> _open(String id, String title) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => PaperPage(
        membership: widget.membership,
        api: widget.api,
        paperId: id,
        title: title,
        printer: widget.printer,
        pickFile: widget.pickFile,
        cbt: widget.view == 'mine' ? widget.cbt : null,
      ),
    ));
    await _load();
  }

  Future<void> _new() async {
    final made = await showDialog<PaperDetail>(
      context: context,
      builder: (_) => NewPaperDialog(membership: widget.membership, api: widget.api, choices: widget.choices),
    );
    if (made == null || !mounted) return;
    await _open(made.id, made.summary.shownTitle);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final papers = _papers;
    final mine = widget.view == 'mine';
    if (papers == null) {
      return _problem == null
          ? const Center(child: CircularProgressIndicator())
          : _Message(icon: Icons.error_outline, text: _problem!, onRetry: _load);
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
        Row(children: [
          Expanded(
            child: Text(
              switch (widget.view) {
                'mine' => 'Set tests and examinations for the subjects you teach. A reviewer approves each paper '
                    'before it is printed.',
                'review' => 'Papers waiting for you. Check the questions and answers, then approve or send back.',
                _ => 'Approved papers, ready to print with their marking schemes.',
              },
              style: theme.textTheme.bodyMedium,
            ),
          ),
          if (mine && widget.choices.classSubjects.isNotEmpty) ...[
            const SizedBox(width: 12),
            FilledButton.icon(
              key: const ValueKey('paper-new'),
              onPressed: _new,
              icon: const Icon(Icons.add),
              label: const Text('New paper'),
            ),
          ],
        ]),
        if (mine && widget.choices.classSubjects.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('You teach no class subjects yet. When the school gives you a subject, you can set its papers.',
                key: ValueKey('papers-no-subjects')),
          ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_problem!, style: TextStyle(color: theme.colorScheme.error)),
          ),
        const SizedBox(height: 12),
        if (papers.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text(
              switch (widget.view) { 'mine' => 'No papers yet.', 'review' => 'Nothing is waiting for review.', _ => 'No approved papers yet.' },
              key: ValueKey('papers-empty-${widget.view}'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          ),
        for (final p in papers)
          Card(
            child: ListTile(
              key: ValueKey('paper-${p.id}'),
              leading: Icon(switch (p.state) {
                PaperState.draft => p.returnReason.isNotEmpty ? Icons.reply_outlined : Icons.edit_note_outlined,
                PaperState.review => Icons.hourglass_top_outlined,
                PaperState.approved => Icons.verified_outlined,
              }),
              title: Text(p.shownTitle),
              subtitle: Text([
                '${p.className} · ${p.subject}',
                '${p.term} ${p.session}'.trim(),
                '${p.questionCount} question${p.questionCount == 1 ? '' : 's'}',
                if (p.totalMarks != null) '${marksText(p.totalMarks)} marks',
                if (!p.mine && p.author.isNotEmpty) p.author,
                if (p.examDate.isNotEmpty) 'Exam ${examDateText(p.examDate)}',
              ].join(' · ')),
              trailing: Text(
                p.state == PaperState.draft && p.returnReason.isNotEmpty ? 'Sent back' : p.state.label,
                style: theme.textTheme.labelMedium,
              ),
              onTap: () => _open(p.id, p.shownTitle),
            ),
          ),
      ]),
    );
  }
}

/// Starting a paper: which class subject and term, what kind, and how long. Pops with the new draft.
class NewPaperDialog extends StatefulWidget {
  const NewPaperDialog({super.key, required this.membership, required this.api, required this.choices});

  final SchoolMembership membership;
  final PapersApi api;
  final PaperChoices choices;

  @override
  State<NewPaperDialog> createState() => _NewPaperDialogState();
}

class _NewPaperDialogState extends State<NewPaperDialog> {
  final _requestId = newLocalId('r');
  final _title = TextEditingController();
  late PaperClassSubject _subject = widget.choices.classSubjects.first;
  late String? _termId = _firstTerm(_subject);
  String _kind = 'test';
  int _minutes = 60;
  bool _busy = false;
  String? _problem;

  static String? _firstTerm(PaperClassSubject s) =>
      (s.terms.where((t) => t.extra == 'active').firstOrNull ?? s.terms.firstOrNull)?.id;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final term = _termId;
    if (term == null) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    try {
      final made = await widget.api.create(
        widget.membership,
        requestId: _requestId,
        classSubjectId: _subject.id,
        termId: term,
        kind: _kind,
        title: _title.text.trim(),
        minutes: _minutes,
        document: PaperDocument([PaperSection(title: 'Section A')]),
      );
      if (mounted) Navigator.pop(context, made);
    } catch (error) {
      if (mounted) setState(() => _problem = paperError(error).message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kinds = widget.choices.kinds.isEmpty ? [for (final k in paperKinds) NamedRef(k.$1, k.$2)] : widget.choices.kinds;
    return AlertDialog(
      title: const Text('New question paper'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              key: const ValueKey('new-paper-subject'),
              initialValue: _subject.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Class and subject'),
              items: [
                for (final s in widget.choices.classSubjects)
                  DropdownMenuItem(value: s.id, child: Text(s.label, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: _busy
                  ? null
                  : (id) => setState(() {
                        _subject = widget.choices.classSubjects.firstWhere((s) => s.id == id);
                        _termId = _firstTerm(_subject);
                      }),
            ),
            DropdownButtonFormField<String>(
              key: ValueKey('new-paper-term-${_subject.id}'),
              initialValue: _termId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Term',
                errorText: _subject.terms.isEmpty ? 'This class has no open term.' : null,
              ),
              items: [for (final t in _subject.terms) DropdownMenuItem(value: t.id, child: Text(t.name))],
              onChanged: _busy ? null : (id) => setState(() => _termId = id),
            ),
            DropdownButtonFormField<String>(
              key: const ValueKey('new-paper-kind'),
              initialValue: kinds.any((k) => k.id == _kind) ? _kind : kinds.first.id,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Kind of paper'),
              items: [for (final k in kinds) DropdownMenuItem(value: k.id, child: Text(k.name))],
              onChanged: _busy
                  ? null
                  : (v) => setState(() {
                        _kind = v ?? _kind;
                        if (_kind == 'exam' && _minutes == 60) _minutes = 120;
                      }),
            ),
            DropdownButtonFormField<int>(
              key: const ValueKey('new-paper-minutes'),
              initialValue: _minutes,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Time allowed'),
              items: [
                for (final m in const [15, 20, 30, 40, 45, 60, 75, 90, 120, 150, 180])
                  DropdownMenuItem(value: m, child: Text(m < 60 || m % 60 != 0 ? '$m minutes' : '${m ~/ 60} hour${m == 60 ? '' : 's'}')),
              ],
              onChanged: _busy ? null : (v) => setState(() => _minutes = v ?? _minutes),
            ),
            TextField(
              key: const ValueKey('new-paper-title'),
              controller: _title,
              maxLength: 200,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Title (optional)', hintText: 'Such as "First Term Examination"'),
            ),
            if (_problem != null)
              Text(_problem!, key: const ValueKey('new-paper-problem'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('new-paper-create'),
          onPressed: _busy || _termId == null ? null : _create,
          child: const Text('Start the paper'),
        ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({super.key, required this.icon, required this.text, this.onRetry});

  final IconData icon;
  final String text;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 42, color: Theme.of(context).colorScheme.outline),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
              if (onRetry != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
              ],
            ]),
          ),
        ),
      );
}
