import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/server_confirm.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_staff_repository.dart';
import 'package:schoolos_app/features/proprietor/data/proprietor_structure_demo_data.dart';
import 'package:schoolos_app/features/proprietor/data/proprietor_structure_repository.dart';
import 'package:schoolos_app/features/proprietor/domain/proprietor_structure_models.dart';
import 'package:schoolos_app/features/proprietor/presentation/proprietor_structure_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const owner = SchoolMembership(
  id: '55555555-5555-5555-5555-555555555555',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.proprietor,
);

const principal = SchoolMembership(
  id: '88888888-8888-8888-8888-888888888888',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.principal,
);

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;

  /// The order in which the "server" was sent things, and what it says to each.
  final sent = <String>[];
  late String Function(SyncQueueItem item) serverSays;

  ServerConfirm confirm() => ServerConfirm(
        database: db,
        syncNow: () async {
          for (final item in db.syncQueueItems(tenantId: owner.schoolId).where((i) => i.status == SyncMutationStatus.pending)) {
            db.markMutationSyncing(item.id);
            sent.add('${item.entityType}:${item.entityId}');
            final answer = serverSays(item);
            if (answer == 'ok') {
              db.markMutationSynced(item.id, serverVersion: 1);
            } else {
              db.markMutationFailed(item.id, answer);
            }
          }
        },
      );

  setUp(() async {
    sent.clear();
    serverSays = (_) => 'ok';
    LocalDatabase.blockDemoSeeds = true;
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([owner, principal]);
    await session.selectSchool(owner);
  });

  tearDown(() {
    LocalDatabase.blockDemoSeeds = false;
    db.close();
  });

  ProprietorStructureRepository repo() => ProprietorStructureRepository(localDatabase: db, schoolSession: session, confirm: confirm());

  group('sample records with a server', () {
    test('a sample (not an edit, never downloaded) is not written; everything real is', () async {
      await db.upsertLocalRecord(tenantId: owner.schoolId, entityType: 'school_event', entityId: 'sample', payload: {'a': 1});
      await db.upsertLocalRecord(tenantId: owner.schoolId, entityType: 'school_event', entityId: 'edit', payload: {'a': 1}, isDirty: true);
      await db.upsertLocalRecord(tenantId: owner.schoolId, entityType: 'school_event', entityId: 'downloaded', payload: {'a': 1}, serverVersion: 3);
      await db.upsertLocalRecord(tenantId: owner.schoolId, entityType: '_access_snapshot', entityId: 'm', payload: {'a': 1});
      final kept = (await db.getLocalRecords(tenantId: owner.schoolId, entityType: 'school_event')).map((r) => r.entityId).toSet();
      expect(kept, {'edit', 'downloaded'});
      expect(await db.getLocalRecord(tenantId: owner.schoolId, entityType: '_access_snapshot', entityId: 'm'), isNotNull);
    });

    test('without a server samples are written as before', () async {
      LocalDatabase.blockDemoSeeds = false;
      await db.upsertLocalRecord(tenantId: owner.schoolId, entityType: 'school_event', entityId: 'sample', payload: {'a': 1});
      expect(await db.getLocalRecord(tenantId: owner.schoolId, entityType: 'school_event', entityId: 'sample'), isNotNull);
    });
  });

  group('the structure with a server', () {
    test('an empty school asks the owner to set it up, instead of showing sample sections', () async {
      final snapshot = await repo().load();
      expect(snapshot.needsSetup, isTrue);
      expect(snapshot.sections, isEmpty);
      expect(snapshot.leaders, isEmpty);
      expect(await db.getLocalRecords(tenantId: owner.schoolId, entityType: 'academic_section'), isEmpty);
    });

    test('setting up creates the standard sections with nobody appointed yet - never fake leaders', () async {
      final result = await repo().setUpStandardStructure();
      expect(result.success, isTrue);
      expect(sent.where((s) => s.startsWith('academic_section:')).length, standardAcademicSections.length);
      expect(sent.any((s) => s.startsWith('leadership_appointment:')), isFalse); // nobody to appoint yet

      final after = await repo().load();
      expect((after.needsSetup, after.sections.length, after.leaders.length), (false, standardAcademicSections.length, 0));
      for (final section in after.sections) {
        expect(section.leaderName, isEmpty, reason: 'a brand-new real section must start with nobody appointed');
      }
      expect(after.campuses.single.name, 'Main Campus'); // never the old hardcoded "Kaduna Campus"
      expect(db.syncQueueItems(tenantId: owner.schoolId), isEmpty);
    });

    test('it stops at the first refusal, says why, and leaves nothing half-made on the device', () async {
      serverSays = (item) => item.entityId == standardAcademicSections[1].id ? 'The section name is required.' : 'ok';
      final result = await repo().setUpStandardStructure();
      expect((result.success, result.message), (false, 'The section name is required.'));
      final sections = await db.getLocalRecords(tenantId: owner.schoolId, entityType: 'academic_section');
      expect(sections.map((r) => r.entityId), [standardAcademicSections.first.id]);
      expect(db.syncQueueItems(tenantId: owner.schoolId), isEmpty);
    });

    test('only the owner can set it up', () async {
      await session.selectSchool(principal);
      final result = await repo().setUpStandardStructure();
      expect(result.success, isFalse);
      expect(sent, isEmpty);
    });

    Future<ProprietorStructureRepository> setUpFirst() async {
      await repo().setUpStandardStructure();
      sent.clear();
      return repo();
    }

    /// Setup alone leaves a section with nobody appointed - these tests need a real
    /// Section Head on the books first, appointed through the normal flow (never a
    /// made-up seed), before they can test a deputy reporting to one or a replacement.
    Future<(ProprietorStructureRepository, AcademicSection)> setUpWithHead() async {
      final structure = await setUpFirst();
      final section = (await structure.load()).sections.first;
      final title = switch (section.stage) {
        'Primary' => 'Headmaster / Headmistress',
        'Secondary' => 'Principal',
        _ => 'Head Teacher',
      };
      final appointed = await structure.appoint(
        section: section, person: 'Mrs. First Head', level: LeadershipLevel.sectionHead, title: title,
      );
      expect(appointed.success, isTrue);
      sent.clear();
      return (structure, section);
    }

    test('an appointment is sent at once, and a refusal is shown with nothing kept', () async {
      final (structure, section) = await setUpWithHead();
      final snapshot = await structure.load();
      final manager = snapshot.leaders.firstWhere((l) => l.sectionId == section.id && l.level == LeadershipLevel.sectionHead);

      serverSays = (_) => 'Choose a reporting manager from the same section: its head or a deputy.';
      final refused = await structure.appoint(
        section: section, person: 'Mr. New', level: LeadershipLevel.deputy, title: 'Deputy', reportsTo: manager.id,
      );
      expect((refused.success, refused.message), (false, 'Choose a reporting manager from the same section: its head or a deputy.'));
      expect((await structure.load()).leaders.length, snapshot.leaders.length);      // no phantom post

      serverSays = (_) => 'ok';
      final accepted = await structure.appoint(
        section: section, person: 'Mr. New', level: LeadershipLevel.deputy, title: 'Deputy', reportsTo: manager.id,
      );
      expect(accepted.success, isTrue);
      expect((await structure.load()).leaders.length, snapshot.leaders.length + 1);
    });

    test('a section with nobody appointed gets its first head from the head box, and its card shows the name', () async {
      final structure = await setUpFirst();
      final section = (await structure.load()).sections.firstWhere((s) => s.id == 'secondary');
      final result = await structure.replaceSectionHead(section: section, person: 'Mr. Ikram Bashir');
      expect((result.success, result.message), (true, 'Mr. Ikram Bashir is now the Principal of Secondary School.'));
      expect(sent, ['leadership_appointment:L-001', 'academic_section:secondary']);
      final after = await structure.load();
      final head = after.leaders.single;
      expect((head.person, head.title, head.level, head.sectionId), ('Mr. Ikram Bashir', 'Principal', LeadershipLevel.sectionHead, 'secondary'));
      expect(after.sections.firstWhere((s) => s.id == 'secondary').leaderName, 'Mr. Ikram Bashir');
    });

    test('a head appointed from the form also goes on the section; a refused one leaves the section alone', () async {
      final structure = await setUpFirst();
      final section = (await structure.load()).sections.firstWhere((s) => s.id == 'primary');
      serverSays = (item) => item.entityType == 'leadership_appointment' ? 'That section does not exist.' : 'ok';
      final refused = await structure.appoint(section: section, person: 'Mrs. Head', level: LeadershipLevel.sectionHead, title: 'Headmistress');
      expect((refused.success, refused.message), (false, 'That section does not exist.'));
      expect(sent, ['leadership_appointment:L-001']); // the section was never touched
      expect((await structure.load()).sections.firstWhere((s) => s.id == 'primary').leaderName, '');

      serverSays = (_) => 'ok';
      final appointed = await structure.appoint(section: section, person: 'Mrs. Head', level: LeadershipLevel.sectionHead, title: 'Headmistress');
      expect(appointed.success, isTrue);
      expect((await structure.load()).sections.firstWhere((s) => s.id == 'primary').leaderName, 'Mrs. Head');
    });

    test('every post has a title to start from', () {
      final secondary = standardAcademicSections.firstWhere((s) => s.id == 'secondary');
      final nursery = standardAcademicSections.firstWhere((s) => s.id == 'nursery');
      expect(ProprietorStructureRepository.suggestedTitle(secondary, LeadershipLevel.sectionHead), 'Principal');
      expect(ProprietorStructureRepository.suggestedTitle(secondary, LeadershipLevel.deputy), 'Vice Principal');
      expect(ProprietorStructureRepository.suggestedTitle(nursery, LeadershipLevel.deputy), 'Assistant Head Teacher');
      expect(ProprietorStructureRepository.suggestedTitle(nursery, LeadershipLevel.hod), 'Head of Department');
    });

    test('each stage head has its own title: Headmaster or Headmistress for Primary, Head of Nursery', () {
      AcademicSection section(String stage, {String title = '', String leader = ''}) => AcademicSection(
            id: stage.toLowerCase(), name: '$stage School', stage: stage, campusId: '', leaderTitle: title,
            leaderName: leader, classes: 0,
          );
      final nursery = standardAcademicSections.firstWhere((s) => s.id == 'nursery');
      final primary = standardAcademicSections.firstWhere((s) => s.id == 'primary');
      expect(ProprietorStructureRepository.headTitleFor(nursery), 'Head of Nursery');
      expect(ProprietorStructureRepository.headTitleChoices(nursery), ['Head of Nursery']);
      expect(ProprietorStructureRepository.defaultHeadTitle(nursery), 'Head of Nursery');
      // "Head Teacher" was the old default for a nursery; Early Years is a nursery too.
      expect(ProprietorStructureRepository.headTitleFor(section('Nursery', title: 'Head Teacher')), 'Head of Nursery');
      expect(ProprietorStructureRepository.headTitleFor(section('Early Years')), 'Head of Nursery');

      expect(ProprietorStructureRepository.headTitleFor(primary), 'Headmaster / Headmistress');
      expect(ProprietorStructureRepository.headTitleChoices(primary), ['Headmaster', 'Headmistress']);
      expect(ProprietorStructureRepository.defaultHeadTitle(primary), isNull); // the owner says which
      // A stored title with nobody appointed is only a default; an appointed head keeps theirs.
      expect(ProprietorStructureRepository.headTitleFor(section('Primary', title: 'Headmistress')), 'Headmaster / Headmistress');
      final appointed = section('Primary', title: 'Headmaster', leader: 'Mr. Musa');
      expect(ProprietorStructureRepository.headTitleFor(appointed), 'Headmaster');
      expect(ProprietorStructureRepository.defaultHeadTitle(appointed), 'Headmaster');

      expect(ProprietorStructureRepository.headTitleChoices(section('Secondary', title: 'Principal')), ['Principal']);
    });

    test('a Primary head is appointed as its Headmaster or its Headmistress, never both', () async {
      final structure = await setUpFirst();
      final primary = (await structure.load()).sections.firstWhere((s) => s.id == 'primary');
      final unsaid = await structure.replaceSectionHead(section: primary, person: 'Mrs. Hauwa Sule');
      expect((unsaid.success, unsaid.message), (false, 'Choose Headmaster or Headmistress first.'));
      expect(sent, isEmpty);
      final both = await structure.appoint(
        section: primary, person: 'Mrs. Hauwa Sule', level: LeadershipLevel.sectionHead, title: 'Headmaster / Headmistress',
      );
      expect((both.success, both.message), (false, 'Say whether they are the Headmaster or the Headmistress.'));

      final result = await structure.replaceSectionHead(section: primary, person: 'Mrs. Hauwa Sule', title: 'Headmistress');
      expect((result.success, result.message), (true, 'Mrs. Hauwa Sule is now the Headmistress of Primary School.'));
      final after = await structure.load();
      expect(after.leaders.single.title, 'Headmistress');
      expect(after.sections.firstWhere((s) => s.id == 'primary').leaderTitle, 'Headmistress');

      final nursery = after.sections.firstWhere((s) => s.id == 'nursery');
      final head = await structure.replaceSectionHead(section: nursery, person: 'Mrs. Mary Daniel');
      expect(head.message, 'Mrs. Mary Daniel is now the Head of Nursery.');
    });

    test('replacing a head sends the appointment first and then the section', () async {
      final (structure, section) = await setUpWithHead();
      final result = await structure.replaceSectionHead(section: section, person: 'Mrs. Amina Yusuf');
      expect(result.success, isTrue);
      expect(sent.map((s) => s.split(':').first), ['leadership_appointment', 'academic_section']);
    });

    test('setting up creates the real campus before any section that references it', () async {
      final result = await repo().setUpStandardStructure();
      expect(result.success, isTrue);
      final firstCampus = sent.indexWhere((s) => s.startsWith('campus:'));
      final firstSection = sent.indexWhere((s) => s.startsWith('academic_section:'));
      expect(firstCampus, lessThan(firstSection));

      final after = await repo().load();
      expect(after.campuses.length, standardCampuses.length);
      for (final section in after.sections) {
        expect(section.campusId, isNotEmpty);
      }
    });

    test('the owner can add, and later rename, a real campus', () async {
      final structure = await setUpFirst();
      final added = await structure.saveCampus(name: 'Zaria Campus');
      expect(added.success, isTrue);
      final afterAdd = await structure.load();
      final created = afterAdd.campuses.singleWhere((c) => c.name == 'Zaria Campus');

      final renamed = await structure.saveCampus(id: created.id, name: 'Zaria Main Campus');
      expect(renamed.success, isTrue);
      final afterRename = await structure.load();
      expect(afterRename.campuses.where((c) => c.id == created.id).single.name, 'Zaria Main Campus');
      expect(afterRename.campuses.length, afterAdd.campuses.length); // a rename, not a second campus
    });

    test('only the owner may add or rename a campus', () async {
      await setUpFirst();
      await session.selectSchool(principal);
      final result = await ProprietorStructureRepository(localDatabase: db, schoolSession: session, confirm: confirm())
          .saveCampus(name: 'Zaria Campus');
      expect(result.success, isFalse);
    });

    test('a campus needs a real name', () async {
      final structure = await setUpFirst();
      final result = await structure.saveCampus(name: '   ');
      expect(result.success, isFalse);
    });

    test('a section can be assigned to a real campus, reassigned, or cleared', () async {
      final structure = await setUpFirst();
      final section = (await structure.load()).sections.first;
      final zaria = await structure.saveCampus(name: 'Zaria Campus');
      expect(zaria.success, isTrue);
      final zariaCampus = (await structure.load()).campuses.singleWhere((c) => c.name == 'Zaria Campus');

      final assigned = await structure.assignCampus(section, zariaCampus.id);
      expect(assigned.success, isTrue);
      expect((await structure.load()).sections.singleWhere((s) => s.id == section.id).campusId, zariaCampus.id);

      final cleared = await structure.assignCampus(section, '');
      expect(cleared.success, isTrue);
      expect((await structure.load()).sections.singleWhere((s) => s.id == section.id).campusId, isEmpty);
    });
  });

  group('the structure screen with a server', () {
    testWidgets('an empty school sees the set-up card, and setting up shows the structure', (tester) async {
      // The test font is much wider than the real one, so parts of the full page report an overflow
      // that does not happen on a device. What matters here is what the page shows and does.
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!details.exceptionAsString().contains('overflowed')) original?.call(details);
      };
      addTearDown(() => FlutterError.onError = original);
      tester.view.physicalSize = const Size(1800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final structure = repo();
      var changed = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ProprietorStructurePage(
            schoolName: 'BrightGate',
            repository: structure,
            onActionRequested: (_) {},
            onStructureChanged: () => changed++,
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.textContaining('Set up BrightGate'), findsOneWidget);
      expect(find.text('Use the standard sections'), findsOneWidget);

      await tester.tap(find.text('Use the standard sections'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Use the standard sections'), findsNothing);
      expect(find.text(standardAcademicSections.first.name), findsWidgets);
      expect(find.text('Not yet appointed'), findsWidgets); // never a fake leader name
      expect(changed, 1);
    });

    testWidgets('a section with nobody appointed offers its head, with a title ready, and picking someone appoints them', (tester) async {
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!details.exceptionAsString().contains('overflowed')) original?.call(details);
      };
      addTearDown(() => FlutterError.onError = original);
      tester.view.physicalSize = const Size(1800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await db.upsertLocalRecord(
        tenantId: owner.schoolId,
        entityType: AdministratorStaffRepository.directoryEntityType,
        entityId: 's1',
        payload: {'id': 's1', 'name': 'Mr. Ikram Bashir', 'role': 'Teacher', 'section': 'Secondary', 'fileStatus': 'Complete'},
        serverVersion: 1,
      );
      final structure = repo();
      await tester.runAsync(() => structure.setUpStandardStructure());
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ProprietorStructurePage(schoolName: 'BrightGate', repository: structure, onActionRequested: (_) {}, onStructureChanged: () {}),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();

      // Secondary is selected: no head yet, so the form is on Section Head with its title filled in.
      expect(find.text('Appoint the Principal'), findsOneWidget);
      expect(find.text('Section Head'), findsWidgets);
      expect(find.widgetWithText(TextFormField, 'Principal'), findsOneWidget);

      await tester.tap(find.text('Appoint the Principal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mr. Ikram Bashir').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Mr. Ikram Bashir is now the Principal of Secondary School.'), findsOneWidget);
      expect(find.text('Replace section head'), findsOneWidget);
      // With a head, the form moves on to a deputy, titled to match.
      expect(find.widgetWithText(TextFormField, 'Vice Principal'), findsOneWidget);
    });

    testWidgets('the Primary head card asks Headmaster or Headmistress before the person', (tester) async {
      final original = FlutterError.onError;
      FlutterError.onError = (details) {
        if (!details.exceptionAsString().contains('overflowed')) original?.call(details);
      };
      addTearDown(() => FlutterError.onError = original);
      tester.view.physicalSize = const Size(1800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await db.upsertLocalRecord(
        tenantId: owner.schoolId,
        entityType: AdministratorStaffRepository.directoryEntityType,
        entityId: 's1',
        payload: {'id': 's1', 'name': 'Mrs. Hauwa Sule', 'role': 'Teacher', 'section': 'Primary', 'fileStatus': 'Complete'},
        serverVersion: 1,
      );
      final structure = repo();
      await tester.runAsync(() => structure.setUpStandardStructure());
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ProprietorStructurePage(schoolName: 'BrightGate', repository: structure, onActionRequested: (_) {}, onStructureChanged: () {}),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();
      await tester.tap(find.text('Primary School').first);
      await tester.pump();

      expect(find.text('Headmaster / Headmistress'), findsWidgets);
      expect(find.text('Choose Headmaster or Headmistress first.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('head-title-Headmistress')));
      await tester.pump();
      expect(find.text('Choose Headmaster or Headmistress first.'), findsNothing);

      await tester.tap(find.text('Appoint the Headmistress'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mrs. Hauwa Sule').last);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Mrs. Hauwa Sule is now the Headmistress of Primary School.'), findsOneWidget);
      final primary = (await tester.runAsync(() => structure.load()))!.sections.firstWhere((s) => s.id == 'primary');
      expect((primary.leaderTitle, primary.leaderName), ('Headmistress', 'Mrs. Hauwa Sule'));
    });

    testWidgets('a refusal while setting up is shown on the card', (tester) async {
      tester.view.physicalSize = const Size(1800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      serverSays = (_) => 'Only the owner can change the structure.';
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ProprietorStructurePage(schoolName: 'BrightGate', repository: repo(), onActionRequested: (_) {}, onStructureChanged: () {}),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.tap(find.text('Use the standard sections'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      expect(find.text('Only the owner can change the structure.'), findsOneWidget);
      expect(find.text('Use the standard sections'), findsOneWidget);          // it can be tried again
    });
  });

  group('who can be appointed', () {
    // serverVersion simulates a record actually downloaded from the server - without it,
    // blockDemoSeeds treats an un-dirty write as a throwaway sample and never stores it
    // (see the "sample records with a server" tests above).
    Future<void> addStaff(String id, String name) => db.upsertLocalRecord(
          tenantId: owner.schoolId,
          entityType: AdministratorStaffRepository.directoryEntityType,
          entityId: id,
          payload: {'id': id, 'name': name, 'role': 'Teacher', 'section': 'Secondary', 'fileStatus': 'Complete'},
          serverVersion: 1,
        );

    test('with a server, only this school\'s own real staff - never the fixed demo names', () async {
      await addStaff('s1', 'Mrs. Real Teacher');
      await addStaff('s2', 'Mr. Another Teacher');
      final people = await repo().people();
      expect(people, ['Mr. Another Teacher', 'Mrs. Real Teacher']); // sorted
      expect(people.any(proprietorStructurePeople.contains), isFalse);
    });

    test('with a server and no staff yet, nobody can be appointed', () async {
      expect(await repo().people(), isEmpty);
    });

    test('without a server (the offline demo), the illustrative names are used', () async {
      LocalDatabase.blockDemoSeeds = false;
      expect(await repo().people(), proprietorStructurePeople);
    });
  });
}
