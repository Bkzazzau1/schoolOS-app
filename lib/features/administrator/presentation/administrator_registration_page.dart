import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../core/sync/sync_scope.dart';
import '../../account/domain/nigerian_states.dart';
import '../../proprietor/data/staff_server_api.dart';
import '../../transferverify/data/transfer_verify_network_api.dart';
import '../../transferverify/presentation/transfer_verify_admission_check.dart';
import '../../transferverify/presentation/transfer_verify_identity_check_card.dart';
import '../data/administrator_registration_demo_data.dart';
import '../data/administrator_registration_repository.dart';
import '../domain/administrator_admissions_models.dart';
import '../domain/administrator_registration_models.dart';
import '../domain/student_details.dart';
import 'administrator_credentials_dialog.dart';
import 'student_passport.dart';

class AdministratorRegistrationPage extends StatefulWidget {
  const AdministratorRegistrationPage({
    super.key,
    required this.schoolName,
    required this.repository,
    this.sourceApplicant,
    this.onRegistrationChanged,
    this.registrationId,
    this.passportPicker = pickPassportFromDevice,
  });

  final String schoolName;
  final AdministratorRegistrationRepository repository;
  final AdmissionApplicant? sourceApplicant;
  final VoidCallback? onRegistrationChanged;

  /// Opens this student's existing registration to change their details,
  /// instead of starting a new one.
  final String? registrationId;
  final PassportPicker passportPicker;

  @override
  State<AdministratorRegistrationPage> createState() =>
      _AdministratorRegistrationPageState();
}

