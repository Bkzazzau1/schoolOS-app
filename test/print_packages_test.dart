import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/print/data/print_order_choices.dart';
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/domain/print_package.dart';
import 'package:schoolos_app/features/print/presentation/print_order_sections.dart';
import 'package:schoolos_app/features/print/presentation/print_orders_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show member;
import 'print_orders_test.dart' show orderJson;

/// SkulGen Print packages (print.md 6, step 11): the school sees its package for the term and what is left, and an
/// order's price says how many its package covers. The app never sells a package: SkulGen staff give it.

Map<String, Object?> _price(Map<String, Object?> over) => {
  'currency': 'NGN',
  'quantity': 3,
  'unitPriceMinor': 60000,
  'setupMinor': 0,
  'deliveryMinor': 500000,
  'rushMinor': 0,
  'discountMinor': 0,
  'totalMinor': 560000,
  'depositPercent': 50,
  'depositMinor': 280000,
  'placeholder': true,
  'final': false,
  'includedQuantity': 2,
  'chargedQuantity': 1,
  'package': {'name': 'Standard', 'term': 'First Term', 'session': '2026/2027', 'placeholder': true},
  ...over,
};

final _package = {
  'id': 'pk-1',
  'code': 'standard',
  'name': 'Standard',
  'description': 'Software, printed report cards and customized exam sheets.',
  'placeholder': true,
  'term': {'id': 't-1', 'name': 'First Term', 'session': '2026/2027'},
  'startsOn': '2026-09-08',
  'endsOn': '2026-12-18',
  'pupils': 240,
  'items': [
    {
      'product': 'report_card',
      'name': 'Printed report cards',
      'unit': 'card',
      'perPupil': 1,
      'included': 240,
      'used': 120,
      'left': 120,
    },
    {
      'product': 'answer_booklet',
      'name': 'Answer booklets',
      'unit': 'booklet',
      'perPupil': 10,
      'included': 2400,
      'used': 0,
      'left': 2400,
    },
  ],
};

Future<void> _show(WidgetTester tester, PrintPrice price) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(child: PrintPriceSection(price: price)),
    ),
  ),
);

void main() {
  test('a price reads what the package covers, and an older server means none', () {
    final price = PrintPrice.fromJson(_price({}))!;
    expect((price.includedQuantity, price.chargedQuantity), (2, 1));
    expect((price.packageName, price.packageTerm), ('Standard', 'First Term 2026/2027'));
    final old = PrintPrice.fromJson(_price({'includedQuantity': null, 'chargedQuantity': null, 'package': null}))!;
    expect((old.includedQuantity, old.chargedQuantity, old.packageName), (0, 3, ''));
    // Never more covered than ordered.
    expect(PrintPrice.fromJson(_price({'includedQuantity': 9, 'chargedQuantity': null}))!.chargedQuantity, 0);
  });

  testWidgets('the price says how many the package covers and charges only the rest', (tester) async {
    await _show(tester, PrintPrice.fromJson(_price({}))!);
    expect(find.text('In your Standard package (First Term 2026/2027)'), findsOneWidget);
    expect(find.text('2 free'), findsOneWidget);
    expect(find.text('1 × ₦600'), findsOneWidget);
    expect(find.text('₦600'), findsOneWidget);
    expect(find.text('₦5,600'), findsOneWidget);
  });

  testWidgets('an order wholly inside the package pays only delivery', (tester) async {
    await _show(
      tester,
      PrintPrice.fromJson(_price({'includedQuantity': 3, 'chargedQuantity': 0, 'totalMinor': 500000}))!,
    );
    expect(find.text('3 free'), findsOneWidget);
    expect(find.textContaining('× ₦600'), findsNothing);
    expect(find.text('Delivery'), findsOneWidget);
  });

  testWidgets('a package with nothing left says so, and without a package the price is as before', (tester) async {
    await _show(tester, PrintPrice.fromJson(_price({'includedQuantity': 0, 'chargedQuantity': 3}))!);
    expect(find.byKey(const Key('print-price-package-used')), findsOneWidget);
    expect(find.text('3 × ₦600'), findsOneWidget);
    await _show(tester, PrintPrice.fromJson(_price({'includedQuantity': 0, 'chargedQuantity': 3, 'package': null}))!);
    expect(find.byKey(const Key('print-price-package-used')), findsNothing);
    expect(find.byKey(const Key('print-price-included')), findsNothing);
    expect(find.text('3 × ₦600'), findsOneWidget);
  });

  testWidgets("the orders page shows the latest term's package and what is left, and no price for it", (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final server = FakeServer((request) async {
      final path = request.url.path;
      if (path.endsWith('/printing/packages/')) {
        return jsonResponse({
          'packages': [
            _package,
            {
              ..._package,
              'id': 'pk-0',
              'term': {'id': 't-0', 'name': 'Third Term', 'session': '2025/2026'},
            },
          ],
        });
      }
      return jsonResponse({
        'orders': [orderJson()],
      });
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrintOrdersPage(
            membership: member(SchoolRole.proprietor),
            api: PrintOrdersApi(api: apiFor(server)),
            loadChoices: () async => const PrintOrderChoices(terms: [], classes: []),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Your Standard package · First Term 2026/2027'), findsOneWidget);
    expect(find.textContaining('Third Term'), findsNothing);
    expect(find.text('120 of 240 left'), findsOneWidget);
    expect(find.text('2400 of 2400 left'), findsOneWidget);
    expect(find.byKey(const Key('print-package-placeholder')), findsOneWidget);
    expect(find.textContaining('For 240 pupils'), findsOneWidget);
    expect(find.byKey(const Key('print-order-o-1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no package, or a server without packages, shows the orders alone', (tester) async {
    final server = FakeServer((request) async {
      if (request.url.path.endsWith('/printing/packages/')) return jsonResponse({'detail': 'Not found.'}, 404);
      return jsonResponse({
        'orders': [orderJson()],
      });
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PrintOrdersPage(
            membership: member(SchoolRole.proprietor),
            api: PrintOrdersApi(api: apiFor(server)),
            loadChoices: () async => const PrintOrderChoices(terms: [], classes: []),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('print-package')), findsNothing);
    expect(find.byKey(const Key('print-order-o-1')), findsOneWidget);
  });

  test('a package reads its term, pupils and items', () {
    final package = PrintPackage.fromJson(_package);
    expect(
      (package.name, package.term, package.pupils, package.placeholder),
      ('Standard', 'First Term 2026/2027', 240, true),
    );
    expect(package.items.map((i) => (i.product, i.perPupil, i.included, i.used, i.left)), [
      ('report_card', 1, 240, 120, 120),
      ('answer_booklet', 10, 2400, 0, 2400),
    ]);
  });
}
