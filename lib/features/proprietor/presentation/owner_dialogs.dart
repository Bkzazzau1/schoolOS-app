import 'package:flutter/material.dart';

import '../../finance_office/domain/finance_payroll_models.dart';
import '../data/staff_proposal_repository.dart';
import '../domain/owner_staff_profile_models.dart';

// Each dialog here owns its text boxes and disposes them itself. Disposing them from the code that opened the dialog
// (right after it closes) is too early: the dialog is still fading out and would draw a disposed text box.

class ApprovalChoice {
  const ApprovalChoice({this.gross, this.deductions, this.systemRole});

  /// Only the owner may change these; they are null for anyone else.
  final int? gross;
  final int? deductions;
  final String? systemRole;
}

/// Asks to approve a proposed staff member. The owner may change the role first. Pay is not set here:
/// the owner sets it in Payroll, except for an older proposal that already named a salary.
Future<ApprovalChoice?> askApproval(BuildContext context, StaffProposal proposal, {required bool owner}) =>
    showDialog<ApprovalChoice>(
      context: context,
      builder: (context) => _ApprovalDialog(proposal: proposal, owner: owner),
    );

class _ApprovalDialog extends StatefulWidget {
  const _ApprovalDialog({required this.proposal, required this.owner});

  final StaffProposal proposal;
  final bool owner;

  @override
  State<_ApprovalDialog> createState() => _ApprovalDialogState();
}

class _ApprovalDialogState extends State<_ApprovalDialog> {
  late String? _role = staffSystemRoles.containsKey(widget.proposal.systemRole) ? widget.proposal.systemRole : null;

  /// Someone who registered themselves has no proposed role: whoever approves them chooses it. The owner chooses
  /// from every role; someone the owner authorised only from the roles they may approve.
  bool get _chooses => widget.owner || widget.proposal.selfRegistered;

  Map<String, String> get _roles => widget.owner
      ? staffSystemRoles
      : {for (final e in staffSystemRoles.entries) if (delegateApprovableRoles.contains(e.key)) e.key: e.value};

  @override
  Widget build(BuildContext context) {
    final p = widget.proposal;
    final owner = widget.owner;
    final pay = p.gross > 0
        ? 'They go on payroll at the proposed salary of ${financePayrollMoney(p.gross)} gross, '
              '${financePayrollMoney(p.deductions)} deductions. It can be changed later in Payroll.'
        : owner
        ? 'Set their pay later in Payroll.'
        : 'The owner sets their pay in Payroll.';
    final intro = p.selfRegistered
        ? '${p.roleTitle} · ${p.workArea}. They registered themselves and chose their own password: approving '
              'makes them a staff member, and they can sign in at once. Choose their role. $pay'
        : owner
        ? '${p.roleTitle} · ${p.workArea}. Approving makes them a staff member. You may change the role. $pay'
        : '${p.roleTitle} · ${p.workArea}. Approving makes them a ${staffSystemRoleLabel(p.systemRole)}. Only the owner can change the role. $pay';
    return AlertDialog(
      title: Text('Approve ${p.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Text(intro),
            if (p.selfRegistered) SelfRegistrationDetails(proposal: p),
            if (_chooses)
              DropdownButtonFormField<String>(
                key: const Key('approve-role'),
                initialValue: _roles.containsKey(_role) ? _role : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Role in the system',
                  helperText: p.selfRegistered ? 'What they may do in SkulGen.' : 'Proposed by the person who added them.',
                ),
                items: [for (final e in _roles.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => _role = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          key: const Key('approve-confirm'),
          onPressed: _chooses && _role == null
              ? null
              : () => Navigator.pop(context, ApprovalChoice(systemRole: _chooses ? _role : null)),
          child: const Text('Approve'),
        ),
      ],
    );
  }
}

/// What someone who registered themselves said about themselves, for whoever decides on them.
class SelfRegistrationDetails extends StatelessWidget {
  const SelfRegistrationDetails({super.key, required this.proposal});

  final StaffProposal proposal;

  @override
  Widget build(BuildContext context) {
    final d = proposal.details;
    String text(String key) => (d[key] as String? ?? '').trim();
    final study = [
      for (final item in (d['academics'] as List? ?? const []))
        if (item is Map)
          [item['level'], item['course'], item['institution'], item['year']]
              .where((part) => '${part ?? ''}'.isNotEmpty)
              .join(', '),
    ];
    final rows = <(String, String)>[
      ('Email', proposal.email),
      ('Phone', proposal.phone),
      ('Gender', text('gender')),
      ('Date of birth', text('dateOfBirth')),
      ('State of origin', text('stateOfOrigin')),
      ('Home address', text('address')),
      ('Qualification', study.join('\n')),
      ('Next of kin', [text('nextOfKinName'), text('nextOfKinPhone')].where((s) => s.isNotEmpty).join(' · ')),
    ];
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            for (final (label, value) in rows)
              if (value.isNotEmpty)
                Text.rich(TextSpan(children: [
                  TextSpan(text: '$label: ', style: const TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(text: value),
                ])),
          ],
        ),
      ),
    );
  }
}

