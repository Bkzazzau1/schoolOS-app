import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/duties/data/my_duties_repository.dart';
import 'package:schoolos_app/features/duties/presentation/my_duties_page.dart';
import 'package:schoolos_app/features/print/data/print_order_choices.dart';
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/presentation/new_print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_duty_tile.dart';
import 'package:schoolos_app/features/print/presentation/print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_orders_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 proof'));

/// An order as the server sends it, with [over] on top.
Map<String, Object?> orderJson([Map<String, Object?> over = const {}]) => {
      'id': 'o-1', 'reference': 'PR-00001', 'state': 'draft', 'stateLabel': 'Draft',
      'product': 'report_card', 'productName': 'Printed report cards',
      'term': {'id': 't-1', 'name': 'First Term', 'session': '2026/2027'},
      'classes': [{'id': 'c-1', 'name': 'Primary 5A'}],
      'quantity': 2, 'rush': false, 'options': {'paper': 'standard'}, 'note': '',
      'totalMinor': 620000, 'currency': 'NGN', 'paidMinor': 0, 'balanceMinor': 0,
      'createdAt': '2027-01-01T10:00:00+01:00', 'approvedAt': null,
      'price': {
        'currency': 'NGN', 'quantity': 2, 'unitPriceMinor': 60000, 'setupMinor': 0, 'deliveryMinor': 500000,
        'rushMinor': 0, 'discountMinor': 0, 'totalMinor': 620000, 'depositPercent': 50, 'depositMinor': 310000,
        'placeholder': false, 'final': false,
      },
      'check': {
        'problems': 1, 'leftOut': 0,
        'pupils': [
          {'studentId': 's-1', 'name': 'Amina Bello', 'admissionNumber': 'ADM-1', 'classId': 'c-1', 'className': 'Primary 5A',
           'problems': [], 'leftOut': false, 'leftOutReason': '', 'leftOutBy': '', 'copyReplaced': false},
          {'studentId': 's-2', 'name': 'Musa Ɗanjuma', 'admissionNumber': 'ADM-2', 'classId': 'c-1', 'className': 'Primary 5A',
           'problems': [{'code': 'missing_comments', 'message': "The class teacher's comment is empty."}],
           'leftOut': false, 'leftOutReason': '', 'leftOutBy': '', 'copyReplaced': false},
        ],
      },
      'files': {'status': 'none', 'error': '', 'items': []},
      'payment': {
        'paidMinor': 0, 'depositDueMinor': 0, 'balanceMinor': 0, 'depositWaived': false, 'balanceWaived': false,
        'online': true, 'transfer': null, 'blocked': 'not_payable', 'blockedMessage': 'Not approved yet.', 'items': [],
      },
      'delivery': null, 'problem': null,
      'events': [{'action': 'created', 'from': '', 'to': 'draft', 'by': 'Ada Owner', 'at': '2027-01-01T10:00:00+01:00', 'reason': ''}],
      'createdBy': 'Ada Owner', 'approvedBy': '',
      'may': {'change': true, 'submit': true, 'returnToDraft': false, 'approve': false, 'withdrawApproval': false,
              'pay': false, 'confirmDelivery': false, 'reportProblem': false, 'cancel': true},
      ...over,
    };

Map<String, Object?> _may(Map<String, Object?> on) => {
      'change': false, 'submit': false, 'returnToDraft': false, 'approve': false, 'withdrawApproval': false,
      'pay': false, 'confirmDelivery': false, 'reportProblem': false, 'cancel': false, ...on,
    };

Map<String, Object?> _payment(Map<String, Object?> over) => {
      'paidMinor': 0, 'depositDueMinor': 310000, 'balanceMinor': 620000, 'depositWaived': false, 'balanceWaived': false,
      'online': true, 'transfer': null, 'blocked': '', 'blockedMessage': '', 'items': [], ...over,
    };

