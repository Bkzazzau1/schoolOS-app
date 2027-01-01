import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/finance_office/data/finance_ledger_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_attendance_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_children_repository.dart';
import 'package:schoolos_app/features/parent/data/student_attendance_days.dart';
import 'package:schoolos_app/features/proprietor/data/concession_repository.dart';
import 'package:schoolos_app/features/teacher/data/class_register_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_roster.dart';
import 'package:schoolos_app/features/teacher/domain/class_register_models.dart';
import 'package:schoolos_app/features/teacher/presentation/class_register_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);
const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);

/// Tuesday 15 December 2026, mid-morning.
final now = DateTime(2026, 12, 15, 9, 30);

void main() {
  LocalDatabase? db;
  late SchoolSessionController session;

  Future<LocalDatabase> open(List<SchoolMembership> memberships, SchoolMembership who) async {
    final database = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await database.initialize();
    db = database;
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships(memberships);
    await session.selectSchool(who);
    LocalDatabase.blockDemoSeeds = true;
    addTearDown(() => LocalDatabase.blockDemoSeeds = false);
    return database;
  }

  tearDown(() => db?.close());

  group('a parent sees the class register', () {
    Future<void> day(LocalDatabase database, String studentId, String date, String status, {String name = 'Ada Reviewer'}) =>
        database.upsertLocalRecord(
          tenantId: parent.schoolId,
          entityType: StudentAttendanceDay.entityType,
          entityId: '$studentId|$date',
          serverVersion: 1,
          payload: {
            'id': '$studentId|$date',
            'studentId': studentId,
            'studentName': name,
            'classId': 'class-1',
            'className': 'Primary 1',
            'date': date,
            'status': status,
            'source': 'register',
            'markedBy': 'Grace Okafor',
            'markedAt': '${date}T07:55:00+01:00',
          },
        );

    Future<(ParentChildrenRepository, ParentAttendanceRepository)> family() async {
      final database = await open([parent], parent);
      await database.upsertLocalRecord(
        tenantId: parent.schoolId,
        entityType: 'parent_family_link',
        entityId: parent.id,
        serverVersion: 1,
        payload: {
          'parentMembershipId': parent.id,
          'childIds': ['PRA-STU-001', 'PRA-STU-002'],
          'children': [
            {'studentId': 'PRA-STU-001', 'name': 'Ada Reviewer', 'className': 'Primary 1', 'academicSection': 'Primary'},
            {'studentId': 'PRA-STU-002', 'name': 'Tobi Reviewer', 'className': 'Primary 3', 'academicSection': 'Primary'},
          ],
        },
      );
      final students = AdministratorStudentsRepository(localDatabase: database, schoolSession: session);
      final gate = AdministratorAttendanceRepository(localDatabase: database, schoolSession: session);
      final children = ParentChildrenRepository(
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
        now: () => now,
      );
      return (
        children,
        ParentAttendanceRepository(
          localDatabase: database,
          schoolSession: session,
          children: children,
          students: students,
          attendance: gate,
        ),
      );
    }

    test('an absence today shows on the child, with the year\'s percentage and history', () async {
      final (children, attendance) = await family();
      final database = db!;
      await day(database, 'PRA-STU-001', '2026-12-15', 'absent');
      await day(database, 'PRA-STU-001', '2026-12-14', 'late');
      await day(database, 'PRA-STU-001', '2026-12-11', 'present');
      await day(database, 'PRA-STU-001', '2026-12-10', 'excused');
      // Last school year: not part of this year's figures.
      await day(database, 'PRA-STU-001', '2026-07-20', 'absent');

      final ada = (await children.load()).children.firstWhere((child) => child.id == 'PRA-STU-001');
      expect(ada.attendanceLabel, 'Absent today');
      expect(ada.absentToday, isTrue);
      expect(ada.presentToday, isFalse);
      // Present or late on 2 of 3 counted days; the excused day is not held against her.
      expect(ada.attendancePercent, 67);

      final snapshot = await attendance.load();
      final summary = snapshot.children.firstWhere((child) => child.childId == 'PRA-STU-001');
      expect(summary.hasMarkedDays, isTrue);
      expect(summary.percentLabel, '67%');
      expect(summary.presentDaysLabel, '2 / 3');
      expect(summary.absentDays, 1);
      expect(summary.lateArrivals, 1);
      expect(summary.absentToday, isTrue);
      expect(summary.latestCheckInLabel, 'Today · Absent');
      expect(summary.captureDevice, 'Class register · Grace Okafor');
      expect(snapshot.absentTodayCount, 1);

      expect(snapshot.events.map((event) => '${event.dateLabel} ${event.status}'), [
        'Today Absent',
        'Yesterday Late',
        'Fri 11 Dec Present',
        'Thu 10 Dec Excused',
      ]);
      expect(snapshot.notifications.map((notice) => notice.title), ['Ada is absent today', 'Ada came late yesterday']);
      expect(snapshot.notifications.first.detail, contains('by Grace Okafor'));
    });

    test('a child nobody has marked is not called absent, and shows no made-up percentage', () async {
      final (children, attendance) = await family();
      await day(db!, 'PRA-STU-001', '2026-12-15', 'present');

      final tobi = (await children.load()).children.firstWhere((child) => child.id == 'PRA-STU-002');
      expect(tobi.attendanceLabel, 'Not recorded yet');
      expect(tobi.absentToday, isFalse);
      expect(tobi.attendancePercent, isNull);

      final summary = (await attendance.load()).children.firstWhere((child) => child.childId == 'PRA-STU-002');
      expect(summary.hasMarkedDays, isFalse);
      expect(summary.percentLabel, '—');
    });
  });

  group('the class teacher calls the register', () {
    Future<ClassRegisterRepository> classTeacher({List<Map<String, Object?>>? classes}) async {
      final database = await open([teacher], teacher);
      await database.upsertLocalRecord(
        tenantId: teacher.schoolId,
        entityType: 'class_teacher_link',
        entityId: teacher.id,
        serverVersion: 1,
        payload: {
          'classes': classes ??
              [
                {'classId': 'class-1', 'className': 'Primary 1', 'section': 'Primary', 'sessionId': 's1', 'session': '2026/2027'},
              ],
        },
      );
      await database.upsertLocalRecord(
        tenantId: teacher.schoolId,
        entityType: TeacherRoster.rosterType,
        entityId: teacher.id,
        serverVersion: 1,
        payload: {
          'teacherMembershipId': teacher.id,
          'classes': [
            {
              'classId': 'class-1',
              'className': 'Primary 1',
              'students': [
                {'id': 'STU-2', 'name': 'Tobi Bello', 'className': 'Primary 1', 'status': 'Active'},
                {'id': 'STU-1', 'name': 'Ada Obi', 'className': 'Primary 1', 'status': 'Active'},
              ],
            },
          ],
        },
      );
      return ClassRegisterRepository(
        localDatabase: database,
        schoolSession: session,
        roster: TeacherRoster(
          database: database,
          session: session,
          students: AdministratorStudentsRepository(localDatabase: database, schoolSession: session),
        ),
        now: () => now,
      );
    }

    test('marks stay on the phone until the whole register is sent', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      var register = await repository.open(link, now);
      expect(register.id, 'class-1|2026-12-15');
      expect(register.entries.map((entry) => entry.studentName), ['Ada Obi', 'Tobi Bello']);
      expect(register.state, ClassRegisterState.draft);
      expect(register.unmarked, 2);

      register = await repository.mark(register, 'STU-2', DayMark.absent);
      // Reopening keeps the draft.
      register = await repository.open(link, now);
      expect(register.entries.last.mark, DayMark.absent);

      final refused = await repository.send(register);
      expect(refused.success, isFalse);
      expect(refused.message, contains('1 pupil is not marked yet'));
      expect(await db!.pendingMutations(tenantId: teacher.schoolId), isEmpty);

      register = await repository.markRestPresent(register);
      expect(register.entries.map((entry) => entry.mark), [DayMark.present, DayMark.absent]);
      final sent = await repository.send(register);
      expect(sent.success, isTrue);

      final queued = (await db!.pendingMutations(tenantId: teacher.schoolId)).single;
      expect(queued.entityType, 'class_day_register');
      expect(queued.entityId, 'class-1|2026-12-15');
      expect(queued.operation, SyncOperation.create);
      expect(queued.payload, {
        'id': 'class-1|2026-12-15',
        'entries': [
          {'studentId': 'STU-1', 'status': 'present'},
          {'studentId': 'STU-2', 'status': 'absent'},
        ],
      });
      register = await repository.open(link, now);
      expect(register.state, ClassRegisterState.waiting);
      expect((await repository.sent(link))['class-1|2026-12-15'], ClassRegisterState.waiting);
    });

    test('a received register can be corrected, and the correction is an update', () async {
      final repository = await classTeacher();
      await db!.upsertLocalRecord(
        tenantId: teacher.schoolId,
        entityType: ClassRegisterRepository.registerType,
        entityId: 'class-1|2026-12-14',
        serverVersion: 3,
        payload: {
          'id': 'class-1|2026-12-14',
          'classId': 'class-1',
          'className': 'Primary 1',
          'date': '2026-12-14',
          'submittedAt': '2026-12-14T07:50:00Z',
          'entries': [
            {'studentId': 'STU-1', 'studentName': 'Ada Obi', 'status': 'present'},
            {'studentId': 'STU-2', 'studentName': 'Tobi Bello', 'status': 'present'},
          ],
        },
      );
      final link = (await repository.myClasses()).single;
      var register = await repository.open(link, DateTime(2026, 12, 14));
      expect(register.state, ClassRegisterState.received);
      expect(register.everyoneMarked, isTrue);

      register = await repository.mark(register, 'STU-2', DayMark.late);
      expect(register.state, ClassRegisterState.draft);
      final sent = await repository.send(register);
      expect(sent.success, isTrue);
      expect(sent.message, contains('told what changed'));
      final queued = (await db!.pendingMutations(tenantId: teacher.schoolId)).single;
      expect(queued.operation, SyncOperation.update);
      expect(queued.baseVersion, 3);
    });

    test('a register older than 14 days, or in the future, cannot be sent', () async {
      final repository = await classTeacher();
      expect(repository.allowedDays.first, DateTime(2026, 12, 15));
      expect(repository.allowedDays.last, DateTime(2026, 12, 1));
      expect(repository.isAllowed(DateTime(2026, 11, 30)), isFalse);
      expect(repository.isAllowed(DateTime(2026, 12, 16)), isFalse);

      final link = (await repository.myClasses()).single;
      var register = await repository.open(link, DateTime(2026, 11, 30));
      register = await repository.markRestPresent(register);
      final refused = await repository.send(register);
      expect(refused.success, isFalse);
      expect(refused.message, contains('last 14 days'));
    });

    test('a register the school refused goes back to being a draft', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      var register = await repository.markRestPresent(await repository.open(link, now));
      await repository.send(register);
      await repository.keepAsDraft(register);

      register = await repository.open(link, now);
      expect(register.state, ClassRegisterState.draft);
      expect(register.everyoneMarked, isTrue);
      expect(await repository.sent(link), isEmpty);
    });

    test('a stage calls the registers its head set, morning and afternoon when nobody has', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      expect(await repository.sessionsFor(link), [RegisterTime.morning, RegisterTime.afternoon]);

      await db!.upsertLocalRecord(
        tenantId: teacher.schoolId,
        entityType: ClassRegisterRepository.timesType,
        entityId: 'primary',
        serverVersion: 1,
        payload: {'stage': 'Primary', 'times': 3},
      );
      expect(await repository.sessionsFor(link), RegisterTime.values);
      await db!.upsertLocalRecord(
        tenantId: teacher.schoolId,
        entityType: ClassRegisterRepository.timesType,
        entityId: 'primary',
        serverVersion: 2,
        payload: {'stage': 'Primary', 'times': 1},
      );
      expect(await repository.sessionsFor(link), [RegisterTime.morning]);
    });

    test('the register opened first follows the time of day', () async {
      final repository = await classTeacher();
      // 9:30 in the morning.
      expect(repository.likelySession(RegisterTime.values), RegisterTime.morning);
      final afternoon = ClassRegisterRepository(
        localDatabase: db!,
        schoolSession: session,
        roster: TeacherRoster(
          database: db!,
          session: session,
          students: AdministratorStudentsRepository(localDatabase: db!, schoolSession: session),
        ),
        now: () => DateTime(2026, 12, 15, 17, 10),
      );
      expect(afternoon.likelySession(RegisterTime.values), RegisterTime.evening);
      expect(afternoon.likelySession([RegisterTime.morning, RegisterTime.afternoon]), RegisterTime.afternoon);
      expect(afternoon.likelySession([RegisterTime.morning]), RegisterTime.morning);
    });

    test('the afternoon register is its own record, and tells only absent pupils\' parents', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      var register = await repository.open(link, now, RegisterTime.afternoon);
      expect(register.id, 'class-1|2026-12-15|afternoon');
      register = await repository.mark(register, 'STU-1', DayMark.absent);
      register = await repository.markRestPresent(register);
      final sent = await repository.send(register);
      expect(sent.success, isTrue);
      expect(sent.message, 'Register queued. Parents of absent pupils are told when it reaches the school.');

      final queued = (await db!.pendingMutations(tenantId: teacher.schoolId)).single;
      expect(queued.entityId, 'class-1|2026-12-15|afternoon');
      expect(queued.payload['id'], 'class-1|2026-12-15|afternoon');
      // The morning one is still to call.
      expect((await repository.open(link, now)).state, ClassRegisterState.draft);
      final due = await repository.dueToday();
      expect(due.map((item) => item.session), [RegisterTime.morning]);
    });

    test('the evening register marks only the pupils at extra lessons', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      var register = await repository.open(link, now, RegisterTime.evening);
      expect(register.marksEveryone, isFalse);
      expect(register.readyToSend, isFalse);
      final refused = await repository.send(register);
      expect(refused.success, isFalse);
      expect(refused.message, 'Mark the pupils at extra lessons before sending.');

      register = await repository.mark(register, 'STU-2', DayMark.present);
      expect(register.readyToSend, isTrue);
      expect((await repository.send(register)).success, isTrue);
      final queued = (await db!.pendingMutations(tenantId: teacher.schoolId)).single;
      expect(queued.payload, {
        'id': 'class-1|2026-12-15|evening',
        'entries': [
          {'studentId': 'STU-2', 'status': 'present'},
        ],
      });
      // Extra lessons are never owed.
      expect((await repository.dueToday()).map((item) => item.session), [RegisterTime.morning, RegisterTime.afternoon]);
    });

    test('completion counts the registers called on the days any were called', () async {
      final repository = await classTeacher();
      final link = (await repository.myClasses()).single;
      await repository.send(await repository.markRestPresent(await repository.open(link, now)));
      final yesterday = await repository.mark(
        await repository.open(link, DateTime(2026, 12, 14), RegisterTime.afternoon),
        'STU-1',
        DayMark.absent,
      );
      await repository.send(await repository.markRestPresent(yesterday));

      final completion = await repository.recentCompletion();
      // Two days with a register, two owed on each, two called.
      expect(completion.sent, 2);
      expect(completion.expected, 4);
      // 3 present out of 4 marked.
      expect(completion.presentByClass, {'Primary 1': 75});
    });

    test('without a school connection nothing is sent', () async {
      final repository = await classTeacher();
      LocalDatabase.blockDemoSeeds = false;
      final link = (await repository.myClasses()).single;
      final register = await repository.markRestPresent(await repository.open(link, now));
      final result = await repository.send(register);
      expect(result.success, isFalse);
      expect(result.message, 'Connect to your school to send the class register.');
    });

    testWidgets('the screen marks, counts and sends the register', (tester) async {
      tester.view.physicalSize = const Size(1000, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late ClassRegisterRepository repository;
      await tester.runAsync(() async => repository = await classTeacher());
      var queued = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ClassRegisterPage(repository: repository, schoolId: teacher.schoolId, onMutationQueued: () => queued++),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();

      expect(find.text('Primary 1'), findsOneWidget);
      expect(find.text('Today, Tuesday 15 Dec'), findsOneWidget);
      expect(find.text('Not marked 2'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('class-register-send'))).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('class-register-rest-present')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('class-register-STU-2-absent')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text('Present 1'), findsOneWidget);
      expect(find.text('Absent 1'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('class-register-send')));
      await tester.pumpAndSettle();
      expect(find.textContaining('1 present, 0 late, 1 absent, 0 excused.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();

      expect(queued, 1);
      expect(find.text('Register queued. Parents are told when it reaches the school.'), findsOneWidget);
      expect(find.text('Morning register waiting to be sent'), findsOneWidget);
    });

    testWidgets('the teacher picks the afternoon register, and the evening one shows extra lessons', (tester) async {
      tester.view.physicalSize = const Size(412, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late ClassRegisterRepository repository;
      await tester.runAsync(() async {
        repository = await classTeacher();
        await db!.upsertLocalRecord(
          tenantId: teacher.schoolId,
          entityType: ClassRegisterRepository.timesType,
          entityId: 'primary',
          serverVersion: 1,
          payload: {'stage': 'Primary', 'times': 3},
        );
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ClassRegisterPage(repository: repository, schoolId: teacher.schoolId)),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.textContaining('Call the register in the morning, afternoon and evening.'), findsOneWidget);
      expect(find.text('Morning register not sent yet'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('class-register-session-afternoon')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.text('Afternoon register not sent yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('class-register-rest-present')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('class-register-session-evening')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.textContaining('Extra lessons: mark only the pupils who should be here.'), findsOneWidget);
      expect(find.byKey(const ValueKey('class-register-rest-present')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('class-register-STU-1-present')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text('1 pupil marked.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('class-register-send'))).onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a teacher who is not a class teacher is told so', (tester) async {
      late ClassRegisterRepository repository;
      await tester.runAsync(() async => repository = await classTeacher(classes: const []));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: ClassRegisterPage(repository: repository, schoolId: teacher.schoolId)),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump();
      expect(find.textContaining('You are not the class teacher of any class yet.'), findsOneWidget);
    });
  });
}
