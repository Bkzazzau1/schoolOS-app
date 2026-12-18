import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/domain/administrator_staff_models.dart';
import '../../proprietor/data/owner_staff_profile_repository.dart';
import '../../proprietor/domain/owner_staff_profile_models.dart';
import '../domain/principal_teachers_models.dart';

class PrincipalTeachersSnapshot {
  const PrincipalTeachersSnapshot({
    required this.teachers,
    required this.profiles,
    required this.notes,
    required this.permissions,
  });

  final List<PrincipalTeacher> teachers;
  final List<PrincipalTeacherProfile> profiles;
  final Map<String, PrincipalTeacherNote> notes;
  final PrincipalTeacherPermissions permissions;
}

class PrincipalTeacherActionResult {
  const PrincipalTeacherActionResult({required this.success, required this.message});
  final bool success;
  final String message;
}

const _notEvaluatedNote =
    'No teaching-load, syllabus or assessment evidence has been recorded for this teacher yet.';

String _initialsOf(String name) =>
    name.split(' ').where((part) => part.isNotEmpty && part != 'Mr.' && part != 'Mrs.' && part != 'Mallam' && part != 'Alhaji').take(2).map((part) => part[0]).join().toUpperCase();

/// A real member of staff counts as a teacher for this screen the same way the owner's Staff & HR overview
/// decides it (StaffOverviewPerson.teaches): their role names them as one.
bool _teaches(AdministratorStaffRecord record) => record.role.toLowerCase().contains('teacher');

class _TeachingEvidence {
  const _TeachingEvidence({
    required this.membershipOf,
    required this.assignments,
    required this.assessments,
    required this.studentClasses,
  });

  /// Staff id -> the login (membership) that staff member signs in with.
  final Map<String, String> membershipOf;
  final List<Map<String, Object?>> assignments;
  final List<Map<String, Object?>> assessments;

  /// One entry per active student: the class they are in.
  final List<String> studentClasses;
}

class PrincipalTeachersRepository {
  PrincipalTeachersRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required OwnerStaffProfileRepository staff,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession,
        _staff = staff;

  static const _noteEntity = 'principal_teacher_note';

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final OwnerStaffProfileRepository _staff;

  PrincipalTeacherPermissions permissionsFor(SchoolMembership membership) => PrincipalTeacherPermissions(
        canReviewSecondaryTeachers: membership.role == SchoolRole.principal,
        canSavePrivateNotes: membership.role == SchoolRole.principal,
        canViewConfidentialPayroll: false,
      );

  Future<List<AdministratorStaffRecord>> _secondaryTeachers() async {
    final all = await _staff.people();
    return [for (final s in all) if (s.section == 'Secondary' && _teaches(s)) s];
  }

  /// What the school's own records say about one teacher: the classes and subjects they are
  /// assigned, the students in those classes, and the score sheets they have handed in.
  Future<PrincipalTeacher> _summaryOf(AdministratorStaffRecord s, _TeachingEvidence evidence) async {
    final membershipId = evidence.membershipOf[s.id] ?? '';
    final mine = [for (final a in evidence.assignments) if (a['teacherId'] == membershipId) a];
    final classes = {for (final a in mine) a['className'] as String? ?? ''}..remove('');
    final subjects = {for (final a in mine) a['subject'] as String? ?? ''}..remove('');
    final periods = mine.fold<int>(0, (n, a) => n + ((a['periodsPerWeek'] as num?)?.toInt() ?? 0));
    final students = evidence.studentClasses.where(classes.contains).length;
    final sheets = [for (final a in evidence.assessments) if (a['currentTeacherId'] == membershipId) a];
    const handedIn = {'submitted', 'locked', 'released'};
    final done = sheets.where((a) => handedIn.contains(a['state'])).length;
    final pending = sheets.where((a) => a['state'] == 'submitted' && a['principalReview'] is! Map).length;
    final rate = (await _staff.view(s)).attendanceRate;
    final hasEvidence = mine.isNotEmpty || sheets.isNotEmpty;
    return PrincipalTeacher(
      id: s.id,
      name: s.name,
      initials: _initialsOf(s.name),
      // A job title is not a department; nothing records departments yet.
      department: 'Not recorded yet',
      subjects: subjects.isEmpty ? 'Not recorded yet' : (subjects.toList()..sort()).join(', '),
      classes: classes.length,
      students: students,
      attendance: rate == null ? 0 : rate.round(),
      punctuality: 0,
      lessonPlans: 0,
      syllabus: 0,
      assessments: sheets.isEmpty ? 0 : (done * 100 / sheets.length).round(),
      hasAttendance: rate != null,
      hasPunctuality: false,
      hasLessonPlans: false,
      hasSyllabus: false,
      hasAssessments: sheets.isNotEmpty,
      workload: periods == 0 ? 'Not recorded yet' : '$periods periods/week',
      status: hasEvidence ? (pending > 0 ? 'Work awaiting review' : 'Up to date') : 'Not evaluated',
      pending: pending,
      note: hasEvidence
          ? [
              if (mine.isNotEmpty) 'Teaches ${subjects.length} subject${subjects.length == 1 ? '' : 's'} across ${classes.length} class${classes.length == 1 ? '' : 'es'}.',
              if (sheets.isNotEmpty) '$done of ${sheets.length} score sheet${sheets.length == 1 ? '' : 's'} handed in.',
              if (pending > 0) '$pending awaiting your review.',
            ].join(' ')
          : _notEvaluatedNote,
    );
  }

