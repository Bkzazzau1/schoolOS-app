import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/print/data/print_order_choices.dart';
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/presentation/new_print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_orders_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show member;
import 'print_orders_test.dart' show orderJson;

/// Plastic student ID cards ordered from SkulGen Print: the "New order" choice, the form listing only ID cards, and
/// the order saying the cards are valid once they arrive.

final _products = {
  'products': [
    {
      'code': 'report_card',
      'name': 'Printed report cards',
      'kind': 'report_card',
      'unit': 'card',
      'minimumQuantity': 1,
      'options': {
        'paper': {
          'label': 'Paper',
          'default': 'standard',
          'choices': {'standard': 'Standard paper', 'premium': 'Thick, premium paper'},
        },
      },
    },
    {
      'code': 'answer_sheet',
      'name': 'Answer sheets',
      'kind': 'exam_sheet',
      'unit': 'sheet',
      'minimumQuantity': 1,
      'options': {},
    },
    {
      'code': 'id_card',
      'name': 'Plastic ID cards',
      'kind': 'id_card',
      'unit': 'card',
      'minimumQuantity': 1,
      'options': {
        'sides': {
          'label': 'Sides',
          'default': 'two',
          'setBy': 'design',
          'choices': {'one': 'One side', 'two': 'Both sides'},
        },
      },
    },
  ],
};

Map<String, Object?> _idCardOrder([Map<String, Object?> over = const {}]) => orderJson({
  'product': 'id_card',
  'productName': 'Plastic ID cards',
  'kind': 'id_card',
  'unit': 'card',
  'options': {'sides': 'two'},
  ...over,
});

const _choices = PrintOrderChoices(
  terms: [PrintChoice(id: 't-1', name: 'First Term', detail: '2026/2027', active: true)],
  classes: [
    PrintChoice(id: 'c-1', name: 'Primary 5A', detail: 'Primary'),
    PrintChoice(id: 'c-2', name: 'JSS 1A', detail: 'Secondary'),
  ],
);

Map<String, Object?> _body(http.Request request) =>
    request.body.isEmpty ? const {} : Map<String, Object?>.from(jsonDecode(request.body) as Map);

Map<String, Object?> _may(Map<String, Object?> on) => {
  'change': false,
  'submit': false,
  'returnToDraft': false,
  'approve': false,
  'withdrawApproval': false,
  'pay': false,
  'confirmDelivery': false,
  'reportProblem': false,
  'cancel': false,
  ...on,
};

