import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_desk.dart' show schoolDay;
import 'package:schoolos_app/features/administrator/data/administrator_attendance_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/finance_office/data/finance_ledger_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_attendance_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_children_repository.dart';
import 'package:schoolos_app/features/proprietor/data/concession_repository.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'core/real_student_fixtures.dart';

const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);
const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);

void main() {
  LocalDatabase? db;
  late SchoolSessionController session;
  late ParentAttendanceRepository attendance;

  Future<void> setUpFamily([SchoolMembership who = parent]) async {
    final database = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await database.initialize();
    db = database;
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([parent, teacher]);
    await session.selectSchool(parent);
    for (final s in const [
      (id: 'STU-001', name: 'Maryam Abdullahi', className: 'JSS 2A', guardian: 'Alhaji Abdullahi Musa'),
      (id: 'PRI-003', name: 'Hafsa Abdullahi', className: 'Primary 3', guardian: 'Alhaji Abdullahi Sani'),
    ]) {
      await seedRealStudent(database, tenantId: parent.schoolId, id: s.id, name: s.name, className: s.className, guardian: s.guardian);
    }
    final students = AdministratorStudentsRepository(localDatabase: database, schoolSession: session);
    final children = ParentChildrenRepository(
      localDatabase: database,
      schoolSession: session,
      students: students,
      attendance: AdministratorAttendanceRepository(localDatabase: database, schoolSession: session),
      ledger: FinanceLedgerRepository(
        database: database,
        session: session,
        students: students,
        concessions: ConcessionRepository(localDatabase: database, schoolSession: session),
      ),
    );
    await children.replaceLinkedChildren(childIds: const ['STU-001', 'PRI-003']);
    await session.selectSchool(who);
    attendance = ParentAttendanceRepository(
      localDatabase: database,
      schoolSession: session,
      children: children,
      students: students,
      attendance: AdministratorAttendanceRepository(localDatabase: database, schoolSession: session),
    );
  }

  tearDown(() => db?.close());

  test('child summaries are the real linked children, real class, honest single-day window', () async {
    await setUpFamily();
    final snapshot = await attendance.load();
    expect(snapshot.children.map((c) => c.childId).toList(), ['STU-001', 'PRI-003']);
    for (final child in snapshot.children) {
      // The real source only keeps today's record: presentDays/totalSchoolDays describe a
      // single day, never a fabricated running total.
      expect(child.totalSchoolDays, 1);
      expect(child.presentDays, anyOf(0, 1));
      expect(child.attendancePercent, child.presentDays == 1 ? 100 : 0);
      expect(child.checkedInToday, child.presentDays == 1);
    }
  });

  test('today\'s event list only contains real linked children, consistent with the summaries', () async {
    await setUpFamily();
    final snapshot = await attendance.load();
    final linkedIds = snapshot.children.map((c) => c.childId).toSet();
    for (final event in snapshot.events) {
      expect(linkedIds, contains(event.childId));
      expect(event.dateLabel, 'Today');
    }
    // Every checked-in child has a matching event; every event corresponds to a checked-in child.
    final checkedInIds = snapshot.children.where((c) => c.checkedInToday).map((c) => c.childId).toSet();
    expect(snapshot.events.map((e) => e.childId).toSet(), checkedInIds);
  });

  test('a real parent phone, with no school register, shows today\'s check-ins the server sent', () async {
    // Exactly what the server sends a Parent: the private family link and
    // their own children's gate events - no student register at all.
    final database = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await database.initialize();
    db = database;
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([parent]);
    await session.selectSchool(parent);
    await database.upsertLocalRecord(
      tenantId: parent.schoolId,
      entityType: 'parent_family_link',
      entityId: parent.id,
      payload: {
        'parentMembershipId': parent.id,
        'childIds': ['PRA-STU-001', 'PRA-STU-002'],
        'children': [
          {'studentId': 'PRA-STU-001', 'name': 'Ada Reviewer', 'className': 'Primary 1', 'academicSection': 'Primary'},
          {'studentId': 'PRA-STU-002', 'name': 'Tobi Reviewer', 'className': 'Primary 3', 'academicSection': 'Primary'},
        ],
      },
    );
    final today = schoolDay(DateTime.now());
    for (final e in [
      (id: 'gate-1', time: '07:38', student: 'Ada Reviewer', className: 'Primary 1', status: 'Checked in'),
      (id: 'gate-2', time: '08:14', student: 'Tobi Reviewer', className: 'Primary 3', status: 'Late'),
    ]) {
      await database.upsertLocalRecord(
        tenantId: parent.schoolId,
        entityType: AdministratorAttendanceRepository.eventEntityType,
        entityId: e.id,
        payload: {
          'time': e.time, 'student': e.student, 'className': e.className, 'device': 'Main Gate',
          'method': 'Manual check-in', 'status': e.status, 'parentState': '', 'date': today, 'entityKey': e.id,
        },
      );
    }
    final students = AdministratorStudentsRepository(localDatabase: database, schoolSession: session);
    final gate = AdministratorAttendanceRepository(localDatabase: database, schoolSession: session);
    attendance = ParentAttendanceRepository(
      localDatabase: database,
      schoolSession: session,
      children: ParentChildrenRepository(
        localDatabase: database,
        schoolSession: session,
        students: students,
        attendance: gate,
        ledger: FinanceLedgerRepository(
          database: database,
          session: session,
          students: students,
          concessions: ConcessionRepository(localDatabase: database, schoolSession: session),
        ),
      ),
      students: students,
      attendance: gate,
    );
    LocalDatabase.blockDemoSeeds = true;
    addTearDown(() => LocalDatabase.blockDemoSeeds = false);

    final snapshot = await attendance.load();

    expect(snapshot.children.map((c) => c.name), ['Ada Reviewer', 'Tobi Reviewer']);
    expect(snapshot.children.every((c) => c.checkedInToday), isTrue);
    expect(snapshot.children.first.latestCheckInLabel, 'Today · 07:38');
    expect(snapshot.children.last.lateArrivals, 1);
    expect(snapshot.events.map((e) => e.checkIn), ['07:38', '08:14']);
  });

  test('with no day marked in the class register there are no attendance messages', () async {
    await setUpFamily();
    final snapshot = await attendance.load();
    expect(snapshot.notifications, isEmpty);
  });

  test('only a Parent membership can load family attendance', () async {
    await setUpFamily(teacher);
    expect(attendance.load(), throwsStateError);
  });
}
