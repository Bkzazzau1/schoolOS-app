import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_store.dart';
import 'package:schoolos_app/features/administrator/data/administrator_academics_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_report_card_repository.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_report_cards_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'print_feature_test.dart' show PrintDatabase, member;

/// A card as the server syncs it: released, with its session and grading key (apps/report_cards serialize_report_card).
Map<String, Object?> cardJson({String state = 'reviewed', String id = 'rc-1', String name = 'Amina Bello'}) => {
      'id': id,
      'studentId': 'STU-$id',
      'studentName': name,
      'admissionNumber': 'ADM-0001',
      'termId': 't1',
      'term': 'Term 1',
      'session': '2026/2027',
      'gradingKey': [
        {'grade': 'A', 'from': 70},
        {'grade': 'F', 'from': 0},
      ],
      'className': 'Primary 5A',
      'section': 'Primary',
      'state': state,
      'subjects': [
        {'classSubjectId': 'cs-1', 'subject': 'Mathematics', 'percent': 75, 'grade': 'A', 'assessmentsIncluded': 2},
      ],
      'overallAverage': 75,
      'overallGrade': 'A',
      'events': <Object?>[],
      'version': 3,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintDatabase database;
  late SchoolSessionController session;
  late AdministratorReportCardRepository repository;

  Future<void> actAs(SchoolRole role) async {
    final who = member(role);
    await session.setMemberships([who]);
    await session.selectSchool(who);
  }

  String stateOf(String id) => database.records['$reportCardEntityType/$id']!.payload['state']! as String;

  setUp(() async {
    LocalDatabase.blockDemoSeeds = true;
    FlutterSecureStorage.setMockInitialValues({});
    database = PrintDatabase();
    session = SchoolSessionController(store: SchoolSessionStore());
    repository = AdministratorReportCardRepository(localDatabase: database, schoolSession: session);
    final admin = member(SchoolRole.administrator);
    await session.setMemberships([admin]);
    await session.selectSchool(admin);
  });
  tearDown(() {
    LocalDatabase.blockDemoSeeds = false;
    session.dispose();
  });

  test('acting on a card keeps its session and grading key on this device', () async {
    database.put(reportCardEntityType, 'rc-1', cardJson());
    final card = ReportCard.fromJson(cardJson());
    expect((await repository.release(card)).success, isTrue);
    final kept = ReportCard.fromJson(database.records['$reportCardEntityType/rc-1']!.payload.cast());
    expect(kept.state, ReportCardState.released);
    expect(kept.session, '2026/2027');
    expect(kept.gradingKey, [('A', 70), ('F', 0)]);
  });

  group('correcting a released card', () {
    test('takes it back as a draft with the reason, waiting for the school server', () async {
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'released'));
      final result = await repository.reopen(ReportCard.fromJson(cardJson(state: 'released')), '  Exam score entered wrongly. ');
      expect(result.success, isTrue);
      expect(result.message, contains('Correction queued'));
      expect(stateOf('rc-1'), 'draft');
      expect(database.records['$reportCardEntityType/rc-1']!.isDirty, isTrue);
      final sent = database.queued.single;
      expect(sent.entityId, 'rc-1');
      expect(sent.payload, {'id': 'rc-1', 'action': 'reopen', 'reason': 'Exam score entered wrongly.'});
    });

    test('needs a reason, a released card, a synced copy and the right person', () async {
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'released'));
      final released = ReportCard.fromJson(cardJson(state: 'released'));
      expect((await repository.reopen(released, '   ')).message, 'Say why the report card needs correcting.');
      expect((await repository.reopen(released, 'x' * 1001)).success, isFalse);
      expect((await repository.reopen(ReportCard.fromJson(cardJson(state: 'reviewed')), 'Wrong score')).success, isFalse);
      database.records.remove('$reportCardEntityType/rc-1');
      expect((await repository.reopen(released, 'Wrong score')).message, contains('Synchronize'));
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'released'));
      await actAs(SchoolRole.teacher);
      expect((await repository.reopen(released, 'Wrong score')).success, isFalse);
      expect(database.queued, isEmpty);
      expect(stateOf('rc-1'), 'released');
    });

    test('a reopened card is listed with the drafts, to submit again', () async {
      database
        ..put(reportCardEntityType, 'rc-1', cardJson(state: 'draft'))
        ..put(reportCardEntityType, 'rc-2', cardJson(state: 'released', id: 'rc-2'));
      final snapshot = await repository.load();
      expect(snapshot.drafts.map((c) => c.id), ['rc-1']);
      expect(snapshot.released.map((c) => c.id), ['rc-2']);
      expect(reportCardEventLabel('reopened'), 'Reopened for correction');
    });
  });

  group('the report cards page', () {
    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AdministratorReportCardsPage(
            repository: repository,
            academics: AdministratorAcademicsRepository(localDatabase: database, schoolSession: session),
            schoolId: member(SchoolRole.administrator).schoolId,
            schoolName: 'BrightGate Academy',
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a draft is submitted from its own list', (tester) async {
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'draft'));
      await open(tester);
      expect(find.text('Drafts · ready to submit'), findsOneWidget);
      await tester.tap(find.byKey(const Key('report-card-Submit-rc-1')));
      await tester.pumpAndSettle();
      expect(database.queued.single.payload, {'id': 'rc-1', 'action': 'submit'});
      expect(find.text('Submission queued for review.'), findsOneWidget);
    });

    testWidgets('correcting asks why, says what happens, and takes the card back', (tester) async {
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'released'));
      await open(tester);
      await tester.tap(find.byKey(const Key('report-card-Correct-rc-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('hides it from the pupil and their parents'), findsOneWidget);
      expect(find.textContaining('every printed copy stop being genuine'), findsOneWidget);

      await tester.tap(find.byKey(const Key('correction-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Say why the report card needs correcting.'), findsOneWidget);
      expect(database.queued, isEmpty);

      await tester.enterText(find.byKey(const Key('correction-reason')), 'The exam score was entered wrongly.');
      await tester.tap(find.byKey(const Key('correction-confirm')));
      await tester.pumpAndSettle();
      expect(database.queued.single.payload['action'], 'reopen');
      expect(find.textContaining('Correction queued'), findsOneWidget);
      expect(stateOf('rc-1'), 'draft');
    });

    testWidgets('cancelling changes nothing', (tester) async {
      database.put(reportCardEntityType, 'rc-1', cardJson(state: 'released'));
      await open(tester);
      await tester.tap(find.byKey(const Key('report-card-Correct-rc-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(database.queued, isEmpty);
      expect(stateOf('rc-1'), 'released');
    });

    testWidgets('any released card can be found to correct, not only the ten newest', (tester) async {
      for (var i = 0; i < 12; i++) {
        database.put(reportCardEntityType, 'rc-$i', {
          ...cardJson(state: 'released', id: 'rc-$i', name: i == 0 ? 'Zainab Ɗanjuma' : 'Pupil $i'),
          'releasedAt': '2026-12-${(10 + i).toString().padLeft(2, '0')}T10:00:00Z',
        });
      }
      await open(tester);
      expect(find.text('Zainab Ɗanjuma · Primary 5A'), findsNothing, reason: 'the oldest of twelve');
      await tester.enterText(find.byKey(const Key('released-search')), 'zainab');
      await tester.pumpAndSettle();
      expect(find.text('Zainab Ɗanjuma · Primary 5A'), findsOneWidget);
      expect(find.byKey(const Key('report-card-Correct-rc-0')), findsOneWidget);
    });
  });
}
