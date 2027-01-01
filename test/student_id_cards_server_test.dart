import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/media/media_api.dart';
import 'package:schoolos_app/core/media/media_local_files.dart';
import 'package:schoolos_app/core/media/media_upload_queue.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_registration_repository.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_registration_models.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_students_models.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_student_profile_page.dart';
import 'package:schoolos_app/features/administrator/presentation/student_id_cards.dart';
import 'package:schoolos_app/features/print/data/designs_api.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const admin = SchoolMembership(
  id: 'membership-admin-001',
  schoolId: 'school-1',
  schoolName: 'BrightGate',
  role: SchoolRole.administrator,
);

final _serverPdf = Uint8List.fromList(utf8.encode('%PDF-1.7 server cards'));

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late AdministratorRegistrationRepository repository;
  late Directory mediaRoot;

  setUp(() async {
    LocalDatabase.blockDemoSeeds = true;
    db = LocalDatabase(
      cipher: PayloadCipher(secureStorage: MemorySecureStorage()),
      databasePath: ':memory:',
    );
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([admin]);
    await session.selectSchool(admin);
    repository = AdministratorRegistrationRepository(localDatabase: db, schoolSession: session);
    mediaRoot = Directory.systemTemp.createTempSync('skulgen_id_cards_test_');
  });

  tearDown(() {
    LocalDatabase.blockDemoSeeds = false;
    db.close();
    try {
      mediaRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<StudentRegistrationRecord> registered() async {
    final draft = (await repository.load()).record;
    final result = await repository.completeRegistration(
      draft.copyWith(
        firstName: 'Amina',
        surname: 'Bello',
        primaryGuardian: 'Sani Bello',
        guardianPhone: '0803 999 8877',
        academicSection: 'Primary',
        proposedClass: 'Primary 1',
      ),
    );
    expect(result.success, isTrue, reason: result.message);
    return result.record!;
  }

  AdministratorStudentRecord row(StudentRegistrationRecord record) => AdministratorStudentRecord(
    id: record.studentId,
    name: record.fullName,
    className: record.proposedClass,
    primaryGuardian: record.primaryGuardian,
    status: AdministratorStudentStatus.active,
    registrationId: record.registrationId,
  );

  group('ID cards from the school server', () {
    late FakeServer server;
    late List<(Uint8List, String)> printed;

    /// What the server says about the ID card paths: a check answer, or a refusal; null goes offline.
    late http.Response? Function(Map<String, Object?> body) checkAnswer;
    late http.Response? Function(Map<String, Object?> body) pdfAnswer;

    http.Response? cards(Map<String, Object?> body, {int issued = 1, int replaced = 0, int withoutPhoto = 0}) =>
        http.Response.bytes(
          _serverPdf,
          200,
          headers: {
            'content-type': 'application/pdf',
            'x-cards': '${(body['registrationIds'] as List).length}',
            'x-cards-issued': '$issued',
            'x-cards-replaced': '$replaced',
            'x-cards-without-photo': '$withoutPhoto',
          },
        );

    setUp(() {
      printed = [];
      checkAnswer = (body) => jsonResponse({
        'cards': (body['registrationIds'] as List).length,
        'same': 0,
        'changed': 1,
        'new': (body['registrationIds'] as List).length - 1,
        'withoutPhoto': 1,
        'expiresOn': ['2027-07-31'],
      });
      pdfAnswer = (body) => cards(body, replaced: 1, withoutPhoto: 1);
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/designs/id-cards/check/') || path.endsWith('/designs/id-cards/pdf/')) {
          final body = Map<String, Object?>.from(jsonDecode(request.body) as Map);
          final answer = path.endsWith('/check/') ? checkAnswer(body) : pdfAnswer(body);
          if (answer == null) throw http.ClientException('No route to the school server.');
          return answer;
        }
        if (request.method == 'GET' && path.endsWith('/assets/')) return jsonResponse({'assets': <Object?>[]});
        if (request.method == 'GET' && path.endsWith('/students/passport/')) {
          return jsonResponse({'code': 'no_passport', 'message': 'No passport photograph yet.'}, 404);
        }
        return jsonResponse({}, 404);
      });
    });

    List<Map<String, Object?>> sent(String path) => [
      for (final request in server.to(path)) Map<String, Object?>.from(jsonDecode(request.body) as Map),
    ];

    /// Lets the real work (the disk, a background isolate) finish, then the screen catch up.
    Future<void> settleReal(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> show(WidgetTester tester, Widget page, {bool designs = true}) async {
      tester.view.physicalSize = const Size(1400, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final queue = MediaUploadQueue(
        database: db,
        schoolSession: session,
        files: MediaLocalFiles(rootDirectory: () async => mediaRoot),
        observeLifecycle: false,
      );
      addTearDown(queue.dispose);
      Widget tree = MediaScope(
        api: MediaApi(api: apiFor(server)),
        queue: queue,
        child: Scaffold(body: page),
      );
      if (designs) {
        tree = DesignsScope(
          api: DesignsApi(api: apiFor(server)),
          child: tree,
        );
      }
      await tester.pumpWidget(MaterialApp(home: tree));
      await settleReal(tester);
    }

    Future<void> profile(WidgetTester tester, StudentRegistrationRecord record, {bool designs = true}) => show(
      tester,
      AdministratorStudentProfilePage(
        schoolName: 'BrightGate',
        student: row(record),
        registrations: repository,
        idCardPrinter: (pdf, name) async => printed.add((pdf, name)),
      ),
      designs: designs,
    );

    testWidgets('the server says what printing changes, then draws the cards for A4 sheets or a card printer', (
      tester,
    ) async {
      final record = await registered();
      await profile(tester, record);
      expect(find.byKey(const ValueKey('student-id-card-replace')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('id-cards-confirm')), findsOneWidget);
      expect(find.text('Print 1 ID card'), findsOneWidget);
      expect(find.textContaining("1 pupil's card has changed: it gets a new card"), findsOneWidget);
      expect(find.textContaining('1 pupil has no passport photograph yet'), findsOneWidget);
      expect(find.text('Valid until 31 July 2027.'), findsOneWidget);
      expect(sent('/designs/id-cards/check/').single['registrationIds'], [record.registrationId]);

      await tester.tap(find.byKey(const ValueKey('id-cards-layout-single')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('id-cards-print')));
      await tester.pumpAndSettle();
      final asked = sent('/designs/id-cards/pdf/').single;
      expect(asked, {
        'registrationIds': [record.registrationId],
        'layout': 'single',
      });
      expect(server.to('/designs/id-cards/pdf/').single.url.queryParameters['membership'], admin.id);
      expect(printed.single.$2, 'ID card - Amina Bello');
      expect(printed.single.$1, _serverPdf);
      expect(server.to('/students/passport/'), isEmpty, reason: 'the server puts the photograph on the card itself');
      expect(
        find.text(
          'ID cards ready: 1 new card, 1 old card replaced, 1 without a passport photograph (a box to paste one in).',
        ),
        findsOneWidget,
      );

      // Cancelling the question prints nothing.
      await tester.pump(const Duration(seconds: 6));
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(server.to('/designs/id-cards/pdf/'), hasLength(1));
      expect(printed, hasLength(1));
    });

    testWidgets('a lost card is replaced: the new one is printed and the lost one is cancelled', (tester) async {
      final record = await registered();
      pdfAnswer = (body) => cards(body, replaced: 1);
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card-replace')));
      await tester.pumpAndSettle();
      expect(find.text('Replace a lost card'), findsOneWidget);
      expect(find.textContaining('scanning it will say it was cancelled'), findsOneWidget);
      await tester.tap(find.text('Replace and print'));
      await tester.pumpAndSettle();
      final asked = sent('/designs/id-cards/pdf/').single;
      expect((asked['layout'], asked['replace']), ('sheet', true));
      expect(printed.single.$2, 'ID card - Amina Bello');
      expect(find.text('ID cards ready: 1 new card, 1 old card cancelled.'), findsOneWidget);
    });

    testWidgets('without the school server the cards are drawn here, and a lost card cannot be replaced', (
      tester,
    ) async {
      final record = await registered();
      await profile(tester, record, designs: false);
      expect(find.byKey(const ValueKey('student-id-card-replace')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await settleReal(tester);
      expect(server.to('/designs/id-cards/check/'), isEmpty);
      expect(printed.single.$2, 'ID card - Amina Bello');
      expect(String.fromCharCodes(printed.single.$1.take(5)), '%PDF-');
      expect(printed.single.$1, isNot(_serverPdf));
    });

    testWidgets('offline, the cards are drawn on this device without a QR code', (tester) async {
      final record = await registered();
      checkAnswer = (_) => null;
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await settleReal(tester);
      expect(find.textContaining('printing the cards without a QR code'), findsOneWidget);
      expect(printed.single.$2, 'ID card - Amina Bello');
      expect(printed.single.$1, isNot(_serverPdf));
      expect(server.to('/designs/id-cards/pdf/'), isEmpty);
    });

    testWidgets('a lost card is not replaced offline', (tester) async {
      final record = await registered();
      checkAnswer = (_) => null;
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card-replace')));
      await settleReal(tester);
      expect(printed, isEmpty, reason: 'a card printed here would not cancel the lost one');
      expect(find.textContaining('Replacing a lost card needs a connection'), findsOneWidget);
      expect(server.to('/students/passport/'), isEmpty);
    });

    testWidgets('a refused replacement says why and prints nothing here', (tester) async {
      final record = await registered();
      checkAnswer = (_) => jsonResponse({'code': 'forbidden', 'message': 'Only the owner and the administrator.'}, 403);
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card-replace')));
      await settleReal(tester);
      expect(printed, isEmpty);
      expect(find.byKey(const ValueKey('id-cards-server-refused')), findsNothing);
      expect(find.text('Only the owner and the administrator.'), findsOneWidget);
    });

    testWidgets('when the server refuses (no expiry date yet), the office may print here without a QR code', (
      tester,
    ) async {
      final record = await registered();
      checkAnswer = (_) => jsonResponse({
        'code': 'rejected',
        'message': 'Choose the date these ID cards stop being valid in the ID card design.',
      }, 422);
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('id-cards-server-refused')), findsOneWidget);
      expect(find.textContaining('Choose the date these ID cards stop being valid'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(printed, isEmpty);

      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('id-cards-on-device')));
      await settleReal(tester);
      expect(printed.single.$2, 'ID card - Amina Bello');
      expect(printed.single.$1, isNot(_serverPdf));
    });

    testWidgets('someone the server does not let print cards gets them drawn here, without being asked', (
      tester,
    ) async {
      final record = await registered();
      checkAnswer = (_) => jsonResponse({'code': 'forbidden', 'message': 'Only the owner and the administrator.'}, 403);
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await settleReal(tester);
      expect(find.byKey(const ValueKey('id-cards-server-refused')), findsNothing);
      expect(printed.single.$2, 'ID card - Amina Bello');
    });

    testWidgets('when the server cannot make the PDF, it says why and nothing is printed', (tester) async {
      final record = await registered();
      pdfAnswer = (_) => jsonResponse({
        'code': 'renderer_unavailable',
        'message': 'PDFs cannot be made on this server just now.',
      }, 503);
      await profile(tester, record);
      await tester.tap(find.byKey(const ValueKey('student-id-card')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('id-cards-print')));
      await tester.pumpAndSettle();
      expect(printed, isEmpty);
      expect(find.textContaining('cannot be made on this server'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('more than 100 pupils come in files of at most 100 cards', (tester) async {
      final pupils = [
        for (var i = 0; i < 150; i++)
          AdministratorStudentRecord(
            id: 'student-$i',
            name: 'Pupil $i',
            className: 'JSS 1A',
            primaryGuardian: 'Guardian $i',
            status: AdministratorStudentStatus.active,
            registrationId: 'reg-$i',
          ),
      ];
      pdfAnswer = (body) => cards(body, issued: (body['registrationIds'] as List).length);
      await show(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => printStudentIdCards(
              context,
              schoolName: 'BrightGate',
              students: pupils,
              registrations: repository,
              printer: (pdf, name) async => printed.add((pdf, name)),
            ),
            child: const Text('Print them'),
          ),
        ),
      );
      await tester.tap(find.text('Print them'));
      await tester.pumpAndSettle();
      expect(
        [for (final body in sent('/designs/id-cards/check/')) (body['registrationIds'] as List).length],
        [100, 50],
      );
      expect(find.text('Print 150 ID cards'), findsOneWidget);
      expect(find.text('They come in 2 files of at most 100 cards.'), findsOneWidget);
      expect(find.textContaining('148 pupils get a card for the first time'), findsOneWidget);
      expect(find.textContaining('2 pupils have no passport photograph yet'), findsOneWidget);
      expect(find.textContaining("2 pupils' cards have changed"), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('id-cards-print')));
      await tester.pumpAndSettle();
      final made = sent('/designs/id-cards/pdf/');
      expect([for (final body in made) (body['registrationIds'] as List).first], ['reg-0', 'reg-100']);
      expect([for (final p in printed) p.$2], ['Student ID cards (part 1 of 2)', 'Student ID cards (part 2 of 2)']);
      expect(find.text('ID cards ready: 150 new cards.'), findsOneWidget);
    });
  });
}
