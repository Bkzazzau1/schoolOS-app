import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../print/data/designs_api.dart' show DesignsScope;
import '../data/administrator_registration_repository.dart';
import '../domain/administrator_registration_models.dart';
import '../domain/administrator_students_models.dart';
import 'administrator_registration_page.dart';
import 'student_id_cards.dart';
import 'student_passport.dart';

/// Everything the school knows about one student, with their passport
/// photograph: who they are, where they come from, their health, their parents
/// and who to call in an emergency - and what is still to be collected.
class AdministratorStudentProfilePage extends StatefulWidget {
  const AdministratorStudentProfilePage({
    super.key,
    required this.schoolName,
    required this.student,
    required this.registrations,
    this.onChanged,
    this.passportPicker = pickPassportFromDevice,
    this.idCardPrinter = printPdfBytes,
  });

  final String schoolName;
  final AdministratorStudentRecord student;
  final AdministratorRegistrationRepository registrations;
  final VoidCallback? onChanged;
  final PassportPicker passportPicker;
  final PdfPrinter idCardPrinter;

  @override
  State<AdministratorStudentProfilePage> createState() => _AdministratorStudentProfilePageState();
}

class _AdministratorStudentProfilePageState extends State<AdministratorStudentProfilePage> {
  StudentRegistrationRecord? _record;
  bool _loading = true;
  int _passportVersion = 0;

