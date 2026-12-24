import 'package:flutter/material.dart';

import '../../proprietor/data/staff_proposal_repository.dart';
import '../../proprietor/presentation/staff_proposals_ui.dart';
import '../data/administrator_staff_policy_copy.dart';
import '../data/administrator_staff_repository.dart';
import '../domain/administrator_staff_models.dart';

class AdministratorStaffPage extends StatefulWidget {
  const AdministratorStaffPage({
    super.key,
    required this.schoolName,
    required this.repository,
    this.proposals,
  });

  final String schoolName;
  final AdministratorStaffRepository repository;

  /// Adding staff goes through here so non-owners can only propose.
  final StaffProposalRepository? proposals;

  @override
  State<AdministratorStaffPage> createState() => _AdministratorStaffPageState();
}

class _AdministratorStaffPageState extends State<AdministratorStaffPage> {
  bool _loading = true;
  String? _error;
  List<AdministratorStaffRecord> _staff = const [];
  AdministratorStaffPermissions? _permissions;
  Map<String, String> _campuses = const {};
  Map<String, String> _staffCampuses = const {};
  bool _canPlaceOnCampus = false;

  /// Campus details show only in a school with two or more campuses. A staff member with no campus
  /// of their own is on their section's.
  String? _campusOf(AdministratorStaffRecord record) {
    if (_campuses.length < 2) return null;
    final name = _campuses[_staffCampuses[record.id] ?? record.campusId];
    if (name == null) return 'No campus yet';
    return record.campusId.isEmpty ? '$name (from their section)' : name;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final snapshot = await widget.repository.load();
      if (!mounted) return;
      setState(() {
        _staff = snapshot.staff;
        _permissions = snapshot.permissions;
        _campuses = snapshot.campuses;
        _staffCampuses = snapshot.staffCampuses;
        _canPlaceOnCampus = snapshot.canPlaceOnCampus;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  void _review(AdministratorStaffRecord record) {
    if (!(_permissions?.canReviewOperationalFile ?? false)) return;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${record.name} · ${record.id}'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ReviewRow(label: 'Role', value: record.role),
                _ReviewRow(label: 'Section', value: record.section),
                if (_campusOf(record) != null)
                  _ReviewRow(label: 'Campus', value: _campusOf(record)!),
                _ReviewRow(label: 'File status', value: record.fileStatus.label),
                const SizedBox(height: 16),
                Text(
                  'Onboarding checklist',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 8),
                for (final item in administratorStaffOnboardingChecklist)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.checklist_rounded, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                              Text(item.detail),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 6),
                const _BoundaryBox(text: administratorStaffReviewBoundary),
                const SizedBox(height: 8),
                const _BoundaryBox(text: administratorStaffRestrictedBoundary),
              ],
            ),
          ),
        ),
        actions: [
          if (_canPlaceOnCampus)
            TextButton(
              key: const ValueKey('staff-change-campus'),
              onPressed: () {
                Navigator.of(context).pop();
                _changeCampus(record);
              },
              child: const Text('Change campus'),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  /// The owner moves a staff member to another campus. Someone limited to a campus sees only that
  /// campus's staff; a staff member on no campus is seen only by people with the whole school.
  Future<void> _changeCampus(AdministratorStaffRecord record) async {
    var chosen = record.campusId;
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Campus for ${record.name}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  key: const ValueKey('staff-campus'),
                  initialValue: _campuses.containsKey(chosen) ? chosen : '',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Campus'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Same as their section')),
                    for (final campus in _campuses.entries)
                      DropdownMenuItem(value: campus.key, child: Text(campus.value)),
                  ],
                  onChanged: (value) => setDialogState(() => chosen = value ?? ''),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Staff on a campus are seen by the people you put in charge of that campus. '
                  '"Same as their section" follows the campus of the section they work in; staff '
                  'on no campus are seen only by people who look after the whole school.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (save != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.repository.setCampus(staffId: record.id, campusId: chosen);
      messenger.showSnackBar(
        SnackBar(content: Text('${record.name}: ${_campuses[chosen] ?? 'no campus'}.')),
      );
      await _load();
    } catch (error) {
      messenger.showSnackBar(
        SnackBar(content: Text(error is ArgumentError ? '${error.message}' : error is StateError ? error.message : '$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, size: 42),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 14),
              FilledButton(onPressed: _load, child: const Text('Retry')),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        return ListView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          children: [
            _Header(schoolName: widget.schoolName),
            if (widget.proposals != null) StaffProposalsPanel(
              repository: widget.proposals!,
              onChanged: () {},
              onStaffAdded: _load,
            ),
            const SizedBox(height: 18),
            if (wide)
              _WideDirectory(
                staff: _staff,
                canReview: _permissions?.canReviewOperationalFile ?? false,
                onReview: _review,
                campusOf: _campusOf,
              )
            else
              _CompactDirectory(
                staff: _staff,
                canReview: _permissions?.canReviewOperationalFile ?? false,
                onReview: _review,
                campusOf: _campusOf,
              ),
            const SizedBox(height: 16),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(child: _ChecklistCard()),
                  const SizedBox(width: 16),
                  Expanded(child: _BoundaryCard(staff: _staff)),
                ],
              )
            else ...[
              const _ChecklistCard(),
              const SizedBox(height: 16),
              _BoundaryCard(staff: _staff),
            ],
          ],
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.schoolName});
  final String schoolName;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ADMINISTRATION · STAFF RECORDS',
          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
        ),
        const SizedBox(height: 5),
        Text(
          'Staff Records',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
        ),
        const SizedBox(height: 6),
        Text(
          'Maintain employment files, identity documents and onboarding records without exposing restricted payroll data. · $schoolName',
        ),
      ],
    );
  }
}

