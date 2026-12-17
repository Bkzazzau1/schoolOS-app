import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../administrator/domain/administrator_students_models.dart';

class AssignedCurriculumTopic {
  const AssignedCurriculumTopic({
    required this.id,
    required this.sequence,
    required this.title,
    required this.description,
  });

  final String id;
  final int sequence;
  final String title;
  final String description;

  factory AssignedCurriculumTopic.fromJson(Map<String, Object?> json) =>
      AssignedCurriculumTopic(
        id: json['id'] as String? ?? '',
        sequence: json['sequence'] as int? ?? 1,
        title: json['title'] as String? ?? '',
        description: json['description'] as String? ?? '',
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'sequence': sequence,
        'title': title,
        'description': description,
      };
}

/// A class-subject responsibility assigned to this Teacher membership.
class AssignedClass {
  const AssignedClass({
    required this.className,
    required this.subject,
    this.room = '',
    this.time = '',
    this.sessionId = '',
    this.sessionName = '',
    this.classId = '',
    this.subjectId = '',
    this.subjectCode = '',
    this.classSubjectId = '',
    this.teachingAssignmentId = '',
    this.periodsPerWeek = 0,
    this.currentTermId = '',
    this.currentTerm = '',
    this.topics = const [],
  });

  final String className;
  final String subject;
  final String room;
  final String time;
  final String sessionId;

  /// The session's own name ("2026/2027 Session"), sent with the assignment because a
  /// teacher is not sent the school's session records to look it up in.
  final String sessionName;
  final String classId;
  final String subjectId;

  /// The real subject's own school-wide code (`apps/academics/models.py: Subject.code`) -
  /// what a real department channel is really keyed by (`apps/schoollife/messaging/
  /// teacher_channels.py`), since it is a plain, school-scoped identifier a device can never
  /// misread as a different subject the way a free-text name could.
  final String subjectCode;
  final String classSubjectId;
  final String teachingAssignmentId;
  final int periodsPerWeek;
  final String currentTermId;
  final String currentTerm;
  final List<AssignedCurriculumTopic> topics;

  Map<String, Object?> toJson() => {
        'className': className,
        'subject': subject,
        'room': room,
        'time': time,
        'sessionId': sessionId,
        'sessionName': sessionName,
        'classId': classId,
        'subjectId': subjectId,
        'subjectCode': subjectCode,
        'classSubjectId': classSubjectId,
        'teachingAssignmentId': teachingAssignmentId,
        'periodsPerWeek': periodsPerWeek,
        'currentTermId': currentTermId,
        'currentTerm': currentTerm,
        'topics': [for (final item in topics) item.toJson()],
      };

  factory AssignedClass.fromJson(Map<String, Object?> json) => AssignedClass(
        className: json['className'] as String? ?? '',
        subject: json['subject'] as String? ?? '',
        room: json['room'] as String? ?? '',
        time: json['time'] as String? ?? '',
        sessionId: json['sessionId'] as String? ?? '',
        sessionName: json['sessionName'] as String? ?? '',
        classId: json['classId'] as String? ?? '',
        subjectId: json['subjectId'] as String? ?? '',
        subjectCode: json['subjectCode'] as String? ?? '',
        classSubjectId: json['classSubjectId'] as String? ?? '',
        teachingAssignmentId: json['teachingAssignmentId'] as String? ?? '',
        periodsPerWeek: json['periodsPerWeek'] as int? ?? 0,
        currentTermId: json['currentTermId'] as String? ?? '',
        currentTerm: json['currentTerm'] as String? ?? '',
        topics: [
          for (final item in (json['topics'] as List? ?? const []))
            if (item is Map)
              AssignedCurriculumTopic.fromJson(
                Map<String, Object?>.from(item),
              ),
        ],
      );
}

