import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/familyfees/data/family_fees_api.dart';
import 'package:schoolos_app/features/finance_office/presentation/finance_store_family_accounts.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'family_fees_fixtures.dart';

const finance = SchoolMembership(id: 'm-fin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.accountant);

Map<String, Object?> row({
  String id = 'fam-1',
  String name = 'Bello family',
  List<Map<String, Object?>> charges = const [],
  List<Map<String, Object?>> accounts = const [],
  Map<String, Object?>? request,
  int creditMinor = 0,
}) =>
    {
      'family': {'id': id, 'code': 'FAM-1', 'name': name},
      ...storeJson(charges: charges, accounts: accounts, request: request, creditMinor: creditMinor, staff: true),
    };

Map<String, Object?> page(List<Map<String, Object?>> rows, {bool hasProvider = true}) => {
      'families': rows,
      'count': rows.length,
      'owedMinor': rows.fold<int>(0, (sum, r) => sum + (r['outstandingMinor'] as int)),
      'openChargesMinor': 0,
      'hasProvider': hasProvider,
    };

void main() {
  Future<FakeServer> pump(WidgetTester tester, Future<http.Response> Function(http.Request) handler) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeServer(handler);
    await tester.pumpWidget(
      FamilyFeesScope(
        api: FamilyFeesApi(api: apiFor(server)),
        child: const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: FinanceStoreFamilyAccounts(membership: finance)))),
      ),
    );
    await tester.pumpAndSettle();
    return server;
  }

  testWidgets('each family shows what it owes the store and its own store account number', (tester) async {
    final store = payAccountJson(id: 'acc-st', bankName: 'Wema Bank', accountNumber: '9988776655', purpose: 'store', staff: true);
    await pump(tester, (_) async => jsonResponse(page([row(charges: [storeChargeJson()], accounts: [store], request: {'status': 'done', 'errorMessage': '', 'attempts': 1})])));
    expect(find.text('Owed in total: ₦10,000'), findsOneWidget);
    expect(find.text('Owes ₦10,000'), findsOneWidget);
    expect(find.text('Store account: 9988776655 · Wema Bank'), findsOneWidget);
    expect(find.text('STR-000001 · Maryam Abdullahi: 2 x Mathematics textbook'), findsOneWidget);
  });

  testWidgets('a store account the provider would not make says why, and can be asked for again', (tester) async {
    const why = 'Monnify did not make a second account number for this family\'s store purchases. Ask Monnify to allow two accounts per customer.';
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') return jsonResponse({'outstandingMinor': 0}, 202);
      return jsonResponse(page([row(charges: [storeChargeJson()], request: {'status': 'failed', 'errorMessage': why, 'attempts': 1})]));
    });
    expect(find.text(why), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('store-account-retry-fam-1')));
    await tester.pumpAndSettle();
    expect(server.to('/store/families/fam-1/account/'), hasLength(1));
  });

  testWidgets('a payment taken at the counter for a sale on account is sent with its method and reference', (tester) async {
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') return jsonResponse({'outstandingMinor': 0}, 201);
      return jsonResponse(page([row(charges: [storeChargeJson(id: 'chg-9')])]));
    });
    await tester.tap(find.byKey(const ValueKey('store-charge-pay-chg-9')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('store-money-amount')), '4000');
    await tester.tap(find.byKey(const ValueKey('store-money-method')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('POS').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('store-money-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Enter the reference so the payment can be reconciled.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('store-money-reference')), 'POS-77');
    await tester.tap(find.byKey(const ValueKey('store-money-submit')));
    await tester.pumpAndSettle();
    final sent = server.to('/store/charges/chg-9/payments/').single;
    expect(jsonDecode(sent.body), {'amount': 4000, 'method': 'POS', 'reference': 'POS-77'});
  });

  testWidgets('with no provider connected it says what to do first', (tester) async {
    await pump(tester, (_) async => jsonResponse(page(const [], hasProvider: false)));
    expect(find.textContaining('first connect a collection provider'), findsOneWidget);
  });
}
