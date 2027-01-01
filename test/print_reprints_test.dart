import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/presentation/print_order_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show member;
import 'print_orders_test.dart' show orderJson;

/// Reprints as linked orders (print.md 6): the school reprints its own mistake at the normal price; SkulGen reprints
/// the printer's mistake, or damage on the way, free.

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
  'reprint': false,
  'pupils': false,
  ...on,
};

Map<String, Object?> _delivered([Map<String, Object?> over = const {}]) => orderJson({
  'state': 'delivered',
  'stateLabel': 'Delivered',
  'approvedAt': '2027-01-01T10:00:00+01:00',
  'may': _may({'reportProblem': true, 'reprint': true}),
  'reprint': null,
  'reprints': <Object?>[],
  ...over,
});

Map<String, Object?> _reprint({bool free = false, Map<String, Object?> over = const {}}) => orderJson({
  'id': 'o-2',
  'reference': 'PR-00002',
  'quantity': 1,
  'isReprint': true,
  'reprint': {
    'of': {'id': 'o-1', 'reference': 'PR-00001'},
    'reason': free ? 'printer_error' : 'school_error',
    'reasonLabel': free ? 'The printer made a mistake' : 'The school made a mistake',
    'free': free,
  },
  'reprints': <Object?>[],
  'price': {
    'currency': 'NGN',
    'quantity': 1,
    'unitPriceMinor': 60000,
    'setupMinor': 0,
    'deliveryMinor': free ? 0 : 500000,
    'rushMinor': 0,
    'discountMinor': 0,
    'totalMinor': free ? 0 : 560000,
    'depositPercent': 50,
    'depositMinor': free ? 0 : 280000,
    'placeholder': false,
    'final': false,
    'includedQuantity': 0,
    'chargedQuantity': free ? 0 : 1,
    'package': null,
    'free': free,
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
        'problems': <Object?>[],
        'leftOut': false,
        'leftOutReason': '',
        'leftOutBy': '',
        'copyReplaced': false,
      },
    ],
  },
  'may': _may({'submit': true, 'pupils': true, 'cancel': true}),
  ...over,
});

Map<String, Object?> _body(http.Request request) =>
    request.body.isEmpty ? const {} : Map<String, Object?>.from(jsonDecode(request.body) as Map);

