import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/campus_scope.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_academics_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_desk.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_academics_models.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_academics_page.dart';
import 'package:schoolos_app/features/proprietor/data/job_assignment_repository.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

/// Campus isolation on the device: the app's mirror of the server's apps.owner.jobs.campus. Someone the
/// owner limited to one campus has only that campus's classes, pupils and attendance, and a class they
/// create or change stays on it. Everyone else keeps the whole school.

const school = 'school-1';
const admin = SchoolMembership(id: 'm-admin', schoolId: school, schoolName: 'BrightGate', role: SchoolRole.administrator);
const owner = SchoolMembership(id: 'm-owner', schoolId: school, schoolName: 'BrightGate', role: SchoolRole.proprietor);
const north = 'CAMPUS-N';
const south = 'CAMPUS-S';

Future<void> seedCampus(LocalDatabase db, String id, String name) => db.upsertLocalRecord(
      tenantId: school,
      entityType: campusScopeCampusEntityType,
      entityId: id,
      payload: {'id': id, 'name': name},
      serverVersion: 1,
    );

/// An active job assignment the server linked to [membership]; synced records carry a server version
/// (a device that talks to a server keeps no record without one - LocalDatabase.blockDemoSeeds).
Future<void> limitTo(LocalDatabase db, SchoolMembership membership, String campusId) => db.upsertLocalRecord(
      tenantId: school,
      entityType: campusScopeJobAssignmentEntityType,
      entityId: 'JOB-${membership.id}',
      payload: {'membershipId': membership.id, 'duties': ['administration.students'], 'status': 'active', 'campusId': campusId},
      serverVersion: 1,
    );

Future<void> seedClass(LocalDatabase db, String id, String name, {String campusId = ''}) => db.upsertLocalRecord(
      tenantId: school,
      entityType: AdministratorAcademicsRepository.classEntityType,
      entityId: id,
      payload: AdministratorAcademicClass(
        id: id,
        code: name.replaceAll(' ', ''),
        name: name,
        section: 'Secondary',
        levelOrder: 7,
        stream: '',
        nextClassId: '',
        isTerminal: false,
        isActive: true,
        campusId: campusId,
      ).toJson(),
      serverVersion: 1,
    );

