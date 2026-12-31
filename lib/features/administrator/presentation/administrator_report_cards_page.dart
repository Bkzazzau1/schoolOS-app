import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../shared/models/school_membership.dart';
import '../../billing/presentation/premium_capability_notice.dart';
import '../../print/data/designs_api.dart';
import '../../print/data/print_repository.dart';
import '../data/administrator_academics_repository.dart';
import '../data/administrator_report_card_repository.dart';
import '../domain/administrator_academics_models.dart';
import '../domain/report_card_models.dart';
import 'pdf_printer.dart';
import 'report_card_pdf_button.dart';

class AdministratorReportCardsPage extends StatefulWidget {
  const AdministratorReportCardsPage({
    super.key,
    required this.repository,
    required this.academics,
    required this.schoolId,
    required this.schoolName,
    this.membership,
    this.onChanged,
  });

  final AdministratorReportCardRepository repository;
  final AdministratorAcademicsRepository academics;
  final String schoolId;
  final String schoolName;

  /// Who is signed in - used to fetch each student's passport photograph for
  /// the printed card. Without it (demo data) cards print without one.
  final SchoolMembership? membership;
  final VoidCallback? onChanged;

  @override
  State<AdministratorReportCardsPage> createState() => _AdministratorReportCardsPageState();
}

class _AdministratorReportCardsPageState extends State<AdministratorReportCardsPage> {
  late Future<(AdministratorReportCardSnapshot, AdministratorAcademicsSnapshot)> _future;
  String? _classId;
  String? _termId;
  String? _notice;
  bool _noticeSuccess = false;
  bool _compiling = false;
  bool _compileLocked = false;

  /// Finds released cards by pupil or class; empty shows the ten most recent.
  String _releasedQuery = '';

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<(AdministratorReportCardSnapshot, AdministratorAcademicsSnapshot)> _load() async {
    final cards = await widget.repository.load();
    final academics = await widget.academics.load();
    return (cards, academics);
  }

  void _reload() => setState(() {
        _future = _load();
      });

  /// The report card being prepared for printing (its passport photograph is
  /// fetched first), so it is not opened twice.
  String? _printing;

  Future<void> _print(ReportCard card) async {
    setState(() => _printing = card.id);
    final bytes = await reportCardPdfBytes(
      card: card,
      schoolName: widget.schoolName,
      membership: widget.membership,
      designs: DesignsScope.maybeOf(context),
      repository: PrintScope.maybeOf(context),
      media: MediaScope.maybeOf(context),
    );
    if (!mounted) return;
    setState(() => _printing = null);
    await printPdfBytes(bytes, reportCardFileName(card));
  }

  Future<void> _compile() async {
    if (_classId == null || _termId == null) return;
    setState(() => _compiling = true);
    final result = await widget.repository.compileClass(classId: _classId!, termId: _termId!);
    if (!mounted) return;
    setState(() {
      _compiling = false;
      _notice = result.message;
      _noticeSuccess = result.success;
    });
    if (result.success) {
      widget.onChanged?.call();
      _reload();
    }
  }

  Future<void> _run(Future<AdministratorReportCardActionResult> Function() action) async {
    final result = await action();
    if (!mounted) return;
    setState(() {
      _notice = result.message;
      _noticeSuccess = result.success;
    });
    if (result.success) {
      widget.onChanged?.call();
      _reload();
    }
  }