void main() {
  final owner = member(SchoolRole.proprietor);

  Future<void> tall(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  test('products and orders say when they are plastic ID cards; a design sets the sides', () {
    final products = [for (final p in _products['products']!) PrintProduct.fromJson(p)];
    expect(products.map((p) => p.isIdCard), [false, false, true]);
    expect(products.last.choosable, isEmpty);
    expect(PrintOrder.fromJson(_idCardOrder()).isIdCards, isTrue);
    expect(PrintOrder.fromJson(orderJson()).isIdCards, isFalse);
    expect(PrintOrder.fromJson({...orderJson(), 'kind': 'report_card'}).isIdCards, isFalse);
  });

  group('the forms', () {
    late FakeServer server;

    FakeServer serve({Map<String, Object?>? made}) => server = FakeServer((request) async {
      final path = request.url.path;
      if (path.endsWith('/printing/products/')) return jsonResponse(_products);
      if (path.endsWith('/printing/orders/') && request.method == 'GET') return jsonResponse({'orders': []});
      if (path.endsWith('/printing/orders/') && request.method == 'POST') {
        return jsonResponse(made ?? _idCardOrder(), 201);
      }
      return jsonResponse(made ?? _idCardOrder());
    });

    testWidgets('"New order" offers plastic ID cards; their form lists only ID cards and starts the order', (
      tester,
    ) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrintOrdersPage(
              membership: owner,
              api: PrintOrdersApi(api: apiFor(server)),
              loadChoices: () async => _choices,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-order-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-order-new-cards')), findsOneWidget);
      expect(find.byKey(const Key('print-order-new-sheets')), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-order-new-id-cards')));
      await tester.pumpAndSettle();
      expect(find.byType(NewPrintOrderPage), findsOneWidget);
      expect(find.text('New plastic ID card order'), findsOneWidget);
      expect(find.text('Plastic ID cards'), findsOneWidget);
      expect(find.text('Printed report cards'), findsNothing);
      // Whether a card has a back is its design's: never a choice here.
      expect(find.text('Sides'), findsNothing);
      expect(find.textContaining('is valid once you say the cards arrived'), findsOneWidget);

      await tester.tap(find.byKey(const Key('new-print-class-c-2')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('new-print-start')));
      await tester.pumpAndSettle();
      final created = _body(
        server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/printing/orders/')).single,
      );
      expect(created['product'], 'id_card');
      expect(created['termId'], 't-1');
      expect(created['classIds'], ['c-2']);
      expect(created['options'], {'sides': 'two'});
      expect(find.byType(PrintOrderPage), findsOneWidget);
    });

    testWidgets('the report card form still lists only report cards', (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(
        MaterialApp(
          home: NewPrintOrderPage(
            membership: owner,
            api: PrintOrdersApi(api: apiFor(server)),
            loadChoices: () async => _choices,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('New print order'), findsOneWidget);
      expect(find.text('Printed report cards'), findsOneWidget);
      expect(find.text('Plastic ID cards'), findsNothing);
      expect(find.byKey(const Key('new-print-option-paper')), findsOneWidget);
    });

    testWidgets("changing an ID card draft keeps its product and the design's sides", (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(
        MaterialApp(
          home: NewPrintOrderPage(
            membership: owner,
            api: PrintOrdersApi(api: apiFor(server)),
            loadChoices: () async => _choices,
            editing: PrintOrder.fromJson(_idCardOrder()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Change PR-00001'), findsOneWidget);
      expect(find.text('Plastic ID cards'), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-print-class-c-2')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('new-print-start')));
      await tester.pumpAndSettle();
      final changed = _body(server.requests.lastWhere((r) => r.method == 'PATCH' || r.method == 'POST'));
      expect(changed['classIds'], unorderedEquals(['c-1', 'c-2']));
      expect(changed['options'], {'sides': 'two'});
    });
  });

  group('one order', () {
    late List<Map<String, Object?>> answers;
    late FakeServer server;

    Future<void> open(WidgetTester tester, Map<String, Object?> first) async {
      await tall(tester);
      answers = [first];
      server = FakeServer((request) async {
        final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
        return jsonResponse(answer);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: PrintOrderPage(
            membership: owner,
            api: PrintOrdersApi(api: apiFor(server)),
            orderId: 'o-1',
            printer: (pdf, name) async {},
            pickProof: () async => null,
            openLink: (url) async => true,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('a pupil without a photograph is a problem to fix; the design sets both sides', (tester) async {
      await open(
        tester,
        _idCardOrder({
          'check': {
            'problems': 1,
            'leftOut': 0,
            'pupils': [
              {
                'studentId': 's-1',
                'name': 'Amina Bello',
                'admissionNumber': 'ADM-1',
                'classId': 'c-1',
                'className': 'Primary 5A',
                'problems': [
                  {'code': 'missing_photo', 'message': 'There is no passport photograph, and the design shows one.'},
                ],
                'leftOut': false,
                'leftOutReason': '',
                'leftOutBy': '',
                'copyReplaced': false,
              },
            ],
          },
        }),
      );
      expect(find.text('Plastic ID cards × 2'), findsOneWidget);
      expect(find.text('Both sides'), findsOneWidget);
      expect(find.text('There is no passport photograph, and the design shows one.'), findsOneWidget);
    });

    testWidgets('on its way, the order says the cards are valid once it is said they arrived', (tester) async {
      final onTheWay = _idCardOrder({
        'state': 'dispatched',
        'stateLabel': 'On its way',
        'approvedAt': '2027-01-01T11:00:00+01:00',
        'delivery': {
          'dueOn': '2027-01-20',
          'dispatchedAt': '2027-01-19T15:00:00+01:00',
          'carrier': '',
          'tracking': '',
          'note': '',
          'deliveredAt': null,
        },
        'check': {
          'problems': 0,
          'leftOut': 0,
          'pupils': [
            {
              'studentId': 's-1',
              'name': 'Amina Bello',
              'admissionNumber': 'ADM-1',
              'classId': 'c-1',
              'className': 'Primary 5A',
              'problems': [],
              'leftOut': false,
              'leftOutReason': '',
              'leftOutBy': '',
              'copyReplaced': true,
            },
          ],
        },
        'may': _may({'confirmDelivery': true}),
      });
      await open(tester, onTheWay);
      expect(find.textContaining('the cards are valid from then'), findsOneWidget);
      expect(find.text("This pupil's card was replaced or cancelled since the files were made."), findsOneWidget);
      answers = [
        {...onTheWay, 'state': 'delivered', 'stateLabel': 'Delivered', 'may': _may({})},
      ];
      await tester.tap(find.byKey(const Key('print-confirm-delivery')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-reason-confirm')));
      await tester.pumpAndSettle();
      expect(find.textContaining('the cards are valid now'), findsOneWidget);
    });
  });
}
