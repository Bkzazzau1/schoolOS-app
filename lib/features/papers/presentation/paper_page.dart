import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/papers_api.dart';
import '../domain/paper_cbt.dart';
import '../domain/paper_document.dart';
import '../domain/paper_models.dart';
import 'paper_bank_page.dart';
import 'paper_page_parts.dart';
import 'question_editor_page.dart';

/// A picture file chosen on this device.
typedef PaperFile = ({String name, Uint8List bytes});
typedef PaperFilePicker = Future<PaperFile?> Function();

Future<PaperFile?> pickPaperPicture() async {
  final file = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['jpg', 'jpeg', 'png'],
    dialogTitle: 'A picture for the question',
  );
  if (file == null) return null;
  return (name: file.name, bytes: await file.readAsBytes());
}

/// One question paper. Its teacher writes it here while it is a draft, sends it for review and takes it back; a
/// reviewer reads it with its answers and approves it or sends it back. Both print the paper and its marking scheme.
/// Everything is on the server: nothing here works offline, and nothing is kept on the device.
class PaperPage extends StatefulWidget {
  const PaperPage({
    super.key,
    required this.membership,
    required this.api,
    required this.paperId,
    this.title = 'Question paper',
    this.printer = printPdfBytes,
    this.pickFile = pickPaperPicture,
    this.cbt,
  });

  final SchoolMembership membership;
  final PapersApi api;
  final String paperId;
  final String title;
  final PdfPrinter printer;
  final PaperFilePicker pickFile;

  /// CBT Practice, for a teacher: copying questions in and sending them out.
  final PaperCbtBridge? cbt;

  @override
  State<PaperPage> createState() => _PaperPageState();
}

class _PaperPageState extends State<PaperPage> {
  PaperDetail? _paper;
  PaperDocument _doc = PaperDocument();
  bool _dirty = false;
  bool _busy = false;
  String? _loadProblem;
  String? _notice;
  bool _changedElsewhere = false;
  List<String> _problems = const [];
  final _pictures = <String, Future<Uint8List>>{};

