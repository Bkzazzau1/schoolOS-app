import 'dart:math';

import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/pdf_printer.dart';
import '../data/plan_signing_api.dart';
import '../domain/plan_signing_models.dart';
import 'my_signature.dart';
import 'signer_week_print.dart';

/// Lesson plans for whoever signs them (docs/contracts/lesson-plan-signing.md): the owner, the principal for
/// Secondary, a section head for their stage, or whoever holds `lessonplans.sign`. The server decides which plans
/// each of them sees. Plans waiting are signed with the signer's own signature, or returned with what to change.
class PlansToSignPage extends StatefulWidget {
  const PlansToSignPage({
    super.key,
    required this.membership,
    required this.api,
    this.printer = printPdfBytes,
    this.saver = savePdfBytes,
    this.pickPhoto = pickSignaturePhoto,
  });

  final SchoolMembership membership;
  final PlanSigningApi? api;
  final PdfPrinter printer;
  final PdfSaver saver;
  final SignaturePhotoPicker pickPhoto;

  @override
  State<PlansToSignPage> createState() => _PlansToSignPageState();
}

class _PlansToSignPageState extends State<PlansToSignPage> {
  static const _views = [
    ('waiting', 'Waiting'),
    ('signed', 'Signed'),
    ('returned', 'Returned'),
  ];

