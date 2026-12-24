import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/appearance/school_appearance_controller.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/proprietor/data/owner_access_scope.dart';
import 'package:schoolos_app/features/proprietor/data/owner_access_source.dart';
import 'package:schoolos_app/features/proprietor/presentation/proprietor_workspace_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const owner = SchoolMembership(
  id: '55555555-5555-5555-5555-555555555555',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.proprietor,
);

void main() {
  testWidgets('Staff & HR\'s "Assign a job" opens Jobs & Delegation, and its back button returns there',
      (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    addTearDown(db.close);
    final session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([owner]);
    await session.selectSchool(owner);
    await tester.pumpWidget(MaterialApp(
      home: OwnerAccessScope(
        repository: _NoopOwnerAccess(),
        child: ProprietorWorkspacePage(
          membership: owner,
          localDatabase: db,
          schoolSession: session,
          schoolAppearance: SchoolAppearanceController(localDatabase: db, schoolSession: session),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byTooltip('Owner workspace'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Staff & HR').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Assign a job'));
    await tester.tap(find.text('Assign a job'));
    await tester.pumpAndSettle();
    expect(find.text('Jobs & Delegation'), findsWidgets);

    await tester.tap(find.text('Back to Staff & HR'));
    await tester.pumpAndSettle();
    expect(find.text('Assign a job'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _NoopOwnerAccess implements OwnerAccessSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