  Future<_TeachingEvidence> _evidence(SchoolMembership membership) async {
    Future<List<Map<String, Object?>>> payloads(String type) async => [
          for (final r in await _localDatabase.getLocalRecords(tenantId: membership.schoolId, entityType: type))
            Map<String, Object?>.from(r.payload),
        ];
    final files = await _localDatabase.getLocalRecords(tenantId: membership.schoolId, entityType: 'owner_staff_profile');
    return _TeachingEvidence(
      membershipOf: {
        for (final f in files)
          if ((f.payload['linkedMembershipId'] as String? ?? '').isNotEmpty) f.entityId: f.payload['linkedMembershipId'] as String,
      },
      assignments: [
        for (final a in await payloads('principal_teaching_assignment'))
          if (a['endedAt'] == null) a,
      ],
      assessments: await payloads('academic_assessment'),
      studentClasses: [
        for (final r in await payloads('student_registration'))
          if (r['canonicalActive'] != false && (r['status'] as String? ?? 'Active') == 'Active') r['proposedClass'] as String? ?? '',
      ],
    );
  }

  PrincipalTeacherProfile _profileOf(StaffProfileView view) {
    final s = view.person;
    final p = view.profile;
    final rate = view.attendanceRate;
    String orNotRecorded(String value) => value.trim().isEmpty ? 'Not recorded yet' : value.trim();
    return PrincipalTeacherProfile(
      directoryId: s.id,
      staffId: orNotRecorded(p.staffId),
      payrollId: 'Not recorded yet',
      name: s.name,
      section: s.section,
      campus: 'Not recorded yet',
      jobTitle: s.role,
      department: 'Not recorded yet',
      employmentType: orNotRecorded(p.personal.employmentType),
      employmentStatus: 'Not recorded yet',
      hireDate: orNotRecorded(p.personal.employmentDate),
      qualification: p.highestLevel ?? 'Not recorded yet',
      professionalId: 'Not recorded yet',
      phone: orNotRecorded(p.personal.phone),
      email: orNotRecorded(p.personal.email),
      nextOfKin: orNotRecorded(p.personal.nextOfKinName),
      emergencyPhone: orNotRecorded(p.personal.nextOfKinPhone),
      attendance: rate == null ? 0 : rate.round(),
      punctuality: 0,
      weeklyPeriods: 0,
      workload: 'Not recorded yet',
      classResponsibility: 'Not recorded yet',
      subjects: const [],
      assignments: const [],
      leave: const [],
      documents: [
        for (final d in p.documents)
          PrincipalTeacherDocument(name: d.name, status: _documentStatusLabel(d.status), visibility: 'HR + authorized leadership'),
      ],
      timeline: const [],
      supportNote: _notEvaluatedNote,
    );
  }

  Future<PrincipalTeachersSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final secondaryTeachers = await _secondaryTeachers();
    final evidence = await _evidence(membership);
    final teachers = [for (final t in secondaryTeachers) await _summaryOf(t, evidence)]..sort((a, b) => a.id.compareTo(b.id));

    final profiles = <PrincipalTeacherProfile>[];
    for (final record in secondaryTeachers) {
      profiles.add(_profileOf(await _staff.view(record)));
    }
    profiles.sort((a, b) => a.directoryId.compareTo(b.directoryId));

    final noteRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _noteEntity,
    );
    final notes = <String, PrincipalTeacherNote>{
      for (final record in noteRecords)
        PrincipalTeacherNote.fromJson(record.payload).teacherId: PrincipalTeacherNote.fromJson(record.payload),
    };

    return PrincipalTeachersSnapshot(
      teachers: teachers,
      profiles: profiles,
      notes: notes,
      permissions: permissionsFor(membership),
    );
  }

  Future<PrincipalTeacherActionResult> savePrivateNote({
    required String teacherId,
    required String text,
  }) async {
    final membership = _schoolSession.requireActiveMembership();
    if (!permissionsFor(membership).canSavePrivateNotes) {
      return const PrincipalTeacherActionResult(
        success: false,
        message: 'This membership cannot save private Principal notes.',
      );
    }
    final normalized = text.trim();
    final note = PrincipalTeacherNote(teacherId: teacherId, text: normalized);
    final existing = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _noteEntity,
    );
    final alreadyExists = existing.any((record) => record.entityId == teacherId);

    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _noteEntity,
      entityId: teacherId,
      payload: note.toJson(),
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _noteEntity,
      entityId: teacherId,
      operation: alreadyExists ? SyncOperation.update : SyncOperation.create,
      payload: note.toJson(),
    );

    return PrincipalTeacherActionResult(
      success: true,
      message: normalized.isEmpty
          ? 'Private Principal note cleared offline and queued for sync.'
          : 'Private Principal note saved offline and queued for sync.',
    );
  }
}

String _documentStatusLabel(StaffDocumentStatus status) => switch (status) {
      StaffDocumentStatus.requested => 'Requested',
      StaffDocumentStatus.received => 'Received',
      StaffDocumentStatus.verified => 'Verified',
    };
