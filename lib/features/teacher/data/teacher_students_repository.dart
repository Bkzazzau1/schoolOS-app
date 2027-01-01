import '../../../core/learning/student_evidence.dart';
import '../../../core/database/local_database.dart';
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

  /// A teacher's notes about a pupil are private and stay on this phone (an underscore type is never
  /// synced): the school server has never taken them, and private notes about children are safer off it.
  static const _noteType = '_teacher_student_note';
  static const _noteEventType = '_teacher_student_note_event';

  /// Where notes were kept before (they never reached the school); still read, so none are lost.
  static const _legacyNoteType = 'teacher_student_note';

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

  Future<List<TeacherStudentSummary>> _roll(SchoolMembership membership) async {
    final classes = await _roster.assignedClasses(membership);
    final averages = await studentAverages(_localDatabase, membership.schoolId);
    final attendance = await studentAttendanceRates(_localDatabase, membership.schoolId);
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

    final notes = <String, TeacherStudentNote>{
      for (final type in const [_legacyNoteType, _noteType])
        for (final record in await _localDatabase.getLocalRecords(tenantId: membership.schoolId, entityType: type))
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

    final existingRecords = [
      for (final type in const [_legacyNoteType, _noteType])
        ...await _localDatabase.getLocalRecords(tenantId: membership.schoolId, entityType: type),
    ];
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
      isDirty: false,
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
      isDirty: false,
    );

    return TeacherStudentNoteResult(
      success: true,
      message: 'Note saved on this phone. Only you can see it; student status, marks and guardian messages are unchanged.',
      note: note,
    );
  }
}
