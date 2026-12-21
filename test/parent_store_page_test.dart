import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/familyfees/data/family_fees_api.dart';
import 'package:schoolos_app/features/parent/presentation/parent_store_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'family_fees_fixtures.dart';

const parent = SchoolMembership(id: 'm-par', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);

void main() {
  Future<FakeServer> pump(WidgetTester tester, Future<http.Response> Function(http.Request) handler, {bool withServer = true}) async {
    tester.view.physicalSize = const Size(1000, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeServer(handler);
    const page = MaterialApp(home: ParentStorePage(membership: parent));
    await tester.pumpWidget(withServer ? FamilyFeesScope(api: FamilyFeesApi(api: apiFor(server)), child: page) : page);
    await tester.pumpAndSettle();
    return server;
  }

  testWidgets('without the school\'s server it says so and shows nothing made up', (tester) async {
    await pump(tester, (_) async => jsonResponse(shopJson()), withServer: false);
    expect(find.byKey(const ValueKey('shop-no-server')), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-place')), findsNothing);
  });

  testWidgets('when the school is not taking orders it says why and offers no order form', (tester) async {
    const why = 'The school is not taking store orders in the app yet. Please ask the Finance Office.';
    await pump(tester, (_) async => jsonResponse(shopJson(open: false, closedReason: why)));
    expect(find.text(why), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-place')), findsNothing);
  });

  testWidgets('a parent picks items, places the order and is told where to pay', (tester) async {
    final store = payAccountJson(id: 'acc-st', bankName: 'Wema Bank', accountNumber: '9988776655', purpose: 'store');
    final placed = storeOrderJson();
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') {
        return jsonResponse(
          shopJson(
            order: placed,
            orders: [placed],
            families: [
              {'id': 'fam-1', 'displayName': 'Bello family', 'store': storeJson(charges: [storeChargeJson()], accounts: [store])},
            ],
          ),
          201,
        );
      }
      return jsonResponse(shopJson());
    });
    expect(find.text('For Maryam Bello (Primary 3)'), findsOneWidget);
    expect(find.textContaining('Sold out'), findsOneWidget);
    // Nothing more than is free to order, and nothing of what is sold out.
    expect(tester.widget<IconButton>(find.byKey(const ValueKey('shop-add-ITEM-2'))).onPressed, isNull);
    for (var i = 0; i < 4; i++) {
      final add = find.byKey(const ValueKey('shop-add-ITEM-1'));
      if (tester.widget<IconButton>(add).onPressed != null) await tester.tap(add);
      await tester.pump();
    }
    expect(tester.widget<Text>(find.byKey(const ValueKey('shop-qty-ITEM-1'))).data, '3'); // only 3 are free to order
    await tester.tap(find.byKey(const ValueKey('shop-remove-ITEM-1')));
    await tester.pump();
    expect(find.text('Total: ₦10,000'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('shop-note')), 'Size 8 please');

    await tester.tap(find.byKey(const ValueKey('shop-place')));
    await tester.pumpAndSettle();
    expect(find.text('2 x Mathematics textbook'), findsOneWidget);
    expect(find.textContaining('If nothing is paid in 7 days, the order is cancelled'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shop-place-confirm')));
    await tester.pumpAndSettle();

    final sent = jsonDecode(server.to('/store/shop/orders/').single.body) as Map<String, dynamic>;
    expect(sent['studentId'], 'BG-0001');
    expect(sent['items'], [
      {'itemId': 'ITEM-1', 'quantity': 2},
    ]);
    expect(sent['note'], 'Size 8 please');
    expect(sent['requestId'], startsWith('REQ-'));
    expect(find.text('Order ORD-000001 placed. Pay ₦10,000 into your store account to collect it.'), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-order-state-ord-1')), findsOneWidget);
    expect(find.text('Waiting for payment'), findsOneWidget);
    expect(find.textContaining('into your store account by 28 Dec'), findsOneWidget);
    expect(find.text('9988776655'), findsOneWidget);
    expect(find.text('FOR STORE ITEMS ONLY'), findsOneWidget);
    expect(find.text('Total: ₦0'), findsOneWidget); // the basket is empty again
  });

  testWidgets('a retry of the same order sends the same request id, so it is never placed twice', (tester) async {
    var tries = 0;
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') {
        tries++;
        return tries == 1 ? http.Response('busy', 503) : jsonResponse(shopJson(order: storeOrderJson(), orders: [storeOrderJson()]), 201);
      }
      return jsonResponse(shopJson());
    });
    await tester.tap(find.byKey(const ValueKey('shop-add-ITEM-1')));
    await tester.pump();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const ValueKey('shop-place')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shop-place-confirm')));
      await tester.pumpAndSettle();
    }
    final ids = [for (final r in server.to('/store/shop/orders/')) (jsonDecode(r.body) as Map)['requestId']];
    expect(ids, hasLength(2));
    expect(ids.toSet(), hasLength(1));
  });

  testWidgets('with several children the parent must say which child the order is for', (tester) async {
    await pump(
      tester,
      (_) async => jsonResponse(shopJson(children: [
        {'studentId': 'BG-0001', 'name': 'Maryam Bello', 'className': 'Primary 3'},
        {'studentId': 'BG-0002', 'name': 'Ahmad Bello', 'className': 'JSS 1'},
      ])),
    );
    await tester.tap(find.byKey(const ValueKey('shop-add-ITEM-1')));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('shop-place'))).onPressed, isNull);
    expect(find.text('Choose which child the order is for.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shop-child-BG-0002')));
    await tester.pump();
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('shop-place'))).onPressed, isNotNull);
  });

  testWidgets('an unpaid order can be cancelled; a paid one only by the school', (tester) async {
    final server = await pump(tester, (request) async {
      if (request.method == 'POST') return jsonResponse(shopJson(order: storeOrderJson(state: 'cancelled')));
      return jsonResponse(shopJson(orders: [
        storeOrderJson(),
        storeOrderJson(id: 'ord-2', number: 'ORD-000002', state: 'ready'),
      ]));
    });
    expect(find.text('Paid. Collect it from the Finance Office.'), findsOneWidget);
    expect(find.byKey(const ValueKey('shop-cancel-ord-2')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('shop-cancel-ord-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shop-cancel-confirm')));
    await tester.pumpAndSettle();
    expect(server.to('/store/shop/orders/ord-1/cancel/'), hasLength(1));
    expect(find.text('ORD-000001 cancelled.'), findsOneWidget);
  });

  testWidgets('the server\'s refusal is shown in its own words', (tester) async {
    await pump(tester, (request) async {
      if (request.method == 'POST') return jsonResponse({'code': 'out_of_stock', 'message': 'Only 1 of Mathematics textbook left in stock.'}, 400);
      return jsonResponse(shopJson());
    });
    await tester.tap(find.byKey(const ValueKey('shop-add-ITEM-1')));
    await tester.tap(find.byKey(const ValueKey('shop-add-ITEM-1')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('shop-place')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shop-place-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Only 1 of Mathematics textbook left in stock.'), findsOneWidget);
  });
}