/// Which classes each standalone demo teacher teaches. Server-backed schools
/// receive a private server-generated teacher_class_assignment record instead.
const _demoAssignments = <String, List<AssignedClass>>{
  'membership-teacher-002': [
    AssignedClass(
      className: 'Primary 3',
      subject: 'Class teacher',
      subjectCode: 'FORM',
      room: 'P3',
      time: '8:00',
    ),
    AssignedClass(
      className: 'Primary 4',
      subject: 'English',
      subjectCode: 'ENG',
      room: 'P4',
      time: '9:20',
    ),
  ],
  'membership-teacher-003': [
    AssignedClass(
      className: 'JSS 2A',
      subject: 'Mathematics',
      subjectCode: 'MATH',
      room: 'B12',
      time: '8:00',
    ),
    AssignedClass(
      className: 'JSS 2B',
      subject: 'Mathematics',
      subjectCode: 'MATH',
      room: 'B14',
      time: '9:20',
    ),
  ],
};

class TeacherRoster {
  TeacherRoster({
    required this.database,
    required this.session,
    required this.students,
  });

  final LocalDatabase database;
  final SchoolSessionController session;
  final AdministratorStudentsRepository students;

  static const assignmentType = 'teacher_class_assignment';

  /// Server-generated and private to this Teacher: the pupils of their classes.
  static const rosterType = 'teacher_class_roster';

  /// This teacher's own name as the school holds it, or '' when the school server has
  /// not sent it. The staff directory that otherwise holds it belongs to the office.
  Future<String> teacherName([SchoolMembership? who]) async {
    final membership = who ?? session.requireActiveMembership();
    final record = await database.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: assignmentType,
      entityId: membership.id,
    );
    return (record?.payload['teacherName'] as String? ?? '').trim();
  }

  Future<List<AssignedClass>> assignedClasses([SchoolMembership? who]) async {
    final membership = who ?? session.requireActiveMembership();
    var record = await database.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: assignmentType,
      entityId: membership.id,
    );
    if (record == null && !LocalDatabase.blockDemoSeeds) {
      final demo = _demoAssignments[membership.id];
      if (demo != null) {
        await database.upsertLocalRecord(
          tenantId: membership.schoolId,
          entityType: assignmentType,
          entityId: membership.id,
          payload: {
            'teacherMembershipId': membership.id,
            'classes': [for (final item in demo) item.toJson()],
          },
        );
        record = await database.getLocalRecord(
          tenantId: membership.schoolId,
          entityType: assignmentType,
          entityId: membership.id,
        );
      }
    }
    return [
      for (final item in (record?.payload['classes'] as List? ?? const []))
        if (item is Map)
          AssignedClass.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  /// Class assignment is now server-authoritative. Principals use Teaching
  /// Assignments, which validates the curriculum and Teacher membership before
  /// the private teacher link is published.
  Future<String?> assign(
    SchoolMembership teacher,
    List<AssignedClass> classes,
  ) async =>
      'Teacher class assignments are server-controlled. Use the Principal Teaching Assignments workspace.';

  /// The pupils of [className] this Teacher may see.
  ///
  /// A real school's server never sends a Teacher the school-wide student
  /// register; it sends a private [rosterType] record holding only the pupils of
  /// the classes this Teacher answers for. The register is still read first so a
  /// standalone demo school, and anyone who also holds it, keeps working.
  Future<List<AdministratorStudentRecord>> studentsIn(String className) async {
    final wanted = className.trim().toLowerCase();
    final byId = <String, AdministratorStudentRecord>{};
    for (final student in await _rosterPupils()) {
      byId[student.id] = student;
    }
    // The register carries lifecycle changes made on this device, so it wins.
    for (final student in (await students.load()).students) {
      byId[student.id] = student;
    }
    return [
      for (final student in byId.values)
        if (student.status == AdministratorStudentStatus.active &&
            student.className.trim().toLowerCase() == wanted)
          student,
    ]..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<List<AdministratorStudentRecord>> _rosterPupils() async {
    final membership = session.requireActiveMembership();
    final record = await database.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: rosterType,
      entityId: membership.id,
    );
    return [
      for (final item in (record?.payload['classes'] as List? ?? const []))
        if (item is Map)
          for (final pupil in (item['students'] as List? ?? const []))
            if (pupil is Map && (pupil['id'] as String? ?? '').isNotEmpty)
              AdministratorStudentRecord.fromJson(
                Map<String, Object?>.from(pupil),
              ),
    ];
  }
}
