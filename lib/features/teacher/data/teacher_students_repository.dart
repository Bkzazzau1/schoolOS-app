import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/teacher_students_models.dart';
import 'teacher_roster.dart';

class TeacherStudentsSnapshot {
  const TeacherStudentsSnapshot({
    required this.students,
    required this.profiles,
    required this.notes,
    required this.permissions,
  });

  final List<TeacherStudentSummary> students;
  final Map<String, TeacherStudentProfile> profiles;
  final Map<String, TeacherStudentNote> notes;
  final TeacherStudentsPermissions permissions;
}

class TeacherStudentNoteResult {
  const TeacherStudentNoteResult({
    required this.success,
    required this.message,
    this.note,
  });

  final bool success;
  final String message;
  final TeacherStudentNote? note;
}

/// "Students": the real students in the teacher's real assigned classes, from the administrator's register.
///
/// A student's average is the mean of the scores this teacher's own assessments hold for them, and their attendance
/// is the share of this teacher's submitted lesson registers that marked them present or late. A student with no
/// score or no submitted register yet is shown as such, never as 0%. Trend still needs a history this module does
/// not keep, so no student is given a risk label from nothing.
class TeacherStudentsRepository {
  TeacherStudentsRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required TeacherRoster roster,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession,
        _roster = roster;

  static const _noteType = 'teacher_student_note';
  static const _noteEventType = 'teacher_student_note_event';

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final TeacherRoster _roster;

  TeacherStudentsPermissions permissionsFor(SchoolMembership membership) {
    final teacher = membership.role == SchoolRole.teacher;
    return TeacherStudentsPermissions(
      canViewAssignedStudents: teacher,
      canSaveProfessionalNote: teacher,
      canUseSchoolContactChannel: teacher,
      canViewFinance: false,
      canViewMedical: false,
      canViewLeadershipOnlyRecords: false,
      canChangeStudentStatus: false,
    );
  }

  static const _assessmentType = 'academic_assessment';
  static const _registerType = 'teacher_lesson_attendance_register';

