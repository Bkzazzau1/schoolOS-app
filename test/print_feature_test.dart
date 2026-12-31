import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/appearance/school_theme.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/network/api_exceptions.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/features/print/data/designs_api.dart';
import 'package:schoolos_app/features/print/data/print_repository.dart';
import 'package:schoolos_app/features/print/domain/brand_kit.dart';
import 'package:schoolos_app/features/print/domain/design_format.dart';
import 'package:schoolos_app/features/print/domain/print_look.dart';
import 'package:schoolos_app/features/print/domain/report_card_design_pdf.dart';
import 'package:schoolos_app/features/print/domain/sample_report_card.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';

const _school = '33333333-3333-3333-3333-333333333333';

SchoolMembership member(SchoolRole role, {String? id}) =>
    SchoolMembership(id: id ?? 'm-${role.name}', schoolId: _school, schoolName: 'Makarantar Ɗan Fodio', role: role);

/// A device database holding records in memory: what the Print screens read and write.
class PrintDatabase implements LocalDatabase {
  final records = <String, LocalRecord>{};
  final queued = <({String entityType, String entityId, Map<String, Object?> payload, SyncOperation operation})>[];

  void put(String entityType, String entityId, Map<String, Object?> payload) =>
      records['$entityType/$entityId'] = LocalRecord(
        tenantId: _school,
        entityType: entityType,
        entityId: entityId,
        payload: payload,
        updatedAt: DateTime(2026, 12, 31),
        isDirty: false,
        serverVersion: 1,
      );

