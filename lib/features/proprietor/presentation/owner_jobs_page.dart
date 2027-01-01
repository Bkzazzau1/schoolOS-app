import 'package:flutter/material.dart';

import '../../../core/sync/sync_scope.dart';

import '../../../core/sync/sync_mutation.dart';
import '../data/job_assignment_repository.dart';
import '../data/proprietor_structure_repository.dart';
import '../../administrator/domain/administrator_staff_models.dart';
import '../domain/proprietor_structure_models.dart';

class OwnerJobsPage extends StatefulWidget {
  const OwnerJobsPage({
    super.key,
    required this.repository,
    required this.onChanged,
    this.onBack,
    this.backLabel = 'Back to Settings',
    this.onManageStructure,
  });
  final JobAssignmentRepository repository;
  final VoidCallback onChanged;

  /// Reached from Settings or Staff & HR rather than its own menu item, so this shows a way back.
  final VoidCallback? onBack;

  /// Names where [onBack] returns to.
  final String backLabel;

  /// Opens Structure & Leadership, where sections are actually created - offered
  /// when there are none yet to choose from below.
  final VoidCallback? onManageStructure;

  @override
  State<OwnerJobsPage> createState() => _OwnerJobsPageState();
}

class _OwnerJobsPageState extends State<OwnerJobsPage> with SyncRefresh<OwnerJobsPage> {
  @override
  void onSynced() => _load();

