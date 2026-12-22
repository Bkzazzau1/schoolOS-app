import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/network/api_exceptions.dart';
import 'package:schoolos_app/features/billing/data/billing_repository.dart';
import 'package:schoolos_app/features/billing/domain/school_plan.dart';
import 'package:schoolos_app/features/billing/domain/subscription_checkout_policy.dart';
import 'package:schoolos_app/features/billing/presentation/rewards_card.dart';
import 'package:schoolos_app/features/billing/presentation/school_plan_card.dart';
import 'package:schoolos_app/features/billing/presentation/school_plan_notice.dart';

import 'core/school_plan_fixture.dart';
import 'fake_billing_api_client.dart';

Map<String, Object?> bill({String status = 'open', String cadence = 'term', int amount = 4000000}) => {
      'id': 'bill-1',
      'number': 'SG-0001',
      'status': status,
      'cadence': cadence,
      'amountMinor': amount,
      'currency': 'NGN',
      'periodStart': '2027-01-09T10:00:00+00:00',
      'periodEnd': '2027-05-09T10:00:00+00:00',
      'issuedAt': '2026-12-22T10:00:00+00:00',
      'paidAt': status == 'paid' ? '2026-12-22T10:05:00+00:00' : null,
      'rewards': const [],
    };

Map<String, Object?> attempt({String status = 'pending'}) => {
      'id': 'pay-1',
      'provider': 'paystack',
      'reference': 'ref-1',
      'status': status,
      'amountMinor': 4000000,
      'currency': 'NGN',
      'checkoutUrl': 'https://checkout.paystack.com/abc',
      'createdAt': '2026-12-22T10:00:00+00:00',
    };

