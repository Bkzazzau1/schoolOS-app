import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/familyfees/data/family_fees_api.dart';
import 'package:schoolos_app/features/finance_office/domain/finance_store_models.dart';
import 'package:schoolos_app/features/finance_office/presentation/finance_store_orders.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'family_fees_fixtures.dart';

const finance = SchoolMembership(id: 'm-fin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.accountant);
const items = [StoreItem(id: 'ITEM-1', name: 'Mathematics textbook', price: 5000, stock: 8)];

void main() {
  Future<FakeServer> pump(WidgetTester tester, Future<http.Response> Function(http.Request) handler, {Future<void> Function()? onChanged}) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeServer(handler);
    await tester.pumpWidget(
      FamilyFeesScope(
        api: FamilyFeesApi(api: apiFor(server)),
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: FinanceStoreOrders(membership: finance, items: items, onChanged: onChanged))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return server;
  }

  testWidgets('without the school\'s server it says so', (tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: FinanceStoreOrders(membership: finance))));
    expect(find.byKey(const ValueKey('store-orders-no-server')), findsOneWidget);
  });

  testWidgets('a paid order can be handed over; an unpaid one cannot, but its payment can be taken', (tester) async {
    var changed = 0;
    final server = await pump(
      tester,
      (request) async {
        if (request.method == 'POST') return jsonResponse({'order': storeOrderJson(state: 'collected', staff: true)});
        return jsonResponse(staffOrdersJson([
          storeOrderJson(staff: true),
          storeOrderJson(id: 'ord-2', number: 'ORD-000002', state: 'ready', staff: true, note: 'Size 8 please'),
        ]));
      },
      onChanged: () async => changed++,
    );
    expect(find.text('Held for orders (already off the stock): 2 x Mathematics textbook'), findsOneWidget);
    expect(find.text('To hand over (1)'), findsOneWidget);
    expect(find.text('Waiting for payment (1)'), findsOneWidget);
    expect(find.text("Parent's note: Size 8 please"), findsOneWidget);
    expect(find.text('Cancelled automatically on 28 Dec if nothing is paid by then'), findsOneWidget);
    expect(find.byKey(const ValueKey('store-order-handover-ord-1')), findsNothing);
    expect(find.byKey(const ValueKey('store-order-pay-ord-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('store-order-pay-ord-2')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('store-order-handover-ord-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('store-order-handover-confirm')));
    await tester.pumpAndSettle();
    expect(server.to('/store/orders/ord-2/hand-over/'), hasLength(1));
    expect(find.text('ORD-000002 handed over to Maryam Bello.'), findsOneWidget);
    expect(changed, 1); // the page brings its stock and sales up to date

    await tester.tap(find.byKey(const ValueKey('store-order-pay-ord-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('store-money-submit')));
    await tester.pumpAndSettle();
    final paid = server.to('/store/charges/chg-ord-1/payments/').single;
    expect(jsonDecode(paid.body), {'amount': 10000, 'method': 'Cash', 'reference': ''});
  });

  testWidgets('cancelling needs a reason, which is sent for the family to be told', (tester) async {
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') return jsonResponse({'order': storeOrderJson(state: 'cancelled', staff: true)});
      return jsonResponse(staffOrdersJson([storeOrderJson(staff: true, paidMinor: 500000)]));
    });
    expect(find.text('₦5,000 paid, ₦5,000 still to pay'), findsOneWidget);
    expect(find.textContaining('Cancelled automatically'), findsNothing); // partly paid: it never runs out
    await tester.tap(find.byKey(const ValueKey('store-order-cancel-ord-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('the ₦5,000 paid becomes the family\'s store credit'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('store-order-cancel-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Say why the order is being cancelled.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('store-order-cancel-reason')), 'Out of the right size');
    await tester.tap(find.byKey(const ValueKey('store-order-cancel-submit')));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.to('/store/orders/ord-1/cancel/').single.body), {'reason': 'Out of the right size'});
  });

  testWidgets('ordering in the app is turned on with the switch', (tester) async {
    final server = await pump(tester, (request) async {
      if (request.method == 'PUT') return jsonResponse({'parentsCanOrder': true, 'closedReason': '', 'hasProvider': true});
      return jsonResponse(staffOrdersJson(const [], parentsCanOrder: false, held: const {}));
    });
    expect(find.text('Off: parents cannot place orders.'), findsOneWidget);
    expect(find.byKey(const ValueKey('store-orders-none')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('store-orders-switch')));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.to('/store/settings/').single.body), {'parentsCanOrder': true});
    expect(find.text('Parents can now order from the store in the app.'), findsOneWidget);
  });

  testWidgets('the filter asks the server for just those orders', (tester) async {
    final server = await pump(tester, (_) async => jsonResponse(staffOrdersJson(const [])));
    await tester.tap(find.byKey(const ValueKey('store-orders-filter-ready')));
    await tester.pumpAndSettle();
    expect(server.to('/store/orders/').last.url.queryParameters['state'], 'ready');
    expect(find.text('No paid orders are waiting to be handed over.'), findsOneWidget);
  });
}