  SchoolMembership get _m => widget.membership;
  bool get _editable => _paper?.may.edit == true && !_busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final paper = await widget.api.paper(_m, widget.paperId);
      if (!mounted) return;
      setState(() {
        _take(paper);
        _loadProblem = null;
        _notice = null;
        _changedElsewhere = false;
      });
    } catch (error) {
      if (mounted) setState(() => _loadProblem = paperError(error).message);
    }
  }

  void _take(PaperDetail paper) {
    _paper = paper;
    _doc = paper.document.copy();
    _dirty = false;
    _problems = paper.problems;
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  /// Runs one step against the server, showing what went wrong. True when it worked.
  Future<bool> _run(Future<void> Function() work, {String? done}) async {
    setState(() {
      _busy = true;
      _notice = null;
      _changedElsewhere = false;
    });
    try {
      await work();
      if (done != null && mounted) _say(done);
      return true;
    } catch (error) {
      final e = paperError(error);
      if (mounted) {
        setState(() {
          _notice = e.message;
          _changedElsewhere = error is ApiException && error.code == 'changed';
          if (e.problems.isNotEmpty) _problems = e.problems;
        });
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _change(VoidCallback edit) => setState(() {
    edit();
    _dirty = true;
  });

  Future<bool> _save({String? done = 'Saved.'}) async {
    if (!_dirty) return true;
    final paper = _paper!;
    return _run(() async {
      final saved = await widget.api.save(_m, paper.id, version: paper.version, document: _doc);
      if (mounted) setState(() => _take(saved));
    }, done: done);
  }

  // Pictures ---------------------------------------------------------------------------------------------------------

  Future<Uint8List> _loadPicture(String assetId) {
    final known = _pictures[assetId];
    if (known != null) return known;
    final future = widget.api.picture(_m, assetId);
    _pictures[assetId] = future;
    future.catchError((Object _) {
      _pictures.remove(assetId);
      return Uint8List(0);
    });
    return future;
  }

  Future<String> _sendPicture(Uint8List bytes, String name) async {
    if (bytes.length > PapersApi.pictureMaxBytes) throw 'it is larger than 8 MB';
    final type = pictureMimeType(bytes);
    if (type == null) throw 'only JPEG and PNG pictures go on a paper';
    try {
      final id = await widget.api.uploadPicture(_m, _paper!.id, bytes: bytes, fileName: name, mimeType: type);
      _pictures[id] = Future.value(bytes);
      return id;
    } catch (error) {
      throw paperError(error).message;
    }
  }

  Future<QuestionPicture?> _pickPicture() async {
    final file = await widget.pickFile();
    if (file == null) return null;
    return QuestionPicture(await _sendPicture(file.bytes, file.name), 'medium');
  }

  /// Gives a copied question its own copies of its pictures, sent for this paper.
  Future<void> _copyPictures(PaperQuestion q, Future<Uint8List> Function(String asset) fetch) async {
    Future<QuestionPicture?> copy(QuestionPicture? picture) async {
      if (picture == null) return null;
      final bytes = await fetch(picture.asset);
      return QuestionPicture(
        await _sendPicture(bytes, 'picture-${picture.asset}.${pictureMimeType(bytes) == 'image/png' ? 'png' : 'jpg'}'),
        picture.size,
      );
    }

    Future<void> walk(List<PaperPart> parts) async {
      for (final part in parts) {
        part.picture = await copy(part.picture);
        await walk(part.parts);
      }
    }

    q.picture = await copy(q.picture);
    await walk(q.parts);
  }

  // Sections and questions -------------------------------------------------------------------------------------------

  Future<void> _editSection(int? index) async {
    final section = index == null ? null : _doc.sections[index];
    final edit = await showDialog<SectionEdit>(
      context: context,
      builder: (_) => SectionDialog(index: index ?? _doc.sections.length, section: section),
    );
    if (edit == null) return;
    _change(() {
      final target = section ?? (PaperSection()..questions = []);
      target
        ..title = edit.title
        ..instructions = edit.instructions
        ..anyCount = edit.anyCount;
      if (section == null) _doc.sections.add(target);
    });
  }

  Future<void> _sectionMenu(int index, String action) async {
    switch (action) {
      case 'up':
        _change(() => _doc.sections.insert(index - 1, _doc.sections.removeAt(index)));
      case 'down':
        _change(() => _doc.sections.insert(index + 1, _doc.sections.removeAt(index)));
      case 'delete':
        final section = _doc.sections[index];
        if (section.questions.isNotEmpty &&
            !await confirmPaperStep(
              context,
              title: 'Delete this section?',
              text: 'Its ${section.questions.length} question${section.questions.length == 1 ? '' : 's'} go with it.',
              yes: 'Delete',
            )) {
          return;
        }
        _change(() => _doc.sections.removeAt(index));
    }
  }

  List<PaperTopic> get _topics {
    final paper = _paper!;
    return [
      ...paper.topics.where((t) => t.termId == paper.summary.termId),
      ...paper.topics.where((t) => t.termId != paper.summary.termId),
    ];
  }

  Future<PaperQuestion?> _openEditor(PaperQuestion q, int number) => Navigator.of(context).push<PaperQuestion>(
    MaterialPageRoute(
      builder: (_) => QuestionEditorPage(
        question: q,
        number: number,
        topics: _topics,
        pickPicture: _pickPicture,
        loadPicture: _loadPicture,
      ),
    ),
  );

  Future<void> _editQuestion(int section, int index) async {
    final questions = _doc.sections[section].questions;
    final edited = await _openEditor(questions[index], index + 1);
    if (edited != null && mounted) _change(() => questions[index] = edited);
  }

  Future<void> _questionMenu(int section, int index, QuestionMove move) async {
    final questions = _doc.sections[section].questions;
    switch (move) {
      case QuestionMove.up:
        _change(() => questions.insert(index - 1, questions.removeAt(index)));
      case QuestionMove.down:
        _change(() => questions.insert(index + 1, questions.removeAt(index)));
      case QuestionMove.copy:
        _change(() => questions.insert(index + 1, questions[index].copyWithNewIds()));
      case QuestionMove.delete:
        if (await confirmPaperStep(
          context,
          title: 'Delete question ${index + 1}?',
          text: 'It comes off this paper.',
          yes: 'Delete',
        )) {
          _change(() => questions.removeAt(index));
        }
      case QuestionMove.toSection:
        final target = await showDialog<int>(
          context: context,
          builder: (context) => SimpleDialog(
            title: const Text('Move to'),
            children: [
              for (var i = 0; i < _doc.sections.length; i++)
                if (i != section)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, i),
                    child: Text(_doc.sections[i].title.trim().isEmpty ? sectionLetterName(i) : _doc.sections[i].title),
                  ),
            ],
          ),
        );
        if (target != null) _change(() => _doc.sections[target].questions.add(questions.removeAt(index)));
    }
  }

  Future<void> _add(int section) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final type in QuestionType.values)
              ListTile(
                key: ValueKey('add-${type.wire}'),
                leading: Icon(_typeIcon(type)),
                title: Text(type.label),
                onTap: () => Navigator.pop(context, type.wire),
              ),
            const Divider(),
            ListTile(
              key: const ValueKey('add-bank'),
              leading: const Icon(Icons.inventory_2_outlined),
              title: const Text('From the question bank'),
              onTap: () => Navigator.pop(context, 'bank'),
            ),
            if (widget.cbt != null)
              ListTile(
                key: const ValueKey('add-cbt'),
                leading: const Icon(Icons.quiz_outlined),
                title: const Text('From one of my CBT tests'),
                onTap: () => Navigator.pop(context, 'cbt'),
              ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'bank') return _fromBank(section);
    if (choice == 'cbt') return _fromCbt(section);
    final questions = _doc.sections[section].questions;
    final made = await _openEditor(PaperQuestion.blank(QuestionType.of(choice)), questions.length + 1);
    if (made != null && mounted) _change(() => questions.add(made));
  }

  Future<void> _fromBank(int section) async {
    final paper = _paper!;
    final chosen = await Navigator.of(context).push<List<BankQuestion>>(
      MaterialPageRoute(
        builder: (_) => PaperBankPage(
          membership: _m,
          api: widget.api,
          subjectId: paper.summary.subjectId,
          classId: paper.summary.classId,
          className: paper.summary.className,
          topics: _topics,
        ),
      ),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    final topicIds = {for (final t in paper.topics) t.id};
    final copies = <PaperQuestion>[];
    final ok = await _run(() async {
      for (final item in chosen) {
        final copy = item.question.copyWithNewIds();
        if (!topicIds.contains(copy.topicId)) copy.topicId = null;
        await _copyPictures(copy, (asset) => widget.api.bankPicture(_m, item.id, asset));
        copies.add(copy);
      }
    });
    if (!mounted) return;
    if (copies.isNotEmpty) _change(() => _doc.sections[section].questions.addAll(copies));
    if (ok) _say('${copies.length} question${copies.length == 1 ? '' : 's'} added from the bank.');
  }

  Future<void> _fromCbt(int section) async {
    List<CbtTestQuestions> tests;
    try {
      tests = await widget.cbt!.tests();
    } catch (error) {
      if (mounted) _say('Your CBT tests could not be read: $error');
      return;
    }
    if (!mounted) return;
    if (tests.isEmpty) {
      _say('You have no CBT tests with questions yet.');
      return;
    }
    final chosen = await showDialog<CbtTestQuestions>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Copy questions from'),
        children: [
          for (final test in tests)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, test),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(test.title),
                subtitle: Text(
                  '${test.label} · ${test.questions.length} question${test.questions.length == 1 ? '' : 's'}',
                ),
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    _change(() => _doc.sections[section].questions.addAll([for (final q in chosen.questions) paperQuestionFromCbt(q)]));
    _say(
      '${chosen.questions.length} question${chosen.questions.length == 1 ? '' : 's'} copied from "${chosen.title}".',
    );
  }

  Future<void> _sendToCbt() async {
    final paper = _paper!;
    final all = [for (final s in _doc.sections) ...s.questions];
    final ready = [
      for (final q in all)
        if (cbtRefusal(q) == null) q,
    ];
    if (ready.isEmpty) {
      _say(
        'No question here can go to CBT. CBT takes complete multiple-choice and true-or-false questions without '
        'tables or pictures.',
      );
      return;
    }
    final left = all.length - ready.length;
    final go = await confirmPaperStep(
      context,
      title: 'Send ${ready.length} question${ready.length == 1 ? '' : 's'} to CBT?',
      text:
          'They are added to your CBT draft for ${paper.summary.className} · ${paper.summary.subject}.'
          '${left > 0 ? ' $left other question${left == 1 ? ' stays' : 's stay'} on the paper only.' : ''} Pupils see CBT '
          'questions once you publish the test, so do not publish exam questions before the exam.',
      yes: 'Send',
    );
    if (!go || !mounted) return;
    try {
      final message = await widget.cbt!.send(
        classSubjectId: paper.summary.classSubjectId,
        termId: paper.summary.termId,
        title: paper.summary.shownTitle,
        questions: [for (final q in ready) cbtQuestionFromPaper(q)],
      );
      if (mounted) _say(message);
    } catch (error) {
      if (mounted) _say('The questions were not sent to CBT: $error');
    }
  }

  // The paper's steps ------------------------------------------------------------------------------------------------

  Future<void> _editDetails() async {
    final paper = _paper!;
    final edit = await showDialog<PaperDetailsEdit>(
      context: context,
      builder: (_) => PaperDetailsDialog(paper: paper),
    );
    if (edit == null || !mounted) return;
    await _run(() async {
      final saved = await widget.api.save(
        _m,
        paper.id,
        version: paper.version,
        document: _dirty ? _doc : null,
        kind: edit.kind,
        title: edit.title,
        minutes: edit.minutes,
        instructions: edit.instructions,
        examDate: edit.examDate,
        clearExamDate: edit.examDate == null,
        largeType: edit.largeType,
      );
      if (mounted) setState(() => _take(saved));
    }, done: 'Saved.');
  }

  Future<void> _pdf(String part) async {
    if (_dirty && _paper!.may.edit && !await _save(done: null)) return;
    final paper = _paper!;
    await _run(() async {
      final bytes = await widget.api.pdf(_m, paper.id, part);
      await widget.printer(bytes, '${paper.summary.shownTitle}${part == 'scheme' ? ' - marking scheme' : ''}');
    });
  }

  /// The sections made only of multiple-choice questions: each can have an objective answer sheet (questions are
  /// numbered afresh in each section, so a sheet is for one section).
  List<int> get _objectiveSections => [
    for (final (index, section) in _doc.sections.indexed)
      if (section.questions.isNotEmpty && section.questions.every((q) => q.type == QuestionType.choice)) index,
  ];

  /// The school's objective sheet for an approved paper: blank to photocopy, or named for the class (the server
  /// lets the owner, the administrator and the principal print names).
  Future<void> _answerSheet() async {
    final paper = _paper!;
    final sections = _objectiveSections;
    if (sections.isEmpty) return;
    final namesAllowed = const {
      SchoolRole.proprietor,
      SchoolRole.administrator,
      SchoolRole.principal,
    }.contains(_m.role);
    final choice = await showDialog<(int, String)>(
      context: context,
      builder: (context) => _AnswerSheetDialog(
        sections: [
          for (final index in sections)
            (
              index,
              _doc.sections[index].title.trim().isEmpty ? sectionLetterName(index) : _doc.sections[index].title,
              _doc.sections[index].questions.length,
            ),
        ],
        namesAllowed: namesAllowed,
      ),
    );
    if (choice == null || !mounted) return;
    final (section, kind) = choice;
    await _run(() async {
      final bytes = await widget.api.answerSheet(_m, paper.id, kind: kind, section: section);
      await widget.printer(bytes, '${paper.summary.shownTitle} - answer sheet');
    });
  }

  Future<void> _submit() async {
    if (!await _save(done: null) || !mounted) return;
    if (_problems.isNotEmpty) {
      setState(() => _notice = 'Finish the paper before sending it for review.');
      return;
    }
    final go = await confirmPaperStep(
      context,
      title: 'Send for review?',
      text:
          'A reviewer checks the paper and its answers, then approves it or sends it back to you. You cannot change '
          'it while it waits, but you can take it back.',
      yes: 'Send for review',
    );
    if (!go || !mounted) return;
    final paper = _paper!;
    await _run(() async {
      final sent = await widget.api.submit(_m, paper.id, paper.version);
      if (mounted) setState(() => _take(sent));
    }, done: 'Sent for review.');
  }

  Future<void> _withdraw() async {
    final go = await confirmPaperStep(
      context,
      title: 'Take it back?',
      text: 'The paper becomes your draft again, and leaves the reviewers\' list.',
      yes: 'Take it back',
    );
    if (!go || !mounted) return;
    final paper = _paper!;
    await _run(() async {
      final back = await widget.api.withdraw(_m, paper.id);
      if (mounted) setState(() => _take(back));
    }, done: 'It is your draft again.');
  }

  Future<void> _approve() async {
    final go = await confirmPaperStep(
      context,
      title: 'Approve this paper?',
      text: 'Check the questions and answers first. Its teacher is told, and its questions join the question bank.',
      yes: 'Approve',
    );
    if (!go || !mounted) return;
    final paper = _paper!;
    await _run(() async {
      final approved = await widget.api.approve(_m, paper.id, paper.version);
      if (mounted) setState(() => _take(approved));
    }, done: 'Approved.');
  }

  Future<void> _return() async {
    final reason = await askPaperReason(
      context,
      title: 'Send it back',
      label: 'What the teacher should change',
      yes: 'Send back',
    );
    if (reason == null || !mounted) return;
    final paper = _paper!;
    final ok = await _run(() => widget.api.returnPaper(_m, paper.id, paper.version, reason));
    if (ok && mounted) Navigator.of(context).pop(true);
    if (ok && mounted) _say('Sent back to its teacher.');
  }

  Future<void> _reopen() async {
    final paper = _paper!;
    final author = paper.summary.mine;
    final reason = await askPaperReason(
      context,
      title: 'Open it again?',
      label: author ? 'Why (optional)' : 'Why it needs changing',
      yes: 'Open again',
      required: !author,
    );
    if (reason == null || !mounted) return;
    PaperDetail? again;
    final ok = await _run(() async => again = await widget.api.reopen(_m, paper.id, reason: reason));
    if (!ok || !mounted) return;
    if (again == null) {
      Navigator.of(context).pop(true);
      _say('It is a draft again, with its teacher.');
    } else {
      setState(() => _take(again!));
      _say('It is a draft again. Its questions left the question bank.');
    }
  }

  Future<void> _discard() async {
    final go = await confirmPaperStep(
      context,
      title: 'Discard this draft?',
      text: 'Nobody will see it again.',
      yes: 'Discard',
    );
    if (!go || !mounted) return;
    final ok = await _run(() => widget.api.discard(_m, _paper!.id));
    if (ok && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _leave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save your changes?'),
        content: const Text('The changes to this paper are not saved yet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, 'leave'), child: const Text('Leave without saving')),
          FilledButton(
            key: const ValueKey('leave-save'),
            onPressed: () => Navigator.pop(context, 'save'),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'save' && !await _save()) return;
    if (mounted) {
      setState(() => _dirty = false);
      Navigator.of(context).pop(true);
    }
  }

  // Building ---------------------------------------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final paper = _paper;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(paper?.summary.shownTitle ?? widget.title, overflow: TextOverflow.ellipsis),
          actions: [
            if (paper != null && paper.may.edit && _dirty)
              TextButton(key: const ValueKey('paper-save'), onPressed: _busy ? null : _save, child: const Text('Save')),
            if (paper != null && paper.summary.mine && widget.cbt != null)
              PopupMenuButton<String>(
                key: const ValueKey('paper-menu'),
                onSelected: (v) => v == 'cbt' ? _sendToCbt() : null,
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    key: ValueKey('paper-send-cbt'),
                    value: 'cbt',
                    child: Text('Send objective questions to CBT'),
                  ),
                ],
              ),
          ],
        ),
        body: paper == null ? _loading() : _body(paper),
      ),
    );
  }

  Widget _loading() => Center(
    child: _loadProblem == null
        ? const CircularProgressIndicator()
        : Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_loadProblem!, key: const ValueKey('paper-load-problem'), textAlign: TextAlign.center),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('Try again')),
              ],
            ),
          ),
  );

  Widget _body(PaperDetail paper) {
    final theme = Theme.of(context);
    final may = paper.may;
    final editable = _editable;
    final total = _doc.totalMarks;
    final count = _doc.questionCount;
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
      children: [
        SizedBox(height: 4, child: _busy ? const LinearProgressIndicator() : null),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Chip(
              key: const ValueKey('paper-state'),
              avatar: Icon(_stateIcon(paper.state), size: 18),
              label: Text(paper.state.label),
            ),
            Text(
              '$count question${count == 1 ? '' : 's'} · ${total == null ? 'marks missing' : '${marksText(total)} marks'}',
            ),
            if (_dirty)
              Text(
                'Not saved',
                style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w700),
              ),
          ],
        ),
        if (paper.state == PaperState.draft && paper.summary.returnReason.isNotEmpty)
          _Banner(
            key: const ValueKey('paper-returned'),
            icon: Icons.reply_outlined,
            text: 'Sent back: ${paper.summary.returnReason}',
          ),
        if (paper.state == PaperState.review && paper.summary.mine)
          const _Banner(icon: Icons.hourglass_top_outlined, text: 'Waiting for a reviewer. Take it back to change it.'),
        if (_notice != null)
          _Banner(
            key: const ValueKey('paper-notice'),
            icon: Icons.error_outline,
            text: _notice!,
            error: true,
            action: _changedElsewhere ? TextButton(onPressed: _load, child: const Text('Load it again')) : null,
          ),
        if (paper.state == PaperState.draft && may.edit && _problems.isNotEmpty)
          Card(
            key: const ValueKey('paper-problems'),
            color: theme.colorScheme.errorContainer,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _dirty ? 'Still to do (as last saved)' : 'Still to do before review',
                    style: TextStyle(fontWeight: FontWeight.w700, color: theme.colorScheme.onErrorContainer),
                  ),
                  for (final p in _problems.take(12))
                    Text('• $p', style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                  if (_problems.length > 12)
                    Text(
                      '… and ${_problems.length - 12} more',
                      style: TextStyle(color: theme.colorScheme.onErrorContainer),
                    ),
                ],
              ),
            ),
          ),
        PaperDetailsCard(paper: paper, onEdit: editable ? _editDetails : null),
        for (var i = 0; i < _doc.sections.length; i++)
          SectionCard(
            section: _doc.sections[i],
            index: i,
            sectionCount: _doc.sections.length,
            editable: editable,
            load: _loadPicture,
            onEdit: () => _editSection(i),
            onSectionMenu: (action) => _sectionMenu(i, action),
            onQuestion: (q) => _editQuestion(i, q),
            onQuestionMenu: (q, move) => _questionMenu(i, q, move),
            onAdd: () => _add(i),
          ),
        if (_doc.sections.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              editable
                  ? 'Start with a section, such as "Section A: Objective", then add its questions.'
                  : 'This paper has no questions.',
              textAlign: TextAlign.center,
            ),
          ),
        if (editable)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('paper-add-section'),
              onPressed: () => _editSection(null),
              icon: const Icon(Icons.playlist_add),
              label: const Text('Add a section'),
            ),
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (may.submit)
              FilledButton.icon(
                key: const ValueKey('paper-submit'),
                onPressed: _busy ? null : _submit,
                icon: const Icon(Icons.send_outlined),
                label: const Text('Send for review'),
              ),
            if (may.approve)
              FilledButton.icon(
                key: const ValueKey('paper-approve'),
                onPressed: _busy ? null : _approve,
                icon: const Icon(Icons.verified_outlined),
                label: const Text('Approve'),
              ),
            if (may.returnPaper)
              OutlinedButton.icon(
                key: const ValueKey('paper-return'),
                onPressed: _busy ? null : _return,
                icon: const Icon(Icons.reply_outlined),
                label: const Text('Send back'),
              ),
            if (may.withdraw)
              OutlinedButton.icon(
                key: const ValueKey('paper-withdraw'),
                onPressed: _busy ? null : _withdraw,
                icon: const Icon(Icons.undo),
                label: const Text('Take it back'),
              ),
            if (may.reopen)
              OutlinedButton.icon(
                key: const ValueKey('paper-reopen'),
                onPressed: _busy ? null : _reopen,
                icon: const Icon(Icons.lock_open_outlined),
                label: const Text('Open it again'),
              ),
            if (may.pdf) ...[
              OutlinedButton.icon(
                key: const ValueKey('paper-pdf-paper'),
                onPressed: _busy ? null : () => _pdf('paper'),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('Paper PDF'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('paper-pdf-scheme'),
                onPressed: _busy ? null : () => _pdf('scheme'),
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Marking scheme PDF'),
              ),
              if (paper.state == PaperState.approved && _objectiveSections.isNotEmpty)
                OutlinedButton.icon(
                  key: const ValueKey('paper-answer-sheet'),
                  onPressed: _busy ? null : _answerSheet,
                  icon: const Icon(Icons.grid_on_outlined),
                  label: const Text('Objective answer sheet'),
                ),
            ],
            if (may.discard)
              TextButton.icon(
                key: const ValueKey('paper-discard'),
                onPressed: _busy ? null : _discard,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Discard'),
              ),
          ],
        ),
        if (paper.state != PaperState.approved)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'PDFs of a paper not yet approved print "DRAFT" across each page.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 8),
        PaperHistory(events: paper.history),
      ],
    );
  }
}