class _AdministratorRegistrationPageState
    extends State<AdministratorRegistrationPage> with SyncRefresh<AdministratorRegistrationPage> {
  final _firstName = TextEditingController();
  final _surname = TextEditingController();
  final _otherName = TextEditingController();
  final _dateOfBirth = TextEditingController();
  final _previousSchool = TextEditingController();
  final _address = TextEditingController();
  final _guardian = TextEditingController();
  final _guardianPhone = TextEditingController();
  final _guardianEmail = TextEditingController();
  final _guardianOccupation = TextEditingController();
  final _nationality = TextEditingController();
  final _lgaOfOrigin = TextEditingController();
  final _nin = TextEditingController();
  final _allergies = TextEditingController();
  final _medicalConditions = TextEditingController();
  final _otherParentName = TextEditingController();
  final _otherParentRelationship = TextEditingController();
  final _otherParentPhone = TextEditingController();
  final _otherParentOccupation = TextEditingController();
  final _emergencyName = TextEditingController();
  final _emergencyRelationship = TextEditingController();
  final _emergencyPhone = TextEditingController();

  final _transferCheck = TransferVerifyAdmissionCheck();

  StudentRegistrationRecord? _record;
  RegistrationPermissions? _permissions;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _gender = 'Female';
  String _section = 'Primary';
  String _proposedClass = 'Primary 2';
  String _relationship = 'Father';
  String _familyAccount = 'Create new family account';
  String _siblingLink = 'No existing sibling';
  String _stateOfOrigin = '';
  String _religion = '';
  String _bloodGroup = '';
  String _genotype = '';

  /// A passport picked for a registration not yet saved: it goes with the
  /// first save, because the server must know the registration first.
  Uint8List? _unsavedPassport;
  bool _saved = false;

  bool get _editing => widget.registrationId != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// After a sync the server's confirmed copy replaces what is shown about
  /// the record itself (logins made, notes stamped) - never what the person
  /// is typing, which stays exactly as they left it.
  @override
  void onSynced() async {
    final current = _record;
    if (current == null || _saving) return;
    final confirmed = await widget.repository.stored(current.registrationId);
    if (!mounted || confirmed == null || _saving) return;
    setState(() => _record = confirmed);
  }

  @override
  void didUpdateWidget(covariant AdministratorRegistrationPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceApplicant?.reference != widget.sourceApplicant?.reference) {
      _load();
    }
  }

  @override
  void dispose() {
    _firstName.dispose();
    _surname.dispose();
    _otherName.dispose();
    _dateOfBirth.dispose();
    _previousSchool.dispose();
    _address.dispose();
    _guardian.dispose();
    _guardianPhone.dispose();
    _guardianEmail.dispose();
    for (final controller in [
      _guardianOccupation, _nationality, _lgaOfOrigin, _nin, _allergies, _medicalConditions,
      _otherParentName, _otherParentRelationship, _otherParentPhone, _otherParentOccupation,
      _emergencyName, _emergencyRelationship, _emergencyPhone,
    ]) {
      controller.dispose();
    }
    _transferCheck.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final AdministratorRegistrationSnapshot snapshot;
      final id = widget.registrationId;
      if (id != null) {
        final existing = await widget.repository.loadExisting(id);
        if (existing == null) {
          throw StateError('This student\'s registration is not on this device yet. Sync, then try again.');
        }
        snapshot = existing;
      } else {
        snapshot = await widget.repository.load(
          sourceApplicant: widget.sourceApplicant,
        );
      }
      final saved = _editing || await widget.repository.wasSaved(snapshot.record.registrationId);
      if (!mounted) return;
      _applyRecord(snapshot.record);
      setState(() {
        _record = snapshot.record;
        _permissions = snapshot.permissions;
        _saved = saved;
        _unsavedPassport = null;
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

  void _applyRecord(StudentRegistrationRecord record) {
    _firstName.text = record.firstName;
    _surname.text = record.surname;
    _otherName.text = record.otherName;
    _dateOfBirth.text = record.dateOfBirth;
    _previousSchool.text = record.previousSchool;
    _address.text = record.address;
    _guardian.text = record.primaryGuardian;
    _guardianPhone.text = record.guardianPhone;
    _guardianEmail.text = record.guardianEmail;
    _gender = record.gender;
    _section = record.academicSection;
    _proposedClass = record.proposedClass;
    _relationship = registrationRelationships.contains(record.relationship)
        ? record.relationship
        : registrationRelationships.first;
    _familyAccount = registrationFamilyAccounts.contains(record.familyAccount)
        ? record.familyAccount
        : registrationFamilyAccounts.first;
    _siblingLink = registrationSiblingLinks.contains(record.siblingLink)
        ? record.siblingLink
        : registrationSiblingLinks.first;
    final details = record.details;
    _guardianOccupation.text = details.guardianOccupation;
    _nationality.text = details.nationality;
    _lgaOfOrigin.text = details.lgaOfOrigin;
    _nin.text = details.nin;
    _allergies.text = details.allergies;
    _medicalConditions.text = details.medicalConditions;
    _otherParentName.text = details.otherParentName;
    _otherParentRelationship.text = details.otherParentRelationship;
    _otherParentPhone.text = details.otherParentPhone;
    _otherParentOccupation.text = details.otherParentOccupation;
    _emergencyName.text = details.emergencyName;
    _emergencyRelationship.text = details.emergencyRelationship;
    _emergencyPhone.text = details.emergencyPhone;
    _stateOfOrigin = details.stateOfOrigin;
    _religion = details.religion;
    _bloodGroup = details.bloodGroup;
    _genotype = details.genotype;
  }

  StudentDetails _detailsFromForm() => StudentDetails(
        nationality: _nationality.text.trim(),
        stateOfOrigin: _stateOfOrigin,
        lgaOfOrigin: _lgaOfOrigin.text.trim(),
        religion: _religion,
        nin: _nin.text.trim(),
        bloodGroup: _bloodGroup,
        genotype: _genotype,
        allergies: _allergies.text.trim(),
        medicalConditions: _medicalConditions.text.trim(),
        guardianOccupation: _guardianOccupation.text.trim(),
        otherParentName: _otherParentName.text.trim(),
        otherParentRelationship: _otherParentRelationship.text.trim(),
        otherParentPhone: _otherParentPhone.text.trim(),
        otherParentOccupation: _otherParentOccupation.text.trim(),
        emergencyName: _emergencyName.text.trim(),
        emergencyRelationship: _emergencyRelationship.text.trim(),
        emergencyPhone: _emergencyPhone.text.trim(),
      );

  StudentRegistrationRecord _draftFromForm() {
    final current = _record ?? administratorRegistrationWebsiteSeed;
    final serial =
        RegExp(r'(\d{3})$').firstMatch(current.admissionNumber)?.group(1) ??
            '014';
    final baseAdmission = admissionNumberForSection(_section, schoolName: widget.schoolName);
    final admission = baseAdmission.replaceFirst(RegExp(r'\d{3}$'), serial);
    return current.copyWith(
      firstName: _firstName.text.trim(),
      surname: _surname.text.trim(),
      otherName: _otherName.text.trim(),
      dateOfBirth: _dateOfBirth.text.trim(),
      gender: _gender,
      academicSection: _section,
      proposedClass: _proposedClass,
      previousSchool: _previousSchool.text.trim(),
      address: _address.text.trim(),
      admissionNumber: admission,
      primaryGuardian: _guardian.text.trim(),
      relationship: _relationship,
      guardianPhone: _guardianPhone.text.trim(),
      guardianEmail: _guardianEmail.text.trim(),
      familyAccount: _familyAccount,
      siblingLink: _siblingLink,
      details: _detailsFromForm(),
    );
  }

  Future<void> _save({required bool complete}) async {
    if (_saving) return;
    setState(() => _saving = true);
    TransferVerifyAdmissionNote? note;
    if (complete && !_editing) {
      final decision = await _clearedByTransferVerify();
      if (!decision.proceed) {
        if (mounted) setState(() => _saving = false);
        return;
      }
      note = decision.note;
    }
    if (!mounted) return;
    final draft = _draftFromForm().copyWith(transferVerifyOverride: note);
    final result = _editing
        ? await widget.repository.saveChanges(draft)
        : complete
            ? await widget.repository.completeRegistration(draft)
            : await widget.repository.saveDraft(draft);
    if (!mounted) return;
    var message = result.message;
    if (result.record != null) {
      _applyRecord(result.record!);
      _record = result.record;
    }
    if (result.success) {
      _saved = true;
      final passport = _unsavedPassport;
      final queue = MediaScope.queueOf(context);
      if (passport != null && queue != null && result.record != null) {
        await queuePassport(
          queue,
          membership: widget.repository.activeMembership,
          registrationId: result.record!.registrationId,
          passport: passport,
        );
        _unsavedPassport = null;
        message = '$message The passport photograph goes with it.';
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (result.success) widget.onRegistrationChanged?.call();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _choosePassport() async {
    final queue = MediaScope.queueOf(context);
    final record = _record;
    if (queue == null || record == null) return;
    final passport = await choosePassport(context, picker: widget.passportPicker);
    if (passport == null || !mounted) return;
    if (!_saved) {
      setState(() => _unsavedPassport = passport);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Passport photograph added. It is sent when you save the registration.')),
      );
      return;
    }
    await queuePassport(
      queue,
      membership: widget.repository.activeMembership,
      registrationId: record.registrationId,
      passport: passport,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Passport photograph saved. It is sent to the school server as soon as it can be.')),
    );
  }

  /// No student is admitted without the TransferVerify check having been
  /// run for this guardian phone. It runs here by itself, so it cannot be
  /// forgotten. What the school does with the answer stays the school's own
  /// decision: a phone match is a candidate, never a verdict, so the person
  /// registering may still go on - but only after seeing it.
  ///
  /// With no connected server (demo data, or a device that is offline) there
  /// is nothing to ask, and registration is never held hostage to that: the
  /// person is told plainly that the check did not happen.
  ///
  /// Going ahead past a possible match, or past a check that never ran, is
  /// written onto the student's file as a note the server then stamps and
  /// keeps for good.
  Future<({bool proceed, TransferVerifyAdmissionNote? note})> _clearedByTransferVerify() async {
    final api = TransferVerifyNetworkScope.maybeOf(context);
    final phone = _guardianPhone.text.trim();
    if (api == null || phone.isEmpty) return (proceed: true, note: null);
    if (!_transferCheck.isCurrentFor(phone)) {
      await _transferCheck.run(api, widget.repository.activeMembership, phone);
    }
    if (!mounted) return (proceed: false, note: null);
    if (_transferCheck.error != null) {
      final proceed = await _confirm(
        title: 'TransferVerify could not be checked',
        message: 'The check did not go through, so this guardian phone has not been looked up in your '
            'association network.\n\n${_transferCheck.error}\n\nRegistering without it will be noted on '
            'the student\'s file.',
        proceed: 'Register without the check',
      );
      return (
        proceed: proceed,
        note: proceed ? const TransferVerifyAdmissionNote(kind: TransferVerifyAdmissionNote.checkUnavailable) : null,
      );
    }
    final matches = _transferCheck.results ?? const [];
    if (matches.isEmpty) return (proceed: true, note: null);
    final schools = {for (final match in matches) match.sourceSchoolName}.toList();
    final proceed = await _confirm(
      title: 'TransferVerify found a possible match',
      message: 'This guardian phone matches an unresolved case published by ${schools.join(', ')}. A phone match '
          'is only a candidate - it does not prove this is the same family.\n\nYou can go back and ask the school '
          'to verify from the TransferVerify card before deciding. Registering anyway will be noted on the '
          'student\'s file, with your name and the date.',
      proceed: 'Register anyway',
    );
    return (
      proceed: proceed,
      note: proceed
          ? TransferVerifyAdmissionNote(
              kind: TransferVerifyAdmissionNote.matchOverridden,
              schools: schools,
              alertIds: [for (final match in matches) match.transferAlertId],
            )
          : null,
    );
  }

  Future<bool> _confirm({required String title, required String message, required String proceed}) async {
    final answer = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(true), child: Text(proceed)),
          FilledButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Go back and review')),
        ],
      ),
    );
    return answer ?? false;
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

    final record = _record ?? administratorRegistrationWebsiteSeed;
    final canManage = _permissions?.canRegisterStudent ?? false;
    final serverApi = StaffServerScope.maybeOf(context);
    final membership = widget.repository.activeMembership;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 980;
        return ListView(
          padding: EdgeInsets.all(wide ? 28 : 16),
          children: [
            _Header(
              schoolName: widget.schoolName,
              sourceReference: record.sourceApplicantReference,
              editingName: _editing ? record.fullName : null,
              canManage: canManage && !_saving,
              onRecoveryRequests: serverApi == null
                  ? null
                  : () => showCredentialRecoveryQueue(
                        context,
                        api: serverApi,
                        membership: membership,
                      ),
              onSaveDraft: () => _save(complete: false),
              onComplete: () => _save(complete: true),
            ),
            const SizedBox(height: 18),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _studentInformation(record)),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: Column(
                      children: [
                        _passportCard(record),
                        const SizedBox(height: 16),
                        _admissionIdentity(record),
                      ],
                    ),
                  ),
                ],
              )
            else ...[
              _passportCard(record),
              const SizedBox(height: 16),
              _studentInformation(record),
              const SizedBox(height: 16),
              _admissionIdentity(record),
            ],
            const SizedBox(height: 16),
            _pair(wide, _originCard(), _healthCard()),
            const SizedBox(height: 16),
            _pair(wide, _guardianCard(record), _otherParentCard()),
            const SizedBox(height: 16),
            _documentsCard(record),
            if (!_editing) ...[
              const SizedBox(height: 16),
              TransferVerifyIdentityCheckCard(
                membership: membership,
                api: TransferVerifyNetworkScope.maybeOf(context),
                guardianPhoneController: _guardianPhone,
                check: _transferCheck,
              ),
            ],
            if (record.transferVerifyOverride != null) ...[
              const SizedBox(height: 16),
              _SectionCard(
                title: 'TransferVerify note on this file',
                subtitle: 'Kept permanently. It cannot be edited or removed.',
                child: Text(record.transferVerifyOverride!.summary),
              ),
            ],
            if (record.credentialsProvisioned &&
                record.canonicalStudentId.isNotEmpty) ...[
              const SizedBox(height: 16),
              _credentialsCard(record, serverApi, membership),
            ],
          ],
        );
      },
    );
  }

  /// Once a student is active, their class only changes through the student
  /// lifecycle (the server refuses it here), so it is shown but not editable.
  bool _placementLocked(StudentRegistrationRecord record) => record.isActive;

  Widget _studentInformation(StudentRegistrationRecord record) {
    final locked = _placementLocked(record);
    final classOptions = registrationClasses.contains(_proposedClass)
        ? registrationClasses
        : <String>[_proposedClass, ...registrationClasses];
    return _SectionCard(
      title: 'Student information',
      subtitle: 'Core identity and school placement.',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final two = constraints.maxWidth >= 620;
          final fields = <Widget>[
            _field('First name', _firstName),
            _field('Surname', _surname),
            _field('Other name', _otherName),
            _field('Date of birth', _dateOfBirth, hint: 'YYYY-MM-DD'),
            _dropdown(
              'Gender',
              value: _gender,
              items: const ['Female', 'Male'],
              onChanged: (value) => setState(() => _gender = value),
            ),
            _dropdown(
              'Academic section',
              value: _section,
              items: registrationSections,
              onChanged: locked ? null : (value) => setState(() => _section = value),
            ),
            _dropdown(
              locked ? 'Class (change it under Lifecycle)' : 'Proposed class',
              value: _proposedClass,
              items: classOptions,
              onChanged: locked ? null : (value) => setState(() => _proposedClass = value),
            ),
            _field('Previous school', _previousSchool),
          ];
          return Column(
            children: [
              if (two)
                for (var i = 0; i < fields.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: fields[i]),
                        const SizedBox(width: 12),
                        Expanded(
                          child: i + 1 < fields.length
                              ? fields[i + 1]
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  )
              else
                for (final field in fields)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: field,
                  ),
              TextField(
                controller: _address,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(labelText: 'Address'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _admissionIdentity(StudentRegistrationRecord record) {
    final serial =
        RegExp(r'(\d{3})$').firstMatch(record.admissionNumber)?.group(1) ??
            '014';
    final shownAdmission = admissionNumberForSection(_section, schoolName: widget.schoolName)
        .replaceFirst(RegExp(r'\d{3}$'), serial);
    return _SectionCard(
      title: 'Admission identity',
      subtitle: 'Generated school identifiers.',
      child: Column(
        children: [
          _InfoRow(
            label: 'Admission number',
            value: shownAdmission,
            note: 'Permanent and never reused',
          ),
          _InfoRow(
            label: 'Student ID',
            value: record.studentId,
            note: 'QR/barcode uses this safe opaque identifier',
          ),
          _InfoRow(
            label: 'Status',
            value: record.status.label,
            note: record.isActive
                ? 'Registration completed'
                : 'Becomes Active after completion',
          ),
          const SizedBox(height: 12),
          const _BoundaryBox(text: registrationQrSafetyBoundary),
        ],
      ),
    );
  }

  Widget _guardianCard(StudentRegistrationRecord record) {
    final phoneLocked = _editing && record.isActive;
    return _SectionCard(
      title: 'Guardian / Family account',
      subtitle: 'Link this child to authorized guardians.',
      child: Column(
        children: [
          _field('Primary guardian', _guardian),
          const SizedBox(height: 12),
          _dropdown(
            'Relationship',
            value: _relationship,
            items: registrationRelationships,
            onChanged: (value) => setState(() => _relationship = value),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _guardianPhone,
            readOnly: phoneLocked,
            decoration: InputDecoration(
              labelText: 'Phone',
              helperText: phoneLocked ? 'The parent signs in with this number, so it is not changed here.' : null,
            ),
          ),
          const SizedBox(height: 12),
          _field('Email', _guardianEmail),
          const SizedBox(height: 12),
          _field('Guardian\'s occupation', _guardianOccupation, key: const ValueKey('student-guardian-occupation')),
          const SizedBox(height: 12),
          _dropdown(
            'Family account',
            value: _familyAccount,
            items: registrationFamilyAccounts,
            onChanged: (value) => setState(() => _familyAccount = value),
          ),
          const SizedBox(height: 12),
          _dropdown(
            'Sibling link',
            value: _siblingLink,
            items: registrationSiblingLinks,
            onChanged: (value) => setState(() => _siblingLink = value),
          ),
        ],
      ),
    );
  }

  Widget _documentsCard(StudentRegistrationRecord record) {
    return _SectionCard(
      title: 'Documents & handoff',
      subtitle: 'Registration completeness checklist.',
      child: Column(
        children: [
          _InfoRow(
            label: 'Birth certificate',
            value: record.birthCertificateStatus,
          ),
          _InfoRow(
            label: 'Previous school record',
            value: record.previousSchoolRecordStatus,
          ),
          _InfoRow(
            label: 'Guardian identification',
            value: record.guardianIdentificationStatus,
          ),
          _InfoRow(
            label: 'Finance account setup',
            value: record.financeSetupStatus,
          ),
          _InfoRow(
            label: 'Transport / meal enrollment',
            value: record.transportMealStatus,
          ),
          const SizedBox(height: 12),
          const _BoundaryBox(text: registrationActivationBoundary),
        ],
      ),
    );
  }

  Widget _credentialsCard(
    StudentRegistrationRecord record,
    StaffServerApi? serverApi,
    dynamic membership,
  ) {
    return _SectionCard(
      title: 'Account credentials',
      subtitle: 'Server-confirmed Student and Parent login identities.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _InfoRow(
            label: 'Student login ID',
            value: record.studentLoginId,
            note: 'Uses the permanent admission ID',
          ),
          _InfoRow(
            label: 'Parent login ID',
            value: record.parentLoginId,
            note: 'Uses the normalized guardian phone number',
          ),
          const SizedBox(height: 12),
          const _BoundaryBox(
            text:
                'Initial password rule: the person’s first name. The live credential view shows a temporary password only while SkulGen still requires a first-login password change. Private permanent passwords are never visible to the school.',
          ),
          if (serverApi != null) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => showStudentCredentialManagement(
                context,
                api: serverApi,
                membership: membership,
                studentId: record.canonicalStudentId,
              ),
              icon: const Icon(Icons.manage_accounts_outlined),
              label: const Text('Manage credentials'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller, {
    String? hint,
    Key? key,
    int lines = 1,
    TextInputType? keyboard,
  }) {
    return TextField(
      key: key,
      controller: controller,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 2,
      keyboardType: keyboard,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }

  Widget _dropdown(
    String label, {
    required String value,
    required List<String> items,
    required ValueChanged<String>? onChanged,
  }) {
    final safeValue = items.contains(value) ? value : items.first;
    return DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: safeValue,
      decoration: InputDecoration(labelText: label),
      items: [
        for (final item in items)
          DropdownMenuItem<String>(value: item, child: Text(item)),
      ],
      onChanged: onChanged == null
          ? null
          : (value) {
              if (value != null) onChanged(value);
            },
    );
  }

  /// A choice that may be left empty ("Not given") - every detail is optional.
  Widget _optionalChoice(
    String label, {
    required Key key,
    required String value,
    required List<(String, String)> options,
    required ValueChanged<String> onChanged,
  }) {
    final known = options.any((option) => option.$1 == value);
    return DropdownButtonFormField<String>(
      key: key,
      isExpanded: true,
      initialValue: known ? value : '',
      decoration: InputDecoration(labelText: label),
      items: [
        const DropdownMenuItem<String>(value: '', child: Text('Not given')),
        for (final (optionValue, optionLabel) in options)
          DropdownMenuItem<String>(value: optionValue, child: Text(optionLabel)),
      ],
      onChanged: (value) => onChanged(value ?? ''),
    );
  }

  Widget _pair(bool wide, Widget first, Widget second) {
    if (!wide) {
      return Column(children: [first, const SizedBox(height: 16), second]);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: first),
        const SizedBox(width: 16),
        Expanded(child: second),
      ],
    );
  }

  Widget _gap(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 12), child: child);

  Widget _passportCard(StudentRegistrationRecord record) {
    final queue = MediaScope.queueOf(context);
    final api = MediaScope.maybeOf(context);
    final canManage = _permissions?.canRegisterStudent ?? false;
    final unsaved = _unsavedPassport;
    return _SectionCard(
      title: 'Passport photograph',
      subtitle: 'For the student\'s records, ID card and report card.',
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StudentPassportPhoto(
            key: ValueKey('passport-${record.registrationId}-${unsaved?.length ?? 0}'),
            membership: widget.repository.activeMembership,
            registrationId: _saved ? record.registrationId : null,
            api: api,
            queue: queue,
            unsaved: unsaved,
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (queue == null)
                  const Text('Passport photographs are kept on the school server. Connect this school to its server to add one.')
                else ...[
                  FilledButton.tonalIcon(
                    key: const ValueKey('passport-choose'),
                    onPressed: canManage && !_saving ? _choosePassport : null,
                    icon: const Icon(Icons.add_a_photo_outlined),
                    label: const Text('Add or change'),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    unsaved != null
                        ? 'Sent when you save the registration.'
                        : 'A clear photo of the face on a plain, light background.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _originCard() {
    return _SectionCard(
      title: 'Origin and identity',
      subtitle: 'Where the student comes from.',
      child: Column(
        children: [
          _gap(_field('Nationality', _nationality, key: const ValueKey('student-nationality'))),
          _gap(_optionalChoice(
            'State of origin',
            key: const ValueKey('student-state-of-origin'),
            value: _stateOfOrigin,
            options: nigerianStates,
            onChanged: (value) => setState(() => _stateOfOrigin = value),
          )),
          _gap(_field('LGA of origin', _lgaOfOrigin, key: const ValueKey('student-lga-of-origin'))),
          _gap(_optionalChoice(
            'Religion',
            key: const ValueKey('student-religion'),
            value: _religion,
            options: [for (final religion in studentReligions) (religion, religion)],
            onChanged: (value) => setState(() => _religion = value),
          )),
          _field(
            'NIN (optional)',
            _nin,
            key: const ValueKey('student-nin'),
            hint: '11 digits',
            keyboard: TextInputType.number,
          ),
        ],
      ),
    );
  }

  Widget _healthCard() {
    return _SectionCard(
      title: 'Health',
      subtitle: 'What the school must know to keep the child safe.',
      child: Column(
        children: [
          _gap(_optionalChoice(
            'Blood group',
            key: const ValueKey('student-blood-group'),
            value: _bloodGroup,
            options: [for (final group in studentBloodGroups) (group, group)],
            onChanged: (value) => setState(() => _bloodGroup = value),
          )),
          _gap(_optionalChoice(
            'Genotype',
            key: const ValueKey('student-genotype'),
            value: _genotype,
            options: [for (final genotype in studentGenotypes) (genotype, genotype)],
            onChanged: (value) => setState(() => _genotype = value),
          )),
          _gap(_field('Allergies', _allergies, key: const ValueKey('student-allergies'), hint: 'e.g. groundnuts, penicillin', lines: 2)),
          _field(
            'Medical conditions or special needs',
            _medicalConditions,
            key: const ValueKey('student-medical'),
            hint: 'e.g. asthma, sickle cell, glasses, hearing',
            lines: 2,
          ),
        ],
      ),
    );
  }

  Widget _otherParentCard() {
    return _SectionCard(
      title: 'Other parent and emergency contact',
      subtitle: 'Who else to call about this child.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _gap(_field('Other parent or guardian', _otherParentName, key: const ValueKey('student-other-parent-name'))),
          _gap(_field('Other parent\'s relationship', _otherParentRelationship, key: const ValueKey('student-other-parent-relationship'), hint: 'e.g. Mother')),
          _gap(_field('Other parent\'s phone', _otherParentPhone, key: const ValueKey('student-other-parent-phone'), keyboard: TextInputType.phone)),
          _gap(_field('Other parent\'s occupation', _otherParentOccupation, key: const ValueKey('student-other-parent-occupation'))),
          const SizedBox(height: 4),
          Text('Emergency contact', style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _gap(_field('Emergency contact name', _emergencyName, key: const ValueKey('student-emergency-name'))),
          _gap(_field('Emergency contact relationship', _emergencyRelationship, key: const ValueKey('student-emergency-relationship'), hint: 'e.g. Uncle')),
          _field('Emergency phone', _emergencyPhone, key: const ValueKey('student-emergency-phone'), keyboard: TextInputType.phone),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.schoolName,
    required this.sourceReference,
    required this.canManage,
    required this.onSaveDraft,
    required this.onComplete,
    this.onRecoveryRequests,
    this.editingName,
  });

  final String schoolName;
  final String? sourceReference;

  /// The student whose details are being changed; null when registering.
  final String? editingName;
  final bool canManage;
  final VoidCallback onSaveDraft;
  final VoidCallback onComplete;
  final VoidCallback? onRecoveryRequests;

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
                'ADMINISTRATION · ADMISSIONS',
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 5),
              Text(
                editingName == null ? 'Student Registration' : 'Edit $editingName',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 6),
              Text(
                editingName == null
                    ? 'Create a complete student record from admission through family linking and class placement. · $schoolName'
                    : 'Change this student\'s details, health and contacts. · $schoolName',
              ),
              if (sourceReference != null) ...[
                const SizedBox(height: 5),
                Text(
                  'Admissions handoff: $sourceReference',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (onRecoveryRequests != null)
              OutlinedButton.icon(
                onPressed: onRecoveryRequests,
                icon: const Icon(Icons.lock_reset_rounded),
                label: const Text('Recovery requests'),
              ),
            if (editingName == null)
              OutlinedButton(
                onPressed: canManage ? onSaveDraft : null,
                child: const Text('Save draft'),
              ),
            FilledButton(
              key: const ValueKey('registration-save'),
              onPressed: canManage ? onComplete : null,
              child: Text(editingName == null ? 'Complete registration' : 'Save changes'),
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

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
              title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 4),
            Text(subtitle),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.note});

  final String label;
  final String value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w800)),
          if (note != null) ...[
            const SizedBox(height: 2),
            Text(note!, style: Theme.of(context).textTheme.bodySmall),
          ],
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