/// Asks for an optional reason. Returns the text (possibly empty) when confirmed, or null when cancelled.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  required String action,
  String label = 'Reason (optional)',
  String initial = '',
}) =>
    showDialog<String>(
      context: context,
      builder: (context) => _ReasonDialog(title: title, action: action, label: label, initial: initial),
    );

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({required this.title, required this.action, required this.label, this.initial = ''});

  final String title;
  final String action;
  final String label;
  final String initial;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(controller: _text, decoration: InputDecoration(labelText: widget.label)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: Text(widget.action)),
        ],
      );
}

class SalaryChoice {
  const SalaryChoice({required this.gross, required this.deductions, required this.onPayroll});

  final int gross;
  final int deductions;
  final bool onPayroll;
}

/// Asks for a person's monthly salary. Returns null when cancelled.
Future<SalaryChoice?> askSalary(
  BuildContext context, {
  required String personName,
  int? gross,
  int? deductions,
  bool onPayroll = true,
}) =>
    showDialog<SalaryChoice>(
      context: context,
      builder: (context) => _SalaryDialog(personName: personName, gross: gross, deductions: deductions, onPayroll: onPayroll),
    );

class _SalaryDialog extends StatefulWidget {
  const _SalaryDialog({required this.personName, required this.gross, required this.deductions, required this.onPayroll});

  final String personName;
  final int? gross;
  final int? deductions;
  final bool onPayroll;

  @override
  State<_SalaryDialog> createState() => _SalaryDialogState();
}

class _SalaryDialogState extends State<_SalaryDialog> {
  late final _gross = TextEditingController(text: widget.gross == null ? '' : '${widget.gross}');
  late final _deductions = TextEditingController(text: widget.deductions == null ? '' : '${widget.deductions}');
  late bool _onPayroll = widget.onPayroll;
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _gross.dispose();
    _deductions.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Salary · ${widget.personName}'),
        content: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _gross,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Monthly gross salary (₦)'),
                validator: (v) => int.tryParse(v ?? '') == null ? 'Enter a number.' : null,
              ),
              TextFormField(
                controller: _deductions,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Approved deductions (₦)'),
                validator: (v) {
                  final d = int.tryParse(v ?? '');
                  if (d == null) return 'Enter a number (0 if none).';
                  if (d > (int.tryParse(_gross.text) ?? 0)) return 'Deductions cannot exceed gross.';
                  return null;
                },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('On payroll'),
                value: _onPayroll,
                onChanged: (v) => setState(() => _onPayroll = v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              Navigator.pop(
                context,
                SalaryChoice(
                  gross: int.tryParse(_gross.text) ?? 0,
                  deductions: int.tryParse(_deductions.text) ?? 0,
                  onPayroll: _onPayroll,
                ),
              );
            },
            child: const Text('Save'),
          ),
        ],
      );
}

class DocumentChoice {
  const DocumentChoice({required this.status, required this.reference});

  final StaffDocumentStatus status;
  final String reference;
}

/// Asks for a required document's status and where the original is kept. Returns null when cancelled.
Future<DocumentChoice?> askDocument(BuildContext context, StaffRequiredDocument doc, {required String Function(StaffDocumentStatus) label}) =>
    showDialog<DocumentChoice>(
      context: context,
      builder: (context) => _DocumentDialog(doc: doc, label: label),
    );

class _DocumentDialog extends StatefulWidget {
  const _DocumentDialog({required this.doc, required this.label});

  final StaffRequiredDocument doc;
  final String Function(StaffDocumentStatus) label;

  @override
  State<_DocumentDialog> createState() => _DocumentDialogState();
}

class _DocumentDialogState extends State<_DocumentDialog> {
  late final _reference = TextEditingController(text: widget.doc.reference);
  late StaffDocumentStatus _status = widget.doc.status;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.doc.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<StaffDocumentStatus>(
            isExpanded: true,
              initialValue: _status,
              decoration: const InputDecoration(labelText: 'Status'),
              items: [
                for (final s in StaffDocumentStatus.values) DropdownMenuItem(value: s, child: Text(widget.label(s))),
              ],
              onChanged: (v) => setState(() => _status = v ?? _status),
            ),
            TextField(controller: _reference, decoration: const InputDecoration(labelText: 'Where the original is kept')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(context, DocumentChoice(status: _status, reference: _reference.text)),
            child: const Text('Save'),
          ),
        ],
      );
}