class _WideDirectory extends StatelessWidget {
  const _WideDirectory({
    required this.staff,
    required this.canReview,
    required this.onReview,
    required this.campusOf,
  });

  final List<AdministratorStaffRecord> staff;
  final bool canReview;
  final ValueChanged<AdministratorStaffRecord> onReview;
  final String? Function(AdministratorStaffRecord) campusOf;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Staff directory',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20),
            ),
            const SizedBox(height: 14),
            _StaffRow(
              header: true,
              values: [
                'Staff ID',
                'Name',
                'Role',
                'Section',
                if (staff.any((record) => campusOf(record) != null)) 'Campus',
                'File status',
              ],
            ),
            for (final record in staff)
              _StaffDataRow(
                record: record,
                canReview: canReview,
                onReview: () => onReview(record),
                campus: campusOf(record),
              ),
          ],
        ),
      ),
    );
  }
}

class _StaffRow extends StatelessWidget {
  const _StaffRow({required this.header, required this.values});

  final bool header;
  final List<String> values;

  @override
  Widget build(BuildContext context) {
    final style = header
        ? const TextStyle(fontWeight: FontWeight.w900)
        : const TextStyle();
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          for (final value in values)
            Expanded(child: Text(value, style: style)),
          const SizedBox(width: 92),
        ],
      ),
    );
  }
}

class _StaffDataRow extends StatelessWidget {
  const _StaffDataRow({
    required this.record,
    required this.canReview,
    required this.onReview,
    this.campus,
  });

  final AdministratorStaffRecord record;
  final bool canReview;
  final VoidCallback onReview;
  final String? campus;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(record.id, style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
          Expanded(child: Text(record.name)),
          Expanded(child: Text(record.role)),
          Expanded(child: Text(record.section)),
          if (campus != null) Expanded(child: Text(campus!)),
          Expanded(
            child: Text(
              record.fileStatus.label,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: record.needsAttention
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
          ),
          SizedBox(
            width: 92,
            child: TextButton(
              onPressed: canReview ? onReview : null,
              child: const Text('Review'),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactDirectory extends StatelessWidget {
  const _CompactDirectory({
    required this.staff,
    required this.canReview,
    required this.onReview,
    required this.campusOf,
  });

  final List<AdministratorStaffRecord> staff;
  final bool canReview;
  final ValueChanged<AdministratorStaffRecord> onReview;
  final String? Function(AdministratorStaffRecord) campusOf;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final record in staff)
          Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 10),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          record.name,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      Text(record.id),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text([
                    record.role,
                    record.section,
                    ?campusOf(record),
                  ].join(' · ')),
                  const SizedBox(height: 5),
                  Text(
                    record.fileStatus.label,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: record.needsAttention
                          ? Theme.of(context).colorScheme.error
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: canReview ? () => onReview(record) : null,
                      child: const Text('Review'),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _ChecklistCard extends StatelessWidget {
  const _ChecklistCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Onboarding checklist',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20),
            ),
            const SizedBox(height: 12),
            for (final item in administratorStaffOnboardingChecklist)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(item.detail),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BoundaryCard extends StatelessWidget {
  const _BoundaryCard({required this.staff});
  final List<AdministratorStaffRecord> staff;

  @override
  Widget build(BuildContext context) {
    final complete = staff
        .where((item) => item.fileStatus == AdministratorStaffFileStatus.complete)
        .length;
    final needsReview = staff.where((item) => item.needsAttention).length;
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '$complete complete · $needsReview missing document',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 12),
            const _BoundaryBox(text: administratorStaffRestrictedBoundary),
          ],
        ),
      ),
    );
  }
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 100, child: Text(label)),
          Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800))),
        ],
      ),
    );
  }
}

class _BoundaryBox extends StatelessWidget {
  const _BoundaryBox({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text),
    );
  }
}
