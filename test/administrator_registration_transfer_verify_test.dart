import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_registration_repository.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_registration_page.dart';
import 'package:schoolos_app/features/transferverify/data/transfer_verify_network_api.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const admin = SchoolMembership(id: 'm-admin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.administrator);

Map<String, Object?> candidate() => {
      'transferAlertId': 'alert-1',
      'confidence': 'candidate_match',
      'matchedOn': 'guardian_phone',
      'sourceSchoolName': 'Greenwood Academy',
      'status': 'bad_debt',
      'reason': 'withdrew_without_clearance',
      'publishedAt': DateTime.now().toUtc().toIso8601String(),
    };

void main() {
  late AdministratorRegistrationRepository registration;
  late int searches;
  late int changes;

  Future<void> open(WidgetTester tester, FakeServer server) async {
    tester.view.physicalSize = const Size(1400, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      final db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
      await db.initialize();
      final session = SchoolSessionController(store: FakeSessionStore());
      await session.setMemberships([admin]);
      await session.selectSchool(admin);
      registration = AdministratorRegistrationRepository(localDatabase: db, schoolSession: session);
    });
    searches = 0;
    changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TransferVerifyNetworkScope(
            api: TransferVerifyNetworkApi(api: apiFor(server)),
            child: AdministratorRegistrationPage(
              schoolName: 'BrightGate',
              repository: registration,
              onRegistrationChanged: () => changes++,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20 && find.text('Complete registration').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    await tester.enterText(find.widgetWithText(TextField, 'Phone'), '08031234567');
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
  }

  FakeServer serverAnswering(Object? Function() answer, {int status = 200}) => FakeServer((request) async {
        if (request.url.path.endsWith('/network/match/')) {
          searches++;
          return jsonResponse(answer(), status);
        }
        return jsonResponse({}, 404);
      });

  testWidgets('completing a registration runs the check by itself and stops on a possible match', (tester) async {
    await open(tester, serverAnswering(() => {'candidates': [candidate()], 'associations': 1}));

    await tester.tap(find.text('Complete registration'));
    await settle(tester);

    expect(searches, 1);
    expect(find.text('TransferVerify found a possible match'), findsOneWidget);
    expect(find.textContaining('Greenwood Academy'), findsWidgets);

    await tester.tap(find.text('Go back and review'));
    await settle(tester);

    expect(changes, 0, reason: 'nobody is registered until the person has decided');
    expect(find.text('Ask Greenwood Academy to verify'), findsOneWidget);
  });

  testWidgets('the person may still register after seeing the match, without a second search', (tester) async {
    await open(tester, serverAnswering(() => {'candidates': [candidate()], 'associations': 1}));

    await tester.tap(find.text('Complete registration'));
    await settle(tester);
    await tester.tap(find.text('Register anyway'));
    await settle(tester);

    expect(find.text('TransferVerify found a possible match'), findsNothing);
    expect(searches, 1);
  });

  testWidgets('a clean answer does not interrupt the registration', (tester) async {
    await open(tester, serverAnswering(() => {'candidates': [], 'associations': 1}));

    await tester.tap(find.text('Complete registration'));
    await settle(tester);

    expect(searches, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('No matches found for this phone number.'), findsOneWidget);
  });

  testWidgets('a school in no network is told there was nothing to check against', (tester) async {
    await open(tester, serverAnswering(() => {'candidates': [], 'associations': 0}));

    await tester.tap(find.text('Complete registration'));
    await settle(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('has not joined an association network'), findsOneWidget);
    expect(find.text('No matches found for this phone number.'), findsNothing);
  });

  testWidgets('a check that fails is said plainly, never passed off as clear', (tester) async {
    await open(tester, serverAnswering(() => {'code': 'transferverify_error', 'message': 'Down for now.'}, status: 500));

    await tester.tap(find.text('Complete registration'));
    await settle(tester);

    expect(find.text('TransferVerify could not be checked'), findsOneWidget);
    await tester.tap(find.text('Go back and review'));
    await settle(tester);
    expect(changes, 0);
  });
}
