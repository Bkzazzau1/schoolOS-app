import '../../account/presentation/account_menu_button.dart';
import '../../../core/appearance/school_colors.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/appearance/school_logo.dart';
import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../administrator/presentation/report_card_pdf_button.dart';
import '../../community/data/community_repository.dart';
import '../../community/presentation/community_page.dart';
import '../../dashboard/presentation/dashboard_page.dart';
import '../../notifications/presentation/notifications_bell.dart';
import '../../sync_center/presentation/sync_center_page.dart';
import '../../teacher/domain/teacher_assessment_models.dart';
import '../../papers/presentation/paper_text.dart';
import '../../teacher/domain/teacher_cbt_models.dart';
import '../data/student_assignment_repository.dart';
import '../data/student_cbt_repository.dart';
import '../data/student_repository.dart';
import '../data/student_results_repository.dart';
import 'student_assignments_page.dart';

class _StudentNavItem {
  const _StudentNavItem(this.key, this.label, this.icon);

  final String key;
  final String label;
  final IconData icon;
}

const _studentNavigation = <_StudentNavItem>[
  _StudentNavItem('profile', 'My profile', Icons.badge_outlined),
  _StudentNavItem('subjects', 'My subjects', Icons.menu_book_outlined),
  _StudentNavItem('performance', 'Performance', Icons.insights_rounded),
  _StudentNavItem('assignments', 'Assignments', Icons.assignment_outlined),
  _StudentNavItem('cbt', 'CBT', Icons.quiz_outlined),
  _StudentNavItem('planner', 'Study plan', Icons.checklist_rounded),
  _StudentNavItem('community', 'Community', Icons.forum_outlined),
];

