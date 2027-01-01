import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/sync/server_confirm.dart';
import 'package:schoolos_app/features/print/data/designs_api.dart';
import 'package:schoolos_app/features/print/data/print_repository.dart';
import 'package:schoolos_app/features/print/domain/design_format.dart';
import 'package:schoolos_app/features/print/presentation/id_card_design_page.dart';
import 'package:schoolos_app/features/print/presentation/print_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);
final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 id cards'));

Stream<Uint8List> _onePage(Uint8List pdf) => Stream.fromIterable([_png]);

Map<String, Object?> _card([Map<String, Object?> settings = const {}, String template = 'classic']) => {
  'format': 1,
  'product': 'id_card',
  'template': template,
  'settings': settings,
};

Map<String, Object?> _settingsOf(Map<String, Object?> settings) =>
    normalizeDesign(_card(settings))['settings']! as Map<String, Object?>;

void main() {
  group('the ID card design format (the same cases as the server)', () {
    test('a card starts across, with a photo, a back and no expiry date', () {
      final settings = startingIdCardDesign()['settings']! as Map<String, Object?>;
      expect((settings['orientation'], settings['photo'], settings['photoPosition']), ('landscape', true, 'left'));
      expect(settings['fields'], {'class': true, 'admissionNumber': true, 'studentCode': false});
      expect(settings['back'], {'show': true, 'address': true, 'contacts': true});
      expect(settings['header'], {'logo': true, 'motto': false});
      expect(
        (settings['title'], settings['watermark'], settings['backText']),
        ('Student ID Card', 'none', idCardBackText),
      );
      expect(settings['expiresOn'], isNull);
      expect(settings['signatures'], isEmpty);
      expect(startingIdCardDesign('clean')['template'], 'clean');
      expect(_settingsOf({'expiresOn': '2027-07-31'})['expiresOn'], '2027-07-31');
      expect(_settingsOf({'expiresOn': null})['expiresOn'], isNull);
      expect(idCardTemplate('classic')!.product, idCardProduct);
      expect(idCardTemplate('fancy'), isNull);
    });

    test("nothing about a pupil's health, family, fees, birthday or home can be switched on", () {
      for (final field in ['dateOfBirth', 'address', 'guardian', 'bloodGroup', 'fees']) {
        expect(
          () => _settingsOf({
            'fields': {field: true},
          }),
          throwsA(isA<DesignRejected>()),
          reason: field,
        );
      }
      expect(
        () => _settingsOf({
          'back': {'homeAddress': true},
        }),
        throwsA(isA<DesignRejected>()),
      );
    });

    test('wrong settings are refused', () {
      for (final settings in <Map<String, Object?>>[
        {'orientation': 'square'},
        {'photoPosition': 'top'},
        {'watermark': 'schoolName'},
        {'photo': 'yes'},
        {'expiresOn': '31/07/2027'},
        {'expiresOn': '2027-13-01'},
        {'expiresOn': '2027-02-30'},
        {'expiresOn': 20270731},
        {'title': ''},
        {'title': 'x' * 31},
        {'backText': 'one\ntwo\nthree\nfour\nfive'},
        {'backText': 'x' * 241},
        {'qr': false},
        {
          'header': {'schoolName': false},
        },
        {
          'signatures': [
            {'markId': 'principal', 'caption': 'Principal'},
            {'markId': 'stamp', 'caption': 'Stamp'},
          ],
        },
      ]) {
        expect(() => _settingsOf(settings), throwsA(isA<DesignRejected>()), reason: '$settings');
      }
      expect(() => normalizeDesign({..._card(), 'template': 'fancy'}), throwsA(isA<DesignRejected>()));
    });

    test('an expiry date must be chosen, still to come and within ten years', () {
      final today = DateTime(2027, 1, 1, 15, 30);
      expect(idCardExpiryProblem(null, today), contains('Choose the date'));
      expect(idCardExpiryProblem('2027-01-01', today), contains('has passed'));
      expect(idCardExpiryProblem('2026-12-31', today), contains('has passed'));
      expect(idCardExpiryProblem('2037-06-01', today), contains('at most 10 years'));
      expect(idCardExpiryProblem('2027-01-02', today), isNull);
      expect(idCardExpiryProblem('2027-07-31', today), isNull);
    });

    test("ID card drafts are read; a report card's own reader never takes one", () {
      expect(
        DesignDraft.maybeFromJson({
          'name': '',
          'design': _card({'orientation': 'portrait'}),
        }),
        isNotNull,
      );
      expect(PublishedDesign.maybeFromJson({'version': 1, 'design': _card(), 'checksum': 'c'}), isNotNull);
      expect(() => ReportCardDesign.of(_card()), throwsA(isA<DesignRejected>()));
      expect(() => normalizeDesign(_card(), product: 'report_card'), throwsA(isA<DesignRejected>()));
      final design = IdCardDesign(normalizeDesign(_card({'orientation': 'portrait', 'photo': false})));
      expect((design.orientation, design.photo, design.hasBack, design.expiresOn), ('portrait', false, true, null));
      expect(design.field('class'), isTrue);
      expect(design.field('studentCode'), isFalse);
    });
  });

  group('the ID card design in the app', () {
    late PrintDatabase database;
    late List<(Uint8List, String)> printed;
    late FakeServer server;

    setUp(() {
      database = PrintDatabase()
        ..put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': ''});
      printed = [];
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/designs/preview/')) {
          return http.Response.bytes(_pdf, 200, headers: {'content-type': 'application/pdf'});
        }
        if (path.endsWith('/check/')) {
          return jsonResponse({
            'ready': false,
            'problems': [
              {'code': 'expiry_missing', 'message': 'Choose the date these ID cards stop being valid.'},
            ],
          });
        }
        if (path.endsWith('/publish/')) {
          return jsonResponse({
            'version': {
              'designId': 'id_card',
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

    Future<void> openCard(
      WidgetTester tester, {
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
          home: IdCardDesignPage(
            snapshot: snapshot,
            repository: repo,
            sectionId: sectionId,
            api: online ? DesignsApi(api: apiFor(server)) : null,
            printer: (pdf, name) async => printed.add((pdf, name)),
            rasterize: _onePage,
            today: DateTime(2027, 1, 1),
          ),
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }

    Map<String, Object?> saved(String id) => (database.records['school_design/$id']!.payload['design']! as Map).cast();

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('the expiry date is chosen on a calendar and saved with the rest of the card', (tester) async {
      await openCard(tester, sectionId: 'sec-pri');
      expect(find.text('Student ID card · Primary School'), findsOneWidget);
      expect(find.text('Choose a date'), findsOneWidget);
      expect(find.text('Choose the date these ID cards stop being valid.'), findsOneWidget);

      await tap(tester, 'id-card-expiry');
      expect(find.text('Valid until'), findsWidgets);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('31 July 2027'), findsOneWidget, reason: 'the end of the school year is offered first');

      await tester.enterText(find.byKey(const Key('id-card-title')), 'Pupil Card');
      await tap(tester, 'id-card-fields-studentCode');
      await tap(tester, 'id-card-header-motto');
      await tap(tester, 'id-card-template-clean');
      await tap(tester, 'id-card-save');
      final design = saved('id_card:sec-pri');
      final settings = design['settings']! as Map;
      expect((design['product'], design['template']), ('id_card', 'clean'));
      expect((settings['expiresOn'], settings['title']), ('2027-07-31', 'Pupil Card'));
      expect((settings['fields'] as Map)['studentCode'], isTrue);
      expect((settings['header'] as Map)['motto'], isTrue);
      expect(find.text('Draft saved.'), findsOneWidget);
    });

    testWidgets('an upright card has its photo in the middle; a card without a back has nothing to set there', (
      tester,
    ) async {
      await openCard(tester);
      expect(find.byKey(const Key('id-card-photoPosition')), findsOneWidget);
      await tester.tap(find.text('Upright'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('id-card-photoPosition')), findsNothing);
      await tester.tap(find.text('Across'));
      await tester.pumpAndSettle();
      await tap(tester, 'id-card-photo');
      expect(find.byKey(const Key('id-card-photoPosition')), findsNothing);

      expect(find.byKey(const Key('id-card-back-text')), findsOneWidget);
      expect(find.text('The QR code is on the back.'), findsOneWidget);
      await tap(tester, 'id-card-back-show');
      expect(find.byKey(const Key('id-card-back-text')), findsNothing);
      expect(find.byKey(const Key('id-card-back-address')), findsNothing);
      expect(find.text('The QR code goes on the front.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('id-card-title')), '');
      await tester.pump();
      expect(find.textContaining('The title'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('id-card-save'))).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('id-card-title')), 'Student ID Card');
      await tester.pump();
      await tap(tester, 'id-card-save');
      final settings = saved('id_card')['settings']! as Map;
      expect((settings['orientation'], settings['photo']), ('landscape', false));
      expect((settings['back'] as Map)['show'], isFalse);
    });

    testWidgets('the preview and checking come from the school server; only the owner publishes', (tester) async {
      await openCard(tester);
      final previews = server.to('/designs/preview/');
      expect(previews, hasLength(1));
      expect((jsonDecode(previews.single.body) as Map)['design']['product'], 'id_card');

      await tap(tester, 'id-card-check');
      expect(server.requests.last.url.path, endsWith('/designs/id_card/check/'));
      expect(find.text('Fix these before publishing.'), findsOneWidget);
      expect(find.text('Choose the date these ID cards stop being valid.'), findsNWidgets(2));
      await tap(tester, 'id-card-publish');
      expect(server.requests.last.url.path, endsWith('/designs/id_card/publish/'));
      expect(find.textContaining('Published as version 1'), findsOneWidget);

      await tap(tester, 'id-card-preview-pdf');
      expect(printed.single.$2, 'ID card preview - the whole school');

      await openCard(tester, who: member(SchoolRole.administrator));
      expect(find.byKey(const Key('id-card-check')), findsOneWidget);
      expect(find.byKey(const Key('id-card-publish')), findsNothing);

      await openCard(tester, online: false);
      expect(find.byKey(const Key('id-card-preview-offline')), findsOneWidget);
      expect(find.byKey(const Key('id-card-preview-pdf')), findsNothing);
      expect(find.byKey(const Key('id-card-check')), findsNothing);
      expect(find.byKey(const Key('id-card-save')), findsOneWidget);
    });

    testWidgets('reset goes back to the template as it comes', (tester) async {
      await openCard(tester);
      await tester.tap(find.text('Upright'));
      await tester.pumpAndSettle();
      await tap(tester, 'id-card-reset');
      expect(find.textContaining('Back to the template as it comes'), findsOneWidget);
      expect(find.byKey(const Key('id-card-photoPosition')), findsOneWidget);
    });

    testWidgets('the Print page lists the student ID card and opens its design', (tester) async {
      await size(tester, const Size(1400, 3200));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PrintPage(membership: member(SchoolRole.proprietor), repository: repository(), rasterize: _onePage),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-product')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Student ID card').last);
      await tester.pumpAndSettle();
      expect(find.text('Not published: cards print without a QR code'), findsOneWidget);
      expect(find.textContaining('85.6 x 53.98 mm'), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-design-school')));
      await tester.pumpAndSettle();
      expect(find.text('Student ID card · the whole school'), findsOneWidget);
      expect(find.byKey(const Key('id-card-expiry')), findsOneWidget);
    });

    testWidgets('the ID card editor fits a small phone, with a long section name', (tester) async {
      database.put('academic_section', 'sec-long', {
        'name': 'Makarantar Firamare ta Ɗan Fodio, Ƙofar Gabas',
        'stage': 'Primary',
        'campusId': '',
      });
      await openCard(tester, sectionId: 'sec-long', at: const Size(360, 640));
      for (var i = 0; i < 40; i++) {
        await tester.drag(find.byKey(const ValueKey('id-card-settings-0')), const Offset(0, -300));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    });
  });
}