  final _name = TextEditingController();
  final _email = TextEditingController();
  final _title = TextEditingController();
  final _duties = <String>{};
  final _form = GlobalKey<FormState>();
  final _scroll = ScrollController();
  List<AdministratorStaffRecord> _people = [];
  List<AcademicSection> _sections = [];
  List<Campus> _campuses = [];
  bool _registered = false;
  String? _personId;
  String? _sectionId;
  String? _campusId;
  String? _editingId;
  String _role = 'custom';
  List<LocalRecord> _jobs = [];
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final jobs = await widget.repository.load();
      final people = await widget.repository.people();
      final sections = await widget.repository.sections();
      final campuses = await widget.repository.campuses();
      if (mounted) {
        setState(() {
          _jobs = jobs;
          _people = people;
          _sections = sections;
          _campuses = campuses;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _campusPrefix = 'campus:';

  /// Limiting someone to one campus means something only once the school has more than one.
  bool get _multiCampus => _campuses.length > 1;

  /// The scope dropdown's value: a section, a whole campus, or the whole school.
  String get _scopeValue =>
      _sectionId ?? (_campusId == null ? 'school' : '$_campusPrefix$_campusId');

  String _campusName(String? campusId) =>
      _campuses.where((c) => c.id == campusId).firstOrNull?.name ?? '';

  /// 'Secondary · North' when the school has campuses and the section is on one.
  String _sectionLabel(AcademicSection section) {
    final campus = _multiCampus ? _campusName(section.campusId) : '';
    return campus.isEmpty ? section.name : '${section.name} · $campus';
  }

  AcademicSection? get _section => _sections.where((s) => s.id == _sectionId).firstOrNull;

  /// The titles a section head of the chosen section can hold (Headmaster or Headmistress for Primary).
  List<String> get _headTitles {
    final section = _section;
    return section == null ? const [] : ProprietorStructureRepository.headTitleChoices(section);
  }

  /// The section head's title when it need not be asked: the only one there is, or the title this same person
  /// already holds as the section's head in Structure & Leadership. Null when the owner must say which.
  String? get _headTitleDefault {
    final section = _section;
    if (section == null) return null;
    final choices = _headTitles;
    if (choices.length == 1) return choices.single;
    final sameHead = section.leaderName.trim().isNotEmpty && section.leaderName.trim() == _name.text.trim();
    return sameHead && choices.contains(section.leaderTitle) ? section.leaderTitle : null;
  }

  String _jobScope(Map<String, Object?> payload) {
    final section = payload['sectionName'] as String?;
    if (section != null && section.isNotEmpty) return section;
    final campusId = payload['campusId'] as String?;
    if (campusId != null && campusId.isNotEmpty) {
      final name = _campusName(campusId);
      return name.isEmpty ? 'One campus' : 'All of $name';
    }
    return 'Whole school';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) {
      _scroll.animateTo(
        0,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
      return;
    }
    if (_duties.isEmpty) {
      setState(() => _error = 'Select at least one duty.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.assign(
        name: _name.text,
        email: _email.text,
        title: _title.text,
        duties: _duties,
        registeredStaffId: _registered ? _personId : null,
        sectionId: _sectionId,
        campusId: _sectionId == null ? _campusId : null,
        role: _role,
        assignmentId: _editingId,
      );
      if (!mounted) return;
      widget.onChanged();
      _name.clear();
      _email.clear();
      _title.clear();
      _duties.clear();
      _editingId = null;
      _personId = null;
      _sectionId = null;
      _campusId = null;
      _role = 'custom';
      _form.currentState!.reset();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Assignment saved. Account access remains pending activation.',
          ),
        ),
      );
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _busy = false;
        });
      }
    }
  }

  Future<void> _revoke(LocalRecord job) async {
    setState(() => _busy = true);
    try {
      await widget.repository.revoke(job.entityId);
      if (!mounted) return;
      widget.onChanged();
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _name.dispose();
    _email.dispose();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scroll,
      padding: const EdgeInsets.all(24),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    'Jobs & Delegation',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                ),
                if (widget.onBack != null)
                  OutlinedButton.icon(
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back_rounded),
                    label: Text(widget.backLabel),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'The owner retains school-wide authority over finance, administration and operations. Assign responsibilities to any person, including someone who has not registered.',
            ),
            const SizedBox(height: 12),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Assignments are saved on this device and sent to the school server. A job for a staff member who already signs in takes effect at once; for anyone else it waits until they have a staff login. Saving here does not send an email.',
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '1. Choose a person',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Wrap(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Registered person'),
                  selected: _registered,
                  onSelected: _busy || _editingId != null
                      ? null
                      : (_) => setState(() {
                          _registered = true;
                          _personId = null;
                          _name.clear();
                          _email.clear();
                        }),
                ),
                ChoiceChip(
                  label: const Text('Unregistered person'),
                  selected: !_registered,
                  onSelected: _busy || _editingId != null
                      ? null
                      : (_) => setState(() {
                          _registered = false;
                          _personId = null;
                          _name.clear();
                          _email.clear();
                        }),
                ),
              ],
            ),
            if (_registered) ...[
              const Text(
                'Staff records. Account activation is shown separately.',
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey('person-$_personId'),
                initialValue: _personId,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Select registered person',
                ),
                items: [
                  for (final person in _people)
                    DropdownMenuItem(
                      value: person.id,
                      child: Text(
                        '${person.name} (${person.section})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy || _editingId != null
                    ? null
                    : (id) => setState(() {
                        _personId = id;
                        _name.text = _people.firstWhere((p) => p.id == id).name;
                        if (_role == 'sectionHead' && _title.text.trim().isEmpty) {
                          _title.text = _headTitleDefault ?? '';
                        }
                      }),
                validator: (id) =>
                    id == null ? 'Select a person from the directory.' : null,
              ),
              if (_people.isEmpty)
                const Text(
                  'No staff records available. Add the person through staff registration first or select Unregistered person.',
                ),
            ],
            const SizedBox(height: 12),
            if (!_registered)
              TextFormField(
                controller: _name,
                enabled: !_busy,
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Enter the person’s full name.'
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Person’s full name',
                ),
              ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _email,
              enabled: !_busy,
              validator: (value) =>
                  _registered && (value?.trim().isEmpty ?? true)
                  ? null
                  : RegExp(
                      r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                    ).hasMatch(value?.trim() ?? '')
                  ? null
                  : 'Enter a valid email address.',
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(
                labelText: _registered
                    ? 'Email address (optional)'
                    : 'Email address',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '2. Role and section',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('role-$_role'),
              initialValue: _role,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Role preset'),
              items: [
                for (final role in jobRolePresets.entries)
                  DropdownMenuItem(
                    value: role.key,
                    child: Text(role.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (role) => setState(() {
                      _role = role!;
                      _title.text = switch (role) {
                        'custom' => '',
                        'sectionHead' => _headTitleDefault ?? '',
                        _ => jobRolePresets[role]!,
                      };
                      _duties
                        ..clear()
                        ..addAll(dutiesForJobRole(role));
                    }),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey('section-$_sectionId-$_campusId-$_role'),
              initialValue: _scopeValue,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'Assignment scope',
                helperText: !_multiCampus
                    ? null
                    : 'Someone given one campus, or a section on one, sees and changes only that campus: its classes, pupils, staff and family accounts.',
                helperMaxLines: 3,
              ),
              items: [
                const DropdownMenuItem(
                  value: 'school',
                  child: Text('Whole school'),
                ),
                if (_multiCampus)
                  for (final campus in _campuses)
                    DropdownMenuItem(
                      value: '$_campusPrefix${campus.id}',
                      child: Text(
                        'All of ${campus.name}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                for (final section in _sections)
                  DropdownMenuItem(
                    value: section.id,
                    child: Text(
                      _sectionLabel(section),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                if (_campusId != null && (!_multiCampus || _campuses.every((c) => c.id != _campusId)))
                  DropdownMenuItem(
                    value: '$_campusPrefix$_campusId',
                    child: Text(
                      _campusName(_campusId).isEmpty
                          ? 'A campus not on this device'
                          : 'All of ${_campusName(_campusId)}',
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                        _sectionId = null;
                        _campusId = null;
                        if (value == null || value == 'school') return;
                        if (value.startsWith(_campusPrefix)) {
                          _campusId = value.substring(_campusPrefix.length);
                        } else {
                          _sectionId = value;
                        }
                        if (_role == 'sectionHead') _title.text = _headTitleDefault ?? '';
                      }),
              validator: (_) => _role == 'sectionHead' && _sectionId == null
                  ? 'Choose the section this person will head.'
                  : null,
            ),
            if (_sections.isEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'No sections exist yet - set up Nursery, Primary and Secondary (or your own) in Structure & Leadership first.',
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                  if (widget.onManageStructure != null)
                    TextButton(
                      onPressed: widget.onManageStructure,
                      child: const Text('Set up sections'),
                    ),
                ],
              ),
            ],
            if (_role == 'sectionHead' && _headTitles.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _headTitles.length > 1 ? 'Title: say which' : 'Title',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _title,
                builder: (context, value, _) => Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final choice in _headTitles)
                      ChoiceChip(
                        key: ValueKey('job-head-title-$choice'),
                        label: Text(choice),
                        selected: value.text.trim() == choice,
                        onSelected: _busy ? null : (_) => _title.text = choice,
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            TextFormField(
              controller: _title,
              enabled: !_busy,
              validator: (value) {
                final typed = value?.trim() ?? '';
                if (_role == 'sectionHead' && (typed.isEmpty || typed == 'Headmaster / Headmistress') && _headTitles.length > 1) {
                  return 'Choose ${_headTitles.join(' or ')}.';
                }
                return typed.isEmpty ? 'Enter a job title or choose a role preset.' : null;
              },
              decoration: const InputDecoration(
                labelText: 'Job title',
                hintText:
                    'For example: Bursar, Admissions Officer, Transport Coordinator',
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '3. Allowed duties',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Only the selected duties are requested, within the selected scope. A role preset is a starting point; remove or add duties as needed.',
            ),
            Wrap(
              spacing: 8,
              children: [
                for (final group in {
                  'finance.': 'All finance duties',
                  'administration.': 'All administration duties',
                }.entries)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() {
                            _duties.addAll(dutiesInGroup(group.key));
                          }),
                    child: Text(group.value),
                  ),
                TextButton(
                  onPressed: _busy ? null : () => setState(_duties.clear),
                  child: const Text('Clear duties'),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final duty in assignableDuties.entries)
                  FilterChip(
                    label: Text(duty.value),
                    selected: _duties.contains(duty.key),
                    onSelected: _busy
                        ? null
                        : (selected) => setState(() {
                            if (selected) {
                              _duties.add(duty.key);
                            } else {
                              _duties.remove(duty.key);
                            }
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(
                _editingId == null ? 'Save assignment' : 'Update assignment',
              ),
            ),
            if (_editingId != null)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _editingId = null;
                        _personId = null;
                        _sectionId = null;
                        _campusId = null;
                        _role = 'custom';
                        _name.clear();
                        _email.clear();
                        _title.clear();
                        _duties.clear();
                        _error = null;
                        _form.currentState!.reset();
                      }),
                child: const Text('Cancel editing'),
              ),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 24),
            Text(
              'School assignments',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (!_busy && _jobs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No jobs assigned yet.'),
              ),
            for (final job in _jobs)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${job.payload['name']} — ${job.payload['title']}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text('${job.payload['email']}'),
                      Text('Scope: ${_jobScope(job.payload)}'),
                      Text(
                        ((job.payload['duties'] as List).cast<String>())
                            .map((key) => assignableDuties[key] ?? key)
                            .join(', '),
                      ),
                      Text(switch (job.payload['status']) {
                        'revoked' => 'Revoked locally · pending sync',
                        'active' => 'Active · linked to their login',
                        _ => 'Pending account activation',
                      }),
                      if (job.payload['status'] != 'revoked')
                        Wrap(
                          spacing: 8,
                          children: [
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => setState(() {
                                      _name.text =
                                          job.payload['name']! as String;
                                      _email.text =
                                          job.payload['email']! as String;
                                      _title.text =
                                          job.payload['title']! as String;
                                      _editingId = job.entityId;
                                      _registered =
                                          job.payload['recipientType'] ==
                                          'registered';
                                      _personId =
                                          job.payload['registeredStaffId']
                                              as String?;
                                      _role =
                                          job.payload['role'] as String? ??
                                          'custom';
                                      _sectionId =
                                          job.payload['sectionId'] as String?;
                                      _campusId = _sectionId == null
                                          ? job.payload['campusId'] as String?
                                          : null;
                                      _duties
                                        ..clear()
                                        ..addAll(
                                          (job.payload['duties'] as List)
                                              .cast<String>(),
                                        );
                                      _scroll.animateTo(
                                        0,
                                        duration: const Duration(
                                          milliseconds: 250,
                                        ),
                                        curve: Curves.easeOut,
                                      );
                                    }),
                              child: const Text('Edit duties'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : () => _revoke(job),
                              child: const Text('Revoke assignment'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
