import 'package:flutter/material.dart';

import '../data/administrator_registration_repository.dart';
import '../data/administrator_students_repository.dart';
import '../domain/administrator_students_models.dart';
import 'administrator_student_profile_page.dart';
import 'student_id_cards.dart';

class AdministratorStudentsPage extends StatefulWidget {
  const AdministratorStudentsPage({
    super.key,
    required this.schoolName,
    required this.repository,
    required this.onRegisterStudent,
    this.registrations,
    this.idCardPrinter = printPdfBytes,
  });

  final String schoolName;
  final AdministratorStudentsRepository repository;
  final VoidCallback onRegisterStudent;

  /// Where each student's full details and passport live. Without it, opening
  /// a student shows only the short summary.
  final AdministratorRegistrationRepository? registrations;
  final PdfPrinter idCardPrinter;

  @override
  State<AdministratorStudentsPage> createState() =>
      _AdministratorStudentsPageState();
}

class _AdministratorStudentsPageState extends State<AdministratorStudentsPage> {
  List<AdministratorStudentRecord> _students = const [];
  AdministratorStudentsPermissions? _permissions;
  bool _loading = true;
  String? _error;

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
        _students = snapshot.students;
        _permissions = snapshot.permissions;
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

  void _openStudent(AdministratorStudentRecord student) {
    if (!(_permissions?.canOpenOperationalSummary ?? false)) return;
    final registrations = widget.registrations;
    if (registrations != null && student.registrationId.isNotEmpty) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => AdministratorStudentProfilePage(
            schoolName: widget.schoolName,
            student: student,
            registrations: registrations,
            onChanged: _load,
            idCardPrinter: widget.idCardPrinter,
          ),
        ),
      );
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  student.name,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 4),
                Text('${student.id} · ${student.className}'),
                const SizedBox(height: 18),
                _DetailRow(label: 'Primary guardian', value: student.primaryGuardian),
                _DetailRow(label: 'Status', value: student.status.label),
                if (student.admissionNote.isNotEmpty)
                  _DetailRow(label: 'TransferVerify at admission', value: student.admissionNote),
                _DetailRow(
                  label: 'Website Open destination',
                  value: student.leadershipDestination,
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(administratorStudentProfileBoundary),
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<AdministratorStudentRecord> get _idCardStudents =>
      widget.registrations == null || !(_permissions?.canOpenOperationalSummary ?? false)
          ? const []
          : _students.where(canHaveIdCard).toList();

  Future<void> _printIdCards() async {
    final registrations = widget.registrations;
    final eligible = _idCardStudents;
    if (registrations == null || eligible.isEmpty) return;
    final choice = await chooseIdCardClass(context, eligible);
    if (choice == null || !mounted) return;
    final chosen = eligible.where((student) => choice.isEmpty || student.className == choice).toList()
      ..sort((a, b) {
        final byClass = a.className.compareTo(b.className);
        return byClass != 0 ? byClass : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    await printStudentIdCards(
      context,
      schoolName: widget.schoolName,
      students: chosen,
      registrations: registrations,
      printer: widget.idCardPrinter,
      title: choice.isEmpty ? 'Student ID cards' : 'Student ID cards - $choice',
    );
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
        final wide = constraints.maxWidth >= 900;
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            padding: EdgeInsets.all(wide ? 28 : 16),
            children: [
              _Header(
                schoolName: widget.schoolName,
                canRegister: _permissions?.canViewDirectory ?? false,
                onRegisterStudent: widget.onRegisterStudent,
                onPrintIdCards: _idCardStudents.isEmpty ? null : _printIdCards,
              ),
              const SizedBox(height: 18),
              _DirectoryCard(
                students: _students,
                wide: wide,
                onOpen: _openStudent,
              ),
              const SizedBox(height: 16),
              const _FamilyAccountBoundaryCard(),
            ],
          ),
        );
      },
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.schoolName,
    required this.canRegister,
    required this.onRegisterStudent,
    this.onPrintIdCards,
  });

  final String schoolName;
  final bool canRegister;
  final VoidCallback onRegisterStudent;

  /// Null when there is no one to print an ID card for.
  final VoidCallback? onPrintIdCards;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 12,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'ADMINISTRATION · STUDENT RECORDS',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 5),
              Text(
                'Students & Families',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                'Search, review and maintain student and guardian records across all school sections. · $schoolName',
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onPrintIdCards != null)
              OutlinedButton.icon(
                key: const ValueKey('students-print-id-cards'),
                onPressed: onPrintIdCards,
                icon: const Icon(Icons.badge_outlined),
                label: const Text('Print ID cards'),
              ),
            FilledButton.icon(
              onPressed: canRegister ? onRegisterStudent : null,
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Register student'),
            ),
          ],
        ),
      ],
    );
  }
}