class StudentWorkspacePage extends StatefulWidget {
  const StudentWorkspacePage({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;

  @override
  State<StudentWorkspacePage> createState() => _StudentWorkspacePageState();
}

class _StudentWorkspacePageState extends State<StudentWorkspacePage>
    with SyncRefresh<StudentWorkspacePage> {
  late final StudentRepository _repository;
  late final StudentAssignmentRepository _assignmentRepository;
  late final StudentCbtRepository _cbtRepository;
  late final StudentResultsRepository _resultsRepository;
  final _task = TextEditingController();
  Timer? _timer;

  Map<String, Object?> _state = {};
  String _activeKey = 'profile';
  bool _busy = true;
  String? _error;
  int _pendingSyncCount = 0;
  int _assignmentRefresh = 0;

  List<StudentCbtItem> _cbtItems = const [];
  bool _cbtLoading = true;
  String? _cbtError;

  StudentResultsSnapshot? _results;
  bool _resultsLoading = true;
  String? _resultsError;
  String? _cbtBusySetId;
  String? _openSetId;

  bool get _demo => !LocalDatabase.blockDemoSeeds;
  bool get _submitted => _state['submitted'] == true;

  int get _remaining => _state['deadline'] == null
      ? 600
      : DateTime.parse(_state['deadline']! as String)
          .difference(DateTime.now())
          .inSeconds
          .clamp(0, 600);

  Map<String, Object?> get _canonicalProfile {
    final raw = _state['canonicalProfile'];
    return raw is Map ? Map<String, Object?>.from(raw) : const {};
  }

  Map<String, Object?> get _subjectEligibility {
    final raw = _canonicalProfile['subjectEligibility'];
    return raw is Map ? Map<String, Object?>.from(raw) : const {};
  }

  Map<String, Object?> get _academicContext {
    final raw = _canonicalProfile['currentAcademicContext'];
    return raw is Map ? Map<String, Object?>.from(raw) : const {};
  }

  List<Map<String, Object?>> get _eligibleSubjects => [
        for (final item
            in (_subjectEligibility['eligibleSubjects'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

  List<Map<String, Object?>> get _availableElectives => [
        for (final item
            in (_subjectEligibility['availableElectives'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

  List<Map<String, Object?>> get _enrollmentHistory => [
        for (final item
            in (_canonicalProfile['enrollmentHistory'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

  List<Map<String, Object?>> get _progressionHistory => [
        for (final item
            in (_canonicalProfile['progressionHistory'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

  List<Map<String, Object?>> get _tasks => [
        for (final item in (_state['tasks'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

  _StudentNavItem get _activeItem => _studentNavigation.firstWhere(
        (item) => item.key == _activeKey,
        orElse: () => _studentNavigation.first,
      );

  @override
  void initState() {
    super.initState();
    _repository = StudentRepository(
      database: widget.localDatabase,
      session: widget.schoolSession,
      membership: widget.membership,
    );
    _assignmentRepository = StudentAssignmentRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      students: AdministratorStudentsRepository(
        localDatabase: widget.localDatabase,
        schoolSession: widget.schoolSession,
      ),
    );
    _cbtRepository = StudentCbtRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      students: AdministratorStudentsRepository(
        localDatabase: widget.localDatabase,
        schoolSession: widget.schoolSession,
      ),
    );
    _resultsRepository = StudentResultsRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
    );
    _run(() async {});
    _loadCbtSets();
    _loadResults();
    _refreshPendingCount();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!_busy && _state['deadline'] != null && !_submitted) {
        if (_remaining == 0) {
          _run(_repository.submit);
        } else {
          setState(() {});
        }
      }
      final openId = _openSetId;
      if (openId == null || _cbtBusySetId != null) return;
      StudentCbtItem? open;
      for (final item in _cbtItems) {
        if (item.test.id == openId) open = item;
      }
      if (open != null && open.started && !open.submitted) {
        if (_remainingFor(open) == 0) {
          _runCbt(openId, () => _cbtRepository.submit(openId));
        } else {
          setState(() {});
        }
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _task.dispose();
    super.dispose();
  }

  @override
  void onSynced() {
    _refreshPendingCount();
    _loadCbtSets();
    _loadResults();
    _reloadWorkspaceState();
    if (mounted) setState(() => _assignmentRefresh++);
  }

  Future<void> _loadResults() async {
    if (mounted) setState(() => _resultsLoading = true);
    try {
      final results = await _resultsRepository.load();
      if (mounted) {
        setState(() {
          _results = results;
          _resultsError = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _resultsError = 'Could not load your term results. Please retry.');
    } finally {
      if (mounted) setState(() => _resultsLoading = false);
    }
  }

  Future<void> _reloadWorkspaceState() async {
    try {
      final state = await _repository.load();
      if (mounted) setState(() => _state = state);
    } catch (_) {
      // Keep explicit action errors separate from background sync refresh.
    }
  }

  void _refreshPendingCount() {
    final count = widget.localDatabase.pendingCount(
      tenantId: widget.membership.schoolId,
    );
    if (mounted) setState(() => _pendingSyncCount = count);
  }

  Future<void> _openSyncCenter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncCenterPage(
          localDatabase: widget.localDatabase,
          membership: widget.membership,
        ),
      ),
    );
    _refreshPendingCount();
  }

  Future<void> _switchSchool(SchoolMembership membership) async {
    if (membership.id == widget.membership.id || _busy) return;
    await widget.schoolSession.selectSchool(membership);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => DashboardPage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
        ),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final state = await _repository.load();
      if (mounted) setState(() => _state = state);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not save or load your work. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    _refreshPendingCount();
  }

  Future<void> _loadCbtSets() async {
    if (mounted) setState(() => _cbtLoading = true);
    try {
      final items = await _cbtRepository.loadAvailable();
      if (mounted) {
        setState(() {
          _cbtItems = items;
          _cbtError = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _cbtError = 'Could not load your class CBTs. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _cbtLoading = false);
    }
  }

  Future<void> _runCbt(
    String testId,
    Future<StudentCbtActionResult> Function() action,
  ) async {
    setState(() {
      _cbtBusySetId = testId;
      _cbtError = null;
    });
    try {
      final result = await action();
      final items = await _cbtRepository.loadAvailable();
      if (mounted) {
        setState(() {
          _cbtItems = items;
          _cbtError = result.success ? null : result.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _cbtError = 'Could not save your CBT progress. Please retry.',
        );
      }
    } finally {
      if (mounted) setState(() => _cbtBusySetId = null);
    }
    _refreshPendingCount();
  }

  int _remainingFor(StudentCbtItem available) {
    final deadline = available.deadline;
    if (deadline == null) return 0;
    return deadline
        .difference(DateTime.now())
        .inSeconds
        .clamp(0, 24 * 60 * 60);
  }

  void _select(String key) {
    if (!_studentNavigation.any((item) => item.key == key) ||
        key == _activeKey) {
      return;
    }
    setState(() => _activeKey = key);
  }

  Widget _sectionHeader({
    required String title,
    required String description,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'STUDENT PORTAL · ${_activeItem.label.toUpperCase()}',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w900,
                    letterSpacing: .8,
                  ),
            ),
            const SizedBox(height: 5),
            Text(
              title,
              style: Theme.of(context)
                  .textTheme
                  .headlineSmall
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 5),
            Text(
              description,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
        ),
      );

  String _dateLabel(Object? raw) {
    if (raw is! String || raw.isEmpty) return '—';
    final value = DateTime.tryParse(raw);
    if (value == null) return raw;
    return '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
  }

  String _progressionLabel(Map<String, Object?> event) {
    final workflow = event['workflow'] as String? ?? 'Class update';
    final from = event['fromClass'] as String? ?? '';
    final to = event['toClass'] as String? ?? '';
    if (from.isNotEmpty && to.isNotEmpty) return '$workflow · $from → $to';
    if (from.isNotEmpty) return '$workflow · $from';
    if (to.isNotEmpty) return '$workflow · $to';
    return workflow;
  }

  String _contextName(String key) {
    final raw = _academicContext[key];
    if (raw is! Map) return '';
    return Map<String, Object?>.from(raw)['name'] as String? ?? '';
  }

  Widget _profile() {
    final profile = _canonicalProfile;
    if (profile.isEmpty) {
      return ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _sectionHeader(
            title: 'My student record',
            description:
                'Your identity and current class are provided by your school.',
          ),
          const _SectionCard(
            title: 'Waiting for your school profile',
            subtitle: 'The device has not received your private server profile yet.',
            child: Text(
              'Connect and sync to load your student details.',
            ),
          ),
        ],
      );
    }

    final status = profile['status'] as String? ?? 'unknown';
    final className = profile['className'] as String? ?? 'No active class';
    final section = profile['academicSection'] as String? ?? '—';
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _sectionHeader(
          title: 'My student record',
          description:
              'Your school record and current class.',
        ),
        _SectionCard(
          title: profile['name'] as String? ?? 'Student',
          subtitle:
              '${profile['admissionNumber'] ?? '—'} · ${profile['studentId'] ?? '—'}',
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _InfoTile(label: 'Current class', value: className),
              _InfoTile(label: 'Section', value: section),
              _InfoTile(label: 'Status', value: status),
              _InfoTile(
                label: 'Academic session',
                value: _contextName('session').isEmpty
                    ? '—'
                    : _contextName('session'),
              ),
              _InfoTile(
                label: 'Current term',
                value: _contextName('currentTerm').isEmpty
                    ? '—'
                    : _contextName('currentTerm'),
              ),
              _InfoTile(
                label: 'Primary guardian',
                value: profile['primaryGuardian'] as String? ?? '—',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Class & enrollment history',
          subtitle:
              'Old placements are preserved. Promotion or class movement creates history instead of overwriting the previous class.',
          child: _enrollmentHistory.isEmpty
              ? const Text('No enrollment history has synced yet.')
              : Column(
                  children: [
                    for (final item in _enrollmentHistory)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          item['status'] == 'active'
                              ? Icons.school_rounded
                              : Icons.history_rounded,
                        ),
                        title: Text(
                          item['className'] as String? ?? 'Class',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${item['academicSection'] ?? '—'} · ${_dateLabel(item['startedAt'])} → ${item['endedAt'] == null ? 'Current' : _dateLabel(item['endedAt'])}',
                        ),
                        trailing: Chip(
                          label: Text(item['status'] as String? ?? 'unknown'),
                        ),
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Progression decisions',
          subtitle:
              'Promotion, class change, transfer and graduation decisions remain historical.',
          child: _progressionHistory.isEmpty
              ? const Text('No progression decision has been recorded yet.')
              : Column(
                  children: [
                    for (final event in _progressionHistory)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.trending_up_rounded),
                        title: Text(
                          _progressionLabel(event),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          '${event['status'] ?? 'unknown'} · ${_dateLabel(event['completedAt'] ?? event['requestedAt'])}',
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _subjects() {
    final profile = _canonicalProfile;
    final sessionName = _contextName('session');
    final className = profile['className'] as String? ?? '';
    final currentTerm = _contextName('currentTerm');
    final active = profile['enrollmentActive'] == true;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _sectionHeader(
          title: 'My subjects',
          description:
              'Your current subjects come from the curriculum attached to your active academic session and class.',
        ),
        _SectionCard(
          title: 'Current curriculum',
          subtitle:
              'Promotion automatically moves this view to the new class curriculum. Old class subjects remain historical.',
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _InfoTile(
                label: 'Session',
                value: sessionName.isEmpty ? '—' : sessionName,
              ),
              _InfoTile(
                label: 'Class',
                value: className.isEmpty ? '—' : className,
              ),
              _InfoTile(
                label: 'Current term',
                value: currentTerm.isEmpty ? '—' : currentTerm,
              ),
              _InfoTile(
                label: 'Subjects taken',
                value: '${_eligibleSubjects.length}',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Subjects I am taking',
          subtitle:
              'Compulsory subjects are automatic. Electives appear here only after an explicit selection for your current enrollment.',
          child: !active
              ? const Text(
                  'You do not currently have an active enrollment, so no current subjects are available.',
                )
              : _eligibleSubjects.isEmpty
                  ? const Text(
                      'No subjects have been published for your current class yet.',
                    )
                  : Column(
                      children: [
                        for (final subject in _eligibleSubjects)
                          _SubjectTile(subject: subject, selected: true),
                      ],
                    ),
        ),
        if (_availableElectives.isNotEmpty) ...[
          const SizedBox(height: 16),
          _SectionCard(
            title: 'Available electives',
            subtitle:
                'These subjects are available in your class curriculum but are not currently part of your selected subjects.',
            child: Column(
              children: [
                for (final subject in _availableElectives)
                  _SubjectTile(subject: subject, selected: false),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _performance() => ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _sectionHeader(
            title: 'My performance',
            description:
                'Evidence from your own records, clearly marked when it is only a sample.',
          ),
          if (_results?.reportCard != null) ...[
            _SectionCard(
              title: 'Term report card',
              subtitle: '${_results!.reportCard!.term} · Released',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${_results!.reportCard!.overallAverage?.round() ?? '—'}%'
                    '${_results!.reportCard!.overallGrade.isEmpty ? '' : ' · ${_results!.reportCard!.overallGrade}'}',
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 28),
                  ),
                  if (_results!.reportCard!.classPosition != null)
                    Text('Position ${_results!.reportCard!.classPosition} of ${_results!.reportCard!.classSize}'),
                  const SizedBox(height: 8),
                  for (final line in _results!.reportCard!.subjects)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(line.subject),
                                if (line.hasParts)
                                  Text(
                                    'CA ${line.caLabel} · Exam ${line.examLabel}',
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            line.percent == null
                                ? 'Not recorded'
                                : '${line.hasParts ? line.totalLabel : line.percent!.round()}% · ${line.grade}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  if (_results!.reportCard!.classTeacherComment.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Class teacher: ${_results!.reportCard!.classTeacherComment}'),
                  ],
                  if (_results!.reportCard!.principalComment.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Principal: ${_results!.reportCard!.principalComment}'),
                  ],
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ReportCardPdfButton(
                      card: _results!.reportCard!,
                      schoolName: widget.membership.schoolName,
                      membership: widget.membership,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          _SectionCard(
            title: 'Term results',
            subtitle: !_demo
                ? 'Connected school mode · results appear here once the school releases them.'
                : 'Standalone demo · results appear here once you publish, submit and (in connected mode) '
                    'an Administrator locks and releases an assessment for one of your classes.',
            child: _resultsLoading
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: LinearProgressIndicator(),
                  )
                : _resultsError != null
                    ? ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(_resultsError!),
                        trailing: TextButton(onPressed: _loadResults, child: const Text('Retry')),
                      )
                    : (_results?.results.isEmpty ?? true)
                        ? const Text('No released results yet. Nothing is fabricated here.')
                        : Column(
                            children: [
                              for (final result in _results!.results)
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text('${result.title} · ${teacherAssessmentTypeLabel(result.type)}'),
                                  subtitle: Text(result.subject.isEmpty ? result.className : '${result.className} · ${result.subject}'),
                                  trailing: Text(
                                    '${result.score.toStringAsFixed(0)}/${result.maximumScore}'
                                    '${result.grade.isEmpty ? '' : ' · ${result.grade}'}',
                                    style: const TextStyle(fontWeight: FontWeight.w900),
                                  ),
                                ),
                            ],
                          ),
          ),
        ],
      );

  Widget _classCbts() {
    if (_cbtLoading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: LinearProgressIndicator(),
      );
    }
    return _SectionCard(
      title: 'My class CBTs',
      subtitle:
          'Teacher-published tests available to your current class.',
      child: _cbtError != null
          ? ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(_cbtError!),
              trailing: TextButton(
                onPressed: _loadCbtSets,
                child: const Text('Retry'),
              ),
            )
          : _cbtItems.isEmpty
              ? const Text('No CBT has been published for your class yet.')
              : Column(
                  children: [
                    for (final item in _cbtItems) ...[
                      _cbtSetCard(item),
                      if (item != _cbtItems.last) const SizedBox(height: 12),
                    ],
                  ],
                ),
    );
  }

  Widget _cbtSetCard(StudentCbtItem available) {
    final scheme = Theme.of(context).colorScheme;
    final test = available.test;
    final busy = _cbtBusySetId == test.id;
    final open = _openSetId == test.id;
    final answers = available.answers;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(test.title, style: const TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 3),
          Text(
            '${test.subject.isEmpty ? '' : '${test.subject} · '}${test.questionCount} questions · ${test.durationMinutes} minutes',
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 10),
          if (available.submitted)
            _StatusChip(
              label: available.score == null
                  ? 'Submitted · Score confirmed once synced'
                  : 'Submitted · Score ${available.score}/${test.questionCount}',
              tone: scheme.primaryContainer,
              onTone: scheme.onPrimaryContainer,
            )
          else if (test.state == TeacherCbtTestState.closed)
            _StatusChip(
              label: 'Closed · not attempted',
              tone: scheme.errorContainer,
              onTone: scheme.onErrorContainer,
            )
          else if (!available.started)
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      await _runCbt(test.id, () => _cbtRepository.start(test.id));
                      if (mounted) setState(() => _openSetId = test.id);
                    },
              child: const Text('Start CBT'),
            )
          else if (!open)
            OutlinedButton(
              onPressed: () => setState(() => _openSetId = test.id),
              child: Text(
                'Resume · ${_remainingFor(available) ~/ 60}:${(_remainingFor(available) % 60).toString().padLeft(2, '0')} left',
              ),
            )
          else ...[
            Text(
              'Time left: ${_remainingFor(available) ~/ 60}:${(_remainingFor(available) % 60).toString().padLeft(2, '0')}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < test.questions.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PaperText(
                      '${i + 1}. ${test.questions[i].prompt}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    for (var j = 0; j < test.questions[i].options.length; j++)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            alignment: Alignment.centerLeft,
                          ),
                          onPressed: busy || _remainingFor(available) == 0
                              ? null
                              : () => _runCbt(
                                    test.id,
                                    () => _cbtRepository.answer(test.id, i, j),
                                  ),
                          child: PaperText(
                            '${i < answers.length && answers[i] == j ? '✓ ' : ''}${test.questions[i].options[j]}',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Submit CBT?'),
                          content: Text(
                            '${answers.where((a) => a == null).length} unanswered questions. You cannot change answers after submitting.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Continue working'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Submit'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true && mounted) {
                        await _runCbt(test.id, () => _cbtRepository.submit(test.id));
                      }
                    },
              child: const Text('Submit CBT'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _cbt() {
    final answers = List<int?>.from(
      _state['answers'] as List? ??
          List<int?>.filled(studentPracticeQuestions.length, null),
    );
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _sectionHeader(
          title: 'CBT Practice',
          description:
              'Teacher-published tests and sample practice questions.',
        ),
        _classCbts(),
        const SizedBox(height: 16),
        _SectionCard(
          title: 'Practice questions',
          subtitle: !_demo
              ? 'Not offered outside demo mode.'
              : 'Sample questions · Demo only · Not an official exam.',
          child: !_demo
              ? const Text('Ask your teacher for a published CBT.')
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_state['deadline'] == null)
                      FilledButton(
                        onPressed:
                            _busy ? null : () => _run(_repository.startPractice),
                        child: const Text('Start practice'),
                      )
                    else ...[
                      Text(
                        _submitted
                            ? 'Submitted · Score: ${_state['score']}/${studentPracticeQuestions.length}'
                            : 'Time left: ${_remaining ~/ 60}:${(_remaining % 60).toString().padLeft(2, '0')}',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      for (var i = 0;
                          i < studentPracticeQuestions.length;
                          i++)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                '${i + 1}. ${studentPracticeQuestions[i].prompt}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 6),
                              for (var j = 0;
                                  j < studentPracticeQuestions[i].options.length;
                                  j++)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      alignment: Alignment.centerLeft,
                                    ),
                                    onPressed:
                                        _busy || _submitted || _remaining == 0
                                            ? null
                                            : () => _run(
                                                  () => _repository.answer(i, j),
                                                ),
                                    child: Text(
                                      '${answers[i] == j ? '✓ ' : ''}${studentPracticeQuestions[i].options[j]}',
                                    ),
                                  ),
                                ),
                              if (_submitted) ...[
                                const SizedBox(height: 6),
                                Text(
                                  'Correct answer: ${studentPracticeQuestions[i].options[studentPracticeQuestions[i].correct]}. ${studentPracticeQuestions[i].explanation}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      if (!_submitted)
                        FilledButton(
                          onPressed: _busy
                              ? null
                              : () async {
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                      title: const Text('Submit practice?'),
                                      content: Text(
                                        '${answers.where((a) => a == null).length} unanswered questions. You cannot change answers after submitting.',
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context, false),
                                          child: const Text('Continue working'),
                                        ),
                                        FilledButton(
                                          onPressed: () =>
                                              Navigator.pop(context, true),
                                          child: const Text('Submit'),
                                        ),
                                      ],
                                    ),
                                  );
                                  if (confirmed == true && mounted) {
                                    await _run(_repository.submit);
                                  }
                                },
                          child: const Text('Finish practice'),
                        ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _planner() => ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _sectionHeader(
            title: 'My study plan',
            description:
                'Personal reminders saved on this device. These are not teacher-assigned homework.',
          ),
          _SectionCard(
            title: 'Study tasks',
            subtitle: 'Add a reminder and check it off when done.',
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _task,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Study task',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: _busy
                          ? null
                          : () {
                              if (_task.text.trim().isEmpty) return;
                              final tasks = _tasks
                                ..add({
                                  'title': _task.text.trim(),
                                  'done': false,
                                });
                              _run(() async {
                                await _repository.saveTasks(tasks);
                                _task.clear();
                              });
                            },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                if (_tasks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('No study tasks yet.'),
                  )
                else
                  for (var i = 0; i < _tasks.length; i++)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_tasks[i]['title'] as String? ?? 'Task'),
                      value: _tasks[i]['done'] == true,
                      onChanged: _busy
                          ? null
                          : (done) {
                              final tasks = _tasks;
                              tasks[i]['done'] = done;
                              _run(() => _repository.saveTasks(tasks));
                            },
                      secondary: IconButton(
                        tooltip: 'Delete task',
                        onPressed: _busy
                            ? null
                            : () {
                                final tasks = _tasks..removeAt(i);
                                _run(() => _repository.saveTasks(tasks));
                              },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
              ],
            ),
          ),
        ],
      );

  Widget _content() => switch (_activeKey) {
        'profile' => _profile(),
        'subjects' => _subjects(),
        'assignments' => StudentAssignmentsPage(
            key: ValueKey('student-assignments-$_assignmentRefresh'),
            repository: _assignmentRepository,
            onMutationQueued: _refreshPendingCount,
          ),
        'cbt' => _cbt(),
        'planner' => _planner(),
        'community' => CommunityPage(
            schoolName: widget.membership.schoolName,
            repository: CommunityRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
            onBack: () => setState(() => _activeKey = 'profile'),
            onCommunityChanged: _refreshPendingCount,
          ),
        _ => _performance(),
      };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) =>
            constraints.maxWidth < 700 ? _phone() : _wide(constraints),
      );

  Widget _body(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_busy || _cbtBusySetId != null) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: ListTile(
                tileColor: Theme.of(context).colorScheme.errorContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                title: Text(_error!),
                trailing: TextButton(
                  onPressed: _busy ? null : () => _run(() async {}),
                  child: const Text('Retry'),
                ),
              ),
            ),
          Expanded(
            child: Padding(
              key: const ValueKey('student-workspace-content'),
              padding: const EdgeInsets.all(20),
              child: _error == null ? _content() : const SizedBox.shrink(),
            ),
          ),
        ],
      );

  Widget _phone() => Scaffold(
        appBar: AppBar(
          backgroundColor: Theme.of(context).colorScheme.primary,
          foregroundColor: Theme.of(context).colorScheme.onPrimary,
          titleTextStyle: schoolBarTitleStyle(context),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.membership.schoolName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const Text('Student Portal', style: TextStyle(fontSize: 12)),
            ],
          ),
          actions: [
            const AccountMenuButton(),
            if (widget.schoolSession.canSwitchSchool)
              _SchoolSwitcherButton(
                memberships: widget.schoolSession.memberships,
                onSelected: _switchSchool,
              ),
            NotificationsBell(membership: widget.membership),
            IconButton(
              tooltip: _pendingSyncCount == 0
                  ? 'Sync Center'
                  : 'Sync Center · $_pendingSyncCount pending',
              onPressed: _openSyncCenter,
              icon: Badge(
                isLabelVisible: _pendingSyncCount > 0,
                label: Text('$_pendingSyncCount'),
                child: const Icon(Icons.cloud_sync_outlined),
              ),
            ),
            Builder(
              builder: (context) => IconButton(
                tooltip: 'Student menu',
                onPressed: () => Scaffold.of(context).openEndDrawer(),
                icon: const Icon(Icons.menu_rounded),
              ),
            ),
          ],
        ),
        endDrawer: SchoolDrawer(
          child: SafeArea(
            child: ListView(
              children: [
                const ListTile(
                  title: Text(
                    'Student Portal',
                    style: TextStyle(fontWeight: FontWeight.w900),
                  ),
                  subtitle: Text('Learning workspace'),
                ),
                const Divider(),
                for (final item in _studentNavigation)
                  ListTile(
                    selected: item.key == _activeKey,
                    leading: Icon(item.icon),
                    title: Text(item.label),
                    onTap: () {
                      Navigator.of(context).pop();
                      _select(item.key);
                    },
                  ),
              ],
            ),
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              child: Text(
                _activeItem.label,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            Expanded(child: _body(context)),
          ],
        ),
      );

  Widget _wide(BoxConstraints constraints) {
    final extended = constraints.maxWidth >= 1180;
    return Scaffold(
      body: Row(
        children: [
          SafeArea(
            child: SchoolSideMenu(
              width: extended ? 260 : 88,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: extended
                        ? ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: SchoolLogo(
                              schoolName: widget.membership.schoolName,
                            ),
                            title: Text(
                              widget.membership.schoolName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w900),
                            ),
                            subtitle: const Text('Student Portal'),
                          )
                        : SchoolLogo(
                            schoolName: widget.membership.schoolName,
                          ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final item in _studentNavigation)
                          ListTile(
                            selected: item.key == _activeKey,
                            leading: Icon(item.icon),
                            title: extended ? Text(item.label) : null,
                            onTap: () => _select(item.key),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Student Workspace',
                                style: TextStyle(fontWeight: FontWeight.w900),
                              ),
                              Text(_activeItem.label),
                            ],
                          ),
                        ),
                        const AccountMenuButton(),
                        if (widget.schoolSession.canSwitchSchool)
                          _SchoolSwitcherButton(
                            memberships: widget.schoolSession.memberships,
                            onSelected: _switchSchool,
                          ),
                        const SizedBox(width: 8),
                        NotificationsBell(membership: widget.membership),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: _openSyncCenter,
                          icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                          label: Text(
                            _pendingSyncCount == 0
                                ? 'Synced'
                                : '$_pendingSyncCount pending',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: _body(context)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubjectTile extends StatelessWidget {
  const _SubjectTile({required this.subject, required this.selected});

  final Map<String, Object?> subject;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final requirement = subject['requirement'] as String? ?? 'elective';
    final periods = subject['periodsPerWeek'] as int? ?? 0;
    final name = subject['name'] as String? ?? 'Subject';
    final code = subject['code'] as String? ?? '';
    final compulsory = requirement.toLowerCase() == 'compulsory';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        child: Icon(
          compulsory ? Icons.lock_outline_rounded : Icons.tune_rounded,
          size: 18,
        ),
      ),
      title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(
        [
          if (code.isNotEmpty) code,
          if (periods > 0) '$periods periods/week',
        ].join(' · '),
      ),
      trailing: Chip(
        label: Text(
          compulsory
              ? 'Compulsory'
              : selected
                  ? 'Selected elective'
                  : 'Available elective',
        ),
      ),
    );
  }
}

class _SchoolSwitcherButton extends StatelessWidget {
  const _SchoolSwitcherButton({
    required this.memberships,
    required this.onSelected,
  });

  final List<SchoolMembership> memberships;
  final ValueChanged<SchoolMembership> onSelected;

  @override
  Widget build(BuildContext context) => PopupMenuButton<SchoolMembership>(
        tooltip: 'Switch school',
        onSelected: onSelected,
        icon: const Icon(Icons.swap_horiz_rounded),
        itemBuilder: (_) => [
          for (final membership in memberships)
            PopupMenuItem(
              value: membership,
              child: Text(
                '${membership.schoolName} · ${membership.roleLabel}',
              ),
            ),
        ],
      );
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Container(
        width: 210,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 3),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w900)),
          ],
        ),
      );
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
    final scheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.label,
    required this.tone,
    required this.onTone,
  });

  final String label;
  final Color tone;
  final Color onTone;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: tone,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_outline, size: 16, color: onTone),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w800, color: onTone),
            ),
          ],
        ),
      );
}
