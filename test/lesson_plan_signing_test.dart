import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/duties/data/my_duties_repository.dart';
import 'package:schoolos_app/features/duties/presentation/my_duties_page.dart';
import 'package:schoolos_app/features/plan_signing/data/plan_signing_api.dart';
import 'package:schoolos_app/features/plan_signing/domain/plan_signing_models.dart';
import 'package:schoolos_app/features/plan_signing/presentation/plans_to_sign_page.dart';
import 'package:schoolos_app/features/plan_signing/presentation/signature_pad.dart';
import 'package:schoolos_app/features/teacher/domain/teacher_lesson_plan_models.dart';
import 'package:schoolos_app/features/teacher/presentation/teacher_lesson_plan_print.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show PrintDatabase, member;

final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 lesson plans'));

/// A 1×1 transparent PNG: what the server sends back as the signer's signature.
const _dot =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

Map<String, Object?> planJson([Map<String, Object?> over = const {}]) => {
      'id': 'plan-1',
      'planId': 'LP-1',
      'className': 'Primary 5A',
      'section': 'Primary',
      'subject': 'Mathematics',
      'lessonDate': '2027-01-04',
      'periodNumber': 2,
      'time': '09:00-09:40',
      'topic': 'Simple equations',
      'teacher': 'Musa Ibrahim',
      'state': 'submitted',
      'version': 3,
      'signed': false,
      'submittedAt': '2027-01-01T08:00:00Z',
      ...over,
    };

Map<String, Object?> detailJson([Map<String, Object?> over = const {}]) => {
      ...planJson(),
      'term': 'First Term',
      'session': '2026/2027',
      'room': 'Room 4',
      'objectives': 'Pupils solve one-step equations.',
      'starter': 'Warm-up.',
      'activities': 'Worked examples.',
      'assessment': 'Five questions.',
      'resources': 'Textbook page 42.',
      'reviewComment': '',
      'history': <Object?>[],
      'may': {'sign': true, 'return': true},
      'hasSignature': true,
      ...over,
    };

Map<String, Object?> _body(http.Request request) => Map<String, Object?>.from(jsonDecode(request.body) as Map);

