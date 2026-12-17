import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_roster.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

// A real school's server sends a Teacher no student register at all - only the
// private teacher_class_roster record. These tests give the device exactly that.
const teacher = SchoolMembership(
  id: 'membership-real-teacher',
  schoolId: 'school-real',
  schoolName: 'Roster School',
  role: SchoolRole.teacher,
);
const colleague = SchoolMembership(
  id: 'membership-colleague',
  schoolId: 'school-real',
  schoolName: 'Roster School',
  role: SchoolRole.teacher,
);

Map<String, Object?> pupil(String id, String name, String className) => {
      'id': id,
      'name': name,
      'className': className,
      'admissionNumber': 'ADM-$id',
      'gender': '',
      'primaryGuardian': 'Guardian of $name',
      'status': 'Active',
    };

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late TeacherRoster roster;

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([teacher, colleague]);
    await session.selectSchool(teacher);
    roster = TeacherRoster(
      database: db,
      session: session,
      students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
    );
    await db.upsertLocalRecord(
      tenantId: teacher.schoolId,
      entityType: TeacherRoster.rosterType,
      entityId: teacher.id,
      payload: {
        'teacherMembershipId': teacher.id,
        'classes': [
          {
            'classId': 'class-p1',
            'className': 'Primary 1',
            'students': [
              pupil('STU-2', 'Bola Pupil', 'Primary 1'),
              pupil('STU-1', 'Ada Pupil', 'Primary 1'),
            ],
          },
          {
            'classId': 'class-p2',
            'className': 'Primary 2',
            'students': [pupil('STU-3', 'Chidi Pupil', 'Primary 2')],
          },
        ],
      },
    );
  });

  tearDown(() => db.close());

  test('a teacher sees the pupils of their class from the private roster, by name', () async {
    final pupils = await roster.studentsIn('Primary 1');
    expect(pupils.map((s) => s.name), ['Ada Pupil', 'Bola Pupil']);
    expect(pupils.first.id, 'STU-1');
    expect(pupils.first.primaryGuardian, 'Guardian of Ada Pupil');
  });

  test('each class lists only its own pupils, and the class name is matched loosely', () async {
    expect((await roster.studentsIn(' primary 2 ')).map((s) => s.id), ['STU-3']);
    expect(await roster.studentsIn('Primary 3'), isEmpty);
  });

  test('another teacher on the same device does not read this roster', () async {
    await session.selectSchool(colleague);
    expect(await roster.studentsIn('Primary 1'), isEmpty);
  });

  test('the teacher is known by the name and session the school server sent', () async {
    expect(await roster.teacherName(), '');
    await db.upsertLocalRecord(
      tenantId: teacher.schoolId,
      entityType: TeacherRoster.assignmentType,
      entityId: teacher.id,
      payload: {
        'teacherMembershipId': teacher.id,
        'teacherName': ' Amina Bello ',
        'classes': [
          {'className': 'Primary 1', 'subject': 'Mathematics', 'sessionId': 'session-uuid', 'sessionName': '2026/2027 Session'},
        ],
      },
    );
    expect(await roster.teacherName(), 'Amina Bello');
    expect((await roster.assignedClasses()).single.sessionName, '2026/2027 Session');
    // A colleague's record is never read as this teacher's.
    expect(await roster.teacherName(colleague), '');
  });
}