void main() {
  final owner = member(SchoolRole.proprietor);

  test('a reprint, its reprints, and a free price are read; an older server gives none', () {
    final reprint = PrintOrder.fromJson(_reprint(free: true));
    expect((reprint.isReprint, reprint.reprint!.ofReference, reprint.reprint!.free), (true, 'PR-00001', true));
    expect((reprint.price!.free, reprint.price!.totalMinor), (true, 0));
    expect((reprint.may.change, reprint.may.pupils, reprint.may.reprint), (false, true, false));
    final original = PrintOrder.fromJson(
      _delivered({
        'reprints': [
          {'id': 'o-2', 'reference': 'PR-00002', 'state': 'draft', 'stateLabel': 'Draft', 'free': true},
        ],
      }),
    );
    expect(
      (original.isReprint, original.reprints.single.reference, original.reprints.single.free),
      (false, 'PR-00002', true),
    );
    expect(original.may.reprint, isTrue);
    final old = PrintOrder.fromJson(orderJson());
    expect((old.isReprint, old.reprint, old.price!.free), (false, null, false));
    expect(old.reprints, isEmpty);
    // An older server has no "pupils": changing a draft allows checking and leaving out, as before.
    expect(old.may.pupils, isTrue);
    expect(PrintOrder.fromJson({'summary': true, 'isReprint': true}).isReprint, isTrue);
  });

  group('ordering a reprint', () {
    late FakeServer server;
    late bool made;

    Future<void> open(WidgetTester tester, Map<String, Object?> Function() original) async {
      await tester.binding.setSurfaceSize(const Size(900, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      made = false;
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/orders/o-1/reprint/')) {
          made = true;
          return jsonResponse(_reprint());
        }
        if (path.endsWith('/orders/o-2/')) return jsonResponse(_reprint());
        return jsonResponse(original());
      });
      await tester.pumpWidget(
        MaterialApp(
          home: PrintOrderPage(
            membership: owner,
            api: PrintOrdersApi(api: apiFor(server)),
            orderId: 'o-1',
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('chooses pupils the order printed, and opens the new draft', (tester) async {
      await open(
        tester,
        () => _delivered({
          if (made)
            'reprints': [
              {'id': 'o-2', 'reference': 'PR-00002', 'state': 'draft', 'stateLabel': 'Draft', 'free': false},
            ],
        }),
      );
      await tester.tap(find.byKey(const Key('print-reprint')));
      await tester.pumpAndSettle();
      expect(find.textContaining('report a problem instead'), findsOneWidget);
      final confirm = find.byKey(const Key('print-reprint-confirm'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.byKey(const Key('print-reprint-pupil-s-1')));
      await tester.enterText(find.byKey(const Key('print-reprint-note')), 'Surname spelt wrong');
      await tester.pump();
      await tester.tap(confirm);
      await tester.pumpAndSettle();

      final sent = _body(server.to('/orders/o-1/reprint/').single);
      expect(sent['studentIds'], ['s-1']);
      expect(sent['note'], 'Surname spelt wrong');
      expect(sent['requestId'], startsWith('print-'));
      expect(sent.containsKey('quantity'), isFalse);
      // The new draft is open: what it reprints, and at the normal price.
      expect(find.text('Reprint of PR-00001'), findsOneWidget);
      expect(find.textContaining('At the normal price'), findsOneWidget);
      expect(find.byKey(const Key('print-check-again')), findsOneWidget);
      expect(find.byKey(const Key('print-change')), findsNothing);
      expect(find.byKey(const Key('print-price-free')), findsNothing);

      // Back on the order it reprints, the reprint is listed.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-reprint-made-o-2')), findsOneWidget);
      expect(find.text('Reprint made. Check it, then send it for approval.'), findsOneWidget);
    });

    testWidgets('blank sheets are reprinted by number', (tester) async {
      await open(
        tester,
        () => _delivered({
          'product': 'answer_sheet',
          'productName': 'Answer sheets',
          'unit': 'sheet',
          'quantity': 500,
          'sheet': {'kind': 'blank', 'section': '', 'subject': 'Basic Science', 'perSubject': false, 'copies': 1},
          'check': null,
        }),
      );
      await tester.tap(find.byKey(const Key('print-reprint')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-reprint-pupil-s-1')), findsNothing);
      await tester.enterText(find.byKey(const Key('print-reprint-quantity')), '40');
      await tester.pump();
      await tester.tap(find.byKey(const Key('print-reprint-confirm')));
      await tester.pumpAndSettle();
      final sent = _body(server.to('/orders/o-1/reprint/').single);
      expect((sent['quantity'], sent.containsKey('studentIds'), sent.containsKey('note')), (40, false, false));
    });

    testWidgets('no button when the server does not offer it', (tester) async {
      await open(
        tester,
        () => _delivered({
          'may': _may({'reportProblem': true}),
        }),
      );
      expect(find.byKey(const Key('print-reprint')), findsNothing);
    });
  });

  testWidgets('a free reprint says there is nothing to pay, and opens the order it reprints', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final server = FakeServer((request) async {
      if (request.url.path.endsWith('/orders/o-1/')) return jsonResponse(_delivered({'may': _may({})}));
      return jsonResponse(_reprint(free: true));
    });
    await tester.pumpWidget(
      MaterialApp(
        home: PrintOrderPage(
          membership: owner,
          api: PrintOrdersApi(api: apiFor(server)),
          orderId: 'o-2',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-price-free')), findsOneWidget);
    expect(find.text('1 reprinted'), findsOneWidget);
    expect(find.textContaining('Deposit ('), findsNothing);
    expect(find.textContaining('Free: SkulGen reprints it at its own cost'), findsOneWidget);
    expect(find.text('The printer made a mistake'), findsOneWidget);
    await tester.tap(find.byKey(const Key('print-reprint-of')));
    await tester.pumpAndSettle();
    expect(find.text('PR-00001'), findsWidgets);
    expect(server.to('/orders/o-1/'), isNotEmpty);
  });
}
