import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_store.dart';
import 'package:schoolos_app/features/proprietor/data/job_assignment_repository.dart';
import 'package:schoolos_app/features/proprietor/presentation/owner_jobs_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/real_staff_fixtures.dart';

class _Database implements LocalDatabase {
  final records = <String, LocalRecord>{};
  final mutations = <Map<Symbol, dynamic>>[];
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    final key = '${a[#tenantId]}/${a[#entityType]}/${a[#entityId]}';
    switch (invocation.memberName) {
      case #getLocalRecord:
        return Future<LocalRecord?>.value(records[key]);
      case #getLocalRecords:
        return Future<List<LocalRecord>>.value(
          records.values
              .where(
                (r) =>
                    r.tenantId == a[#tenantId] &&
                    r.entityType == a[#entityType],
              )
              .toList(),
        );
      case #upsertLocalRecord:
        records[key] = LocalRecord(
          tenantId: a[#tenantId],
          entityType: a[#entityType],
          entityId: a[#entityId],
          payload: Map<String, Object?>.from(a[#payload]),
          updatedAt: DateTime.now(),
          isDirty: a[#isDirty] ?? false,
        );
        return Future<void>.value();
      case #queueMutation:
        mutations.add(a);
        return Future<String>.value('mutation-${mutations.length}');
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Database database;
  late SchoolSessionController session;
  late JobAssignmentRepository repository;
  const owner = SchoolMembership(
    id: 'owner',
    schoolId: 'a',
    schoolName: 'A',
    role: SchoolRole.proprietor,
  );
  const other = SchoolMembership(
    id: 'owner-b',
    schoolId: 'b',
    schoolName: 'B',
    role: SchoolRole.proprietor,
  );
  const finance = SchoolMembership(
    id: 'finance',
    schoolId: 'a',
    schoolName: 'A',
    role: SchoolRole.accountant,
  );
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    database = _Database();
    session = SchoolSessionController(store: SchoolSessionStore());
    await session.setMemberships([owner, other, finance]);
    await session.selectSchool(owner);
    repository = JobAssignmentRepository(database: database, session: session);
  });
  tearDown(() => session.dispose());
  test(
    'registered section head stores exact duties and stable identity on edit',
    () async {
      await seedClassicStaff(database, tenantId: owner.schoolId);
      final person = (await repository.people()).first;
      final section = (await repository.sections()).first;
      await repository.assign(
        name: 'not trusted',
        email: '',
        title: 'Head of section',
        duties: {'academics.teaching'},
        registeredStaffId: person.id,
        role: 'sectionHead',
        sectionId: section.id,
      );
      final job = (await repository.load()).single;
      expect(job.payload['name'], person.name);
      expect(job.payload['registeredStaffId'], person.id);
      expect(job.payload['sectionId'], section.id);
      expect(job.payload['duties'], ['academics.teaching']);
      expect(job.payload['status'], 'pendingActivation');
      await repository.assign(
        name: person.name,
        email: '',
        title: 'Section coordinator',
        duties: {'administration.attendance'},
        registeredStaffId: person.id,
        role: 'custom',
        sectionId: section.id,
        assignmentId: job.entityId,
      );
      expect(await repository.load(), hasLength(1));
      expect((await repository.load()).single.payload['duties'], [
        'administration.attendance',
      ]);
    },
  );
  test(
    'section heads require valid scope and directory recipients must exist',
    () async {
      await expectLater(
        repository.assign(
          name: 'Head',
          email: 'head@example.com',
          title: 'Head',
          duties: {'academics.teaching'},
          role: 'sectionHead',
        ),
        throwsArgumentError,
      );
      await expectLater(
        repository.assign(
          name: 'Head',
          email: 'head@example.com',
          title: 'Head',
          duties: {'academics.teaching'},
          role: 'sectionHead',
          sectionId: 'foreign',
        ),
        throwsArgumentError,
      );
      await expectLater(
        repository.assign(
          name: 'Head',
          email: '',
          title: 'Head',
          duties: {'academics.teaching'},
          registeredStaffId: 'foreign',
        ),
        throwsArgumentError,
      );
      expect(await repository.load(), isEmpty);
      expect(
        dutiesForJobRole('sectionHead').any((d) => d.startsWith('finance.')),
        isFalse,
      );
    },
  );
  Future<void> assign() => repository.assign(
    name: 'New person',
    email: ' NEW@example.com ',
    title: 'Bursar',
    duties: {'finance.fees', 'finance.payroll'},
  );

  test(
    'unregistered recipient remains pending; update and revocation persist',
    () async {
      await assign();
      await assign();
      final records = await repository.load();
      expect(records, hasLength(1));
      expect(records.single.payload['email'], 'new@example.com');
      expect(records.single.payload['status'], 'pendingActivation');
      expect(session.activeMembership, owner);
      expect(database.mutations.last[#membershipId], owner.id);
      await repository.revoke(records.single.entityId);
      expect((await repository.load()).single.payload['status'], 'revoked');
    },
  );
  test('owner assignments cannot be read or revoked across schools', () async {
    await assign();
    final id = (await repository.load()).single.entityId;
    await session.selectSchool(other);
    expect(await repository.load(), isEmpty);
    await expectLater(repository.revoke(id), throwsStateError);
  });
  test(
    'finance officer cannot assign jobs or read the owner directory',
    () async {
      await session.selectSchool(finance);
      await expectLater(assign(), throwsStateError);
      expect(() => repository.load(), throwsStateError);
      expect(database.records, isEmpty);
    },
  );
  test('invalid recipient and unsupported duties are rejected', () async {
    await expectLater(
      repository.assign(
        name: 'Someone',
        email: 'invalid',
        title: 'Bursar',
        duties: {'finance.fees'},
      ),
      throwsArgumentError,
    );
    await expectLater(
      repository.assign(
        name: 'Someone',
        email: 'a@example.com',
        title: 'Owner',
        duties: {'owner'},
      ),
      throwsArgumentError,
    );
    expect(database.records, isEmpty);
  });
  testWidgets('registered picker and section-head preset save selected scope', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seedClassicStaff(database, tenantId: owner.schoolId);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnerJobsPage(repository: repository, onChanged: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registered person'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mrs. Amina Yusuf (Secondary)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section head (Headmaster, Head of Nursery...)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose the section this person will head.'),
      findsOneWidget,
    );
    expect(await repository.load(), isEmpty);
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Primary School').last);
    await tester.pumpAndSettle();
    // Primary's head is its Headmaster or its Headmistress: the owner says which.
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    expect(find.text('Choose Headmaster or Headmistress.'), findsOneWidget);
    expect(await repository.load(), isEmpty);
    await tester.tap(find.byKey(const ValueKey('job-head-title-Headmistress')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    final job = (await repository.load()).single;
    expect(job.payload['registeredStaffId'], 'STAFF-001');
    expect(job.payload['sectionId'], 'primary');
    expect(job.payload['title'], 'Headmistress');
    expect(
      job.payload['duties'],
      unorderedEquals(dutiesForJobRole('sectionHead')),
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('the head of a nursery is its Head of Nursery without being asked', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seedClassicStaff(database, tenantId: owner.schoolId);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnerJobsPage(repository: repository, onChanged: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registered person'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mrs. Amina Yusuf (Secondary)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section head (Headmaster, Head of Nursery...)').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).at(2));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nursery / Early Years').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('job-head-title-Head of Nursery')), findsOneWidget);
    expect(find.byKey(const ValueKey('job-head-title-Headmaster')), findsNothing);
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    final job = (await repository.load()).single;
    expect((job.payload['sectionId'], job.payload['title']), ('nursery', 'Head of Nursery'));
    expect(tester.takeException(), isNull);
  });
  testWidgets('owner can prepare an assignment on a phone', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnerJobsPage(repository: repository, onChanged: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'New person');
    await tester.enterText(find.byType(TextField).at(1), 'new@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'Bursar');
    await tester.scrollUntilVisible(
      find.text('All finance duties'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('All finance duties'));
    await tester.scrollUntilVisible(
      find.text('Save assignment'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    expect(
      (await repository.load()).single.payload['status'],
      'pendingActivation',
    );
    expect(tester.takeException(), isNull);
  });
  testWidgets('with no sections yet, the section head preset points to where to make one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // Otherwise ProprietorStructureRepository.load() (which sections() delegates to)
    // auto-seeds the offline demo's own fake Nursery/Primary/Secondary sections,
    // and this screen would never see an empty list to begin with.
    LocalDatabase.blockDemoSeeds = true;
    addTearDown(() => LocalDatabase.blockDemoSeeds = false);
    var openedStructure = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnerJobsPage(
            repository: repository,
            onChanged: () {},
            onManageStructure: () => openedStructure++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Shown regardless of the chosen role - it explains up front why "Assignment
    // scope" only ever offers "Whole school" right now, not only once Head of
    // section is picked and the chooser is a dead end.
    expect(find.textContaining('No sections exist yet'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>).at(0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Section head (Headmaster, Head of Nursery...)').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('No sections exist yet'), findsOneWidget);

    await tester.tap(find.text('Set up sections'));
    expect(openedStructure, 1);
  });
  testWidgets('a school with two campuses can limit someone to one of them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final (id, name) in [('CAMPUS-N', 'North Campus'), ('CAMPUS-S', 'South Campus')]) {
      await database.upsertLocalRecord(
        tenantId: owner.schoolId,
        entityType: 'campus',
        entityId: id,
        payload: {'id': id, 'name': name},
      );
    }
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OwnerJobsPage(repository: repository, onChanged: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Hauwa Musa');
    await tester.enterText(find.byType(TextField).at(1), 'hauwa@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'Campus Administrator');
    await tester.tap(find.text('Whole school'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All of North Campus').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('All finance duties'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('All finance duties'));
    await tester.scrollUntilVisible(
      find.text('Save assignment'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save assignment'));
    await tester.pumpAndSettle();
    final job = (await repository.load()).single.payload;
    expect(job['campusId'], 'CAMPUS-N');
    expect(job['scope'], 'campus');
    expect(job['sectionId'], isNull);
    expect(find.text('Scope: All of North Campus'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
