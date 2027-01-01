import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/media/media_api.dart';
import 'package:schoolos_app/core/media/media_models.dart';
import 'package:schoolos_app/core/media/media_upload_queue.dart';
import 'package:schoolos_app/core/sync/server_confirm.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/features/print/data/designs_api.dart';
import 'package:schoolos_app/features/print/data/print_repository.dart';
import 'package:schoolos_app/features/print/domain/brand_kit.dart';
import 'package:schoolos_app/features/print/domain/design_format.dart';
import 'package:schoolos_app/features/print/domain/print_look.dart';
import 'package:schoolos_app/features/print/presentation/brand_kit_page.dart';
import 'package:schoolos_app/features/print/presentation/design_preview.dart';
import 'package:schoolos_app/features/print/presentation/print_page.dart';
import 'package:schoolos_app/features/print/presentation/report_card_design_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

/// A one-pixel PNG: what the fake rasterizer hands the preview for each page.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
final _devicePdf = Uint8List.fromList(utf8.encode('%PDF-device'));

Stream<Uint8List> _twoPages(Uint8List pdf) => Stream.fromIterable([_png, _png]);

/// Stands in for the PDF renderer; remembers the design it was asked to draw.
class _Drawer {
  final designs = <ReportCardDesign>[];
  final looks = <PrintLook>[];

  Future<Uint8List> call({
    required ReportCardDesign design,
    required PrintLook look,
    required ReportCard card,
    Uint8List? passport,
    bool sample = false,
  }) async {
    designs.add(design);
    looks.add(look);
    return _devicePdf;
  }
}

/// The school server's media files: [pictures] by "owner type/owner id".
class _Media implements MediaApi {
  _Media(this.pictures);

  final Map<String, Uint8List> pictures;
  final asked = <String>[];

  @override
  Future<List<MediaAsset>> list(SchoolMembership m, {required String ownerType, required String ownerId}) async {
    final key = '$ownerType/$ownerId';
    asked.add(key);
    if (!pictures.containsKey(key)) return const [];
    return [
      MediaAsset.fromJson({
        'id': key, 'ownerType': ownerType, 'ownerId': ownerId,
        'category': ownerType == BrandKit.entityType ? 'school_logo' : 'brand_mark',
        'fileName': 'picture.png', 'mimeType': 'image/png', 'mediaType': 'image', 'byteSize': 70,
        'visibility': 'private', 'status': 'available', 'failureCode': '', 'caption': '', 'width': 1, 'height': 1,
        'hasThumbnail': false, 'uploadedByMembershipId': m.id, 'createdAt': '2026-12-31T10:00:00+01:00',
        'updatedAt': '2026-12-31T10:00:00+01:00', 'version': 1,
      }),
    ];
  }

  @override
  Future<MediaDownloadInfo> downloadInfo(SchoolMembership m, String assetId, {bool thumbnail = false}) async =>
      MediaDownloadInfo(mode: 'stream', url: assetId, mimeType: 'image/png', expiresAt: null);

