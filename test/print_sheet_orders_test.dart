import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/print/data/print_order_choices.dart';
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/presentation/new_print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/new_sheet_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_orders_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show member;
import 'print_orders_test.dart' show orderJson;

/// Exam sheets ordered from SkulGen Print (print.md 5, step 10): blank or named, the suggested quantity, booklet
/// numbers, pack labels, and the report card form listing only report cards.

final _products = {
  'products': [
    {'code': 'answer_booklet', 'name': 'Answer booklets', 'kind': 'exam_sheet', 'unit': 'booklet', 'minimumQuantity': 1,
     'options': {'pages': {'label': 'Pages', 'default': '8', 'setBy': 'design',
                           'choices': {'4': '4 pages', '8': '8 pages', '12': '12 pages', '16': '16 pages'}}}},
    {'code': 'answer_sheet', 'name': 'Answer sheets', 'kind': 'exam_sheet', 'unit': 'sheet', 'minimumQuantity': 1,
     'options': {}},
    {'code': 'report_card', 'name': 'Printed report cards', 'kind': 'report_card', 'unit': 'card', 'minimumQuantity': 1,
     'options': {'paper': {'label': 'Paper', 'default': 'standard',
                           'choices': {'standard': 'Standard paper', 'premium': 'Thick, premium paper'}}}},
  ],
};

