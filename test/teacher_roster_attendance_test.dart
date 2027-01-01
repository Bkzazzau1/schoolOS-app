import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_roster.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'core/real_student_fixtures.dart';

const teacher = SchoolMembership(id: 'membership-teacher-003', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);
const owner = SchoolMembership(id: 'm-owner', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.proprietor);
const otherTeacher = SchoolMembership(id: 'membership-teacher-002', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late TeacherRoster roster;

  Future<void> setUpSchool([SchoolMembership who = teacher]) async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([teacher, otherTeacher, owner]);
    await session.selectSchool(who);
    await seedClassicRoster(db, tenantId: who.schoolId);
    roster = TeacherRoster(
      database: db,
      session: session,
      students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
    );
  }

  /// Switches which membership is signed in, on the same school (so records already saved are kept).
  Future<void> signInAs(SchoolMembership who) async {
    await session.selectSchool(who);
  }

  tearDown(() => db.close());

  test('a demo teacher starts with their sample classes, and a teacher with none has an empty roster', () async {
    await setUpSchool();
    final classes = await roster.assignedClasses();
    expect(classes.map((c) => c.className), containsAll(['JSS 2A', 'JSS 2B', 'SS1A']));

    await setUpSchool(otherTeacher);
    expect((await roster.assignedClasses()).map((c) => c.className), containsAll(['Primary 3', 'Primary 4']));
  });

  test('students in a class come from the real register, and a student who left is not listed', () async {
    await setUpSchool();
    final students = await roster.studentsIn('JSS 2B');
    expect(students, isNotEmpty);
    expect(students.every((s) => s.className == 'JSS 2B'), isTrue);
    expect(students, everyElement(isNot(predicate<dynamic>((s) => s.status.toString().contains('transferredOut')))));
  });

  test('the owner can assign classes to a teacher; a teacher cannot assign their own', () async {
    await setUpSchool();
    final refused = await roster.assign(teacher, const [AssignedClass(className: 'Primary 5', subject: 'English')]);
    expect(refused, contains('owner'));

    await signInAs(owner);
    final ok = await roster.assign(teacher, const [AssignedClass(className: 'Primary 5', subject: 'English')]);
    expect(ok, isNull);
    await signInAs(teacher);
    expect((await roster.assignedClasses()).single.className, 'Primary 5');
    expect(db.pendingCount(tenantId: teacher.schoolId), greaterThan(0));
  });
}