  @override
  Future<List<int>> streamBytes(SchoolMembership m, String relativeUrl) async => pictures[relativeUrl]!;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Uploads implements MediaUploadQueue {
  final queued = <Map<String, Object?>>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #enqueue) {
      queued.add({for (final entry in invocation.namedArguments.entries) entry.key.toString(): entry.value});
      return Future<String>.value('upload-${queued.length}');
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  late PrintDatabase database;
  late _Drawer drawer;
  late List<(Uint8List, String)> printed;

  setUp(() {
    database = PrintDatabase()
      ..put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': ''});
    drawer = _Drawer();
    printed = [];
  });

  Future<void> big(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// The repository as the app gives it: [sends] says whether the school server takes changes at once.
  PrintRepository repository({bool sends = true}) => PrintRepository(
        database: database,
        confirm: sends ? ServerConfirm(database: database, syncNow: () async => database.sent()) : null,
      );

  Future<void> openDesign(
    WidgetTester tester, {
    SchoolMembership? who,
    String? sectionId,
    DesignsApi? api,
    PrintRepository? repo,
    MediaApi? media,
  }) async {
    await big(tester);
    final using = repo ?? repository();
    final snapshot = await using.load(who ?? member(SchoolRole.proprietor));
    await tester.pumpWidget(MaterialApp(
      home: ReportCardDesignPage(
        key: UniqueKey(), // a new opening of the page, as each route is in the app
        snapshot: snapshot,
        repository: using,
        sectionId: sectionId,
        api: api,
        printer: (pdf, name) async => printed.add((pdf, name)),
        rasterize: _twoPages,
        draw: drawer.call,
        mediaApi: media,
      ),
    ));
    await tester.pumpAndSettle();
  }

  Map<String, Object?> savedDesign() => database.queued.isEmpty
      ? (database.records['school_design/report_card']!.payload['design']! as Map).cast()
      : (database.queued.last.payload['design']! as Map).cast();

  group('the report card design page', () {
    testWidgets('shows the sample card page by page and draws again a moment after a change', (tester) async {
      await openDesign(tester);
      // Pictures are not decoded in tests, so the pages have no height yet and count as off the screen.
      expect(
        find.descendant(
          of: find.byKey(const Key('design-preview-pages')),
          matching: find.byType(Image, skipOffstage: false),
          skipOffstage: false,
        ),
        findsNWidgets(2),
      );
      expect(drawer.designs.single.shows('position'), isTrue);

      await tester.tap(find.byKey(const Key('design-show-position')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(drawer.designs, hasLength(1), reason: 'not on every change at once');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(drawer.designs, hasLength(2));
      expect(drawer.designs.last.shows('position'), isFalse);
    });

    testWidgets("the preview shows the print logo and the signatures' pictures, once the server sends them", (tester) async {
      final logo = Uint8List.fromList([..._png, 1]);
      final principal = Uint8List.fromList([..._png, 2]);
      database.put(BrandKit.entityType, BrandKit.entityId, const BrandKit(marks: [
        BrandMark(id: 'principal', kind: 'signature', label: 'Principal'),
        BrandMark(id: 'bursar', kind: 'signature', label: 'Bursar'),
      ]).toJson());
      final design = startingDesign();
      (design['settings']! as Map)['signatures'] = [
        {'markId': 'principal', 'caption': 'Principal'},
      ];
      database.put('school_design', 'report_card', {'name': '', 'design': normalizeDesign(design)});
      final media = _Media({'school_brand_kit/brand-kit': logo, 'school_brand_mark/principal': principal});
      await openDesign(tester, media: media);
      await tester.pumpAndSettle(const Duration(milliseconds: 500)); // the preview draws again a moment later
      expect(drawer.looks.last.logo, logo);
      expect(drawer.looks.last.signatures.single.picture, principal);

      // Someone the owner did not name on a signature is not sent its picture.
      drawer.looks.clear();
      media.asked.clear();
      await openDesign(tester, who: member(SchoolRole.administrator), media: media);
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      expect(media.asked, ['school_brand_kit/brand-kit'], reason: 'no signature picture is even asked for');
      expect(drawer.looks.last.logo, logo);
      expect(drawer.looks.last.signatures.single.picture, isNull);
    });

    testWidgets('saves the draft for the whole school with the changes made', (tester) async {
      await openDesign(tester, repo: repository(sends: false));
      await tester.tap(find.byKey(const Key('design-template-clean')));
      await tester.enterText(find.byKey(const Key('design-title')), 'Terminal report');
      await tester.tap(find.byKey(const Key('design-show-attendance')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-save')));
      await tester.pumpAndSettle();

      final sent = database.queued.single;
      expect(sent.entityType, 'school_design');
      expect(sent.entityId, 'report_card');
      final design = savedDesign();
      expect(design['template'], 'clean');
      final settings = design['settings']! as Map;
      expect(settings['title'], 'Terminal report');
      expect((settings['show']! as Map)['attendance'], isFalse);
      expect(find.textContaining('Draft saved. It will be sent with the next sync.'), findsOneWidget);
    });

    testWidgets('a setting that is not allowed yet says why and cannot be saved', (tester) async {
      await openDesign(tester);
      await tester.enterText(find.byKey(const Key('design-title')), '   ');
      await tester.pumpAndSettle();
      expect(find.text('The title cannot be empty.'), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('design-save'))).onPressed, isNull);
    });

    testWidgets('checking shows what the server says still stops publishing', (tester) async {
      final server = FakeServer((request) async => jsonResponse({
            'ready': false,
            'problems': [
              {'code': 'mark_without_picture', 'message': 'Principal has no picture yet.'},
            ],
          }));
      await openDesign(tester, api: DesignsApi(api: apiFor(server)));
      await tester.tap(find.byKey(const Key('design-check')));
      await tester.pumpAndSettle();
      expect(database.records['school_design/report_card'], isNotNull, reason: 'saved before checking');
      expect(server.requests.single.url.path, endsWith('/designs/report_card/check/'));
      expect(find.text('Principal has no picture yet.'), findsOneWidget);
      expect(find.text('Fix these before publishing.'), findsOneWidget);
    });

    testWidgets('a draft that has not reached the server is not checked or published', (tester) async {
      final server = FakeServer((request) async => jsonResponse({'ready': true, 'problems': []}));
      await openDesign(tester, api: DesignsApi(api: apiFor(server)), repo: repository(sends: false));
      await tester.tap(find.byKey(const Key('design-publish')));
      await tester.pumpAndSettle();
      expect(server.requests, isEmpty);
      expect(find.textContaining('has not reached the school server yet'), findsOneWidget);
    });

    testWidgets('the owner publishes; a refusal lists its problems', (tester) async {
      var refuse = false;
      final server = FakeServer((request) async => refuse
          ? jsonResponse({
              'code': 'design_not_ready',
              'message': 'This design is not ready to publish.',
              'problems': [
                {'code': 'no_logo', 'message': 'Add the logo first.'},
              ],
            }, 422)
          : jsonResponse({
              'version': {'designId': 'report_card', 'version': 3, 'checksum': 'c', 'publishedByMembershipId': 'm', 'publishedAt': '2026-12-31T09:00:00Z'},
              'created': true,
            }));
      await openDesign(tester, api: DesignsApi(api: apiFor(server)));
      await tester.tap(find.byKey(const Key('design-publish')));
      await tester.pumpAndSettle();
      expect(server.requests.single.url.path, endsWith('/designs/report_card/publish/'));
      expect(find.textContaining('Published as version 3'), findsOneWidget);

      refuse = true;
      await tester.tap(find.byKey(const Key('design-publish')));
      await tester.pumpAndSettle();
      expect(find.text('Add the logo first.'), findsOneWidget);
    });

    testWidgets('the administrator saves and checks but does not publish', (tester) async {
      final server = FakeServer((request) async => jsonResponse({'ready': true, 'problems': []}));
      await openDesign(tester, who: member(SchoolRole.administrator), api: DesignsApi(api: apiFor(server)));
      expect(find.byKey(const Key('design-save')), findsOneWidget);
      expect(find.byKey(const Key('design-check')), findsOneWidget);
      expect(find.byKey(const Key('design-publish')), findsNothing);
    });

    testWidgets("one-campus staff look at the school's design but change only a section's", (tester) async {
      database.put('owner_job_assignment', 'job-1', {'status': 'active', 'membershipId': 'm-administrator', 'campusId': 'north'});
      database.put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': 'north'});
      await openDesign(tester, who: member(SchoolRole.administrator));
      expect(find.byKey(const Key('design-save')), findsNothing);
      expect(find.textContaining('You look after one campus only'), findsOneWidget);
      final title = tester.widget<TextField>(find.byKey(const Key('design-title')));
      expect(title.enabled, isFalse);
    });

    testWidgets('a section starts from the school design and can copy it again', (tester) async {
      final school = startingDesign('clean');
      (school['settings']! as Map)['title'] = 'Our school report';
      database.put('school_design', 'report_card', {'name': '', 'design': normalizeDesign(school)});
      await openDesign(tester, sectionId: 'sec-pri', repo: repository(sends: false));
      expect(find.text('Report card design · Primary School'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('design-title'))).controller!.text, 'Our school report');

      await tester.enterText(find.byKey(const Key('design-title')), 'Primary report');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text("Copy the school's design"));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('design-title'))).controller!.text, 'Our school report');

      await tester.tap(find.byKey(const Key('design-save')));
      await tester.pumpAndSettle();
      expect(database.queued.single.entityId, 'report_card:sec-pri');
    });

    testWidgets('reset goes back to the template as it comes', (tester) async {
      await openDesign(tester);
      await tester.enterText(find.byKey(const Key('design-title')), 'Something else');
      await tester.tap(find.byKey(const Key('design-show-photo')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reset to the template'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const Key('design-title'))).controller!.text, 'Report Card');
      expect(tester.widget<SwitchListTile>(find.byKey(const Key('design-show-photo'))).value, isTrue);
    });

    testWidgets('signatures come from the brand kit, at most three, each with its words', (tester) async {
      database.put(BrandKit.entityType, BrandKit.entityId, const BrandKit(marks: [
        BrandMark(id: 'principal', kind: 'signature', label: 'Principal'),
        BrandMark(id: 'stamp', kind: 'stamp', label: 'School stamp'),
        BrandMark(id: 'teacher', kind: 'signature', label: 'Class teacher'),
        BrandMark(id: 'bursar', kind: 'signature', label: 'Bursar'),
      ]).toJson());
      await openDesign(tester, repo: repository(sends: false));
      for (var i = 0; i < 3; i++) {
        await tester.tap(find.byKey(const Key('design-signature-add')));
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const Key('design-signature-add')), findsNothing);
      await tester.enterText(find.byKey(const Key('design-caption-1')), 'Official stamp');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('design-save')));
      await tester.pumpAndSettle();
      final signatures = (savedDesign()['settings']! as Map)['signatures']! as List;
      expect(signatures, [
        {'markId': 'principal', 'caption': 'Principal'},
        {'markId': 'stamp', 'caption': 'Official stamp'},
        {'markId': 'teacher', 'caption': 'Class teacher'},
      ]);
    });