Map<String, Object?> sheetOrderJson([Map<String, Object?> over = const {}]) => orderJson({
      'product': 'answer_booklet', 'productName': 'Answer booklets', 'unit': 'booklet',
      'term': {'id': '', 'name': '', 'session': ''}, 'classes': [], 'quantity': 120, 'options': {'pages': '8'},
      'sheet': {'kind': 'blank', 'section': '', 'subject': 'Mathematics', 'perSubject': false, 'copies': 1,
                'firstNumber': '', 'lastNumber': ''},
      'check': {'problems': 0, 'leftOut': 0, 'pupils': []},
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

void main() {
  final owner = member(SchoolRole.proprietor);

  Future<void> tall(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  group('what the server sends', () {
    test('products say whether they are exam sheets, and a design sets a booklet\'s pages', () {
      final products = [for (final p in _products['products']!) PrintProduct.fromJson(p)];
      expect(products.map((p) => p.isSheet), [true, true, false]);
      expect(products.first.options.single.setByDesign, isTrue);
      expect(products.first.choosable, isEmpty);
      expect(products.last.choosable.single.key, 'paper');
    });

    test('an exam sheet order reads its choices, numbers and files', () {
      final order = PrintOrder.fromJson(sheetOrderJson({
        'sheet': {'kind': 'named', 'section': '', 'subject': '', 'perSubject': true, 'copies': 2,
                  'firstNumber': '000101', 'lastNumber': '000220'},
        'files': {'status': 'ready', 'error': '', 'items': [
          {'id': 'f-1', 'classId': 'c-1', 'className': 'Primary 5A', 'part': 1, 'parts': 1, 'copies': 120, 'pages': 960,
           'runs': 1, 'firstNumber': '000101', 'lastNumber': '000220', 'contents': 'print'},
          {'id': 'f-2', 'classId': 'labels', 'className': 'Pack labels', 'part': 1, 'parts': 1, 'copies': 3, 'pages': 1,
           'runs': 1, 'firstNumber': '', 'lastNumber': '', 'contents': 'labels'},
        ]},
      }));
      expect((order.isSheets, order.units, order.sheet!.isNamed), (true, '120 booklets', true));
      expect(order.sheet!.summary, 'Named, one set for each subject · 2 sets each · Booklet No. 000101 to 000220');
      expect(order.files.first.detail(order.unit), '120 booklets · 960 pages · Booklet No. 000101 to 000220');
      expect((order.files.last.isLabels, order.files.last.detail()), (true, '3 pack labels · 1 page'));
      // A report card order has no sheet, and its files read as before.
      final cards = PrintOrder.fromJson(orderJson());
      expect((cards.isSheets, cards.units), (false, '2 cards'));
    });

    test('blank sheets are one copy printed many times', () {
      const file = PrintFileItem(id: 'f', className: 'Blank answer sheets', part: 1, parts: 1, copies: 1, pages: 2, runs: 500);
      expect(file.detail('sheet'), '1 sheet, printed 500 times · 2 pages');
    });

    test('the suggestion says how it was counted', () {
      final found = SheetSuggestion.fromJson({
        'classes': [{'id': 'c-1', 'name': 'Primary 5A', 'pupils': 2, 'subjects': 2}, {'id': 'c-2', 'name': 'JSS 1A', 'pupils': 1, 'subjects': 0}],
        'pupils': 3, 'sheetsEach': 2, 'sparePercent': 10, 'spare': 1, 'quantity': 11, 'placeholder': true,
      });
      expect(found.explanation, 'Primary 5A: 2 pupils × 2 subjects\nJSS 1A: 1 pupils × 1 subjects\n'
          "× 2 each, plus 10% spare (1) = 11 (the spare is not SkulGen's final figure yet)");
    });
  });

  group('the forms', () {
    late FakeServer server;

    FakeServer serve({Map<String, Object?>? made}) => server = FakeServer((request) async {
          final path = request.url.path;
          if (path.endsWith('/printing/products/')) return jsonResponse(_products);
          if (path.endsWith('/sheets/suggestion/')) {
            return jsonResponse({
              'classes': [{'id': 'c-1', 'name': 'Primary 5A', 'pupils': 40, 'subjects': 9}],
              'pupils': 40, 'sheetsEach': 1, 'sparePercent': 10, 'spare': 36, 'quantity': 396, 'placeholder': true,
            });
          }
          if (path.endsWith('/printing/orders/') && request.method == 'GET') return jsonResponse({'orders': []});
          if (path.endsWith('/printing/orders/') && request.method == 'POST') return jsonResponse(made ?? sheetOrderJson(), 201);
          return jsonResponse(made ?? sheetOrderJson());
        });

    http.Request created() =>
        server.requests.where((r) => r.method == 'POST' && r.url.path.endsWith('/printing/orders/')).single;

    testWidgets('"New order" offers report cards or exam sheets; the report card form lists only report cards',
        (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PrintOrdersPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: () async => _choices),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-order-new')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-order-new-sheets')), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-order-new-cards')));
      await tester.pumpAndSettle();
      expect(find.byType(NewPrintOrderPage), findsOneWidget);
      expect(find.byKey(const Key('new-print-product-answer_booklet')), findsNothing);
      expect(find.text('Printed report cards'), findsOneWidget);
    });

    testWidgets('blank booklets: a suggested quantity, the design, and the server fills in the pages', (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(MaterialApp(
        home: NewSheetOrderPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: () async => _choices),
      ));
      await tester.pumpAndSettle();
      // A booklet's pages are its design's: never a choice here.
      expect(find.text('Pages'), findsNothing);
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pump();
      expect(find.text('Say how many, from 1 to 20000.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('new-sheet-class-c-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('new-sheet-suggest')));
      await tester.pumpAndSettle();
      final asked = server.requests.lastWhere((r) => r.url.path.endsWith('/sheets/suggestion/')).url.queryParameters;
      expect((asked['termId'], asked['classIds'], asked['sheetsEach']), ('t-1', 'c-1', '1'));
      expect(find.textContaining('Primary 5A: 40 pupils × 9 subjects'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('new-sheet-quantity'))).controller!.text, '396');

      await tester.tap(find.byKey(const Key('new-sheet-section')));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Secondary's design").last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-sheet-subject')), 'Mathematics');
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pumpAndSettle();
      final body = _body(created());
      expect(body['product'], 'answer_booklet');
      expect((body['sheetKind'], body['quantity'], body['section'], body['subject']), ('blank', 396, 'Secondary', 'Mathematics'));
      expect(body.containsKey('classIds'), isFalse);
      expect(body['options'], isEmpty);
    });

    testWidgets('named sheets: term, classes, one set for each subject and sets each', (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(MaterialApp(
        home: NewSheetOrderPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: () async => _choices),
      ));
      await tester.pumpAndSettle();
      // Extra sheets come only from the answer sheet's design.
      expect(find.byKey(const Key('new-sheet-kind-extra')), findsNothing);
      await tester.tap(find.byKey(const Key('new-sheet-kind-named')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-sheet-quantity')), findsNothing);
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pump();
      expect(find.text('Choose the term and at least one class.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('new-sheet-class-c-2')));
      await tester.tap(find.byKey(const Key('new-sheet-per-subject')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-sheet-subject')), findsNothing);
      await tester.tap(find.byKey(const Key('new-sheet-copies')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pumpAndSettle();
      final body = _body(created());
      expect((body['sheetKind'], body['termId'], body['perSubject'], body['copies']), ('named', 't-1', true, 2));
      expect(body['classIds'], ['c-2']);
      expect(body.containsKey('quantity'), isFalse);
      expect(body.containsKey('subject'), isFalse);
    });

    testWidgets('extra sheets are offered for answer sheets', (tester) async {
      await tall(tester);
      serve();
      await tester.pumpWidget(MaterialApp(
        home: NewSheetOrderPage(membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: () async => _choices),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-sheet-product-answer_sheet')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-sheet-kind-extra')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-sheet-quantity')), '200');
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pumpAndSettle();
      final body = _body(created());
      expect((body['product'], body['sheetKind'], body['quantity']), ('answer_sheet', 'extra', 200));
    });

    testWidgets('changing a blank draft sends its quantity and design', (tester) async {
      await tall(tester);
      serve();
      final draft = PrintOrder.fromJson(sheetOrderJson());
      await tester.pumpWidget(MaterialApp(
        home: NewSheetOrderPage(
          membership: owner, api: PrintOrdersApi(api: apiFor(server)), loadChoices: () async => _choices, editing: draft),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-sheet-product-answer_booklet')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const Key('new-sheet-quantity'))).controller!.text, '120');
      await tester.enterText(find.byKey(const Key('new-sheet-quantity')), '150');
      await tester.tap(find.byKey(const Key('new-sheet-start')));
      await tester.pumpAndSettle();
      final sent = server.requests.lastWhere((r) => r.url.path.endsWith('/change/'));
      final body = _body(sent);
      expect((body['quantity'], body['section'], body['subject']), (150, '', 'Mathematics'));
      expect(body.containsKey('classIds'), isFalse);
    });
  });

  group('the order', () {
    Future<FakeServer> open(WidgetTester tester, Map<String, Object?> json) async {
      await tall(tester);
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/products/')) return jsonResponse(_products);
        if (request.url.path.contains('/files/')) {
          return http.Response.bytes(Uint8List.fromList(utf8.encode('%PDF-1.7')), 200, headers: {'content-type': 'application/pdf'});
        }
        return jsonResponse(json);
      });
      await tester.pumpWidget(MaterialApp(
        home: PrintOrderPage(
          membership: owner,
          api: PrintOrdersApi(api: apiFor(server)),
          orderId: 'o-1',
          printer: (pdf, name) async {},
          loadChoices: () async => _choices,
        ),
      ));
      await tester.pumpAndSettle();
      return server;
    }

    testWidgets('a blank order shows its choices and files, with no pupils', (tester) async {
      await open(tester, sheetOrderJson({
        'state': 'awaiting_approval', 'stateLabel': 'Waiting for approval',
        'sheet': {'kind': 'blank', 'section': 'Primary', 'subject': 'Mathematics', 'perSubject': false, 'copies': 1,
                  'firstNumber': '000001', 'lastNumber': '000120'},
        'files': {'status': 'ready', 'error': '', 'items': [
          {'id': 'f-1', 'classId': 'blank', 'className': 'Blank answer booklets', 'part': 1, 'parts': 1, 'copies': 120,
           'pages': 960, 'runs': 1, 'firstNumber': '000001', 'lastNumber': '000120', 'contents': 'print'},
          {'id': 'f-2', 'classId': 'labels', 'className': 'Pack labels', 'part': 1, 'parts': 1, 'copies': 3, 'pages': 1,
           'runs': 1, 'firstNumber': '', 'lastNumber': '', 'contents': 'labels'},
        ]},
      }));
      expect(find.text('Answer booklets × 120'), findsOneWidget);
      expect(find.text("Blank · Mathematics · Primary's design · Booklet No. 000001 to 000120"), findsOneWidget);
      expect(find.text('8 pages'), findsOneWidget);
      expect(find.text('Pupils'), findsNothing);
      expect(find.text('120 booklets · 960 pages · Booklet No. 000001 to 000120'), findsOneWidget);
      expect(find.text('3 pack labels · 1 page'), findsOneWidget);
    });

    testWidgets('a named order lists every pupil, and any one can be left out', (tester) async {
      await open(tester, sheetOrderJson({
        'quantity': 4, 'term': {'id': 't-1', 'name': 'First Term', 'session': '2026/2027'},
        'classes': [{'id': 'c-1', 'name': 'Primary 5A'}],
        'sheet': {'kind': 'named', 'section': '', 'subject': '', 'perSubject': false, 'copies': 2,
                  'firstNumber': '', 'lastNumber': ''},
        'check': {'problems': 0, 'leftOut': 0, 'pupils': [
          {'studentId': 's-1', 'name': 'Amina Bello', 'admissionNumber': 'ADM-1', 'classId': 'c-1', 'className': 'Primary 5A',
           'problems': [], 'leftOut': false, 'leftOutReason': '', 'leftOutBy': '', 'copyReplaced': false},
          {'studentId': 's-2', 'name': 'Musa Ɗanjuma', 'admissionNumber': 'ADM-2', 'classId': 'c-1', 'className': 'Primary 5A',
           'problems': [], 'leftOut': false, 'leftOutReason': '', 'leftOutBy': '', 'copyReplaced': false},
        ]},
      }));
      expect(find.text('2 pupils · 0 left out'), findsOneWidget);
      expect(find.text('Leave out'), findsNWidgets(2));
      expect(find.text('ADM-2'), findsOneWidget);
      expect(find.text('Named · 2 sets each'), findsOneWidget);
      // The change button opens the exam sheet form.
      await tester.tap(find.byKey(const Key('print-change')));
      await tester.pumpAndSettle();
      expect(find.byType(NewSheetOrderPage), findsOneWidget);
      expect(find.text('Term: First Term 2026/2027'), findsOneWidget);
    });
  });

  testWidgets('on a small phone the exam sheet form fits', (tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3; // 360 x 640
    addTearDown(tester.view.reset);
    final server = FakeServer((request) async => jsonResponse(_products));
    await tester.pumpWidget(MaterialApp(
      home: NewSheetOrderPage(
        membership: owner,
        api: PrintOrdersApi(api: apiFor(server)),
        loadChoices: () async => const PrintOrderChoices(
          terms: [PrintChoice(id: 't-1', name: 'Second Term', detail: '2026/2027 academic session', active: true)],
          classes: [PrintChoice(id: 'c-1', name: 'Junior Secondary School 1 Ƙofar Kudu (Science stream)', detail: 'Secondary')],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('new-sheet-start')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('new-sheet-start')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