  /// Each student's mean score, as a percentage, across the assessments held on this device.
  Future<Map<String, int>> _averages(SchoolMembership membership) async {
    final records = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _assessmentType,
    );
    final percents = <String, List<double>>{};
    for (final record in records) {
      final maximum = (record.payload['maximumScore'] as num?)?.toDouble() ?? 0;
      for (final raw in (record.payload['entries'] as List? ?? const [])) {
        if (raw is! Map) continue;
        final studentId = raw['studentId'] as String? ?? '';
        final score = (raw['score'] as num?)?.toDouble();
        var percent = (raw['percent'] as num?)?.toDouble();
        if (percent == null && score != null && maximum > 0) percent = score * 100 / maximum;
        if (studentId.isEmpty || percent == null) continue;
        percents.putIfAbsent(studentId, () => []).add(percent);
      }
    }
    return {
      for (final entry in percents.entries)
        entry.key: (entry.value.reduce((a, b) => a + b) / entry.value.length).round(),
    };
  }

  /// Each student's share of submitted lesson registers in which they were present or late.
  Future<Map<String, int>> _attendanceRates(SchoolMembership membership) async {
    final records = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _registerType,
    );
    final attended = <String, int>{};
    final marked = <String, int>{};
    for (final record in records) {
      final state = record.payload['state'] as String? ?? record.payload['submissionState'] as String? ?? 'draft';
      if (state == 'draft') continue;
      for (final raw in (record.payload['entries'] as List? ?? const [])) {
        if (raw is! Map) continue;
        final studentId = raw['studentId'] as String? ?? '';
        final status = raw['status'] as String? ?? 'unmarked';
        if (studentId.isEmpty || status == 'unmarked') continue;
        marked[studentId] = (marked[studentId] ?? 0) + 1;
        if (status == 'present' || status == 'late') attended[studentId] = (attended[studentId] ?? 0) + 1;
      }
    }
    return {
      for (final entry in marked.entries) entry.key: ((attended[entry.key] ?? 0) * 100 / entry.value).round(),
    };
  }

  Future<List<TeacherStudentSummary>> _roll(SchoolMembership membership) async {
    final classes = await _roster.assignedClasses(membership);
    final averages = await _averages(membership);
    final attendance = await _attendanceRates(membership);
    final seen = <String>{};
    final result = <TeacherStudentSummary>[];
    for (final c in classes) {
      for (final s in await _roster.studentsIn(c.className)) {
        if (!seen.add(s.id)) continue;
        result.add(TeacherStudentSummary(
          id: s.id,
          name: s.name,
          className: s.className,
          average: averages[s.id] ?? 0,
          attendance: attendance[s.id] ?? 0,
          hasAverage: averages.containsKey(s.id),
          hasAttendance: attendance.containsKey(s.id),
          trend: 0,
          risk: TeacherStudentRisk.stable,
          intervention: '',
          attention: averages.containsKey(s.id) || attendance.containsKey(s.id)
              ? ''
              : 'No assessment or attendance history has been recorded for this student yet.',
        ));
      }
    }
    result.sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  Future<TeacherStudentsSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final students = await _roll(membership);

    final noteRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _noteType,
    );
    final notes = <String, TeacherStudentNote>{
      for (final record in noteRecords)
        record.entityId: TeacherStudentNote.fromJson(record.payload),
    };

    final profiles = <String, TeacherStudentProfile>{
      for (final s in students)
        s.id: TeacherStudentProfile(
          id: s.id,
          admissionNo: '',
          name: s.name,
          className: s.className,
          status: 'Active',
          average: s.average,
          attendance: s.attendance,
          hasAverage: s.hasAverage,
          hasAttendance: s.hasAttendance,
          trend: 0,
          classTeacher: membership.role == SchoolRole.teacher ? 'You' : '',
          attention: s.attention,
          subjects: const [],
          attendanceSummary: const [],
          timeline: const [],
        ),
    };

    return TeacherStudentsSnapshot(
      students: students,
      profiles: profiles,
      notes: notes,
      permissions: permissionsFor(membership),
    );
  }

  Future<TeacherStudentNoteResult> saveNote({
    required String studentId,
    required String text,
  }) async {
    final membership = _schoolSession.requireActiveMembership();
    final permissions = permissionsFor(membership);
    if (!permissions.canSaveProfessionalNote) {
      return const TeacherStudentNoteResult(
        success: false,
        message: 'This membership cannot save Teacher student notes.',
      );
    }

    final assigned = (await _roll(membership)).any((student) => student.id == studentId);
    if (!assigned) {
      return const TeacherStudentNoteResult(
        success: false,
        message: 'This student is not in the teacher-assigned roster.',
      );
    }
    final cleanText = text.trim();
    if (cleanText.isEmpty) {
      return const TeacherStudentNoteResult(
        success: false,
        message: 'Add a professional teaching or intervention note before saving.',
      );
    }

    final existingRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _noteType,
    );
    TeacherStudentNote? existing;
    for (final record in existingRecords) {
      if (record.entityId == studentId) {
        existing = TeacherStudentNote.fromJson(record.payload);
        break;
      }
    }

    final now = DateTime.now().toUtc().toIso8601String();
    final note = TeacherStudentNote(
      studentId: studentId,
      text: cleanText,
      version: (existing?.version ?? 0) + 1,
      updatedAt: now,
    );
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _noteType,
      entityId: studentId,
      payload: note.toJson(),
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _noteType,
      entityId: studentId,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: note.toJson(),
    );

    final eventId = '$studentId-${DateTime.now().microsecondsSinceEpoch}';
    final event = <String, Object?>{
      'id': eventId,
      'studentId': studentId,
      'actorMembershipId': membership.id,
      'action': 'savedProfessionalNote',
      'version': note.version,
      'occurredAt': now,
    };
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _noteEventType,
      entityId: eventId,
      payload: event,
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _noteEventType,
      entityId: eventId,
      operation: SyncOperation.create,
      payload: event,
    );

    return TeacherStudentNoteResult(
      success: true,
      message: 'Teacher note saved locally and queued for synchronization. Student status, marks and guardian delivery are unchanged.',
      note: note,
    );
  }
}