class _DirectoryCard extends StatelessWidget {
  const _DirectoryCard({
    required this.students,
    required this.wide,
    required this.onOpen,
  });

  final List<AdministratorStudentRecord> students;
  final bool wide;
  final ValueChanged<AdministratorStudentRecord> onOpen;

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Student directory',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 4),
            const Text('Operational record view for administration.'),
            const SizedBox(height: 16),
            if (wide) _wideTable(context) else _phoneList(context),
          ],
        ),
      ),
    );
  }

  Widget _wideTable(BuildContext context) {
    return Column(
      children: [
        const _DirectoryRow(
          header: true,
          id: 'ID',
          student: 'Student',
          className: 'Class',
          guardian: 'Primary guardian',
          statusLabel: 'Status',
        ),
        for (final student in students)
          _DirectoryRow(
            id: student.id,
            student: student.name,
            className: student.className,
            guardian: student.primaryGuardian,
            statusLabel: student.status.label,
            statusValue: student.status,
            onOpen: () => onOpen(student),
          ),
      ],
    );
  }

  Widget _phoneList(BuildContext context) {
    return Column(
      children: [
        for (final student in students)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          student.name,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                      _StatusChip(status: student.status),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('${student.id} · ${student.className}'),
                  const SizedBox(height: 4),
                  Text(student.primaryGuardian),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => onOpen(student),
                      child: const Text('Open'),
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

class _DirectoryRow extends StatelessWidget {
  const _DirectoryRow({
    this.header = false,
    required this.id,
    required this.student,
    required this.className,
    required this.guardian,
    required this.statusLabel,
    this.statusValue,
    this.onOpen,
  });

  final bool header;
  final String id;
  final String student;
  final String className;
  final String guardian;
  final String statusLabel;
  final AdministratorStudentStatus? statusValue;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: header ? FontWeight.w900 : FontWeight.w500,
      fontSize: header ? 12 : 14,
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(flex: 2, child: Text(id, style: style)),
          Expanded(flex: 3, child: Text(student, style: style)),
          Expanded(flex: 2, child: Text(className, style: style)),
          Expanded(flex: 3, child: Text(guardian, style: style)),
          Expanded(
            flex: 2,
            child: header
                ? Text(statusLabel, style: style)
                : Align(
                    alignment: Alignment.centerLeft,
                    child: _StatusChip(
                      status: statusValue ?? AdministratorStudentStatus.active,
                    ),
                  ),
          ),
          SizedBox(
            width: 70,
            child: header
                ? Text('Action', style: style)
                : TextButton(onPressed: onOpen, child: const Text('Open')),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});

  final AdministratorStudentStatus status;

  @override
  Widget build(BuildContext context) {
    final icon = switch (status) {
      AdministratorStudentStatus.active => Icons.check_circle_outline_rounded,
      AdministratorStudentStatus.transferPending => Icons.schedule_rounded,
      AdministratorStudentStatus.transferredOut => Icons.logout_rounded,
      AdministratorStudentStatus.graduated => Icons.school_outlined,
    };
    return Chip(
      visualDensity: VisualDensity.compact,
      label: Text(status.label),
      avatar: Icon(icon, size: 16),
    );
  }
}

/// No real source exists yet for "guardian links awaiting verification" or "profiles missing a
/// document" style counts - rather than invent them, this states the real authority boundary only.
class _FamilyAccountBoundaryCard extends StatelessWidget {
  const _FamilyAccountBoundaryCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Family accounts',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(administratorFamilyBoundary, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 180,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            child: Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}
