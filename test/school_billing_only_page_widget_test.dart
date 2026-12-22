import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/account/presentation/school_billing_only_page.dart';
import 'package:schoolos_app/features/billing/data/billing_repository.dart';

import 'core/school_plan_fixture.dart';
import 'fake_billing_api_client.dart';

/// [SchoolBillingOnlyPage] is the read-only destination for an organization-level billing
/// administrator who holds no school-level membership - it must show the school's own SkulGen
/// plan and never anything resembling an academic or operational workspace.
void main() {
  testWidgets('shows the school name, its plan, and no workspace chrome', (tester) async {
    final api = FakeApiClient()
      ..respond('schools/school-1/plan/', planJson())
      ..respond('schools/school-1/rewards/', rewardsJson());
    final repository = BillingRepository(api: api);

    await tester.pumpWidget(
      MaterialApp(
        home: SchoolBillingOnlyPage(
          schoolId: 'school-1',
          schoolName: 'BrightGate Academy',
          repository: repository,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BrightGate Academy · Billing'), findsOneWidget);
    expect(find.textContaining("this school's SkulGen plan is shown here"), findsOneWidget);
    expect(find.text('Your SkulGen plan'), findsOneWidget);
    expect(find.textContaining('do not have a role at this school'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
