import 'package:flutter/material.dart';

import '../../../core/sync/sync_scope.dart';

import '../../finance_office/domain/finance_payroll_models.dart';
import '../data/owner_staff_profile_repository.dart' show DuplicateIdentityError;
import '../data/staff_identity.dart' show StaffIdentityMatch;
import '../data/staff_proposal_repository.dart';
import '../domain/owner_staff_profile_models.dart';
import 'owner_dialogs.dart';
import 'staff_invite_sheet.dart';

String _message(Object error) => error is StateError
    ? error.message
    : error is ArgumentError
    ? '${error.message}'
    : error.toString();

/// Form for adding a staff member. For anyone but the owner this only submits
/// a proposal, and the person is not staff until the owner approves.
Future<bool?> showStaffProposalDialog(
  BuildContext context,
  StaffProposalRepository repository,
) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _StaffProposalDialog(repository: repository),
);

class _StaffProposalDialog extends StatefulWidget {
  const _StaffProposalDialog({required this.repository});
  final StaffProposalRepository repository;

  @override
  State<_StaffProposalDialog> createState() => _StaffProposalDialogState();
}

class _StaffProposalDialogState extends State<_StaffProposalDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _role = TextEditingController();
  String? _systemRole;
  final _area = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _nin = TextEditingController();
  bool _saving = false;
  String? _error;

  /// The school's campuses (a choice only with two or more), and the one campus this proposer
  /// was limited to, if any: they propose for that campus only.
  Map<String, String> _campuses = const {};
  String? _campusScope;
  String _campusId = '';

  @override
  void initState() {
    super.initState();
    _loadCampuses();
  }

  Future<void> _loadCampuses() async {
    final campuses = await widget.repository.campuses();
    final scope = await widget.repository.campusScope();
    if (!mounted) return;
    setState(() {
      _campuses = campuses;
      _campusScope = scope;
      _campusId = scope ?? '';
    });
  }

  /// Set once the owner has explicitly confirmed a match is the same real
  /// person, appointed to a new role - see _confirmSecondAppointment.
  String _appointmentOfStaffId = '';

  @override
  void dispose() {
    for (final c in [_name, _role, _area, _email, _phone, _nin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await _attemptSave();
  }

  Future<void> _attemptSave() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.propose(
        name: _name.text,
        roleTitle: _role.text,
        systemRole: _systemRole ?? '',
        workArea: _area.text,
        email: _email.text,
        phone: _phone.text,
        nin: _nin.text,
        appointmentOfStaffId: _appointmentOfStaffId,
        campusId: _campusId,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on DuplicateIdentityError catch (error) {
      final confirmable = _confirmableMatch(error.matches);
      if (confirmable != null) {
        setState(() => _saving = false);
        final confirmed = mounted ? await _confirmSecondAppointment(confirmable) : false;
        if (confirmed == true) {
          _appointmentOfStaffId = confirmable.staffId;
          await _attemptSave();
          return;
        }
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error.message;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _message(error);
        });
      }
    }
  }

  /// A single match, every clash pointing to the same real, active staff
  /// member - only then can the owner sensibly be offered "appoint them to a
  /// new role" instead of just an error.
  StaffIdentityMatch? _confirmableMatch(List<StaffIdentityMatch> matches) {
    if (matches.isEmpty || !matches.every((m) => m.isApprovedStaffMember)) return null;
    final ids = matches.map((m) => m.staffId).toSet();
    return ids.length == 1 ? matches.first : null;
  }

  Future<bool?> _confirmSecondAppointment(StaffIdentityMatch match) => showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Appoint an existing staff member?'),
      content: Text(
        'This phone number and NIN already belong to ${match.name}, who is already a staff member. '
        'Do you want to appoint them to this new role as well, instead of proposing a new person?',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Appoint to new role')),
      ],
    ),
  );

  String? _required(String? v, String message) =>
      v == null || v.trim().isEmpty ? message : null;

  @override
  Widget build(BuildContext context) {
    final owner = widget.repository.isOwner;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(owner ? 'Add staff' : 'Propose new staff'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 14,
                children: [
                  Text(
                    owner
                        ? 'The person is added to the staff list straight away. Set their pay later in Payroll.'
                        : 'This is a proposal only. The person is not a staff member until the owner approves it. The owner sets their pay in Payroll.',
                  ),
                  TextFormField(
                    controller: _name,
                    enabled: !_saving,
                    decoration: const InputDecoration(labelText: 'Full name'),
                    validator: (v) => _required(v, 'Enter the full name.'),
                  ),
                  DropdownButtonFormField<String>(
                    initialValue: _systemRole,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Role in the system',
                      helperText:
                          'What this person can see and do. They cannot change it themselves.',
                    ),
                    items: [
                      for (final e in staffSystemRoles.entries)
                        DropdownMenuItem(value: e.key, child: Text(e.value)),
                    ],
                    onChanged: _saving
                        ? null
                        : (v) => setState(() => _systemRole = v),
                    validator: (v) => v == null ? 'Choose a role.' : null,
                  ),
                  TextFormField(
                    controller: _role,
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Job title',
                      hintText: 'For example: Mathematics Teacher',
                    ),
                    validator: (v) => _required(v, 'Enter the job title.'),
                  ),
                  TextFormField(
                    controller: _area,
                    enabled: !_saving,
                    decoration: const InputDecoration(
                      labelText: 'Section or work area',
                    ),
                    validator: (v) => _required(v, 'Enter the section or area.'),
                  ),
                  if (_campuses.length >= 2)
                    DropdownButtonFormField<String>(
                      key: const ValueKey('proposal-campus'),
                      initialValue: _campuses.containsKey(_campusId) ? _campusId : '',
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Campus',
                        helperText: _campusScope != null
                            ? 'You look after this campus, so you propose staff for it.'
                            : 'The campus they will work on.',
                      ),
                      items: [
                        if (_campusScope == null)
                          const DropdownMenuItem(value: '', child: Text('No campus yet')),
                        for (final campus in _campuses.entries)
                          if (_campusScope == null || campus.key == _campusScope)
                            DropdownMenuItem(value: campus.key, child: Text(campus.value)),
                      ],
                      onChanged: _saving || _campusScope != null
                          ? null
                          : (v) => setState(() => _campusId = v ?? ''),
                    ),
                  TextFormField(
                    controller: _phone,
                    enabled: !_saving,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Phone number',
                      helperText: 'Must be unique to this person.',
                    ),
                    validator: (v) => _required(v, 'Enter the phone number.'),
                  ),
                  TextFormField(
                    controller: _nin,
                    enabled: !_saving,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'NIN (11 digits)',
                      helperText: 'Must be unique to this person.',
                    ),
                    validator: (v) => _required(v, 'Enter the NIN.'),
                  ),
                  TextFormField(
                    controller: _email,
                    enabled: !_saving,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email address',
                      helperText:
                          'Their registration link is sent here once the owner approves.',
                    ),
                    validator: (v) => _required(v, 'Enter the email address.'),
                  ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(
              _saving
                  ? 'Saving…'
                  : owner
                  ? 'Add staff'
                  : 'Submit for owner approval',
            ),
          ),
        ],
      ),
    );
  }
}