void main() {
  tearDown(() => debugSubscriptionCheckoutAllowedOverride = null);

  Future<FakeApiClient> show(
    WidgetTester tester,
    Map<String, Object?> plan, {
    bool canCheckout = true,
    List<Uri>? opened,
  }) async {
    debugSubscriptionCheckoutAllowedOverride = canCheckout;
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApiClient()..respond('schools/school-1/plan/', plan);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: SchoolPlanCard(
            schoolId: 'school-1',
            repository: BillingRepository(api: api),
            openLink: (url) async {
              opened?.add(url);
              return true;
            },
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return api;
  }

  group('SchoolPlanCard in the web app', () {
    testWidgets('a free start shows the days left, the school price per term and per year, and what locks later',
        (tester) async {
      await show(tester, planJson());

      expect(find.text('Free start'), findsOneWidget);
      expect(find.textContaining('18 days left'), findsOneWidget);
      expect(find.textContaining('you can pay at any time'), findsOneWidget);
      expect(find.textContaining('For 80 students'), findsOneWidget);
      expect(find.text('₦40,000'), findsWidgets);
      expect(find.text('₦108,000'), findsWidgets);
      expect(find.textContaining('You save ₦12,000'), findsOneWidget);
      expect(find.text('Pay ₦40,000 now'), findsOneWidget);
      for (final label in ['Wi-Fi clock-in for staff', 'Making report cards', 'Printing ID cards']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('Parents paying school fees'), findsWidgets);
      expect(find.textContaining('gate terminals are not included'), findsOneWidget);
    });

    testWidgets('choosing a year changes what is paid, and paying opens Paystack', (tester) async {
      final opened = <Uri>[];
      final api = await show(tester, planJson(), opened: opened);
      api.respondWith('schools/school-1/plan/pay/', (call) {
        expect((call.body as Map)['cadence'], 'year');
        return {'paid': false, 'invoice': bill(cadence: 'year', amount: 10800000), 'payment': attempt()};
      });

      await tester.tap(find.text('Per year'));
      await tester.pumpAndSettle();
      expect(find.text('Pay ₦108,000 now'), findsOneWidget);

      await tester.tap(find.text('Pay ₦108,000 now'));
      await tester.pumpAndSettle();
      expect(opened.single.toString(), 'https://checkout.paystack.com/abc');
      expect(find.textContaining('Paystack is open'), findsOneWidget);
    });

    testWidgets('a payment already started can be continued or checked', (tester) async {
      final api = await show(
        tester,
        planJson(pending: {'invoice': bill(), 'reference': 'ref-1', 'checkoutUrl': 'https://checkout.paystack.com/abc'}),
      );
      api.respond('schools/school-1/plan/check/', {'paid': true, 'invoice': bill(status: 'paid'), 'payment': attempt(status: 'succeeded')});

      expect(find.text('Continue payment'), findsOneWidget);
      api.respond('schools/school-1/plan/', planJson(state: 'paid'));
      await tester.tap(find.text("I've paid: check"));
      await tester.pumpAndSettle();

      expect(find.text('Payment received. Thank you!'), findsOneWidget);
      expect(find.textContaining('Your plan is paid until'), findsOneWidget);
    });

    testWidgets('free months that cover the whole bill are used instead of paying', (tester) async {
      final api = await show(tester, planJson(rewardsMinor: 4000000));
      api.respond('schools/school-1/plan/pay/', {'paid': true, 'invoice': bill(status: 'paid', amount: 0), 'payment': null});

      expect(find.textContaining('take ₦40,000 off: you pay ₦0'), findsOneWidget);
      await tester.tap(find.text('Use my free months'));
      await tester.pumpAndSettle();
      expect(find.text('Paid with your free months. Thank you!'), findsOneWidget);
    });

    testWidgets('says so plainly while SkulGen cannot take payment yet, with no pay button', (tester) async {
      await show(tester, planJson(paymentsAvailable: false));
      expect(find.textContaining('Paying online is not switched on yet'), findsOneWidget);
      expect(find.textContaining('Pay ₦'), findsNothing);
    });

    testWidgets('after the free start, locked features carry a lock', (tester) async {
      await show(tester, planJson(state: 'unpaid', daysLeft: 0, locked: true));
      expect(find.text('Not paid'), findsOneWidget);
      expect(find.textContaining('locked until the plan is paid'), findsOneWidget);
      expect(find.byIcon(Icons.lock_rounded), findsNWidgets(5));
    });

    testWidgets('a school SkulGen does not charge is told so, and offered nothing to pay', (tester) async {
      await show(tester, planJson(state: 'complimentary', complimentary: true));
      expect(find.textContaining('SkulGen does not charge this school'), findsOneWidget);
      expect(find.textContaining('Pay ₦'), findsNothing);
    });

    testWidgets('a server refusal is shown in its own words', (tester) async {
      debugSubscriptionCheckoutAllowedOverride = true;
      final api = FakeApiClient()..fail('schools/school-1/plan/', const ApiException(403, 'You cannot see this plan.'));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SchoolPlanCard(schoolId: 'school-1', repository: BillingRepository(api: api))),
      ));
      await tester.pumpAndSettle();
      expect(find.text('You cannot see this plan.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('SchoolPlanCard in the Android app', () {
    testWidgets('shows no prices, no pay button and no pointer to paying elsewhere', (tester) async {
      await show(tester, planJson(), canCheckout: false);

      expect(find.text('Payment is not available in the Android app.'), findsOneWidget);
      expect(find.textContaining('₦'), findsNothing);
      expect(find.textContaining('Pay '), findsNothing);
      expect(find.textContaining('pay at any time'), findsNothing);
      expect(find.textContaining('skulgen.com'), findsNothing);
      // What locks is still shown, so the owner is not surprised.
      expect(find.text('Wi-Fi clock-in for staff'), findsOneWidget);
    });
  });

  group('the home screen notice', () {
    SchoolPlan plan(Map<String, Object?> json) => SchoolPlan.fromJson(json);

    test('only when locks are on and the free start ends within a week, or features are locked', () {
      expect(plan(planJson(daysLeft: 18)).needsAttention, isFalse);
      expect(plan(planJson(daysLeft: 7)).needsAttention, isTrue);
      expect(plan(planJson(daysLeft: 3, locksOn: false)).needsAttention, isFalse);
      expect(plan(planJson(state: 'unpaid', locked: true)).needsAttention, isTrue);
      expect(plan(planJson(state: 'paid')).needsAttention, isFalse);
    });

    test('reads naturally, and never mentions paying where it may not', () {
      final soon = plan(planJson(daysLeft: 1));
      final web = noticeText(soon, canPay: true);
      expect(web.title, startsWith('Your free start ends tomorrow'));
      expect(web.body, contains('Pay now so that Wi-Fi clock-in for staff, making report cards'));
      expect(web.body, contains('and parents ordering from the school store stay open'));

      final android = noticeText(soon, canPay: false);
      expect(android.body.toLowerCase(), isNot(contains('pay')));
      expect(android.body, startsWith('When it ends, Wi-Fi clock-in for staff'));

      final locked = noticeText(plan(planJson(state: 'unpaid', locked: true)), canPay: false);
      expect(locked.title, 'Some features are locked');
      expect(locked.body.toLowerCase(), isNot(contains('paid')));
    });

    testWidgets('takes no space when the plan cannot be loaded', (tester) async {
      final api = FakeApiClient()..fail('schools/school-1/plan/', const ApiOfflineException());
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SchoolPlanNotice(repository: BillingRepository(api: api), schoolId: 'school-1', onOpen: () {}),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(Card), findsNothing);
    });
  });

  group('RewardsCard', () {
    Future<FakeApiClient> showRewards(WidgetTester tester, Map<String, Object?> json) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = FakeApiClient()..respond('schools/school-1/rewards/', json);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RewardsCard(schoolId: 'school-1', repository: BillingRepository(api: api)),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('shows free months waiting, the invite code and who was invited', (tester) async {
      await showRewards(tester, rewardsJson(monthsLeft: 2, invited: ['Sunrise Academy']));
      expect(find.textContaining('You have 2 months of rewards waiting'), findsOneWidget);
      expect(find.text('BRIGHT7'), findsWidgets);
      expect(find.text('Sunrise Academy'), findsOneWidget);
      expect(find.text('They get 1 free month. You get 1 free month when they pay their first bill.'), findsOneWidget);
    });

    testWidgets('using a code sends it and says what it gave', (tester) async {
      final api = await showRewards(tester, rewardsJson());
      api.respondWith('schools/school-1/rewards/', (call) {
        if (call.method == 'POST') {
          expect((call.body as Map)['code'], 'WELCOME');
          return {...rewardsJson(monthsLeft: 1), 'message': 'WELCOME gave this school 1 free month.'};
        }
        return rewardsJson();
      });
      await tester.enterText(find.byType(TextField).first, 'WELCOME');
      await tester.tap(find.text('Use code'));
      await tester.pumpAndSettle();
      expect(find.text('WELCOME gave this school 1 free month.'), findsOneWidget);
      expect(find.textContaining('You have 1 month of rewards waiting'), findsOneWidget);
    });

    testWidgets('a code that cannot be used says why', (tester) async {
      final api = await showRewards(tester, rewardsJson());
      api.respondWith('schools/school-1/rewards/', (call) {
        if (call.method == 'POST') throw const ApiException(400, 'That code has expired.');
        return rewardsJson();
      });
      await tester.enterText(find.byType(TextField).first, 'OLD');
      await tester.tap(find.text('Use code'));
      await tester.pumpAndSettle();
      expect(find.text('That code has expired.'), findsOneWidget);
    });
  });
}