  /// Asks why the released [card] needs correcting, says what reopening does, and takes it back.
  Future<void> _correct(ReportCard card) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => _CorrectionDialog(card: card),
    );
    if (reason == null || !mounted) return;
    await _run(() => widget.repository.reopen(card, reason));
  }

  void _showHistory(ReportCard card) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${card.studentName} · history'),
        content: SizedBox(
          width: 420,
          child: card.events.isEmpty
              ? const Text('No history recorded yet.')
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final event in card.events)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(reportCardEventLabel(event.action), style: const TextStyle(fontWeight: FontWeight.w800)),
                              Text('${event.actor} · ${event.occurredAt}', style: Theme.of(context).textTheme.bodySmall),
                              if (event.comment.isNotEmpty) Text(event.comment),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(AdministratorReportCardSnapshot, AdministratorAcademicsSnapshot)>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || !snapshot.hasData) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Could not load report cards.'),
                const SizedBox(height: 10),
                FilledButton(onPressed: _reload, child: const Text('Retry')),
              ],
            ),
          );
        }
        final (cards, academics) = snapshot.requireData;
        if (!cards.permissions.canManage) {
          return const Center(child: Text('Report cards require Proprietor or Administrator authority.'));
        }
        _classId ??= academics.classes.isEmpty ? null : academics.classes.first.id;
        _termId ??= academics.terms.where((t) => t.status == 'active').map((t) => t.id).firstOrNull ??
            (academics.terms.isEmpty ? null : academics.terms.first.id);

        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Report Cards', style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 4),
              const Text(
                'Compile every roster student\'s term report from released assessment evidence, then submit and release. This never edits a score.',
              ),
              const SizedBox(height: 18),
              if (_notice != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _noticeSuccess
                        ? Theme.of(context).colorScheme.primaryContainer
                        : Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_notice!),
                ),
                const SizedBox(height: 14),
              ],
              Card(
                elevation: 0,
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Compile a class', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
                      const SizedBox(height: 12),
                      PremiumCapabilityNotice(
                        schoolId: widget.schoolId,
                        code: 'report_card_generation',
                        featureLabel: 'Generating new report cards',
                        onStatus: (enforced, available) => setState(() => _compileLocked = enforced && !available),
                      ),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: 260,
                            child: DropdownButtonFormField<String>(
                              initialValue: _classId,
                              decoration: const InputDecoration(labelText: 'Class'),
                              items: [
                                for (final item in academics.classes)
                                  DropdownMenuItem(value: item.id, child: Text('${item.name} · ${item.section}')),
                              ],
                              onChanged: (v) => setState(() => _classId = v),
                            ),
                          ),
                          SizedBox(
                            width: 220,
                            child: DropdownButtonFormField<String>(
                              initialValue: _termId,
                              decoration: const InputDecoration(labelText: 'Term'),
                              items: [
                                for (final item in academics.terms)
                                  DropdownMenuItem(value: item.id, child: Text(item.name)),
                              ],
                              onChanged: (v) => setState(() => _termId = v),
                            ),
                          ),
                          FilledButton(
                            onPressed: (_compiling || _compileLocked) ? null : _compile,
                            child: Text(_compiling ? 'Compiling…' : 'Compile'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              _section(
                title: 'Drafts · ready to submit',
                items: cards.drafts,
                emptyText: 'No draft report cards. Compile a class to make them.',
                actionLabel: 'Submit',
                onAction: (c) => _run(() => widget.repository.submit(c)),
                enabled: (c) => c.canSubmit,
              ),
              const SizedBox(height: 18),
              _section(
                title: 'Submitted · awaiting Principal review',
                items: cards.awaitingReview,
                emptyText: 'No Secondary report cards are awaiting Principal review.',
              ),
              const SizedBox(height: 18),
              _section(
                title: 'Ready to release',
                items: cards.awaitingRelease,
                emptyText: 'No report cards are ready to release.',
                actionLabel: 'Release',
                onAction: (c) => _run(() => widget.repository.release(c)),
              ),
              const SizedBox(height: 18),
              _section(
                title: _releasedQuery.isEmpty ? 'Recently released' : 'Released',
                items: _releasedMatching(cards.released),
                emptyText: _releasedQuery.isEmpty ? 'Nothing has been released yet.' : 'No released card matches.',
                actionLabel: 'Correct',
                onAction: _correct,
                enabled: (c) => c.canReopen,
                header: cards.released.isEmpty
                    ? null
                    : TextField(
                        key: const Key('released-search'),
                        decoration: const InputDecoration(
                          labelText: 'Find a released card',
                          hintText: 'Pupil or class',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) => setState(() => _releasedQuery = value.trim().toLowerCase()),
                      ),
              ),
              const SizedBox(height: 18),
              const Card(
                elevation: 0,
                child: Padding(
                  padding: EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(reportCardReleaseBoundary),
                      SizedBox(height: 8),
                      Text(reportCardPrincipalReviewBoundary),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<ReportCard> _releasedMatching(List<ReportCard> released) {
    if (_releasedQuery.isEmpty) return released.take(10).toList();
    return released
        .where((c) => '${c.studentName} ${c.className} ${c.admissionNumber}'.toLowerCase().contains(_releasedQuery))
        .take(50)
        .toList();
  }

  Widget _section({
    required String title,
    required List<ReportCard> items,
    required String emptyText,
    String? actionLabel,
    ValueChanged<ReportCard>? onAction,
    bool Function(ReportCard card)? enabled,
    Widget? header,
  }) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
            const SizedBox(height: 10),
            if (header != null) ...[header, const SizedBox(height: 10)],
            if (items.isEmpty)
              Text(emptyText)
            else
              for (final item in items)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${item.studentName} · ${item.className}'),
                  subtitle: Text(
                    item.hasEvidence
                        ? 'Average ${item.overallAverage!.round()}% · ${item.overallGrade}'
                            '${item.classPosition == null ? '' : ' · Position ${item.classPosition}/${item.classSize}'}'
                        : 'No released assessment evidence yet',
                  ),
                  trailing: Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'History',
                        icon: const Icon(Icons.history_rounded, size: 20),
                        onPressed: () => _showHistory(item),
                      ),
                      IconButton(
                        tooltip: 'Download PDF',
                        icon: _printing == item.id
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.picture_as_pdf_outlined, size: 20),
                        onPressed: _printing == null ? () => _print(item) : null,
                      ),
                      if (actionLabel == null)
                        Chip(label: Text(reportCardStateLabel(item.state)))
                      else if (item.pendingSync)
                        const Chip(label: Text('Waiting to sync'))
                      else
                        FilledButton(
                          key: Key('report-card-$actionLabel-${item.id}'),
                          onPressed: (enabled?.call(item) ?? true) ? () => onAction?.call(item) : null,
                          child: Text(actionLabel),
                        ),
                    ],
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Why a released card needs correcting, with what reopening it does. Returns the reason, or null when cancelled.
class _CorrectionDialog extends StatefulWidget {
  const _CorrectionDialog({required this.card});

  final ReportCard card;

  @override
  State<_CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<_CorrectionDialog> {
  final _reason = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _done() {
    final why = _reason.text.trim();
    if (why.isEmpty) {
      setState(() => _problem = 'Say why the report card needs correcting.');
      return;
    }
    Navigator.of(context).pop(why);
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    return AlertDialog(
      title: Text('Correct ${card.studentName}\'s report card'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${card.className} · ${card.term}'),
            const SizedBox(height: 12),
            const Text('Reopening the card for correction:'),
            const SizedBox(height: 4),
            const Text('• makes it a draft again, to compile, submit and release when it is right;'),
            const Text('• hides it from the pupil and their parents until it is released again;'),
            const Text('• makes every printed copy stop being genuine: its QR check says it was replaced.'),
            const SizedBox(height: 12),
            TextField(
              key: const Key('correction-reason'),
              controller: _reason,
              autofocus: true,
              minLines: 2,
              maxLines: 4,
              maxLength: AdministratorReportCardRepository.maxReopenReason,
              decoration: InputDecoration(
                labelText: 'Why it needs correcting',
                hintText: 'e.g. The Mathematics exam score was entered wrongly.',
                errorText: _problem,
              ),
            ),
            Text(
              "The reason is kept in the card's history, which the family sees once the card is released again.",
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(key: const Key('correction-confirm'), onPressed: _done, child: const Text('Reopen for correction')),
      ],
    );
  }
}