/// A phone-width screen tall enough that every section is on it.
Future<void> _tall(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(900, 3000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

Map<String, Object?> _body(http.Request request) =>
    request.body.isEmpty ? const {} : Map<String, Object?>.from(jsonDecode(request.body) as Map);

void main() {
  final owner = member(SchoolRole.proprietor);

  group('what the server sends', () {
    test('an order in full reads every part', () {
      final order = PrintOrder.fromJson(orderJson({
        'delivery': {'dueOn': '2027-01-20', 'dispatchedAt': null, 'carrier': 'GIG', 'tracking': 'WB-1', 'note': '', 'deliveredAt': null},
        'problem': {'kind': 'missing', 'kindLabel': 'Some are missing', 'description': 'One short', 'status': 'resolved',
                    'outcome': 'reprint', 'outcomeLabel': 'Reprinted', 'resolution': 'Sent on Monday', 'raisedBy': 'Ada',
                    'raisedAt': '2027-01-22T09:00:00+01:00', 'resolvedAt': null},
      }));
      expect((order.reference, order.state, order.quantity, order.classNames), ('PR-00001', 'draft', 2, 'Primary 5A'));
      expect((order.price!.totalMinor, order.price!.depositMinor, order.price!.placeholder), (620000, 310000, false));
      expect((order.problemCount, order.pupils.length, order.pupils[1].problems.single.code), (1, 2, 'missing_comments'));
      expect(order.seesContents, isTrue);
      expect(order.delivery!.dueOn, DateTime(2027, 1, 20));
      expect((order.problem!.isOpen, order.problem!.resolution), (false, 'Sent on Monday'));
      expect(order.events.single.label, 'Order started');
      expect(order.may.submit, isTrue);
    });

    test('someone who only pays gets no pupils, files or history', () {
      final json = orderJson()..remove('check')..remove('files')..remove('events');
      final order = PrintOrder.fromJson(json);
      expect(order.seesContents, isFalse);
      expect(order.pupils, isEmpty);
    });

    test('money is shown in naira', () {
      expect(printMoney(310000), '₦3,100');
      expect(printMoney(310050), '₦3,100.50');
      expect(printMoney(123456789), '₦1,234,567.89');
      expect(printMoney(null), '-');
    });

    test('a proof is a PDF, JPEG or PNG by its first bytes', () {
      expect(proofMimeType(_pdf), 'application/pdf');
      expect(proofMimeType(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0])), 'image/jpeg');
      expect(proofMimeType(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), 'image/png');
      expect(proofMimeType(Uint8List.fromList(utf8.encode('GIF89a'))), isNull);
    });
  });

  test('the terms and classes come from the records on the device', () async {
    final database = PrintDatabase()
      ..put('academic_session', 'ses-1', {'id': 'ses-1', 'name': '2026/2027'})
      ..put('academic_term', 't-1', {'id': 't-1', 'name': 'First Term', 'sessionId': 'ses-1', 'status': 'closed', 'sequence': 1})
      ..put('academic_term', 't-2', {'id': 't-2', 'name': 'Second Term', 'sessionId': 'ses-1', 'status': 'active', 'sequence': 2})
      ..put('academic_class', 'c-2', {'id': 'c-2', 'name': 'JSS 1A', 'section': 'Secondary', 'levelOrder': 7})
      ..put('academic_class', 'c-1', {'id': 'c-1', 'name': 'Primary 5A', 'section': 'Primary', 'levelOrder': 5})
      ..put('academic_class', 'c-old', {'id': 'c-old', 'name': 'Old', 'isActive': false});
    final choices = await loadPrintOrderChoices(database, owner);
    expect(choices.currentTerm!.id, 't-2');
    expect(choices.terms.first.detail, '2026/2027');
    expect(choices.classes.map((c) => c.id), ['c-1', 'c-2']);
  });

  group('the orders list', () {
    Future<PrintOrderChoices> noChoices() async => const PrintOrderChoices(terms: [], classes: []);

    testWidgets('without a server it says so', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PrintOrdersPage(membership: owner, api: null, loadChoices: noChoices)),
      ));
      expect(find.byKey(const Key('print-orders-no-server')), findsOneWidget);
    });

    testWidgets("until SkulGen opens printing for the school, it says so", (tester) async {
      final server = FakeServer((request) async =>
          jsonResponse({'code': 'print_not_open', 'message': 'SkulGen Print orders are not open for your school yet.'}, 403));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PrintOrdersPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: noChoices)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-orders-not-open')), findsOneWidget);
    });

    testWidgets('a new order goes to the server with the chosen term and classes, and opens', (tester) async {
      final server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/printing/products/')) {
          return jsonResponse({'products': [
            {'code': 'report_card', 'name': 'Printed report cards', 'unit': 'card', 'minimumQuantity': 1,
             'options': {'paper': {'label': 'Paper', 'default': 'standard',
                                   'choices': {'standard': 'Standard paper', 'premium': 'Thick, premium paper'}}}},
          ]});
        }
        if (path.endsWith('/printing/orders/') && request.method == 'GET') return jsonResponse({'orders': []});
        if (path.endsWith('/printing/orders/') && request.method == 'POST') return jsonResponse(orderJson(), 201);
        return jsonResponse(orderJson());
      });
      Future<PrintOrderChoices> choices() async => const PrintOrderChoices(
            terms: [PrintChoice(id: 't-1', name: 'First Term', detail: '2026/2027', active: true)],
            classes: [PrintChoice(id: 'c-1', name: 'Primary 5A'), PrintChoice(id: 'c-2', name: 'JSS 1A')],
          );
      await _tall(tester);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PrintOrdersPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: choices)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-orders-empty')), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-order-new')));
      await tester.pumpAndSettle();
      // Report cards or exam sheets.
      await tester.tap(find.byKey(const Key('print-order-new-cards')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-print-start')));
      await tester.pumpAndSettle();
      expect(find.text('Choose the term and at least one class.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-print-class-c-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('new-print-start')));
      await tester.pumpAndSettle();
      final sent = server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/printing/orders/')).single;
      final body = _body(sent);
      expect(body['termId'], 't-1');
      expect(body['classIds'], ['c-1']);
      expect(body['options'], {'paper': 'standard'});
      expect('${body['requestId']}', startsWith('print-'));
      expect(sent.url.queryParameters['membership'], owner.id);
      // The new order opens.
      expect(find.byKey(const Key('print-next-step')), findsOneWidget);
    });

    testWidgets('someone who only pays has no "New order"', (tester) async {
      final server = FakeServer((request) async => jsonResponse({'orders': []}));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PrintOrdersPage(membership: member(SchoolRole.accountant), api: PrintOrdersApi(api: apiFor(server)),
              loadChoices: noChoices, canPrepare: false),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-order-new')), findsNothing);
    });
  });

  group('one order', () {
    late List<Map<String, Object?>> answers;
    late FakeServer server;
    final opened = <Uri>[];
    final printed = <String>[];

    Future<void> open(WidgetTester tester, Map<String, Object?> first, {ProofPicker? pickProof, SchoolMembership? who}) async {
      await _tall(tester);
      answers = [first];
      opened.clear();
      printed.clear();
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.contains('/media/assets/') && path.endsWith('/complete/')) {
          return jsonResponse({'asset': _asset('a-proof')});
        }
        if (path.endsWith('/media/assets/')) {
          return jsonResponse({'asset': _asset('a-proof'), 'upload': {'mode': 'direct', 'uploadUrl': 'media/upload/a-proof/'}}, 201);
        }
        if (path.contains('/media/upload/')) return http.Response('', 204);
        if (path.contains('/files/')) return http.Response.bytes(_pdf, 200, headers: {'content-type': 'application/pdf'});
        final answer = answers.length > 1 ? answers.removeAt(0) : answers.first;
        final status = answer['_status'] as int? ?? 200;
        return jsonResponse(Map.of(answer)..remove('_status'), status);
      });
      await tester.pumpWidget(MaterialApp(
        home: PrintOrderPage(
          membership: who ?? owner,
          api: PrintOrdersApi(api: apiFor(server)),
          orderId: 'o-1',
          printer: (pdf, name) async => printed.add(name),
          pickProof: pickProof ?? () async => null,
          openLink: (url) async {
            opened.add(url);
            return true;
          },
        ),
      ));
      await tester.pumpAndSettle();
    }

    http.Request posted(String action) => server.requests.lastWhere((r) => r.method == 'POST' && r.url.path.endsWith('/$action/'));

    testWidgets('a draft with a problem cannot be sent; a pupil is left out with a reason', (tester) async {
      await open(tester, orderJson());
      expect(find.textContaining("The class teacher's comment is empty."), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('print-submit'))).onPressed, isNull);
      answers = [orderJson({'check': {'problems': 0, 'leftOut': 1, 'pupils': []}})];
      await tester.tap(find.text('Leave out'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('print-reason')), 'Left the school in October');
      await tester.pump();
      await tester.tap(find.byKey(const Key('print-reason-confirm')));
      await tester.pumpAndSettle();
      expect(_body(posted('leave-out')), {'studentId': 's-2', 'reason': 'Left the school in October'});
      expect(find.text('Musa Ɗanjuma left out.'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('print-submit'))).onPressed, isNotNull);
    });

    testWidgets('approving sends the total the person saw; a new price is shown instead', (tester) async {
      final waiting = orderJson({
        'state': 'awaiting_approval', 'stateLabel': 'Waiting for approval',
        'check': {'problems': 0, 'leftOut': 0, 'pupils': []},
        'files': {'status': 'ready', 'error': '', 'items': [
          {'id': 'f-1', 'classId': 'c-1', 'className': 'Primary 5A', 'part': 1, 'parts': 1, 'copies': 2, 'pages': 2, 'byteSize': 900},
        ]},
        'may': _may({'approve': true, 'returnToDraft': true, 'cancel': true}),
      });
      await open(tester, waiting);
      await tester.tap(find.byKey(const Key('print-file-f-1')));
      await tester.pumpAndSettle();
      expect(printed, ['PR-00001 Primary 5A']);

      answers = [
        {'_status': 422, 'code': 'price_changed', 'message': 'The price is now ₦6,500. Check it and approve again.'},
        waiting,
      ];
      await tester.tap(find.byKey(const Key('print-approve')));
      await tester.pumpAndSettle();
      expect(find.textContaining('₦6,200 for 2 cards'), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-approve-confirm')));
      await tester.pumpAndSettle();
      expect(_body(posted('approve')), {'expectedTotalMinor': 620000});
      expect(find.text('The price is now ₦6,500. Check it and approve again.'), findsOneWidget);
      expect(server.requests.last.method, 'GET', reason: 'the order is read again to show the new price');
    });

    testWidgets('a placeholder price cannot be paid, and says why', (tester) async {
      await open(tester, orderJson({
        'state': 'awaiting_payment', 'stateLabel': 'Waiting for payment', 'approvedAt': '2027-01-01T11:00:00+01:00',
        'price': {...(orderJson()['price']! as Map<String, Object?>), 'placeholder': true, 'final': true},
        'payment': _payment({'blocked': 'placeholder_price', 'blockedMessage': 'The price is a placeholder. Nobody pays it.'}),
        'may': _may({'withdrawApproval': true}),
      }));
      expect(find.byKey(const Key('print-price-placeholder')), findsOneWidget);
      expect(find.byKey(const Key('print-pay')), findsNothing);
      expect(find.text('The price is a placeholder. Nobody pays it.'), findsOneWidget);
      expect(find.byKey(const Key('print-withdraw-approval')), findsOneWidget);
    });

    testWidgets('paying online opens the checkout, and "check now" asks the server', (tester) async {
      final approved = orderJson({
        'state': 'awaiting_payment', 'stateLabel': 'Waiting for payment', 'approvedAt': '2027-01-01T11:00:00+01:00',
        'payment': _payment({}),
        'may': _may({'pay': true}),
      });
      final pending = {
        'id': 'p-1', 'reference': 'skp-1', 'method': 'paystack', 'part': 'deposit', 'status': 'pending',
        'statusLabel': 'Waiting for the payment', 'amountMinor': 310000, 'currency': 'NGN',
        'checkoutUrl': 'https://checkout.paystack.com/abc', 'accessCode': 'AC', 'hasProof': false, 'note': '',
        'problem': '', 'by': 'Ada Owner', 'createdAt': '2027-01-01T11:05:00+01:00', 'paidAt': null,
      };
      await open(tester, approved);
      await tester.tap(find.byKey(const Key('print-pay')));
      await tester.pumpAndSettle();
      expect(find.text('Pay ₦3,100 online'), findsOneWidget);
      answers = [
        {...approved, 'payment': _payment({'items': [pending]}), 'startedPayment': pending},
      ];
      await tester.tap(find.byKey(const Key('print-pay-online')));
      await tester.pumpAndSettle();
      expect(_body(posted('pay')), {'method': 'paystack'});
      expect(opened.single.toString(), 'https://checkout.paystack.com/abc');
      expect(find.byKey(const Key('print-pay-reopen')), findsOneWidget);

      answers = [
        {...approved, 'state': 'confirmed', 'stateLabel': 'Confirmed', 'may': _may({}),
         'payment': _payment({'paidMinor': 310000, 'depositDueMinor': 0, 'balanceMinor': 310000,
                              'items': [{...pending, 'status': 'succeeded', 'statusLabel': 'Paid', 'checkoutUrl': ''}]})},
      ];
      await tester.tap(find.byKey(const Key('print-pay-check')));
      await tester.pumpAndSettle();
      expect(posted('check').url.path, endsWith('/orders/o-1/payments/p-1/check/'));
      expect(find.text('Confirmed'), findsOneWidget);
      expect(find.byKey(const Key('print-pay-check')), findsNothing);
    });

    testWidgets('a transfer uploads its proof, then pays with it', (tester) async {
      final approved = orderJson({
        'state': 'awaiting_payment', 'stateLabel': 'Waiting for payment', 'approvedAt': '2027-01-01T11:00:00+01:00',
        'payment': _payment({
          'online': false,
          'transfer': {'bank': 'Test Bank', 'accountName': 'SkulGen Ltd', 'accountNumber': '0123456789', 'narration': 'PR-00001'},
        }),
        'may': _may({'pay': true}),
      });
      await open(tester, approved, pickProof: () async => PickedProof(name: 'teller.pdf', bytes: _pdf));
      await tester.tap(find.byKey(const Key('print-pay')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-pay-online')), findsNothing);
      expect(find.text('0123456789'), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-pay-proof')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('print-pay-note')), 'Paid by Ada Owner');
      answers = [
        {...approved, 'startedPayment': {'id': 'p-2', 'reference': 'skt-1', 'method': 'transfer', 'part': 'deposit',
                                         'status': 'awaiting_check', 'statusLabel': 'Waiting for SkulGen to check it',
                                         'amountMinor': 310000, 'checkoutUrl': ''}},
      ];
      await tester.tap(find.byKey(const Key('print-pay-transfer')));
      await tester.pumpAndSettle();
      final initiate = _body(server.requests.firstWhere((r) => r.url.path.endsWith('/media/assets/')));
      expect((initiate['ownerType'], initiate['ownerId'], initiate['category'], initiate['mimeType']),
          ('print_order_payment', 'o-1', 'print_payment_proof', 'application/pdf'));
      expect(_body(posted('pay')), {'method': 'transfer', 'proofAssetId': 'a-proof', 'note': 'Paid by Ada Owner'});
      expect(find.textContaining('Transfer sent for SkulGen to check'), findsOneWidget);
    });

    testWidgets('an order on its way is confirmed, or a problem is reported', (tester) async {
      final onTheWay = orderJson({
        'state': 'dispatched', 'stateLabel': 'On its way', 'approvedAt': '2027-01-01T11:00:00+01:00',
        'payment': _payment({'paidMinor': 620000, 'depositDueMinor': 0, 'balanceMinor': 0, 'blocked': 'paid'}),
        'delivery': {'dueOn': '2027-01-20', 'dispatchedAt': '2027-01-19T15:00:00+01:00', 'carrier': 'GIG Logistics',
                     'tracking': 'WB-123', 'note': 'Two boxes', 'deliveredAt': null},
        'may': _may({'confirmDelivery': true, 'reportProblem': true}),
      });
      await open(tester, onTheWay);
      expect(find.text('GIG Logistics'), findsOneWidget);
      expect(find.text('WB-123'), findsOneWidget);
      answers = [{...onTheWay, 'state': 'disputed', 'stateLabel': 'Problem reported', 'may': _may({})}];
      await tester.tap(find.byKey(const Key('print-report-problem')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-problem-kind-damaged')));
      await tester.enterText(find.byKey(const Key('print-problem-description')), 'Rain got into one box');
      await tester.pump();
      await tester.tap(find.byKey(const Key('print-problem-send')));
      await tester.pumpAndSettle();
      expect(_body(posted('report-problem')), {'kind': 'damaged', 'description': 'Rain got into one box'});
      expect(find.text('Sent. SkulGen will answer it here.'), findsOneWidget);
    });

    testWidgets('it arrived', (tester) async {
      final onTheWay = orderJson({
        'state': 'dispatched', 'stateLabel': 'On its way',
        'delivery': {'dueOn': '2027-01-20', 'dispatchedAt': '2027-01-19T15:00:00+01:00', 'carrier': '', 'tracking': '',
                     'note': '', 'deliveredAt': null},
        'may': _may({'confirmDelivery': true}),
      });
      await open(tester, onTheWay);
      answers = [{...onTheWay, 'state': 'delivered', 'stateLabel': 'Delivered', 'may': _may({})}];
      await tester.tap(find.byKey(const Key('print-confirm-delivery')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-reason-confirm')));
      await tester.pumpAndSettle();
      expect(_body(posted('confirm-delivery')), {'note': ''});
      expect(find.text('Delivered'), findsOneWidget);
    });

    testWidgets('someone who only pays sees no pupils, files or history', (tester) async {
      final json = orderJson({
        'state': 'awaiting_payment', 'stateLabel': 'Waiting for payment', 'approvedAt': '2027-01-01T11:00:00+01:00',
        'payment': _payment({}), 'may': _may({'pay': true}),
      })
        ..remove('check')
        ..remove('files')
        ..remove('events');
      await open(tester, json, who: member(SchoolRole.accountant));
      expect(find.text('Pupils'), findsNothing);
      expect(find.text('Files'), findsNothing);
      expect(find.text('History'), findsNothing);
      expect(find.byKey(const Key('print-pay')), findsOneWidget);
    });
  });

  testWidgets('on a small phone the order, its payment sheet and the new order form fit', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3; // 360 x 640
    addTearDown(tester.view.reset);
    final order = orderJson({
      'state': 'awaiting_payment', 'stateLabel': 'Waiting for payment', 'approvedAt': '2027-01-01T11:00:00+01:00',
      'classes': [
        {'id': 'c-1', 'name': 'Junior Secondary School 1 Ƙofar Kudu (Science stream)'},
        {'id': 'c-2', 'name': 'Junior Secondary School 2 Ƙofar Kudu (Arts stream)'},
      ],
      'payment': _payment({
        'transfer': {'bank': 'First Bank of Nigeria Limited', 'accountName': 'SkulGen Technologies Limited',
                     'accountNumber': '0123456789', 'narration': 'PR-00001'},
      }),
      'delivery': {'dueOn': '2027-01-20', 'dispatchedAt': null, 'carrier': '', 'tracking': '', 'note': '', 'deliveredAt': null},
      'may': _may({'pay': true, 'withdrawApproval': true, 'cancel': true}),
    });
    final server = FakeServer((request) async {
      if (request.url.path.endsWith('/products/')) {
        return jsonResponse({'products': [
          {'code': 'report_card', 'name': 'Printed report cards', 'unit': 'card', 'minimumQuantity': 1,
           'options': {'paper': {'label': 'Paper', 'default': 'standard',
                                 'choices': {'standard': 'Standard paper', 'premium': 'Thick, premium paper'}}}},
        ]});
      }
      return jsonResponse(order);
    });
    final api = PrintOrdersApi(api: apiFor(server));
    await tester.pumpWidget(MaterialApp(home: PrintOrderPage(membership: owner, api: api, orderId: 'o-1')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 10; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('print-pay')), -200, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('print-pay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-pay-full')), findsOneWidget);
    expect(find.text('0123456789'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      home: NewPrintOrderPage(
        membership: owner,
        api: api,
        loadChoices: () async => const PrintOrderChoices(
          terms: [PrintChoice(id: 't-1', name: 'Second Term', detail: '2026/2027 academic session', active: true)],
          classes: [PrintChoice(id: 'c-1', name: 'Junior Secondary School 1 Ƙofar Kudu (Science stream)', detail: 'Secondary')],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('new-print-start')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('new-print-start')), findsOneWidget);
  });

  group('reaching orders through a duty', () {
    PrintDatabase withDuties(SchoolMembership who, List<String> duties) => PrintDatabase()
      ..put('owner_job_assignment', 'JOB-1', {'status': 'active', 'membershipId': who.id, 'duties': duties});

    testWidgets('My Duties offers SkulGen Print orders to whoever holds a print duty', (tester) async {
      final principal = member(SchoolRole.principal);
      final database = withDuties(principal, ['printing.order']);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: MyDutiesPage(membership: principal, repository: MyDutiesRepository(database: database, membership: principal))),
      ));
      await tester.pumpAndSettle();
      expect(find.text('SkulGen Print orders'), findsOneWidget);
      expect(find.textContaining('prepare printed report card orders'), findsOneWidget);
    });

    testWidgets('the finance tile shows only with the pay duty', (tester) async {
      final accountant = member(SchoolRole.accountant);
      for (final (duties, shown) in [(<String>[], false), (['printing.pay'], true)]) {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: PrintDutyTile(key: UniqueKey(), membership: accountant, database: withDuties(accountant, duties))),
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('print-duty-tile')), shown ? findsOneWidget : findsNothing);
      }
      expect(find.textContaining('Pay for approved print orders'), findsOneWidget);
    });
  });
}

Map<String, Object?> _asset(String id) => {
      'id': id, 'ownerType': 'print_order_payment', 'ownerId': 'o-1', 'category': 'print_payment_proof',
      'fileName': 'teller.pdf', 'mimeType': 'application/pdf', 'mediaType': 'document', 'byteSize': 14,
      'visibility': 'private', 'status': 'uploaded', 'failureCode': '', 'caption': '', 'width': null, 'height': null,
      'hasThumbnail': false, 'uploadedByMembershipId': 'm-proprietor', 'createdAt': '2027-01-01T11:00:00+01:00',
      'updatedAt': '2027-01-01T11:00:00+01:00', 'version': 1,
    };