/// Staff proposals. The owner sees all of them and decides; everyone else
/// sees only their own and their status.
class StaffProposalsPanel extends StatefulWidget {
  const StaffProposalsPanel({
    super.key,
    required this.repository,
    required this.onChanged,
    this.onStaffAdded,
  });

  final StaffProposalRepository repository;
  final VoidCallback onChanged;

  /// Called after a proposal is approved so lists can reload.
  final VoidCallback? onStaffAdded;

  @override
  State<StaffProposalsPanel> createState() => _StaffProposalsPanelState();
}

class _StaffProposalsPanelState extends State<StaffProposalsPanel> with SyncRefresh<StaffProposalsPanel> {
  @override
  void onSynced() => _load();

  List<StaffProposal> _proposals = const [];
  Map<String, String> _campuses = const {};
  bool _allowed = false;
  bool _approver = false;
  bool _canPropose = false;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final canPropose = await widget.repository.canPropose();
      final approver = await widget.repository.canApprove();
      final allowed = canPropose || approver;
      final proposals = allowed ? await widget.repository.load() : const <StaffProposal>[];
      final campuses = allowed ? await widget.repository.campuses() : const <String, String>{};
      if (mounted) {
        setState(() {
          _campuses = campuses;
          _canPropose = canPropose;
          _approver = approver;
          _allowed = allowed;
          _proposals = proposals;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      widget.onChanged();
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _message(error);
          _busy = false;
        });
      }
    }
  }

  Future<void> _add() async {
    final saved = await showStaffProposalDialog(context, widget.repository);
    if (saved == true) {
      widget.onChanged();
      if (widget.repository.isOwner) widget.onStaffAdded?.call();
      await _load();
    }
  }

  Future<void> _invite() async {
    await showStaffInviteSheet(context, widget.repository);
    if (mounted) await _load();
  }

  Future<void> _approve(StaffProposal p) async {
    final choice = await askApproval(context, p, owner: widget.repository.isOwner);
    if (choice == null) return;
    await _run(() async {
      await widget.repository.approve(
        p.id,
        gross: choice.gross,
        deductions: choice.deductions,
        systemRole: choice.systemRole,
      );
      widget.onStaffAdded?.call();
    });
  }

  Future<void> _reject(StaffProposal p) async {
    final reason = await askReason(context, title: 'Reject ${p.name}', action: 'Reject');
    if (reason == null) return;
    await _run(() => widget.repository.reject(p.id, reason));
  }

  String _status(StaffProposal p) => switch (p.status) {
    StaffProposalStatus.pending when p.selfRegistered => 'Registered themselves: waiting for approval',
    StaffProposalStatus.pending => 'Awaiting owner approval',
    StaffProposalStatus.approved => 'Approved: now a staff member',
    StaffProposalStatus.rejected =>
      'Rejected${p.decisionNote.isEmpty ? '' : ': ${p.decisionNote}'}',
  };

  @override
  Widget build(BuildContext context) {
    if (!_allowed) {
      return _error == null ? const SizedBox.shrink() : Text(_error!);
    }
    final owner = widget.repository.isOwner;
    final me = widget.repository.memberId;
    final theme = Theme.of(context);
    final visible = _approver
        ? _proposals.where((p) => p.status == StaffProposalStatus.pending).toList()
        : _proposals;
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              owner
                  ? 'Staff awaiting your approval'
                  : _approver
                  ? 'Staff awaiting approval'
                  : 'Your staff proposals',
              style: theme.textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // The simple way: they register themselves from a link, and the owner approves them.
                if (widget.repository.canInvite)
                  FilledButton.icon(
                    key: const Key('staff-invite-open'),
                    onPressed: _busy ? null : _invite,
                    icon: const Icon(Icons.forward_to_inbox_rounded, size: 18),
                    label: const Text('Invite staff'),
                  ),
                if (_canPropose && widget.repository.canInvite)
                  TextButton(
                    key: const Key('staff-add-details'),
                    onPressed: _busy ? null : _add,
                    child: Text(owner ? 'No email? Add their details' : 'No email? Propose with their details'),
                  )
                else if (_canPropose)
                  FilledButton.icon(
                    onPressed: _busy ? null : _add,
                    icon: const Icon(Icons.person_add_alt_1, size: 18),
                    label: Text(owner ? 'Add staff' : 'Propose new staff'),
                  ),
              ],
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            if (visible.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _approver ? 'No proposals are waiting.' : 'You have not proposed anyone yet.',
                ),
              ),
            for (final p in visible)
              ListTile(
                contentPadding: EdgeInsets.zero,
                isThreeLine: true,
                title: Text(
                  p.systemRole.isEmpty
                      ? '${p.name} · ${p.roleTitle}'
                      : '${p.name} · ${p.roleTitle} (${staffSystemRoleLabel(p.systemRole)})',
                ),
                subtitle: Text(
                  '${p.workArea}${_campuses.length >= 2 ? ' · ${_campuses[p.campusId] ?? 'No campus yet'}' : ''}${p.gross > 0 ? ' · Proposed gross ${financePayrollMoney(p.gross)}, net ${financePayrollMoney(p.net)}' : ''}\n'
                  '${_status(p)}${_approver && !p.selfRegistered ? ' · proposed by ${p.proposedByRole}' : ''}',
                ),
                trailing: _approver &&
                        p.status == StaffProposalStatus.pending &&
                        (owner || p.proposedBy != me)
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _reject(p),
                            child: const Text('Reject'),
                          ),
                          FilledButton(
                            onPressed: _busy ? null : () => _approve(p),
                            child: const Text('Approve'),
                          ),
                        ],
                      )
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}
