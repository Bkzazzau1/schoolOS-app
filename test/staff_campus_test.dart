import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/campus_scope.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_staff_repository.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_staff_models.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_staff_page.dart';
import 'package:schoolos_app/features/proprietor/data/staff_proposal_repository.dart';
import 'package:schoolos_app/features/proprietor/presentation/staff_proposals_ui.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

/// Staff on campuses: the app's mirror of the server's staff directory and proposal rules. The owner
/// places staff on a campus; someone the owner limited to one campus sees that campus's staff only,
/// proposes staff for it only, and decides only its proposals.

const school = 'school-1';
const owner = SchoolMembership(id: 'm-owner', schoolId: school, schoolName: 'BrightGate', role: SchoolRole.proprietor);
const admin = SchoolMembership(id: 'm-admin', schoolId: school, schoolName: 'BrightGate', role: SchoolRole.administrator);
const principal = SchoolMembership(id: 'm-principal', schoolId: school, schoolName: 'BrightGate', role: SchoolRole.principal);
const north = 'CAMPUS-N';
const south = 'CAMPUS-S';

void main() {
  late LocalDatabase db;

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    for (final (id, name) in [(north, 'North Campus'), (south, 'South Campus')]) {
      await db.upsertLocalRecord(
        tenantId: school,
        entityType: campusScopeCampusEntityType,
        entityId: id,
        payload: {'id': id, 'name': name},
        serverVersion: 1,
      );
    }
    for (final (id, campus) in [('STAFF-N', north), ('STAFF-S', south), ('STAFF-X', '')]) {
      await db.upsertLocalRecord(
        tenantId: school,
        entityType: AdministratorStaffRepository.directoryEntityType,
        entityId: id,
        payload: AdministratorStaffRecord(
          id: id,
          name: 'Teacher $id',
          role: 'Teacher',
          section: 'Secondary',
          fileStatus: AdministratorStaffFileStatus.complete,
          campusId: campus,
        ).toJson(),
        serverVersion: 4,
      );
    }
  });

  tearDown(() => db.close());

  Future<SchoolSessionController> sessionFor(SchoolMembership member) async {
    final session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([member]);
    await session.selectSchool(member);
    return session;
  }

  Future<AdministratorStaffRepository> staffFor(SchoolMembership member) async =>
      AdministratorStaffRepository(localDatabase: db, schoolSession: await sessionFor(member));

  Future<StaffProposalRepository> proposalsFor(SchoolMembership member) async =>
      StaffProposalRepository(database: db, session: await sessionFor(member));

  Future<void> limit(SchoolMembership member, String campusId) => db.upsertLocalRecord(
        tenantId: school,
        entityType: campusScopeJobAssignmentEntityType,
        entityId: 'JOB-${member.id}',
        payload: {'membershipId': member.id, 'status': 'active', 'campusId': campusId},
        serverVersion: 1,
      );

  Future<Map<String, Object?>> directory(String id) async => (await db.getLocalRecord(
        tenantId: school,
        entityType: AdministratorStaffRepository.directoryEntityType,
        entityId: id,
      ))!
          .payload;

  group('the staff list', () {
    test('the owner sees every campus and may move staff; the campus shows with two or more', () async {
      final snapshot = await (await staffFor(owner)).load();
      expect(snapshot.staff.map((s) => s.id), ['STAFF-N', 'STAFF-S', 'STAFF-X']);
      expect(snapshot.showsCampus, isTrue);
      expect(snapshot.canPlaceOnCampus, isTrue);
      expect(snapshot.campuses, {north: 'North Campus', south: 'South Campus'});
    });

    test('someone limited to a campus sees its staff only, never staff on no campus', () async {
      await limit(admin, north);
      final snapshot = await (await staffFor(admin)).load();
      expect(snapshot.staff.map((s) => s.id), ['STAFF-N']);
      expect(snapshot.canPlaceOnCampus, isFalse);
    });

    test('without a limit, the administrator keeps the whole school', () async {
      final snapshot = await (await staffFor(admin)).load();
      expect(snapshot.staff.length, 3);
    });
  });

  test('a staff member with no campus of their own is on the campus of the section they work in', () async {
    await db.upsertLocalRecord(
      tenantId: school,
      entityType: campusScopeSectionEntityType,
      entityId: 'SEC-1',
      payload: {'id': 'SEC-1', 'name': 'Secondary', 'stage': 'Secondary', 'campusId': north},
      serverVersion: 1,
    );
    await limit(admin, north);
    final limited = await (await staffFor(admin)).load();
    expect(limited.staff.map((s) => s.id), ['STAFF-N', 'STAFF-X']);
    final whole = await (await staffFor(owner)).load();
    expect(whole.staffCampuses, {'STAFF-N': north, 'STAFF-S': south, 'STAFF-X': north});
  });

  test('a staff member may name their section by its stage, while that stage is on one campus', () async {
    Future<void> section(String id, String name, String campusId) => db.upsertLocalRecord(
          tenantId: school,
          entityType: campusScopeSectionEntityType,
          entityId: id,
          payload: {'id': id, 'name': name, 'stage': 'Secondary', 'campusId': campusId},
          serverVersion: 1,
        );
    // STAFF-X typed "Secondary"; the section is called "Secondary School".
    await section('SEC-1', 'Secondary School', north);
    await limit(admin, north);
    expect((await (await staffFor(admin)).load()).staff.map((s) => s.id), ['STAFF-N', 'STAFF-X']);
    // A second Secondary section on another campus: "Secondary" could mean either, so it is neither.
    await section('SEC-2', 'Secondary Annex', south);
    expect((await (await staffFor(admin)).load()).staff.map((s) => s.id), ['STAFF-N']);
  });

  group('placing staff on a campus', () {
    test('the owner moves a staff member and the change is queued for the server', () async {
      await (await staffFor(owner)).setCampus(staffId: 'STAFF-X', campusId: south);
      expect((await directory('STAFF-X'))['campusId'], south);
      final queued = await db.pendingMutations(tenantId: school);
      final change = queued.single;
      expect(change.entityId, 'STAFF-X');
      expect(change.operation, SyncOperation.update);
      expect(change.baseVersion, 4);
      expect(change.payload['campusId'], south);
      expect(change.payload['name'], 'Teacher STAFF-X');
    });

    test('taking someone off every campus sends an empty campus', () async {
      await (await staffFor(owner)).setCampus(staffId: 'STAFF-N', campusId: '');
      expect((await directory('STAFF-N'))['campusId'], '');
      expect((await db.pendingMutations(tenantId: school)).single.payload['campusId'], '');
    });

    test('only the owner, and only to a real campus', () async {
      final ownerStaff = await staffFor(owner);
      await expectLater(
        ownerStaff.setCampus(staffId: 'STAFF-X', campusId: 'CAMPUS-NOWHERE'),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        (await staffFor(admin)).setCampus(staffId: 'STAFF-X', campusId: north),
        throwsA(isA<StateError>()),
      );
      expect(await db.pendingMutations(tenantId: school), isEmpty);
    });

    test('a record saved without a campus does not send one, so the server keeps what it has', () {
      const record = AdministratorStaffRecord(
        id: 'S',
        name: 'A',
        role: 'B',
        section: 'C',
        fileStatus: AdministratorStaffFileStatus.complete,
      );
      expect(record.toJson().containsKey('campusId'), isFalse);
      expect(AdministratorStaffRecord.fromJson({'campusId': north}).campusId, north);
    });
  });

  group('proposing staff', () {
    Future<String> propose(StaffProposalRepository repo, {String campusId = '', String phone = '08031234567'}) async {
      await repo.propose(
        name: 'New Person',
        roleTitle: 'Mathematics Teacher',
        systemRole: 'teacher',
        workArea: 'Secondary',
        phone: phone,
        nin: phone.substring(0, 11).padLeft(11, '1'),
        email: 'new.person@example.com',
        campusId: campusId,
      );
      return (await repo.load()).first.id;
    }

    test('someone limited to a campus proposes for that campus, whatever they choose', () async {
      await limit(admin, north);
      final repo = await proposalsFor(admin);
      expect(await repo.campusScope(), north);
      final id = await propose(repo);
      expect((await repo.load()).singleWhere((p) => p.id == id).campusId, north);
      await expectLater(
        propose(repo, campusId: south, phone: '08039999999'),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('the owner chooses a real campus, and approval places the new staff member on it', () async {
      final repo = await proposalsFor(owner);
      await expectLater(
        propose(repo, campusId: 'CAMPUS-NOWHERE'),
        throwsA(isA<ArgumentError>()),
      );
      await propose(repo, campusId: south);
      final staff = (await (await staffFor(owner)).load()).staff;
      final added = staff.where((s) => s.name == 'New Person').single;
      expect(added.campusId, south);
    });

    test('an approver limited to a campus decides only that campus\'s proposals', () async {
      final mine = await propose(await proposalsFor(admin), campusId: north);
      await limit(principal, south);
      final repo = await proposalsFor(principal);
      expect((await repo.load()).where((p) => p.id == mine), isEmpty);
      await expectLater(repo.approve(mine), throwsA(isA<StateError>()));
      await expectLater(repo.reject(mine, 'No'), throwsA(isA<StateError>()));
    });
  });

  testWidgets('the owner changes a staff member\'s campus from the staff page', (tester) async {
    final repository = await staffFor(owner);
    await tester.binding.setSurfaceSize(const Size(1400, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: AdministratorStaffPage(schoolName: 'BrightGate', repository: repository)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Campus'), findsOneWidget);
    expect(find.text('No campus yet'), findsOneWidget);

    await tester.tap(find.text('Review').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('staff-change-campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('staff-campus')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North Campus').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect((await directory('STAFF-X'))['campusId'], north);
    expect(find.text('No campus yet'), findsNothing);
  });

  Future<void> openProposalForm(WidgetTester tester, StaffProposalRepository repo) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showStaffProposalDialog(context, repo),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('the proposal form offers every campus to the whole school', (tester) async {
    await openProposalForm(tester, await proposalsFor(owner));
    await tester.tap(find.byKey(const ValueKey('proposal-campus')));
    await tester.pumpAndSettle();
    expect(find.text('North Campus'), findsWidgets);
    expect(find.text('South Campus'), findsWidgets);
  });

  testWidgets('the proposal form is fixed to the campus of someone limited to one', (tester) async {
    await limit(admin, north);
    await openProposalForm(tester, await proposalsFor(admin));
    final field = tester.widget<DropdownButtonFormField<String>>(find.byKey(const ValueKey('proposal-campus')));
    expect(field.onChanged, isNull);
    expect(find.text('North Campus'), findsOneWidget);
    expect(find.text('South Campus'), findsNothing);
    expect(find.textContaining('You look after this campus'), findsOneWidget);
  });
}