void main() {
  final head = member(SchoolRole.teacher, id: 'm-head');
  final teacher = member(SchoolRole.teacher);

  group('the server calls', () {
    test('a week, all weeks, and one plan', () async {
      final server = FakeServer((request) async => http.Response.bytes(_pdf, 200));
      final api = PlanSigningApi(api: apiFor(server));
      await api.teacherPdf(teacher, week: DateTime(2027, 1, 6));
      await api.teacherPdf(teacher, termId: 'term-1');
      await api.planPdf(head, 'plan-1');
      expect(server.requests[0].url.path, endsWith('/lesson-plans/pdf/'));
      expect(server.requests[0].url.queryParameters, {'membership': teacher.id, 'week': '2027-01-06'});
      expect(server.requests[1].url.queryParameters, {'membership': teacher.id, 'termId': 'term-1'});
      expect(server.requests[2].url.path, endsWith('/lesson-plans/plan-1/pdf/'));
    });

    test('saving a signature sends the picture, and the server keeps what it cleaned', () async {
      final server = FakeServer((request) async =>
          jsonResponse({'maySign': true, 'hasSignature': true, 'title': 'Head Teacher', 'picture': _dot}));
      final api = PlanSigningApi(api: apiFor(server));
      final kept = await api.saveSignature(head, Uint8List.fromList([1, 2, 3]));
      expect(_body(server.requests.single)['picture'], base64Encode([1, 2, 3]));
      expect(kept.hasSignature, isTrue);
      expect(kept.title, 'Head Teacher');
    });
  });

  group('signing', () {
    late List<String> calls;

    FakeServer signingServer({bool hasSignature = true}) {
      var state = 'submitted';
      return FakeServer((request) async {
        final path = request.url.path;
        calls.add('${request.method} ${path.split('/lesson-plans/').last}');
        if (path.endsWith('/signature/')) {
          return jsonResponse({
            'maySign': true,
            'hasSignature': hasSignature,
            'title': 'Head Teacher',
            'picture': hasSignature ? _dot : null,
            'savedAt': '2027-01-01T08:00:00Z',
          });
        }
        if (path.endsWith('/signing/')) {
          return jsonResponse({
            'view': request.url.queryParameters['view'],
            'plans': state == 'submitted' ? [planJson()] : <Object?>[],
            'hasSignature': hasSignature,
          });
        }
        if (path.endsWith('/sign/')) {
          state = 'approved';
          return jsonResponse(detailJson({
            'state': 'approved',
            'signed': true,
            'signedBy': 'Aisha Bello',
            'signedTitle': 'Head Teacher',
            'signedAt': '2027-01-02T09:00:00Z',
            'may': {'sign': false, 'return': false},
          }));
        }
        if (path.endsWith('/return/')) {
          state = 'needsChanges';
          return jsonResponse(detailJson({
            'state': 'needsChanges',
            'reviewerName': 'Aisha Bello',
            'reviewComment': _body(request)['comment'],
            'may': {'sign': false, 'return': false},
          }));
        }
        return jsonResponse(detailJson());
      });
    }

    setUp(() => calls = []);

    Future<void> open(WidgetTester tester, FakeServer server) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PlansToSignPage(membership: head, api: PlanSigningApi(api: apiFor(server)))),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a waiting plan is signed with the saved signature', (tester) async {
      final server = signingServer();
      await open(tester, server);
      expect(find.text('Primary 5A · Mathematics'), findsOneWidget);
      expect(find.text('Simple equations'), findsOneWidget);
      expect(find.byKey(const Key('signature-change')), findsOneWidget);

      await tester.tap(find.byKey(const Key('sign-plan-plan-1')));
      await tester.pumpAndSettle();
      expect(find.text('Pupils solve one-step equations.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('plan-sign')));
      await tester.pumpAndSettle();
      expect(find.text('Sign this lesson plan?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-sign')));
      await tester.pumpAndSettle();

      final signed = server.to('/sign/').single;
      expect(_body(signed)['version'], 3);
      expect(_body(signed)['requestId'], isA<String>());
      expect(find.textContaining('Signed by Aisha Bello, Head Teacher'), findsOneWidget);
      expect(find.byKey(const Key('plan-sign')), findsNothing);
    });

    testWidgets('signing without a signature asks for one first', (tester) async {
      final server = signingServer(hasSignature: false);
      await open(tester, server);
      expect(find.byKey(const Key('signature-add')), findsOneWidget);
      await tester.tap(find.byKey(const Key('sign-plan-plan-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan-sign')));
      await tester.pumpAndSettle();
      expect(find.text('Your signature'), findsOneWidget);
      await tester.tap(find.byKey(const Key('signature-save')));
      await tester.pumpAndSettle();
      expect(find.text('Sign in the box first.'), findsOneWidget);
      expect(server.to('/sign/'), isEmpty);
    });

    testWidgets('a plan is returned with what to change', (tester) async {
      final server = signingServer();
      await open(tester, server);
      await tester.tap(find.byKey(const Key('sign-plan-plan-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan-return')));
      await tester.pumpAndSettle();
      final confirm = tester.widget<FilledButton>(find.byKey(const Key('confirm-return')));
      expect(confirm.onPressed, isNull);
      await tester.enterText(find.byKey(const Key('return-comment')), 'Add a plenary.');
      await tester.pump();
      await tester.tap(find.byKey(const Key('confirm-return')));
      await tester.pumpAndSettle();
      expect(_body(server.to('/return/').single)['comment'], 'Add a plenary.');
      expect(find.textContaining('Returned by Aisha Bello: Add a plenary.'), findsOneWidget);
    });

    testWidgets('a signer prints or downloads the plan', (tester) async {
      final server = FakeServer((request) async =>
          request.url.path.endsWith('/pdf/') ? http.Response.bytes(_pdf, 200) : jsonResponse(detailJson()));
      final printed = <String>[];
      final saved = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: PlanToSignPage(
          membership: head,
          api: PlanSigningApi(api: apiFor(server)),
          planId: 'plan-1',
          printer: (pdf, name) async => printed.add(name),
          saver: (pdf, name) async => saved.add(name),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan-pdf-print')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan-pdf-save')));
      await tester.pumpAndSettle();
      expect(printed, ['Lesson plan Primary 5A Mathematics 2027-01-04']);
      expect(saved, ['Lesson plan Primary 5A Mathematics 2027-01-04']);
    });

    testWidgets('without a server it says so', (tester) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: PlansToSignPage(membership: head, api: null))));
      expect(find.textContaining('needs the school server'), findsOneWidget);
    });
  });

  group('a signer prints a whole week, from every teacher', () {
    final now = DateTime.now();
    final thisMonday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final lastMonday = thisMonday.subtract(const Duration(days: 7));

    Map<String, Object?> week(DateTime monday, {int plans = 5, int signed = 2}) => {
          'week': isoDay(monday),
          'plans': plans,
          'signed': signed,
          'classes': [
            {'id': 'c-p5', 'name': 'Primary 5A', 'section': 'Primary', 'plans': plans - 2},
            {'id': 'c-j1', 'name': 'JSS 1A', 'section': 'Secondary', 'plans': 2},
          ],
        };

    FakeServer weekServer(List<Object?> weeks) => FakeServer((request) async {
          final path = request.url.path;
          if (path.endsWith('/signing/weeks/')) return jsonResponse({'weeks': weeks});
          if (path.endsWith('/signing/pdf/')) return http.Response.bytes(_pdf, 200);
          if (path.endsWith('/signature/')) return jsonResponse({'maySign': true, 'hasSignature': true});
          return jsonResponse({'view': 'waiting', 'plans': <Object?>[], 'hasSignature': true});
        });

    Future<(List<String>, List<String>)> open(WidgetTester tester, FakeServer server) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final printed = <String>[];
      final saved = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PlansToSignPage(
            membership: head,
            api: PlanSigningApi(api: apiFor(server)),
            printer: (pdf, name) async => printed.add(name),
            saver: (pdf, name) async => saved.add(name),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return (printed, saved);
    }

    test('the calls', () async {
      final server = weekServer([week(thisMonday), {'week': 'soon'}]);
      final api = PlanSigningApi(api: apiFor(server));
      final weeks = await api.signerWeeks(head);
      expect(weeks.single.monday, thisMonday);
      expect(weeks.single.classes.map((c) => c.name), ['Primary 5A', 'JSS 1A']);
      await api.signerWeekPdf(head, week: DateTime(2027, 1, 6), classId: 'c-j1');
      await api.signerWeekPdf(head, week: DateTime(2027, 1, 6));
      final pdfs = server.to('/signing/pdf/');
      expect(pdfs[0].url.queryParameters, {'membership': head.id, 'week': '2027-01-06', 'classId': 'c-j1'});
      expect(pdfs[1].url.queryParameters, {'membership': head.id, 'week': '2027-01-06'});
    });

    testWidgets('this week, one class, downloaded; then every class, printed', (tester) async {
      final server = weekServer([week(thisMonday.add(const Duration(days: 7)), plans: 3), week(thisMonday), week(lastMonday)]);
      final (printed, saved) = await open(tester, server);

      await tester.tap(find.byKey(const Key('signer-week-print')));
      await tester.pumpAndSettle();
      expect(find.text('Print a week of lesson plans'), findsOneWidget);
      expect(find.text('5 plans · 2 signed'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('signer-class-${isoDay(thisMonday)}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('JSS 1A · 2 plans').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signer-week-download')));
      await tester.pumpAndSettle();
      expect(saved, ['Lesson plans - ${weekLabel(thisMonday).toLowerCase()} - JSS 1A']);
      expect(server.to('/signing/pdf/').single.url.queryParameters,
          {'membership': head.id, 'week': isoDay(thisMonday), 'classId': 'c-j1'});
      expect(find.byKey(const Key('making-pdf')), findsNothing);

      await tester.tap(find.byKey(const Key('signer-week-print')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signer-week')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('signer-week-${isoDay(lastMonday)}')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signer-week-print-now')));
      await tester.pumpAndSettle();
      expect(printed, ['Lesson plans - ${weekLabel(lastMonday).toLowerCase()}']);
      expect(server.to('/signing/pdf/').last.url.queryParameters, {'membership': head.id, 'week': isoDay(lastMonday)});
    });

    testWidgets('with no plans to sign it says so', (tester) async {
      final server = weekServer(const []);
      await open(tester, server);
      await tester.tap(find.byKey(const Key('signer-week-print')));
      await tester.pumpAndSettle();
      expect(find.text('There are no lesson plans for you to sign in recent weeks.'), findsOneWidget);
      expect(server.to('/signing/pdf/'), isEmpty);
    });

    testWidgets('a server refusal is shown, and the progress box goes away', (tester) async {
      final server = FakeServer((request) async {
        final path = request.url.path;
        if (path.endsWith('/signing/weeks/')) return jsonResponse({'weeks': [week(thisMonday)]});
        if (path.endsWith('/signing/pdf/')) {
          return jsonResponse({'code': 'nothing_to_print', 'message': 'That is more than 400 plans. Print one class at a time.'},
              422);
        }
        return jsonResponse({'view': 'waiting', 'plans': <Object?>[], 'hasSignature': true});
      });
      await open(tester, server);
      await tester.tap(find.byKey(const Key('signer-week-print')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('signer-week-print-now')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Print one class at a time.'), findsOneWidget);
      expect(find.byKey(const Key('making-pdf')), findsNothing);
    });
  });

  group('signers find plans in My Duties', () {
    Future<void> duties(WidgetTester tester, SchoolMembership who, PrintDatabase database) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MyDutiesPage(membership: who, repository: MyDutiesRepository(database: database, membership: who)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Map<String, Object?> job(SchoolMembership who, {String role = 'custom', List<String> duties = const []}) =>
        {'status': 'active', 'membershipId': who.id, 'role': role, 'duties': duties};

    testWidgets('a section head, the principal and whoever holds lessonplans.sign', (tester) async {
      await duties(tester, head, PrintDatabase()..put('owner_job_assignment', 'j-1', job(head, role: 'sectionHead')));
      expect(find.byKey(const Key('plans-sign-tile')), findsOneWidget);
      await duties(tester, member(SchoolRole.principal), PrintDatabase());
      expect(find.byKey(const Key('plans-sign-tile')), findsOneWidget);
      final given = member(SchoolRole.administrator, id: 'm-vp');
      await duties(tester, given,
          PrintDatabase()..put('owner_job_assignment', 'j-2', job(given, duties: ['lessonplans.sign'])));
      expect(find.byKey(const Key('plans-sign-tile')), findsOneWidget);
    });

    testWidgets('not an ordinary teacher', (tester) async {
      await duties(tester, teacher, PrintDatabase());
      expect(find.byKey(const Key('plans-sign-tile')), findsNothing);
    });
  });

  group('the teacher prints their plans', () {
    TeacherLessonPlan plan(String id, String date, TeacherLessonPlanStatus status) => TeacherLessonPlan(
          id: id,
          className: 'Primary 5A',
          week: date,
          topic: 'Simple equations',
          status: status,
          updatedLabel: '',
          lessonDate: date,
          termId: 'term-1',
        );

    final plans = [
      plan('a', '2027-01-04', TeacherLessonPlanStatus.approved),
      plan('b', '2027-01-06', TeacherLessonPlanStatus.submitted),
      plan('c', '2027-01-11', TeacherLessonPlanStatus.draft),
    ];

    test('plans fall into their Monday-to-Sunday weeks, newest first', () {
      final weeks = lessonPlanWeeks(plans);
      expect(weeks.map((w) => w.monday), [DateTime(2027, 1, 11), DateTime(2027, 1, 4)]);
      expect(weeks.last.plans, 2);
      expect(weeks.last.signed, 1);
      expect(mondayOf('2027-01-10'), DateTime(2027, 1, 4));
      expect(weekLabel(DateTime(2027, 1, 4)), 'Week of 4 Jan 2027');
    });

    Future<(FakeServer, List<String>, List<String>)> choose(WidgetTester tester, Key week, Key action) async {
      final server = FakeServer((request) async => http.Response.bytes(_pdf, 200));
      final printed = <String>[];
      final saved = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => downloadTeacherLessonPlans(
                context,
                membership: teacher,
                api: PlanSigningApi(api: apiFor(server)),
                plans: plans,
                termId: 'term-1',
                printer: (pdf, name) async => printed.add(name),
                saver: (pdf, name) async => saved.add(name),
              ),
              child: const Text('Download or print'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Download or print'));
      await tester.pumpAndSettle();
      expect(find.text('2 plans · 1 signed'), findsOneWidget);
      await tester.tap(find.byKey(week));
      await tester.pump();
      await tester.tap(find.byKey(action));
      await tester.pumpAndSettle();
      return (server, printed, saved);
    }

    testWidgets('one week, downloaded', (tester) async {
      final (server, printed, saved) =
          await choose(tester, const Key('print-week-2027-01-04'), const Key('print-choice-download'));
      expect(server.requests.single.url.queryParameters['week'], '2027-01-04');
      expect(saved, ['Lesson plans - week of 4 jan 2027']);
      expect(printed, isEmpty);
    });

    testWidgets('every week of the term, printed', (tester) async {
      final (server, printed, saved) =
          await choose(tester, const Key('print-all-weeks'), const Key('print-choice-print'));
      expect(server.requests.single.url.queryParameters, {'membership': teacher.id, 'termId': 'term-1'});
      expect(printed, ['Lesson plans - all weeks']);
      expect(saved, isEmpty);
    });

    testWidgets('the card says who signed the plan', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TeacherPlanSignatureCard(
            plan: plan('a', '2027-01-04', TeacherLessonPlanStatus.approved).copyWith(),
          ),
        ),
      ));
      expect(find.text('Signed'), findsOneWidget);
      final signed = TeacherLessonPlan.fromJson({
        'id': 'a',
        'state': 'approved',
        'lessonDate': '2027-01-04',
        'signedBy': 'Aisha Bello',
        'signedTitle': 'Head Teacher',
        'signedAt': '2027-01-02T09:00:00Z',
        'canonicalPlanId': 'plan-1',
      });
      expect(signed.signed, isTrue);
      expect(signed.canonicalPlanId, 'plan-1');
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: TeacherPlanSignatureCard(plan: signed))));
      expect(find.textContaining('Signed by Aisha Bello, Head Teacher on 2 Jan 2027'), findsOneWidget);
    });
  });

  testWidgets('a drawn signature becomes a PNG', (tester) async {
    final pad = SignatureController()..addStroke(const [Offset(10, 60), Offset(80, 20), Offset(150, 70)]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SignaturePad(controller: pad))));
    final png = await tester.runAsync(() => pad.toPng(scale: 1));
    expect(png, isNotNull);
    expect(png!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    pad.clear();
    expect(await tester.runAsync(pad.toPng), isNull);
  });
}
