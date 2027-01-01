import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/sync/server_confirm.dart';
import 'package:schoolos_app/features/print/data/designs_api.dart';
import 'package:schoolos_app/features/print/data/print_repository.dart';
import 'package:schoolos_app/features/print/domain/design_format.dart';
import 'package:schoolos_app/features/print/presentation/print_page.dart';
import 'package:schoolos_app/features/print/presentation/sheet_design_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);
final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 sheets'));

Stream<Uint8List> _onePage(Uint8List pdf) => Stream.fromIterable([_png]);

Map<String, Object?> _sheet(String product, [Map<String, Object?> settings = const {}]) => {
  'format': 1,
  'product': product,
  'template': 'classic',
  'settings': settings,
};

void main() {
  group('the sheet design format (the same cases as the server)', () {
    test('every sheet starts from its template', () {
      Map<String, Object?> settings(String product) =>
          startingSheetDesign(product)['settings']! as Map<String, Object?>;
      expect(settings('answer_booklet')['pages'], 8);
      expect(settings('answer_booklet')['marksTable'], 10);
      expect(settings('answer_sheet')['marksTable'], 0);
      expect(settings('objective_sheet')['questions'], 50);
      expect(settings('objective_sheet')['options'], 'ABCD');
      expect(settings('graph_sheet')['grid'], '2mm');
      expect(settings('graph_sheet')['instructions'], '');
      expect(settings('answer_sheet')['title'], 'Answer Sheet');
      expect(startingSheetDesign('graph_sheet', 'clean')['template'], 'clean');
    });

    test('what a sheet may be set to', () {
      expect(
        (normalizeDesign(_sheet('answer_booklet', {'pages': 16, 'marksTable': 20}))['settings']! as Map)['pages'],
        16,
      );
      expect(
        (normalizeDesign(_sheet('objective_sheet', {'questions': 200, 'options': 'ABCDE'}))['settings']!
            as Map)['options'],
        'ABCDE',
      );
      for (final (product, settings) in <(String, Map<String, Object?>)>[
        ('answer_booklet', {'pages': 5}),
        ('answer_booklet', {'marksTable': 21}),
        ('answer_sheet', {'marksTable': 11}),
        ('objective_sheet', {'questions': 201}),
        ('objective_sheet', {'questions': 4}),
        ('objective_sheet', {'questions': '60'}),
        ('objective_sheet', {'options': 'ABC'}),
        ('graph_sheet', {'grid': '3mm'}),
        ('answer_sheet', {'ruling': 'tiny'}),
        ('answer_booklet', {'show': <String, Object?>{}}),
        ('graph_sheet', {'pages': 8}),
        ('answer_booklet', {'signatures': <Object?>[]}),
        ('answer_sheet', {'instructions': 'x' * 601}),
        ('answer_sheet', {'margin': 'yes'}),
      ]) {
        expect(
          () => normalizeDesign(_sheet(product, settings)),
          throwsA(isA<DesignRejected>()),
          reason: '$product $settings',
        );
      }
      expect(() => normalizeDesign({..._sheet('graph_sheet'), 'template': 'fancy'}), throwsA(isA<DesignRejected>()));
    });

    test('a sheet must ask whose it is', () {
      expect(
        () => normalizeDesign(
          _sheet('answer_sheet', {
            'candidate': {'name': false, 'admissionNumber': false},
          }),
        ),
        throwsA(
          isA<DesignRejected>().having((e) => e.message, 'message', contains("pupil's name or admission number")),
        ),
      );
      final design = SheetDesign(
        normalizeDesign(
          _sheet('answer_sheet', {
            'candidate': {'name': false},
          }),
        ),
      );
      expect(design.candidate('name'), isFalse);
      expect(design.candidate('admissionNumber'), isTrue);
    });

    test("sheet drafts are read; a report card's own reader never takes one", () {
      expect(
        DesignDraft.maybeFromJson({
          'name': '',
          'design': _sheet('graph_sheet', {'grid': '5mm'}),
        }),
        isNotNull,
      );
      expect(
        PublishedDesign.maybeFromJson({'version': 1, 'design': _sheet('answer_booklet'), 'checksum': 'c'}),
        isNotNull,
      );
      expect(() => ReportCardDesign.of(_sheet('answer_booklet')), throwsA(isA<DesignRejected>()));
      expect(() => normalizeDesign(_sheet('answer_booklet'), product: 'report_card'), throwsA(isA<DesignRejected>()));
    });

    test('pages in one copy, as the server draws them', () {
      int pages(String product, [Map<String, Object?> settings = const {}]) =>
          SheetDesign(normalizeDesign(_sheet(product, settings))).pagesPerCopy;
      expect(pages('answer_booklet', {'pages': 12}), 12);
      expect(pages('answer_sheet'), 2);
      expect(pages('graph_sheet'), 1);
      expect(pages('objective_sheet', {'questions': 100}), 1);
      expect(pages('objective_sheet', {'questions': 101}), 2);
    });
  });

  group('exam sheet designs in the app', () {
    late PrintDatabase database;
    late List<(Uint8List, String)> printed;
    late FakeServer server;

    setUp(() {
      database = PrintDatabase()
        ..put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': ''})
        ..put('academic_session', 'ses-1', {'id': 'ses-1', 'name': '2026/2027'})
        ..put('academic_term', 't-1', {
          'id': 't-1',
          'name': 'First Term',
          'sessionId': 'ses-1',
          'status': 'active',
          'sequence': 1,
        })
        ..put('academic_class', 'c-1', {'id': 'c-1', 'name': 'JSS 1A', 'section': 'Secondary', 'levelOrder': 7});
      printed = [];
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/preview/') || path.endsWith('/pdf/')) {
          if (request.url.queryParameters['classId'] == 'c-empty') {
            return jsonResponse({
              'code': 'rejected',
              'message': 'There is nobody on this class\'s list for that term.',
            }, 422);
          }
          return http.Response.bytes(_pdf, 200, headers: {'content-type': 'application/pdf'});
        }
        if (path.endsWith('/check/')) return jsonResponse({'ready': true, 'problems': []});
        if (path.endsWith('/publish/')) {
          return jsonResponse({
            'version': {
              'designId': 'answer_booklet',
              'version': 1,
              'checksum': 'c',
              'publishedByMembershipId': 'm',
              'publishedAt': '2027-01-01T09:00:00Z',
            },
            'created': true,
          }, 201);
        }
        return jsonResponse({}, 404);
      });
    });

    PrintRepository repository() => PrintRepository(
      database: database,
      confirm: ServerConfirm(database: database, syncNow: () async => database.sent()),
    );

    Future<void> size(WidgetTester tester, Size value) async {
      tester.view.physicalSize = value;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Future<void> openSheet(
      WidgetTester tester,
      String product, {
      String? sectionId,
      bool online = true,
      SchoolMembership? who,
      Size at = const Size(1400, 3200),
    }) async {
      await size(tester, at);
      final repo = repository();
      final snapshot = await repo.load(who ?? member(SchoolRole.proprietor));
      await tester.pumpWidget(
        MaterialApp(
          home: SheetDesignPage(
            snapshot: snapshot,
            repository: repo,
            product: product,
            sectionId: sectionId,
            api: online ? DesignsApi(api: apiFor(server)) : null,
            printer: (pdf, name) async => printed.add((pdf, name)),
            rasterize: _onePage,
            loadChoices: () => repo.orderChoices(snapshot.membership),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    Map<String, Object?> saved(String id) => (database.records['school_design/$id']!.payload['design']! as Map).cast();

    Future<void> choose(WidgetTester tester, String key, String item) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item).last);
      await tester.pumpAndSettle();
    }

    testWidgets("a section's booklet design is saved under its own id, with its pages and marks table", (tester) async {
      await openSheet(tester, 'answer_booklet', sectionId: 'sec-pri');
      expect(find.text('Answer booklet · Primary School'), findsOneWidget);
      await choose(tester, 'sheet-pages', '12 pages');
      await choose(tester, 'sheet-marksTable', '5 questions and a total');
      await tester.tap(find.byKey(const Key('sheet-candidate-date')));
      await tester.tap(find.text('Wide'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('sheet-save')));
      await tester.tap(find.byKey(const Key('sheet-save')));
      await tester.pumpAndSettle();
      final design = saved('answer_booklet:sec-pri');
      final settings = design['settings']! as Map;
      expect(design['product'], 'answer_booklet');
      expect((settings['pages'], settings['marksTable'], settings['ruling']), (12, 5, 'wide'));
      expect((settings['candidate'] as Map)['date'], isFalse);
      expect(find.text('Draft saved.'), findsOneWidget);
    });

    testWidgets('the preview comes from the school server; without one the page says so', (tester) async {
      await openSheet(tester, 'graph_sheet');
      final previews = server.requests.where((r) => r.url.path.endsWith('/designs/preview/')).toList();
      expect(previews, hasLength(1));
      expect((jsonDecode(previews.single.body) as Map)['design']['product'], 'graph_sheet');
      await tester.tap(find.text('5 mm'));
      await tester.pumpAndSettle(const Duration(seconds: 2));
      final again = server.requests.where((r) => r.url.path.endsWith('/designs/preview/')).toList();
      expect(again, hasLength(2));
      expect(((jsonDecode(again.last.body) as Map)['design']['settings'] as Map)['grid'], '5mm');

      await openSheet(tester, 'graph_sheet', online: false);
      expect(find.byKey(const Key('sheet-preview-offline')), findsOneWidget);
      expect(find.byKey(const Key('sheet-download')), findsNothing);
      expect(find.byKey(const Key('sheet-save')), findsOneWidget);
    });

    testWidgets('an objective sheet takes 5 to 200 questions and A to D or A to E', (tester) async {
      await openSheet(tester, 'objective_sheet');
      await tester.enterText(find.byKey(const Key('sheet-questions')), '201');
      await tester.pump();
      expect(find.textContaining('The number of questions must be a whole number from 5 to 200'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('sheet-save'))).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('sheet-questions')), '60');
      await tester.tap(find.text('A to E'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-save')));
      await tester.pumpAndSettle();
      final settings = saved('objective_sheet')['settings']! as Map;
      expect((settings['questions'], settings['options']), (60, 'ABCDE'));
    });

    testWidgets('checking and publishing use the sheet design id; the administrator does not publish', (tester) async {
      await openSheet(tester, 'answer_booklet');
      await tester.tap(find.byKey(const Key('sheet-check')));
      await tester.pumpAndSettle();
      expect(server.requests.last.url.path, endsWith('/designs/answer_booklet/check/'));
      expect(find.text('Ready to publish: nothing stops this design.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sheet-publish')));
      await tester.pumpAndSettle();
      expect(server.requests.last.url.path, endsWith('/designs/answer_booklet/publish/'));
      expect(find.textContaining('Published as version 1'), findsOneWidget);

      await openSheet(tester, 'answer_booklet', who: member(SchoolRole.administrator));
      expect(find.byKey(const Key('sheet-check')), findsOneWidget);
      expect(find.byKey(const Key('sheet-publish')), findsNothing);
    });

    testWidgets('printing sheets: blank for a section, named for a class, extra sheets, and refusals', (tester) async {
      await openSheet(tester, 'answer_sheet', sectionId: 'sec-pri');
      await tester.tap(find.byKey(const Key('sheet-download')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sheet-subject')), 'Basic Science');
      await tester.tap(find.byKey(const Key('sheet-get')));
      await tester.pumpAndSettle();
      var asked = server.requests.last.url;
      expect(asked.path, endsWith('/designs/sheets/answer_sheet/pdf/'));
      expect(asked.queryParameters, containsPair('kind', 'blank'));
      expect(asked.queryParameters, containsPair('section', 'sec-pri'));
      expect(asked.queryParameters, containsPair('subject', 'Basic Science'));
      expect(printed.last.$2, 'Answer sheets - Basic Science');
      expect(find.byType(AlertDialog), findsNothing);

      await tester.tap(find.byKey(const Key('sheet-download')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-kind-named')));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.byKey(const Key('sheet-get'))).onPressed, isNull, reason: 'no class yet');
      await tester.tap(find.byKey(const Key('sheet-class')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JSS 1A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-copies')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-get')));
      await tester.pumpAndSettle();
      asked = server.requests.last.url;
      expect(asked.queryParameters, containsPair('kind', 'named'));
      expect(asked.queryParameters, containsPair('termId', 't-1'));
      expect(asked.queryParameters, containsPair('classId', 'c-1'));
      expect(asked.queryParameters, containsPair('copies', '2'));
      expect(asked.queryParameters.containsKey('section'), isFalse);
      expect(printed.last.$2, 'Answer sheets - JSS 1A');

      await tester.tap(find.byKey(const Key('sheet-download')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-kind-extra')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-subject')), findsNothing);
      await tester.tap(find.byKey(const Key('sheet-get')));
      await tester.pumpAndSettle();
      expect(server.requests.last.url.queryParameters, containsPair('kind', 'extra'));
      expect(printed.last.$2, 'Extra sheet');

      database.put('academic_class', 'c-empty', {
        'id': 'c-empty',
        'name': 'SS 3A',
        'section': 'Secondary',
        'levelOrder': 12,
      });
      await tester.tap(find.byKey(const Key('sheet-download')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-kind-named')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-class')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SS 3A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet-get')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-problem')), findsOneWidget);
      expect(find.textContaining('nobody on this class'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    testWidgets('the extra sheet is offered only for the answer sheet', (tester) async {
      await openSheet(tester, 'answer_booklet');
      await tester.tap(find.byKey(const Key('sheet-download')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sheet-kind-extra')), findsNothing);
      expect(find.textContaining('a new booklet number each'), findsOneWidget);
    });

    testWidgets('the Print page lists each document and opens the sheet design', (tester) async {
      await size(tester, const Size(1400, 3200));
      database.put('school_design_published', 'objective_sheet', {
        'version': 4,
        'design': startingSheetDesign('objective_sheet'),
        'checksum': 'abc',
        'publishedAt': '2027-01-01T10:00:00Z',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrintPage(membership: member(SchoolRole.proprietor), repository: repository(), rasterize: _onePage),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Not published: cards print with the classic template'), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Objective sheet (exam sheet)').last);
      await tester.pumpAndSettle();
      expect(find.text('Published version 4'), findsOneWidget);
      expect(find.textContaining('boxes A to D or A to E'), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-design-school')));
      await tester.pumpAndSettle();
      expect(find.text('Objective sheet · the whole school'), findsOneWidget);
      expect(find.byKey(const Key('sheet-questions')), findsOneWidget);
    });

    group('on a small phone', () {
      Future<void> scrollThrough(WidgetTester tester) async {
        for (var i = 0; i < 40; i++) {
          await tester.drag(find.byKey(const ValueKey('sheet-settings-0')), const Offset(0, -300));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      for (final product in sheetProducts) {
        testWidgets('the $product editor and its print dialog fit at 360 px', (tester) async {
          database.put('academic_section', 'sec-long', {
            'name': 'Makarantar Firamare ta Ɗan Fodio, Ƙofar Gabas',
            'stage': 'Primary',
            'campusId': '',
          });
          await openSheet(tester, product, sectionId: 'sec-long', at: const Size(360, 640));
          await scrollThrough(tester);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('Preview'));
          await tester.pumpAndSettle(const Duration(seconds: 1));
          expect(tester.takeException(), isNull);
          await tester.tap(find.byKey(const Key('sheet-download')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('sheet-kind-named')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        });
      }
    });
  });
}