    testWidgets('"Preview as PDF" uses the server when there is one, this device otherwise', (tester) async {
      final serverPdf = Uint8List.fromList(utf8.encode('%PDF-server'));
      final server = FakeServer((request) async => http.Response.bytes(serverPdf, 200, headers: {'content-type': 'application/pdf'}));
      await openDesign(tester, api: DesignsApi(api: apiFor(server)));
      await tester.tap(find.byKey(const Key('design-preview-pdf')));
      await tester.pumpAndSettle();
      expect(printed.single.$1, serverPdf);
      expect(printed.single.$2, 'Design preview - the whole school');

      printed.clear();
      await openDesign(tester);
      await tester.tap(find.byKey(const Key('design-preview-pdf')));
      await tester.pumpAndSettle();
      expect(printed.single.$1, _devicePdf);
    });
  });

  group('the live preview', () {
    testWidgets('says so when this device cannot draw it', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DesignPreview(
            build: () async => _devicePdf,
            signature: 'a',
            rasterize: (_) => Stream.error(UnsupportedError('no raster here')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('The preview cannot be drawn on this device'), findsOneWidget);
    });
  });

  group('the brand kit', () {
    Future<_Uploads> openKit(
      WidgetTester tester, {
      SchoolMembership? who,
      BrandPicturePicker? pick,
      bool server = true,
    }) async {
      await big(tester);
      final repo = repository(sends: false);
      final snapshot = await repo.load(who ?? member(SchoolRole.proprietor));
      final uploads = _Uploads();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: BrandKitPage(
            snapshot: snapshot,
            repository: repo,
            uploads: server ? uploads : null,
            pickPicture: pick ?? (_) async => _png,
            loadPeople: () async => const [],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return uploads;
    }

    testWidgets('the owner fills it in, adds a signature, and saves it', (tester) async {
      await openKit(tester);
      await tester.enterText(find.byKey(const Key('brand-motto')), 'Knowledge is light');
      await tester.enterText(find.byKey(const Key('brand-email')), 'office@school.ng');
      await tester.tap(find.byKey(const Key('brand-mark-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('mark-label')), 'Head Teacher');
      await tester.enterText(find.byKey(const Key('mark-name')), 'Mrs. Hauwa Sule');
      await tester.tap(find.byKey(const Key('mark-done')));
      await tester.pumpAndSettle();
      expect(find.text('Head Teacher · Mrs. Hauwa Sule'), findsOneWidget);
      expect(find.text('Save the brand kit before adding its picture.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('brand-save')));
      await tester.pumpAndSettle();
      final sent = database.queued.single.payload;
      expect(sent['motto'], 'Knowledge is light');
      expect(sent['email'], 'office@school.ng');
      expect((sent['marks']! as List).single, containsPair('id', 'head-teacher'));
      expect(find.byKey(const Key('brand-mark-picture-head-teacher')), findsOneWidget);
    });

    testWidgets('a wrong email is refused with the reason', (tester) async {
      await openKit(tester);
      await tester.enterText(find.byKey(const Key('brand-email')), 'not an email');
      await tester.tap(find.byKey(const Key('brand-save')));
      await tester.pumpAndSettle();
      expect(database.queued, isEmpty);
      expect(find.textContaining('email is not an email address'), findsOneWidget);
    });

    testWidgets('pictures: the print logo and a signature go to the school server; others are refused', (tester) async {
      database.put(BrandKit.entityType, BrandKit.entityId,
          const BrandKit(marks: [BrandMark(id: 'principal', kind: 'signature', label: 'Principal')]).toJson());
      var next = _png;
      final uploads = await openKit(tester, pick: (_) async => next);
      await tester.tap(find.byKey(const Key('brand-logo-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('brand-mark-picture-principal')));
      await tester.pumpAndSettle();
      expect(uploads.queued, hasLength(2));
      expect(uploads.queued[0], allOf(
        containsPair('Symbol("ownerType")', 'school_brand_kit'),
        containsPair('Symbol("ownerId")', 'brand-kit'),
        containsPair('Symbol("category")', 'school_logo'),
        containsPair('Symbol("mimeType")', 'image/png'),
      ));
      expect(uploads.queued[1], allOf(
        containsPair('Symbol("ownerType")', 'school_brand_mark'),
        containsPair('Symbol("ownerId")', 'principal'),
        containsPair('Symbol("category")', 'brand_mark'),
      ));

      next = Uint8List.fromList(utf8.encode('GIF89a not allowed'));
      await tester.tap(find.byKey(const Key('brand-logo-add')));
      await tester.pumpAndSettle();
      expect(find.text('Choose a PNG or JPEG picture.'), findsOneWidget);
      next = Uint8List(maxBrandPictureBytes + 1)..setAll(0, [0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0, 0]);
      await tester.tap(find.byKey(const Key('brand-logo-add')));
      await tester.pumpAndSettle();
      expect(find.textContaining('larger than 2 MB'), findsOneWidget);
      expect(uploads.queued, hasLength(2));
    });

    testWidgets('others only look; someone named on a signature may add its picture', (tester) async {
      database.put(BrandKit.entityType, BrandKit.entityId, {
        'motto': 'Knowledge is light',
        'address': '',
        'phone': '',
        'email': '',
        'website': '',
        'marks': [
          {'id': 'principal', 'kind': 'signature', 'label': 'Principal', 'name': '', 'mayUse': true},
          {'id': 'bursar', 'kind': 'signature', 'label': 'Bursar', 'name': '', 'mayUse': false},
        ],
      });
      await openKit(tester, who: member(SchoolRole.administrator));
      expect(tester.widget<TextField>(find.byKey(const Key('brand-motto'))).enabled, isFalse);
      expect(find.byKey(const Key('brand-save')), findsNothing);
      expect(find.byKey(const Key('brand-mark-add')), findsNothing);
      expect(find.byKey(const Key('brand-mark-picture-principal')), findsOneWidget);
      expect(find.byKey(const Key('brand-mark-picture-bursar')), findsNothing);
      expect(find.text('You may use it.'), findsOneWidget);
    });

    testWidgets('without a school server pictures cannot be added', (tester) async {
      await openKit(tester, server: false);
      expect(find.text("Pictures need your school's server."), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('brand-logo-add'))).onPressed, isNull);
    });
  });

  group('on a small phone', () {
    Future<void> phone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 3; // 360 x 640
      addTearDown(tester.view.reset);
    }

    Future<void> scrollThrough(WidgetTester tester, Finder list) async {
      for (var i = 0; i < 30; i++) {
        await tester.drag(list, const Offset(0, -300));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('the design editor fits, settings and preview, with long names and every action', (tester) async {
      await phone(tester);
      database.put(BrandKit.entityType, BrandKit.entityId, const BrandKit(
        motto: 'Ilimi gishirin zaman duniya, ilimi haske ne ga kowa da kowa',
        phone: '0803 000 0000',
        email: 'office@makarantar-dan-fodio.sch.ng',
        website: 'www.makarantar-dan-fodio.sch.ng',
        marks: [
          BrandMark(id: 'principal', kind: 'signature', label: 'Principal of the Senior School', name: 'Alhaji Muhammadu Ɗanƙwambo Ɓello'),
        ],
      ).toJson());
      final repo = repository();
      final snapshot = await repo.load(member(SchoolRole.proprietor));
      final server = FakeServer((request) async => jsonResponse({'ready': true, 'problems': []}));
      await tester.pumpWidget(MaterialApp(
        home: ReportCardDesignPage(
          snapshot: snapshot,
          repository: repo,
          sectionId: 'sec-pri',
          api: DesignsApi(api: apiFor(server)),
          printer: (pdf, name) async {},
          rasterize: _twoPages,
          draw: drawer.call,
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('design-publish')), findsOneWidget);
      final list = find.byKey(const ValueKey('design-settings-0'));
      await tester.dragUntilVisible(find.byKey(const Key('design-signature-add')), list, const Offset(0, -300));
      await tester.tap(find.byKey(const Key('design-signature-add')));
      await tester.pumpAndSettle();
      await scrollThrough(tester, list);
      await tester.tap(find.text('Preview'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('design-preview-pages')), findsOneWidget);
    });

    testWidgets('the brand kit and the Print page fit', (tester) async {
      await phone(tester);
      database.put(BrandKit.entityType, BrandKit.entityId, const BrandKit(marks: [
        BrandMark(id: 'principal', kind: 'signature', label: 'Principal of the Senior School', name: 'Alhaji Muhammadu Ɗanƙwambo Ɓello'),
        BrandMark(id: 'stamp', kind: 'stamp', label: 'School stamp'),
      ]).toJson());
      database.put('academic_section', 'sec-long', {'name': 'Junior Secondary School (Ƙofar Kudu campus)', 'stage': 'Secondary', 'campusId': ''});
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PrintPage(
            membership: member(SchoolRole.proprietor),
            repository: repository(),
            uploads: _Uploads(),
            rasterize: _twoPages,
            draw: drawer.call,
            loadPeople: () async => const [],
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Junior Secondary School (Ƙofar Kudu campus)'), findsOneWidget);
      await tester.tap(find.text('Brand kit'));
      await tester.pumpAndSettle();
      await scrollThrough(tester, find.byType(ListView).last);
      expect(find.byKey(const Key('brand-save')), findsOneWidget);
      await tester.tap(find.byKey(const Key('brand-mark-edit-principal')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mark-done')), findsOneWidget);
    });
  });

  group('the SkulGen Print page', () {
    testWidgets('lists the whole school and each section, and opens the design', (tester) async {
      await big(tester);
      database.put('school_design_published', 'report_card', {
        'version': 2,
        'design': startingDesign(),
        'checksum': 'abc',
        'publishedAt': '2026-12-30T10:00:00Z',
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PrintPage(
            membership: member(SchoolRole.proprietor),
            repository: repository(),
            rasterize: _twoPages,
            draw: drawer.call,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Design'), findsOneWidget);
      expect(find.text('Brand kit'), findsOneWidget);
      expect(find.text('Orders'), findsOneWidget);
      expect(find.text('Published version 2'), findsOneWidget);
      expect(find.text('Primary School'), findsOneWidget);
      expect(find.text("Uses the school's design"), findsOneWidget);
      expect(find.text("Checking and publishing need your school's server."), findsOneWidget);

      await tester.tap(find.byKey(const Key('print-design-sec-pri')));
      await tester.pumpAndSettle();
      expect(find.text('Report card design · Primary School'), findsOneWidget);
      await tester.tap(find.byKey(const Key('design-save')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text("Uses the school's design · draft saved"), findsOneWidget);

      await tester.tap(find.text('Brand kit'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('brand-save')), findsOneWidget);
    });
  });
}