IconData _typeIcon(QuestionType type) => switch (type) {
  QuestionType.choice => Icons.radio_button_checked,
  QuestionType.trueFalse => Icons.rule,
  QuestionType.fill => Icons.short_text,
  QuestionType.short => Icons.notes,
  QuestionType.matching => Icons.compare_arrows,
  QuestionType.theory => Icons.subject,
};

IconData _stateIcon(PaperState state) => switch (state) {
  PaperState.draft => Icons.edit_note_outlined,
  PaperState.review => Icons.hourglass_top_outlined,
  PaperState.approved => Icons.verified_outlined,
};

class _Banner extends StatelessWidget {
  const _Banner({super.key, required this.icon, required this.text, this.error = false, this.action});

  final IconData icon;
  final String text;
  final bool error;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = error ? scheme.onErrorContainer : scheme.onSecondaryContainer;
    return Card(
      elevation: 0,
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: TextStyle(color: color)),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

/// Which objective section's answer sheet, and blank or named.
class _AnswerSheetDialog extends StatefulWidget {
  const _AnswerSheetDialog({required this.sections, required this.namesAllowed});

  /// (place in the paper, name, number of questions).
  final List<(int, String, int)> sections;
  final bool namesAllowed;

  @override
  State<_AnswerSheetDialog> createState() => _AnswerSheetDialogState();
}

class _AnswerSheetDialogState extends State<_AnswerSheetDialog> {
  late int _section = widget.sections.first.$1;
  String _kind = 'blank';

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Objective answer sheet'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "The school's objective sheet, with this paper's questions, options, class and subject printed.",
              ),
              if (widget.sections.length > 1) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  key: const ValueKey('answer-sheet-section'),
                  isExpanded: true,
                  initialValue: _section,
                  decoration: const InputDecoration(labelText: 'Section'),
                  items: [
                    for (final (index, name, count) in widget.sections)
                      DropdownMenuItem(
                        value: index,
                        child: Text('$name · $count questions', overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) => setState(() => _section = value ?? _section),
                ),
              ],
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _kind,
                onChanged: (value) => setState(() => _kind = value ?? _kind),
                child: Column(
                  children: [
                    const RadioListTile<String>(
                      key: ValueKey('answer-sheet-blank'),
                      value: 'blank',
                      contentPadding: EdgeInsets.zero,
                      title: Text('Blank, to photocopy'),
                    ),
                    RadioListTile<String>(
                      key: const ValueKey('answer-sheet-named'),
                      value: 'named',
                      enabled: widget.namesAllowed,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Named, for every pupil of the class'),
                      subtitle: widget.namesAllowed
                          ? null
                          : const Text('The owner, the administrator or the principal prints these.'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('answer-sheet-get'),
          onPressed: () => Navigator.of(context).pop((_section, _kind)),
          child: const Text('Get the PDF'),
        ),
      ],
    );
  }
}
