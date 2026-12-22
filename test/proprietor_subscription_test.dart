import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/appearance/school_appearance_controller.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/billing/data/billing_repository.dart';
import 'package:schoolos_app/features/billing/presentation/billing_scope.dart';
import 'package:schoolos_app/features/proprietor/data/owner_access_scope.dart';
import 'package:schoolos_app/features/proprietor/data/owner_access_source.dart';
import 'package:schoolos_app/features/proprietor/presentation/proprietor_workspace_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/school_plan_fixture.dart';

const owner = SchoolMembership(
  id: '55555555-5555-5555-5555-555555555555',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.proprietor,
  organizationId: '33333333-3333-3333-3333-333333333333',
);

final subscriptionJson = {
  'organizationId': owner.organizationId,
  'status': 'active',
  'accessMode': 'full',
  'canManageBilling': true,
  'entitlements': <String, Object?>{},
  'usage': {'activeSchools': 1, 'billableStudents': 648},
  'plan': {
    'code': 'standard',
    'name': 'Standard',
    'description': 'The standard SkulGen plan.',
    'currency': 'NGN',
    'baseAmountMinor': 0,
    'studentUnitAmountMinor': 50000,
    'billingInterval': 'monthly',
  },
};

void main() {
  Future<void> openMenu(WidgetTester tester, {required bool backend, int daysLeft = 18, bool menu = true}) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = _Database();
    final session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([owner]);
    await session.selectSchool(owner);
    Widget home = ProprietorWorkspacePage(
      membership: owner,
      localDatabase: db,
      schoolSession: session,
      schoolAppearance: SchoolAppearanceController(localDatabase: db, schoolSession: session),
    );
    if (backend) {
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/subscription/')) return jsonResponse(subscriptionJson);
        if (request.url.path.endsWith('/invoices/')) return jsonResponse({'invoices': []});
        if (request.url.path.endsWith('/schools/${owner.schoolId}/plan/')) {
          return jsonResponse(planJson(schoolId: owner.schoolId, daysLeft: daysLeft));
        }
        if (request.url.path.endsWith('/schools/${owner.schoolId}/rewards/')) return jsonResponse(rewardsJson());
        return jsonResponse({}, 404);
      });
      home = BillingScope(repository: BillingRepository(api: apiFor(server)), child: home);
      // A real connected school always has an OwnerAccessSource too (see
      // AppServices.bootstrap) - Access & Activities is never actually absent
      // the way this ordering test needs to place Subscriptions below it.
      home = OwnerAccessScope(repository: _NoopOwnerAccess(), child: home);
    }
    await tester.pumpWidget(MaterialApp(home: home));
    await tester.pump();
    if (!menu) {
      await tester.pumpAndSettle();
      return;
    }
    await tester.tap(find.byTooltip('Owner workspace'));
    await tester.pumpAndSettle();
  }

  testWidgets('offers Subscriptions when there is a server, directly below Access & Activities', (tester) async {
    await openMenu(tester, backend: true);
    expect(find.text('Subscriptions'), findsWidgets);
    final accessY = tester.getTopLeft(find.text('Access & Activities').first).dy;
    final subscriptionsY = tester.getTopLeft(find.text('Subscriptions').first).dy;
    expect(subscriptionsY, greaterThan(accessY));
  });

  testWidgets('stays in the nav on demo data, but says plainly there is no account to bill', (tester) async {
    await openMenu(tester, backend: false);
    expect(find.text('School Life'), findsWidgets);
    expect(find.text('Subscriptions'), findsWidgets);

    await tester.tap(find.text('Subscriptions').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('no connected SkulGen server'), findsOneWidget);
  });

  testWidgets('opening it shows the school plan from the server, in plain words', (tester) async {
    await openMenu(tester, backend: true);
    await tester.tap(find.text('Subscriptions').first);
    await tester.pumpAndSettle();

    expect(find.text('Your SkulGen plan'), findsOneWidget);
    expect(find.text('Free start'), findsOneWidget);
    expect(find.textContaining('18 days left'), findsOneWidget);
    expect(find.text('Wi-Fi clock-in for staff'), findsOneWidget);
    expect(find.text('Free months and invites'), findsOneWidget);
    // None of the old engineering words.
    expect(find.textContaining('billable'), findsNothing);
    expect(find.textContaining('Cadence'), findsNothing);
    expect(find.textContaining('configure'), findsNothing);
  });

  testWidgets('the home screen says when the free start is nearly over, and opens Subscriptions', (tester) async {
    await openMenu(tester, backend: true, daysLeft: 5, menu: false);

    expect(find.textContaining('Your free start ends in 5 days'), findsOneWidget);
    await tester.ensureVisible(find.text('Open Subscriptions'));
    await tester.tap(find.text('Open Subscriptions'));
    await tester.pumpAndSettle();
    expect(find.text('Your SkulGen plan'), findsOneWidget);
  });

  testWidgets('the home screen says nothing about the plan while the free start has weeks left', (tester) async {
    await openMenu(tester, backend: true, menu: false);
    expect(find.textContaining('Your free start ends'), findsNothing);
  });
}

/// Present only so OwnerAccessScope.maybeOf finds something - none of its
/// methods are ever called by the ordering test that uses this.
class _NoopOwnerAccess implements OwnerAccessSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Database implements LocalDatabase {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #getLocalRecord) return Future<LocalRecord?>.value(null);
    if (invocation.memberName == #getLocalRecords) return Future<List<LocalRecord>>.value([]);
    if (invocation.memberName == #pendingCount) return 0;
    return super.noSuchMethod(invocation);
  }
}