  bool get _canManage => widget.registrations.permissionsFor(widget.registrations.activeMembership).canRegisterStudent;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final record = await widget.registrations.stored(widget.student.registrationId);
    if (!mounted) return;
    setState(() {
      _record = record;
      _loading = false;
    });
  }

  Future<void> _edit() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Edit student details')),
          body: AdministratorRegistrationPage(
            schoolName: widget.schoolName,
            repository: widget.registrations,
            registrationId: widget.student.registrationId,
            passportPicker: widget.passportPicker,
            onRegistrationChanged: widget.onChanged,
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _passportVersion++);
    await _load();
  }

  Future<void> _changePassport() async {
    final queue = MediaScope.queueOf(context);
    if (queue == null) return;
    final passport = await choosePassport(context, picker: widget.passportPicker);
    if (passport == null || !mounted) return;
    await queuePassport(
      queue,
      membership: widget.registrations.activeMembership,
      registrationId: widget.student.registrationId,
      passport: passport,
    );
    if (!mounted) return;
    setState(() => _passportVersion++);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Passport photograph saved. It is sent to the school server as soon as it can be.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.student.name)),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _record == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'This student\'s registration is not on this device yet. Sync, then open the student again.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : _profile(context, _record!),
    );
  }

  Widget _profile(BuildContext context, StudentRegistrationRecord record) {
    final details = record.details;
    final queue = MediaScope.queueOf(context);
    final missing = [
      if (record.dateOfBirth.isEmpty) 'Date of birth',
      if (record.address.isEmpty) 'Home address',
      ...details.missing,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 900;
        final sections = [
          _Section(title: 'Personal', rows: [
            ('Full name', record.fullName),
            ('Date of birth', record.dateOfBirth),
            ('Gender', record.gender),
            ('Nationality', details.nationality),
            ('State of origin', details.stateOfOriginLabel),
            ('LGA of origin', details.lgaOfOrigin),
            ('Religion', details.religion),
            ('NIN', details.nin),
            ('Home address', record.address),
            ('Previous school', record.previousSchool),
          ]),
          _Section(title: 'Health', rows: [
            ('Blood group', details.bloodGroup),
            ('Genotype', details.genotype),
            ('Allergies', details.allergies),
            ('Medical conditions or special needs', details.medicalConditions),
          ]),
          _Section(title: 'Parents', rows: [
            ('Primary guardian', _joined([record.primaryGuardian, record.relationship])),
            ('Phone', record.guardianPhone),
            ('Email', record.guardianEmail),
            ('Occupation', details.guardianOccupation),
            ('Other parent or guardian', _joined([details.otherParentName, details.otherParentRelationship])),
            ('Other parent\'s phone', details.otherParentPhone),
            ('Other parent\'s occupation', details.otherParentOccupation),
          ]),
          _Section(title: 'Emergency contact', rows: [
            ('Name', _joined([details.emergencyName, details.emergencyRelationship])),
            ('Phone', details.emergencyPhone),
          ]),
          _Section(title: 'School', rows: [
            ('Admission number', record.admissionNumber),
            ('Student ID', record.studentId),
            ('Class', widget.student.className),
            ('Status', widget.student.status.label),
            if (record.transferVerifyOverride != null) ('TransferVerify at admission', record.transferVerifyOverride!.summary),
          ]),
        ];
        return ListView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          children: [
            Card(
              elevation: 0,
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: Wrap(
                  spacing: 20,
                  runSpacing: 16,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    StudentPassportPhoto(
                      key: ValueKey('profile-passport-$_passportVersion'),
                      membership: widget.registrations.activeMembership,
                      registrationId: record.registrationId,
                      api: MediaScope.maybeOf(context),
                      queue: queue,
                      width: 150,
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            record.fullName,
                            style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                          ),
                          const SizedBox(height: 4),
                          Text('${record.studentId} · ${widget.student.className} · ${widget.student.status.label}'),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              if (_canManage)
                                FilledButton.icon(
                                  key: const ValueKey('student-edit-details'),
                                  onPressed: _edit,
                                  icon: const Icon(Icons.edit_outlined),
                                  label: const Text('Edit details'),
                                ),
                              if (_canManage && queue != null)
                                OutlinedButton.icon(
                                  key: const ValueKey('student-change-passport'),
                                  onPressed: _changePassport,
                                  icon: const Icon(Icons.add_a_photo_outlined),
                                  label: const Text('Passport photograph'),
                                ),
                              if (canHaveIdCard(widget.student))
                                OutlinedButton.icon(
                                  key: const ValueKey('student-id-card'),
                                  onPressed: () => printStudentIdCards(
                                    context,
                                    schoolName: widget.schoolName,
                                    students: [widget.student],
                                    registrations: widget.registrations,
                                    printer: widget.idCardPrinter,
                                    title: 'ID card - ${record.fullName}',
                                  ),
                                  icon: const Icon(Icons.badge_outlined),
                                  label: const Text('ID card'),
                                ),
                              // A lost card's new one, from the school server: scanning the lost one then says
                              // it was cancelled.
                              if (canHaveIdCard(widget.student) && DesignsScope.maybeOf(context) != null)
                                OutlinedButton.icon(
                                  key: const ValueKey('student-id-card-replace'),
                                  onPressed: () => printStudentIdCards(
                                    context,
                                    schoolName: widget.schoolName,
                                    students: [widget.student],
                                    registrations: widget.registrations,
                                    printer: widget.idCardPrinter,
                                    title: 'ID card - ${record.fullName}',
                                    replace: true,
                                  ),
                                  icon: const Icon(Icons.autorenew),
                                  label: const Text('Replace lost card'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (missing.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('student-missing-details'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text('Still to collect from the family: ${missing.join(', ')}.'),
              ),
            ],
            const SizedBox(height: 12),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: [sections[0], sections[4]])),
                  const SizedBox(width: 12),
                  Expanded(child: Column(children: [sections[1], sections[2], sections[3]])),
                ],
              )
            else
              ...sections,
          ],
        );
      },
    );
  }

  static String _joined(List<String> parts) =>
      parts.where((part) => part.trim().isNotEmpty).join(' · ');
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});

  final String title;
  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 170, child: Text(label, style: theme.textTheme.bodySmall)),
                    Expanded(
                      child: Text(
                        value.isEmpty ? 'Not given' : value,
                        style: value.isEmpty
                            ? theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)
                            : const TextStyle(fontWeight: FontWeight.w700),
                      ),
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