  /// The school server took everything waiting.
  void sent() => queued.clear();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    switch (invocation.memberName) {
      case #getLocalRecord:
        return Future<LocalRecord?>.value(records['${a[#entityType]}/${a[#entityId]}']);
      case #getLocalRecords:
        return Future<List<LocalRecord>>.value(records.values.where((r) => r.entityType == a[#entityType]).toList());
      case #upsertLocalRecord:
        records['${a[#entityType]}/${a[#entityId]}'] = LocalRecord(
          tenantId: a[#tenantId] as String,
          entityType: a[#entityType] as String,
          entityId: a[#entityId] as String,
          payload: Map<String, Object?>.from(a[#payload] as Map),
          updatedAt: DateTime(2026, 12, 31),
          isDirty: a[#isDirty] as bool? ?? false,
          serverVersion: a[#serverVersion] as int?,
        );
        return Future<void>.value();
      case #queueMutation:
        queued.add((
          entityType: a[#entityType] as String,
          entityId: a[#entityId] as String,
          payload: Map<String, Object?>.from(a[#payload] as Map),
          operation: a[#operation] as SyncOperation,
        ));
        return Future<String>.value('mutation-${queued.length}');
      case #syncQueueItems:
        return [
          for (final (index, item) in queued.indexed)
            SyncQueueItem(
              id: 'mutation-$index',
              tenantId: _school,
              membershipId: 'm',
              entityType: item.entityType,
              entityId: item.entityId,
              operation: item.operation,
              createdAt: DateTime(2026, 12, 31),
              status: SyncMutationStatus.pending,
              attemptCount: 0,
            ),
        ];
    }
    return super.noSuchMethod(invocation);
  }
}

/// What the PDF library prints while building: "Unable to find a font to draw ..." for each letter it lacks.
Future<List<String>> fontComplaints(Future<void> Function() build) async {
  final said = <String>[];
  await runZoned(build, zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) => said.add(line)));
  return said.where((line) => line.toLowerCase().contains('font')).toList();
}

int _pages(Uint8List bytes) => RegExp(r'/Type\s*/Page\b(?!s)').allMatches(String.fromCharCodes(bytes)).length;

ReportCardSubjectLine _line(String subject, [double percent = 70]) =>
    ReportCardSubjectLine(classSubjectId: subject, subject: subject, percent: percent, grade: 'A', assessmentsIncluded: 1);

void main() {
  // The PDFs load their font (assets/fonts) through the app's asset bundle.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the report card a design draws', () {
    PrintLook look(ReportCardDesign design, {BrandKit kit = const BrandKit()}) =>
        PrintLook.of(schoolName: 'Makarantar Ɗan Fodio', design: design, kit: kit, theme: skulgenSchoolTheme);

    for (final template in designTemplates.keys) {
      test('the $template template prints the sample pupil - long name, twenty subjects, long comments - in full',
          () async {
        final design = ReportCardDesign(startingDesign(template));
        late Uint8List bytes;
        final complaints = await fontComplaints(() async {
          bytes = await buildDesignedReportCardPdf(
            design: design,
            look: look(design, kit: const BrandKit(motto: 'Ilimi gishirin zaman duniya', address: 'Ƙofar Kudu, Kano')),
            card: sampleReportCard(),
            sample: true,
          );
        });
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        expect(_pages(bytes), inInclusiveRange(1, 4));
        expect(complaints, isEmpty, reason: 'every Hausa and Yoruba letter has a glyph');
      });
    }

    Map<String, Object?> cardJson() => {
          'id': 'RC-1',
          'studentId': 'S1',
          'studentName': 'Ƙasimu Ɓello Ɗanjuma',
          'admissionNumber': 'ADM-001',
          'termId': 'T1',
          'term': 'Term 1',
          'className': 'JSS 1',
          'section': 'Secondary',
          'state': 'released',
          'subjects': [
            {'classSubjectId': 'cs-1', 'subject': 'Mathematics', 'percent': 81, 'grade': 'A', 'assessmentsIncluded': 2},
          ],
          'overallAverage': 81,
          'overallGrade': 'A',
          'releasedAt': '2026-12-18T10:00:00Z',
        };

    test('a card from before the server sent its grading key prints with the standard one', () async {
      final card = ReportCard.fromJson(cardJson());
      expect(card.gradingKey, isNull);
      expect(card.session, '');
      final design = ReportCardDesign(startingDesign());
      final bytes = await buildDesignedReportCardPdf(design: design, look: look(design), card: card);
      expect(_pages(bytes), greaterThanOrEqualTo(1));
    });

    test('the grading key reads as bands down from 100', () {
      expect(gradingKeyBands(standardGradingKey), [
        ('A', '70-100'),
        ('B', '60-69'),
        ('C', '50-59'),
        ('D', '45-49'),
        ('E', '40-44'),
        ('F', '0-39'),
      ]);
    });

    test('subjects named first come first, in the design order; the rest as compiled or A to Z', () {
      final subjects = [_line('Physics'), _line('english language'), _line('Biology'), _line('Mathematics')];
      final first = startingDesign();
      (first['settings']! as Map)['subjectsFirst'] = ['Mathematics', 'English Language'];
      expect(orderedSubjects(subjects, ReportCardDesign(normalizeDesign(first))).map((s) => s.subject),
          ['Mathematics', 'english language', 'Physics', 'Biology']);
      (first['settings']! as Map)['subjectOrder'] = 'alphabetical';
      expect(orderedSubjects(subjects, ReportCardDesign(normalizeDesign(first))).map((s) => s.subject),
          ['Mathematics', 'english language', 'Biology', 'Physics']);
    });

    test('the release date is the Nigerian day, as the server prints it', () {
      expect(releasedOn('2026-12-31T23:30:00Z'), '1 January 2027');
      expect(releasedOn('2026-12-18T10:00:00+00:00'), '18 December 2026');
      expect(releasedOn(''), '');
    });

    test('the session and grading key the server sends are read from the card', () {
      final card = ReportCard.fromJson({
        ...cardJson(),
        'session': '2026/2027',
        'gradingKey': [
          {'grade': 'A1', 'from': 75},
          {'grade': 'F9', 'from': 0},
        ],
      });
      expect(card.session, '2026/2027');
      expect(card.gradingKey, [('A1', 75), ('F9', 0)]);
    });
  });

  group('which design a card prints with', () {
    Map<String, Object?> published(String template, int version) => {
          'version': version,
          'design': startingDesign(template),
          'checksum': '$template-$version',
          'publishedAt': '2026-12-30T10:00:00Z',
        };

    Future<PrintSnapshot> snapshot(PrintDatabase database) =>
        PrintRepository(database: database).load(member(SchoolRole.proprietor));

    test('nothing published: the classic template as it comes', () async {
      final database = PrintDatabase();
      final choice = (await snapshot(database)).designForCard('Primary');
      expect(choice['template'], 'classic');
    });

    test("the section's own design, matched by its stage; other sections the school's", () async {
      final database = PrintDatabase()
        ..put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': ''})
        ..put('academic_section', 'sec-sec', {'name': 'Secondary School', 'stage': 'Secondary', 'campusId': ''})
        ..put('school_design_published', 'report_card', published('classic', 3))
        ..put('school_design_published', 'report_card:sec-pri', published('clean', 1));
      final loaded = await snapshot(database);
      expect(loaded.designForCard('Primary')['template'], 'clean');
      expect(loaded.designForCard('primary school')['template'], 'clean');
      expect(loaded.designForCard('Secondary')['template'], 'classic');
    });

    test('a stage two sections share with different designs uses the school design, not a guess', () async {
      final database = PrintDatabase()
        ..put('academic_section', 'sec-a', {'name': 'North Primary', 'stage': 'Primary', 'campusId': ''})
        ..put('academic_section', 'sec-b', {'name': 'South Primary', 'stage': 'Primary', 'campusId': ''})
        ..put('school_design_published', 'report_card', published('classic', 2))
        ..put('school_design_published', 'report_card:sec-a', published('clean', 1))
        ..put('school_design_published', 'report_card:sec-b', {...published('clean', 1), 'checksum': 'other'});
      expect((await snapshot(database)).designForCard('Primary')['template'], 'classic');
    });
  });

  group('saving the brand kit and drafts', () {
    late PrintDatabase database;
    late PrintRepository repository;

    setUp(() {
      database = PrintDatabase()
        ..put('academic_section', 'sec-pri', {'name': 'Primary School', 'stage': 'Primary', 'campusId': 'north'});
      repository = PrintRepository(database: database);
    });

    test('the owner saves the brand kit, tidied, as a synced record', () async {
      final owner = member(SchoolRole.proprietor);
      final result = await repository.saveBrandKit(
        owner,
        const BrandKit(
          motto: '  Knowledge is light ',
          email: 'office@school.ng',
          marks: [BrandMark(id: 'principal', kind: 'signature', label: ' Principal ', allowedMembershipIds: ['b', 'a', 'b'])],
        ),
      );
      expect(result.success, isTrue);
      final sent = database.queued.single;
      expect(sent.entityType, 'school_brand_kit');
      expect(sent.entityId, 'brand-kit');
      expect(sent.operation, SyncOperation.create);
      expect(sent.payload['motto'], 'Knowledge is light');
      expect((sent.payload['marks']! as List).single, {
        'id': 'principal',
        'kind': 'signature',
        'label': 'Principal',
        'name': '',
        'allowedMembershipIds': ['a', 'b'],
      });
      expect((await repository.load(owner)).kit.motto, 'Knowledge is light');
    });

    test('nobody but the owner changes the brand kit, and a wrong email is refused before it is sent', () async {
      final notOwner = await repository.saveBrandKit(member(SchoolRole.administrator), const BrandKit(motto: 'x'));
      expect(notOwner.success, isFalse);
      final badEmail = await repository.saveBrandKit(member(SchoolRole.proprietor), const BrandKit(email: 'not an email'));
      expect(badEmail.success, isFalse);
      expect(badEmail.message, contains('email'));
      expect(database.queued, isEmpty);
    });

    test('the owner and the administrator save drafts; the design is checked and completed first', () async {
      for (final role in [SchoolRole.proprietor, SchoolRole.administrator]) {
        final who = member(role);
        final snapshot = await repository.load(who);
        final design = startingDesign('clean');
        (design['settings']! as Map)['title'] = '  End of term report  ';
        final result = await repository.saveDraft(who, snapshot, sectionId: null, design: design);
        expect(result.success, isTrue, reason: role.name);
      }
      expect(database.queued.map((q) => q.entityId), ['report_card', 'report_card']);
      expect(database.queued.last.operation, SyncOperation.update);
      final saved = database.queued.last.payload['design']! as Map;
      expect(saved['template'], 'clean');
      expect((saved['settings']! as Map)['title'], 'End of term report');
      expect((saved['settings']! as Map)['labels'], isA<Map>());
    });

    test('a design the format does not allow is refused on the device', () async {
      final owner = member(SchoolRole.proprietor);
      final design = startingDesign();
      (design['settings']! as Map)['mainColour'] = 'red';
      final result = await repository.saveDraft(owner, await repository.load(owner), sectionId: null, design: design);
      expect(result.success, isFalse);
      expect(database.queued, isEmpty);
    });

    test('a teacher cannot save a draft; one-campus staff save only a section design', () async {
      final teacher = member(SchoolRole.teacher);
      expect((await repository.saveDraft(teacher, await repository.load(teacher), sectionId: null, design: startingDesign())).success,
          isFalse);

      final admin = member(SchoolRole.administrator, id: 'm-north-admin');
      database.put('owner_job_assignment', 'job-1', {'status': 'active', 'membershipId': 'm-north-admin', 'campusId': 'north'});
      final snapshot = await repository.load(admin);
      expect(snapshot.campusScope, 'north');
      expect(snapshot.mayEdit(null), isFalse);
      expect(snapshot.mayEdit('sec-pri'), isTrue);
      final whole = await repository.saveDraft(admin, snapshot, sectionId: null, design: startingDesign());
      expect(whole.success, isFalse);
      expect(whole.message, contains('one campus'));
      final own = await repository.saveDraft(admin, snapshot, sectionId: 'sec-pri', design: startingDesign());
      expect(own.success, isTrue);
      expect(database.queued.single.entityId, 'report_card:sec-pri');
    });

    test('a draft still waiting to be sent is known, so it is not checked or published as the old copy', () async {
      final owner = member(SchoolRole.proprietor);
      await repository.saveDraft(owner, await repository.load(owner), sectionId: 'sec-pri', design: startingDesign());
      expect(repository.draftWaiting(owner, 'sec-pri'), isTrue);
      expect(repository.draftWaiting(owner, null), isFalse);
      database.sent();
      expect(repository.draftWaiting(owner, 'sec-pri'), isFalse);
    });

    test('drafts and published designs come back from the device; one in a newer format is left out', () async {
      final owner = member(SchoolRole.proprietor);
      database
        ..put('school_design', 'report_card', {'name': 'Ours', 'design': startingDesign('clean')})
        ..put('school_design', 'report_card:sec-pri', {'name': '', 'design': {...startingDesign(), 'format': 2}})
        ..put('school_design_published', 'report_card', {
          'version': 4,
          'design': startingDesign('classic'),
          'checksum': 'abc',
          'publishedAt': '2026-12-30T10:00:00Z',
        });
      final snapshot = await repository.load(owner);
      expect(snapshot.draft(null)?.name, 'Ours');
      expect(snapshot.draft('sec-pri'), isNull);
      expect(snapshot.publishedFor(null)?.version, 4);
      expect(snapshot.sections.single.name, 'Primary School');
    });
  });

  group('the school server', () {
    late FakeServer server;
    late DesignsApi api;
    late http.Response reply;
    final owner = member(SchoolRole.proprietor);
    const base = '/api/v1/schools/$_school/designs/';

    setUp(() {
      reply = jsonResponse({});
      server = FakeServer((request) async => reply);
      api = DesignsApi(api: apiFor(server));
    });

    test('checking a section design names it safely in the address and says who is asking', () async {
      reply = jsonResponse({
        'ready': false,
        'problems': [
          {'code': 'mark_without_picture', 'message': 'Principal has no picture yet.'},
        ],
      });
      final check = await api.check(owner, 'report_card:sec-pri');
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, '${base}report_card%3Asec-pri/check/');
      expect(request.url.queryParameters['membership'], owner.id);
      expect(check.ready, isFalse);
      expect(check.problems.single.message, 'Principal has no picture yet.');
    });

    test('publishing returns the version; a draft that is not ready brings its problems', () async {
      reply = jsonResponse({
        'version': {'designId': 'report_card', 'section': null, 'version': 2, 'checksum': 'c', 'publishedByMembershipId': owner.id, 'publishedAt': '2026-12-31T09:00:00Z'},
        'created': true,
      });
      final published = await api.publish(owner, 'report_card');
      expect(server.requests.single.method, 'POST');
      expect(server.requests.single.url.path, '${base}report_card/publish/');
      expect(published.version.number, 2);
      expect(published.created, isTrue);

      reply = jsonResponse({
        'code': 'design_not_ready',
        'message': 'This design is not ready to publish.',
        'problems': [
          {'code': 'no_logo', 'message': 'Add a logo.'},
        ],
      }, 422);
      try {
        await api.publish(owner, 'report_card');
        fail('a refusal is thrown');
      } on ApiException catch (error) {
        expect(DesignCheck.fromRefusal(error)?.problems.single.code, 'no_logo');
      }
    });

    test('the preview posts the design and returns the PDF bytes', () async {
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 preview'));
      reply = http.Response.bytes(pdf, 200, headers: {'content-type': 'application/pdf'});
      final design = normalizeDesign(startingDesign('clean'));
      final bytes = await api.preview(owner, design);
      final request = server.requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '${base}preview/');
      expect(jsonDecode(request.body), {'design': design});
      expect(bytes, pdf);
    });

    test("a card's official PDF comes from its own address", () async {
      reply = http.Response.bytes(utf8.encode('%PDF-1.7'), 200, headers: {'content-type': 'application/pdf'});
      await api.reportCardPdf(owner, 'card/1');
      expect(server.requests.single.url.path, '${base}report-cards/card%2F1/pdf/');
    });

    test('the versions come newest first, as the server lists them', () async {
      reply = jsonResponse({
        'versions': [
          {'designId': 'report_card', 'version': 2, 'checksum': 'b', 'publishedByMembershipId': 'o', 'publishedAt': '2026-12-31T09:00:00Z'},
          {'designId': 'report_card', 'version': 1, 'checksum': 'a', 'publishedByMembershipId': 'o', 'publishedAt': '2026-12-30T09:00:00Z'},
        ],
      });
      final versions = await api.versions(owner, 'report_card');
      expect(versions.map((v) => v.number), [2, 1]);
    });
  });
}
