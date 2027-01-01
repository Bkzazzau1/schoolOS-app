import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/class_register_models.dart';
import '../domain/teacher_classes_models.dart';
import 'teacher_roster.dart';

/// "My Classes" is built only from the classes published to the current
/// Teacher membership by the server-owned teacher_class_assignment record.
/// Student counts are read from the current school register; curriculum
/// identity, periods and term topics come from the canonical assignment link.
class TeacherClassesRepository {
  TeacherClassesRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required TeacherRoster roster,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession,
        _roster = roster;

  /// The class teacher's register (the school's one attendance); only a class's own class teacher has it.
  static const _registerType = 'class_day_register';
  static const _academicSessionType = 'academic_session';

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final TeacherRoster _roster;

  TeacherClassPermissions permissionsFor(SchoolMembership membership) =>
      TeacherClassPermissions(
        canViewAssignedClasses: membership.role == SchoolRole.teacher,
        canOpenAuthorizedRoster: membership.role == SchoolRole.teacher,
        canChangeClassMembership: false,
        canChangeAcademicMarksFromClassesPage: false,
        canAccessFinance: false,
        canAccessSafeguardingDetails: false,
      );

  /// For each class whose register this teacher calls: the share of pupils marked present or late over the
  /// last 14 days' morning and afternoon registers (excused left out), as a whole percent.
  Future<Map<String, int>> _recentPresent(String schoolId) async {
    final now = DateTime.now();
    final since = isoDay(DateTime(now.year, now.month, now.day - 13));
    final tally = <String, (int, int)>{};
    for (final record in await _localDatabase.getLocalRecords(tenantId: schoolId, entityType: _registerType)) {
      final payload = record.payload;
      final date = payload['date'] as String? ?? '';
      final counts = payload['counts'];
      if (date.compareTo(since) < 0 || payload['session'] == RegisterTime.evening.wire || counts is! Map) continue;
      int n(String key) => (counts[key] as num?)?.toInt() ?? 0;
      final name = payload['className'] as String? ?? '';
      final (came, counted) = tally[name] ?? (0, 0);
      tally[name] = (came + n('present') + n('late'), counted + n('present') + n('late') + n('absent'));
    }
    return {
      for (final entry in tally.entries)
        if (entry.value.$2 > 0) entry.key: (entry.value.$1 * 100 / entry.value.$2).round(),
    };
  }

  Future<TeacherClassesSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final classes = await _roster.assignedClasses(membership);

    final presentByClass = await _recentPresent(membership.schoolId);
    final assignments = <TeacherClassAssignment>[];
    for (final assigned in classes) {
      final students = await _roster.studentsIn(assigned.className);
      final legacyLessonId =
          '${assigned.className}|${assigned.subject}'.replaceAll(' ', '-');
      final assignmentViewId = assigned.classSubjectId.isNotEmpty
          ? assigned.classSubjectId
          : legacyLessonId;

      final attendance = presentByClass[assigned.className] ?? 0;

      var sessionName = '';
      if (assigned.sessionId.isNotEmpty) {
        final sessionRecord = await _localDatabase.getLocalRecord(
          tenantId: membership.schoolId,
          entityType: _academicSessionType,
          entityId: assigned.sessionId,
        );
        sessionName = sessionRecord?.payload['name'] as String? ?? '';
      }
      if (sessionName.isEmpty) sessionName = assigned.sessionName;

      final curriculumTopics = [
        for (final topic in assigned.topics)
          TeacherClassCurriculumTopic(
            id: topic.id,
            sequence: topic.sequence,
            title: topic.title,
            description: topic.description,
          ),
      ];

      assignments.add(
        TeacherClassAssignment(
          id: assignmentViewId,
          name: assigned.className,
          subject: assigned.subject,
          students: students.length,
          room: assigned.room,
          progress: 0,
          attendance: attendance,
          classAverage: 0,
          nextLesson: assigned.time,
          topic: curriculumTopics.isEmpty ? '' : curriculumTopics.first.title,
          pendingMarking: 0,
          sessionId: assigned.sessionId,
          sessionName: sessionName,
          classId: assigned.classId,
          subjectId: assigned.subjectId,
          classSubjectId: assigned.classSubjectId,
          teachingAssignmentId: assigned.teachingAssignmentId,
          periodsPerWeek: assigned.periodsPerWeek,
          currentTermId: assigned.currentTermId,
          currentTerm: assigned.currentTerm,
          curriculumTopics: curriculumTopics,
        ),
      );
    }

    return TeacherClassesSnapshot(
      assignments: assignments,
      permissions: permissionsFor(membership),
    );
  }
}