AdministratorAcademicClass newClass(String id, String name, {String campusId = ''}) => AdministratorAcademicClass(
      id: id,
      code: name.replaceAll(' ', ''),
      name: name,
      section: 'Secondary',
      levelOrder: 8,
      stream: '',
      nextClassId: '',
      isTerminal: false,
      isActive: true,
      campusId: campusId,
    );

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late AdministratorAcademicsRepository academics;

  setUp(() async {
    LocalDatabase.blockDemoSeeds = true;
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    // One membership a school on a device: each role gets its own session.
    await session.setMemberships([admin]);
    await session.selectSchool(admin);
    academics = AdministratorAcademicsRepository(localDatabase: db, schoolSession: session);
    await seedCampus(db, south, 'South Campus');
    await seedCampus(db, north, 'North Campus');
    await seedClass(db, 'C-N', 'JSS 1A', campusId: north);
    await seedClass(db, 'C-S', 'JSS 1B', campusId: south);
    await seedClass(db, 'C-X', 'JSS 1C');
  });

  tearDown(() async {
    LocalDatabase.blockDemoSeeds = false;
    db.close();
  });

  Future<Map<String, Object?>> stored(String id) async => (await db.getLocalRecord(
        tenantId: school,
        entityType: AdministratorAcademicsRepository.classEntityType,
        entityId: id,
      ))!
          .payload;

  group('which classes are on someone\'s campus', () {
    test('the whole school when nobody limited them, and always for the owner', () async {
      expect(await campusClassFilterFor(db, admin), isNull);
      await limitTo(db, owner, north);
      expect(await campusClassFilterFor(db, owner), isNull);
    });

    test('only their campus\'s classes, with case ignored, and never a class on no campus', () async {
      await limitTo(db, admin, north);
      final onCampus = (await campusClassFilterFor(db, admin))!;
      expect(onCampus('JSS 1A'), isTrue);
      expect(onCampus(' jss 1a '), isTrue);
      expect(onCampus('JSS 1B'), isFalse);
      expect(onCampus('JSS 1C'), isFalse);
      expect(onCampus(''), isFalse);
    });
  });

  group('classes', () {
    test('someone limited to one campus has only its classes, and knows their campus', () async {
      await limitTo(db, admin, north);
      final snapshot = await academics.load();
      expect(snapshot.classes.map((c) => c.id), ['C-N']);
      expect(snapshot.campusScope, north);
      expect(snapshot.campuses.map((c) => c.name), ['North Campus', 'South Campus']);
      expect(snapshot.campusName(south), 'South Campus');
    });

    test('the whole school office has every class, and places a class on any campus', () async {
      final snapshot = await academics.load();
      expect(snapshot.classes.map((c) => c.id).toSet(), {'C-N', 'C-S', 'C-X'});
      expect(snapshot.campusScope, isNull);
      await academics.saveClass(newClass('C-S2', 'JSS 2B', campusId: south));
      expect((await stored('C-S2'))['campusId'], south);
    });

    test('a class someone limited to one campus creates goes on their campus', () async {
      await limitTo(db, admin, north);
      await academics.saveClass(newClass('C-N2', 'JSS 2A'));
      expect((await stored('C-N2'))['campusId'], north);
      final queued = await db.pendingMutations(tenantId: school);
      expect(queued.single.payload['campusId'], north);
    });

    test('someone limited to one campus cannot change another campus\'s class or move one away', () async {
      await limitTo(db, admin, north);
      final south1B = AdministratorAcademicClass.fromJson(await stored('C-S'));
      expect(() => academics.saveClass(south1B), throwsStateError);
      final unplaced = AdministratorAcademicClass.fromJson(await stored('C-X'));
      expect(() => academics.saveClass(unplaced), throwsStateError);
      expect(() => academics.saveClass(newClass('C-N', 'JSS 1A', campusId: south)), throwsStateError);
      expect(() => academics.saveClass(newClass('C-S3', 'JSS 3B', campusId: south)), throwsStateError);
      expect(await db.pendingMutations(tenantId: school), isEmpty);
    });
  });

  group('a class with no campus of its own follows its section', () {
    Future<void> seedSection(String id, String stage, String campusId) => db.upsertLocalRecord(
          tenantId: school,
          entityType: campusScopeSectionEntityType,
          entityId: id,
          payload: {'id': id, 'name': '$stage School $id', 'stage': stage, 'campusId': campusId},
          serverVersion: 1,
        );

    test('on its stage\'s campus, unless that stage is split between campuses', () async {
      await limitTo(db, admin, north);
      await seedSection('SEC-1', 'Secondary', north);
      final onCampus = (await campusClassFilterFor(db, admin))!;
      expect(onCampus('JSS 1C'), isTrue);
      expect(onCampus('JSS 1B'), isFalse); // its own campus wins
      expect((await academics.load()).classes.map((c) => c.id).toSet(), {'C-N', 'C-X'});

      await seedSection('SEC-2', 'Secondary', south);
      expect((await campusClassFilterFor(db, admin))!('JSS 1C'), isFalse);
    });

    test('someone limited to that campus may change it, and it then has the campus of its own', () async {
      await limitTo(db, admin, north);
      await seedSection('SEC-1', 'Secondary', north);
      final unplaced = AdministratorAcademicClass.fromJson(await stored('C-X'));
      await academics.saveClass(unplaced);
      expect((await stored('C-X'))['campusId'], north);
    });

    testWidgets('the class list says where the campus comes from', (tester) async {
      await seedSection('SEC-1', 'Secondary', north);
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AdministratorAcademicsPage(
            schoolName: 'BrightGate',
            repository: academics,
            students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
            onChanged: () {},
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.textContaining('· North Campus (from its section) ·'), findsOneWidget);
    });
  });

  group('the class form', () {
    Future<void> openClass(WidgetTester tester, String name) async {
      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AdministratorAcademicsPage(
            schoolName: 'BrightGate',
            repository: academics,
            students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
            onChanged: () {},
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      final row = find.ancestor(of: find.text(name), matching: find.byType(ListTile));
      await tester.ensureVisible(row);
      await tester.tap(find.descendant(of: row, matching: find.byIcon(Icons.edit_outlined)));
      await tester.pumpAndSettle();
    }

    Future<void> save(WidgetTester tester) async {
      await tester.tap(find.text('Save'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    testWidgets('keeps a class\'s campus when it is edited, and shows the campus in the list', (tester) async {
      await openClass(tester, 'JSS 1B');
      expect(find.text('South Campus'), findsOneWidget);
      await save(tester);
      expect((await tester.runAsync(() => stored('C-S')))!['campusId'], south);
      expect(find.textContaining('· South Campus ·'), findsOneWidget);
      expect(find.textContaining('· No campus yet ·'), findsOneWidget);
    });

    testWidgets('the office moves a class to another campus', (tester) async {
      await openClass(tester, 'JSS 1C');
      await tester.tap(find.byKey(const ValueKey('class-campus')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('North Campus').last);
      await tester.pumpAndSettle();
      await save(tester);
      expect((await tester.runAsync(() => stored('C-X')))!['campusId'], north);
    });
  });

  group('attendance', () {
    Future<void> arrival(String id, String className) => db.upsertLocalRecord(
          tenantId: school,
          entityType: AdministratorAttendanceRepository.eventEntityType,
          entityId: id,
          payload: {
            'time': '07:4$id',
            'student': 'Pupil $id',
            'className': className,
            'device': 'Register',
            'method': 'Register',
            'status': 'Present',
            'parentState': '',
            'date': schoolDay(DateTime.now()),
          },
          serverVersion: 1,
        );

    Future<void> correction(String id, String className) => db.upsertLocalRecord(
          tenantId: school,
          entityType: AdministratorAttendanceRepository.correctionEntityType,
          entityId: id,
          payload: {'id': id, 'student': 'Pupil $id', 'className': className, 'requestedChange': 'Mark present'},
          serverVersion: 1,
        );

    test('someone limited to one campus sees only its arrivals and corrections', () async {
      await arrival('1', 'JSS 1A');
      await arrival('2', 'JSS 1B');
      await arrival('3', '');
      await correction('K1', 'JSS 1A');
      await correction('K2', 'JSS 1B');
      final attendance = AdministratorAttendanceRepository(localDatabase: db, schoolSession: session);

      final whole = await attendance.load();
      expect(whole.events.map((e) => e.student).toSet(), {'Pupil 1', 'Pupil 2', 'Pupil 3'});
      expect(whole.corrections.map((c) => c.id).toSet(), {'K1', 'K2'});

      await limitTo(db, admin, north);
      final limited = await attendance.load();
      expect(limited.events.map((e) => e.student).toSet(), {'Pupil 1', 'Pupil 3'});
      expect(limited.corrections.map((c) => c.id), ['K1']);
    });
  });

  group('the owner\'s job assignments', () {
    late JobAssignmentRepository jobs;

    setUp(() async {
      final ownerSession = SchoolSessionController(store: FakeSessionStore());
      await ownerSession.setMemberships([owner]);
      await ownerSession.selectSchool(owner);
      jobs = JobAssignmentRepository(database: db, session: ownerSession);
    });

    test('list the school\'s campuses and give someone one of them', () async {
      expect((await jobs.campuses()).map((c) => c.name), ['North Campus', 'South Campus']);
      await jobs.assign(
        name: 'Hauwa Musa',
        email: 'hauwa@brightgate.ng',
        title: 'Campus Administrator',
        duties: {'administration.students'},
        role: 'administrator',
        campusId: north,
      );
      final job = (await jobs.load()).single.payload;
      expect(job['campusId'], north);
      expect(job['scope'], 'campus');
      expect(job['sectionId'], isNull);

      // The same person and title for the whole school is a different assignment.
      await jobs.assign(
        name: 'Hauwa Musa',
        email: 'hauwa@brightgate.ng',
        title: 'Campus Administrator',
        duties: {'administration.students'},
        role: 'administrator',
      );
      expect((await jobs.load()).map((r) => r.payload['scope']).toSet(), {'campus', 'school'});
    });

    test('refuse a campus not in the school, or a campus and a section together', () async {
      Future<void> give({String? campusId, String? sectionId}) => jobs.assign(
            name: 'Hauwa Musa',
            email: 'hauwa@brightgate.ng',
            title: 'Campus Administrator',
            duties: {'administration.students'},
            campusId: campusId,
            sectionId: sectionId,
          );
      expect(() => give(campusId: 'CAMPUS-ELSEWHERE'), throwsArgumentError);
      expect(() => give(campusId: north, sectionId: 'secondary'), throwsArgumentError);
      expect(await jobs.load(), isEmpty);
    });
  });
}