  String _view = 'waiting';
  Future<SigningList>? _list;
  MySignature? _signature;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final api = widget.api;
    if (api == null) return;
    final list = api.plans(widget.membership, _view);
    setState(() {
      _list = list;
    });
    api.signature(widget.membership).then((value) {
      if (mounted) setState(() => _signature = value);
    }, onError: (_) {});
  }

  Future<void> _changeSignature() async {
    final api = widget.api;
    if (api == null) return;
    final kept = await askForSignature(
      context,
      membership: widget.membership,
      api: api,
      pickPhoto: widget.pickPhoto,
    );
    if (kept != null && mounted) {
      setState(() => _signature = kept);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Signature saved.')));
    }
  }

  Future<void> _open(SigningPlanSummary plan) async {
    final api = widget.api;
    if (api == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlanToSignPage(
          membership: widget.membership,
          api: api,
          planId: plan.id,
          printer: widget.printer,
          saver: widget.saver,
          pickPhoto: widget.pickPhoto,
        ),
      ),
    );
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.api == null) {
      return const _Message(
        icon: Icons.cloud_off_outlined,
        text:
            'Signing lesson plans needs the school server. Sign in to your school online to use it.',
      );
    }
    return RefreshIndicator(
      onRefresh: () async => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 820),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Lesson plans to sign',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Teachers send their plans here. Sign them, or return them with what to change.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton.icon(
                      key: const Key('signer-week-print'),
                      onPressed: () => downloadSignerWeek(
                        context,
                        membership: widget.membership,
                        api: widget.api!,
                        printer: widget.printer,
                        saver: widget.saver,
                      ),
                      icon: const Icon(Icons.print_outlined),
                      label: const Text('Download or print a week'),
                    ),
                  ),
                  const SizedBox(height: 16),
                  MySignatureCard(
                    signature: _signature,
                    onChange: _changeSignature,
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<String>(
                    segments: [
                      for (final (key, label) in _views)
                        ButtonSegment(
                          value: key,
                          label: Text(label, key: Key('plans-view-$key')),
                        ),
                    ],
                    selected: {_view},
                    showSelectedIcon: false,
                    onSelectionChanged: (chosen) {
                      _view = chosen.first;
                      _load();
                    },
                  ),
                  const SizedBox(height: 12),
                  FutureBuilder<SigningList>(
                    future: _list,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return _Message(
                          icon: Icons.error_outline,
                          text: planSigningError(snapshot.error!),
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()),
                        );
                      }
                      final plans = snapshot.data!.plans;
                      if (plans.isEmpty) {
                        return _Message(
                          icon: Icons.task_alt,
                          text: switch (_view) {
                            'waiting' =>
                              'No lesson plans are waiting for your signature.',
                            'signed' => 'No signed plans yet.',
                            _ => 'No returned plans.',
                          },
                        );
                      }
                      return Column(
                        children: [
                          for (final plan in plans)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _PlanCard(
                                plan: plan,
                                onTap: () => _open(plan),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({required this.plan, required this.onTap});

  final SigningPlanSummary plan;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final footer = plan.signed
        ? 'Signed by ${plan.signedBy ?? ''} · ${shortDate(plan.signedAt)}'
        : plan.returned
        ? 'Returned by ${plan.reviewerName ?? ''} · ${shortDate(plan.reviewedAt)}'
        : 'Sent ${shortDate(plan.submittedAt)}';
    return Card(
      key: Key('sign-plan-${plan.id}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${plan.className} · ${plan.subject}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  PlanStateChip(state: plan.state),
                ],
              ),
              const SizedBox(height: 4),
              Text(plan.topic, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 14,
                runSpacing: 4,
                children: [
                  _Fact(
                    icon: Icons.event_outlined,
                    text: longLessonDate(plan.lessonDate),
                  ),
                  _Fact(
                    icon: Icons.schedule,
                    text: 'Period ${plan.periodNumber} · ${plan.time}',
                  ),
                  _Fact(icon: Icons.person_outline, text: plan.teacher),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                footer,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}

/// A plan's state as a small coloured label.
class PlanStateChip extends StatelessWidget {
  const PlanStateChip({super.key, required this.state});

  final String state;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (label, background, foreground) = switch (state) {
      'approved' => (
        'Signed',
        scheme.primaryContainer,
        scheme.onPrimaryContainer,
      ),
      'needsChanges' => (
        'Returned',
        scheme.errorContainer,
        scheme.onErrorContainer,
      ),
      'submitted' => (
        'Waiting',
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      _ => ('Draft', scheme.surfaceContainerHighest, scheme.onSurfaceVariant),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: foreground,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: scheme.outline),
          const SizedBox(height: 10),
          Text(text, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

String _requestId() {
  final random = Random();
  return 'sign-${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 31)}';
}

/// One plan for a signer: read it, then sign it, return it, or print it.
class PlanToSignPage extends StatefulWidget {
  const PlanToSignPage({
    super.key,
    required this.membership,
    required this.api,
    required this.planId,
    this.printer = printPdfBytes,
    this.saver = savePdfBytes,
    this.pickPhoto = pickSignaturePhoto,
  });

  final SchoolMembership membership;
  final PlanSigningApi api;
  final String planId;
  final PdfPrinter printer;
  final PdfSaver saver;
  final SignaturePhotoPicker pickPhoto;

  @override
  State<PlanToSignPage> createState() => _PlanToSignPageState();
}

class _PlanToSignPageState extends State<PlanToSignPage> {
  SigningPlanDetail? _plan;
  Object? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final plan = await widget.api.plan(widget.membership, widget.planId);
      if (mounted) setState(() => _plan = plan);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  void _say(String text, {bool problem = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: problem ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _sign() async {
    final plan = _plan!;
    var signature = await widget.api
        .signature(widget.membership)
        .catchError(
          (_) =>
              const MySignature(maySign: true, hasSignature: false, title: ''),
        );
    if (!mounted) return;
    if (!signature.hasSignature) {
      final kept = await askForSignature(
        context,
        membership: widget.membership,
        api: widget.api,
        pickPhoto: widget.pickPhoto,
      );
      if (kept == null || !mounted) return;
      signature = kept;
    }
    final picture = signaturePictureBytes(signature.picture);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign this lesson plan?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${plan.summary.className} · ${plan.summary.subject}, ${longLessonDate(plan.summary.lessonDate)}.',
            ),
            const SizedBox(height: 12),
            if (picture != null)
              Container(
                height: 70,
                width: double.infinity,
                color: Colors.white,
                padding: const EdgeInsets.all(6),
                child: Image.memory(picture, fit: BoxFit.contain),
              ),
            const SizedBox(height: 8),
            Text(
              'Your signature, name${signature.title.isEmpty ? '' : ', title (${signature.title})'} and today\'s date '
              'are printed on the plan. The teacher is told.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-sign'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _decide(
      () => widget.api.sign(
        widget.membership,
        plan.summary.id,
        version: plan.summary.version,
        requestId: _requestId(),
      ),
      'Signed. The teacher can print it now.',
    );
  }

  Future<void> _return() async {
    final plan = _plan!;
    final comment = await showDialog<String>(
      context: context,
      builder: (context) => const _ReturnDialog(),
    );
    if (comment == null || !mounted) return;
    await _decide(
      () => widget.api.returnPlan(
        widget.membership,
        plan.summary.id,
        version: plan.summary.version,
        requestId: _requestId(),
        comment: comment,
      ),
      'Returned to the teacher.',
    );
  }

  Future<void> _decide(
    Future<SigningPlanDetail> Function() call,
    String done,
  ) async {
    setState(() => _busy = true);
    try {
      final updated = await call();
      if (!mounted) return;
      setState(() => _plan = updated);
      _say(done);
    } catch (error) {
      if (mounted) _say(planSigningError(error), problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pdf({required bool save}) async {
    final plan = _plan!;
    setState(() => _busy = true);
    try {
      final data = await widget.api.planPdf(widget.membership, plan.summary.id);
      final name =
          'Lesson plan ${plan.summary.className} ${plan.summary.subject} ${plan.summary.lessonDate}';
      if (save) {
        await widget.saver(data, name);
      } else {
        await widget.printer(data, name);
      }
    } catch (error) {
      if (mounted) _say(planSigningError(error), problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Lesson plan'),
        actions: [
          if (plan != null) ...[
            IconButton(
              key: const Key('plan-pdf-save'),
              tooltip: 'Download',
              onPressed: _busy ? null : () => _pdf(save: true),
              icon: const Icon(Icons.download_outlined),
            ),
            IconButton(
              key: const Key('plan-pdf-print'),
              tooltip: 'Print',
              onPressed: _busy ? null : () => _pdf(save: false),
              icon: const Icon(Icons.print_outlined),
            ),
          ],
        ],
      ),
      body: _error != null
          ? _Message(icon: Icons.error_outline, text: planSigningError(_error!))
          : plan == null
          ? const Center(child: CircularProgressIndicator())
          : PlanReading(plan: plan),
      bottomNavigationBar: plan != null && (plan.maySign || plan.mayReturn)
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('plan-return'),
                        onPressed: _busy || !plan.mayReturn ? null : _return,
                        icon: const Icon(Icons.undo),
                        label: const Text('Return'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const Key('plan-sign'),
                        onPressed: _busy || !plan.maySign ? null : _sign,
                        icon: const Icon(Icons.draw_outlined),
                        label: const Text('Sign plan'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}

class _ReturnDialog extends StatefulWidget {
  const _ReturnDialog();

  @override
  State<_ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends State<_ReturnDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Return to the teacher'),
      content: TextField(
        key: const Key('return-comment'),
        controller: _text,
        autofocus: true,
        minLines: 3,
        maxLines: 6,
        decoration: const InputDecoration(
          labelText: 'What should change?',
          border: OutlineInputBorder(),
        ),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm-return'),
          onPressed: _text.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, _text.text.trim()),
          child: const Text('Return'),
        ),
      ],
    );
  }
}

/// A plan laid out to read: its details, the five parts, and who signed or returned it.
class PlanReading extends StatelessWidget {
  const PlanReading({super.key, required this.plan});

  final SigningPlanDetail plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = plan.summary;
    final parts = [
      ('Learning objectives', plan.objectives),
      ('Starter', plan.starter),
      ('Teaching activities', plan.activities),
      ('Assessment', plan.assessment),
      ('Resources', plan.resources),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${s.className} · ${s.subject}',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    PlanStateChip(state: s.state),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${longLessonDate(s.lessonDate)} · Period ${s.periodNumber} · ${s.time}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _Line(label: 'Topic', value: s.topic),
                        _Line(label: 'Teacher', value: s.teacher),
                        _Line(
                          label: 'Term',
                          value: [
                            plan.term,
                            plan.session,
                          ].where((v) => v.isNotEmpty).join(', '),
                        ),
                        _Line(
                          label: 'Room',
                          value: plan.room.isEmpty ? 'Not set' : plan.room,
                        ),
                      ],
                    ),
                  ),
                ),
                if (s.signed) ...[
                  const SizedBox(height: 12),
                  _Banner(
                    icon: Icons.verified_outlined,
                    color: scheme.primaryContainer,
                    text:
                        'Signed by ${s.signedBy}${s.signedTitle == null ? '' : ', ${s.signedTitle}'}'
                        ' on ${shortDate(s.signedAt)}.',
                  ),
                ] else if (s.returned) ...[
                  const SizedBox(height: 12),
                  _Banner(
                    icon: Icons.undo,
                    color: scheme.errorContainer,
                    text:
                        'Returned by ${s.reviewerName ?? 'the signer'}: ${plan.reviewComment}',
                  ),
                ],
                const SizedBox(height: 8),
                for (final (label, text) in parts) ...[
                  const SizedBox(height: 14),
                  Text(
                    label.toUpperCase(),
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    text.trim().isEmpty ? 'Not written.' : text.trim(),
                    style: text.trim().isEmpty
                        ? theme.textTheme.bodyMedium?.copyWith(
                            fontStyle: FontStyle.italic,
                            color: scheme.outline,
                          )
                        : theme.textTheme.bodyMedium,
                  ),
                ],
                if (plan.history.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Text(
                    'HISTORY',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  for (final decision in plan.history)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        decision.signed ? Icons.verified_outlined : Icons.undo,
                      ),
                      title: Text(
                        '${decision.signed ? 'Signed' : 'Returned'} by ${decision.by}'
                        '${decision.title.isEmpty ? '' : ', ${decision.title}'}',
                      ),
                      subtitle: Text(
                        [
                          shortDate(decision.at),
                          'version ${decision.version}',
                          if (decision.comment.isNotEmpty) decision.comment,
                        ].join(' · '),
                      ),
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

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 80,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
  }
}
