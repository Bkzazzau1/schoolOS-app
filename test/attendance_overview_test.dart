import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/attendance/data/attendance_api.dart';
import 'package:schoolos_app/features/attendance/domain/attendance_overview_models.dart';
import 'package:schoolos_app/features/attendance/presentation/attendance_overview_page.dart';
import 'package:schoolos_app/features/attendance/presentation/attendance_today_card.dart';
import 'package:schoolos_app/features/parent/data/student_attendance_days.dart';
import 'package:schoolos_app/features/teacher/domain/class_register_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';

const principal = SchoolMembership(id: 'm-principal', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.principal);

Map<String, Object?> summaryBody({int times = 2, bool mayChange = true}) => {
      'date': '2027-01-04',
      'stages': [
        {
          'stage': 'secondary',
          'name': 'Secondary',
          'times': times,
          'sessions': ['morning', 'afternoon'].take(times).toList(),
          'setBy': 'Mrs Bello',
          'setAt': '2027-01-02T09:00:00Z',
          'mayChange': mayChange,
        },
      ],
      'classes': [
        {
          'id': '11111111-1111-1111-1111-111111111111',
          'name': 'JSS 1A',
          'section': 'Secondary',
          'pupils': 30,
          'classTeacher': 'Mr Okafor',
          'sessions': {
            'morning': {'taken': true, 'present': 26, 'late': 2, 'absent': 2, 'excused': 0, 'by': 'Mr Okafor', 'at': '2027-01-04T07:55:00Z'},
            if (times > 1) 'afternoon': {'taken': false},
          },
        },
        {
          'id': '22222222-2222-2222-2222-222222222222',
          'name': 'JSS 1B',
          'section': 'Secondary',
          'pupils': 28,
          'classTeacher': '',
          'sessions': {
            'morning': {'taken': false},
            if (times > 1) 'afternoon': {'taken': false},
          },
        },
      ],
      'totals': {
        'pupils': 58,
        'morning': {'classes': 2, 'taken': 1, 'present': 26, 'late': 2, 'absent': 2, 'excused': 0},
        if (times > 1) 'afternoon': {'classes': 2, 'taken': 0, 'present': 0, 'late': 0, 'absent': 0, 'excused': 0},
      },
    };

void main() {
  group('the heads\' attendance, read-only', () {
    test('the summary reads every class and each register of the day', () {
      final summary = AttendanceSummary.fromJson(summaryBody());
      expect(summary.pupils, 58);
      expect(summary.totals.keys, [RegisterTime.morning, RegisterTime.afternoon]);
      expect(summary.totals[RegisterTime.morning]!.inSchool, 28);
      final first = summary.classes.first;
      expect(first.sessions[RegisterTime.morning]!.inSchool, 28);
      expect(first.sessions[RegisterTime.morning]!.by, 'Mr Okafor');
      expect(first.sessions[RegisterTime.afternoon]!.taken, isFalse);
      expect(summary.stages.single.sessions, [RegisterTime.morning, RegisterTime.afternoon]);
      expect(summary.stages.single.mayChange, isTrue);
    });

    testWidgets('the overview shows who came, class by class, and opens a register', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/summary/')) return jsonResponse(summaryBody());
        if (request.url.path.endsWith('/register/')) {
          return jsonResponse({
            'classId': '11111111-1111-1111-1111-111111111111',
            'className': 'JSS 1A',
            'section': 'Secondary',
            'date': '2027-01-04',
            'session': 'morning',
            'taken': true,
            'by': 'Mr Okafor',
            'at': '2027-01-04T07:55:00Z',
            'counts': {'present': 1, 'late': 0, 'absent': 1, 'excused': 0},
            'entries': [
              {'studentId': 'S1', 'studentName': 'Amina Bello', 'status': 'present'},
              {'studentId': 'S2', 'studentName': 'Musa Sani', 'status': 'absent'},
            ],
          });
        }
        return jsonResponse({'code': 'not_found', 'message': 'No.'}, 404);
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AttendanceOverviewPage(
            membership: principal,
            api: AttendanceApi(api: apiFor(server)),
            now: () => DateTime(2027, 1, 4, 10),
          ),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(server.requests.first.url.queryParameters['date'], '2027-01-04');
      expect(server.requests.first.url.queryParameters['membership'], principal.id);
      expect(find.text('Today, Monday 4 Jan'), findsOneWidget);
      expect(find.textContaining('of 58 pupils in school'), findsOneWidget);
      expect(find.textContaining('1 of 2 classes called'), findsOneWidget);
      expect(find.text('28/30'), findsOneWidget);
      expect(find.text('Not called yet'), findsOneWidget);
      expect(find.text('No class teacher'), findsOneWidget);
      expect(find.text('2 absent'), findsOneWidget);
      // Nothing here marks a pupil: the overview is read-only.
      expect(find.text('Present'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('attendance-class-11111111-1111-1111-1111-111111111111')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('JSS 1A · Morning'), findsOneWidget);
      expect(find.text('Musa Sani'), findsOneWidget);
      expect(find.text('Absent'), findsOneWidget);
      final register = server.requests.last.url.queryParameters;
      expect(register['classId'], '11111111-1111-1111-1111-111111111111');
      expect(register['session'], 'morning');
    });

    testWidgets('the head of a stage changes how many registers a day it calls', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var times = 2;
      final server = FakeServer((request) async {
        if (request.method == 'POST' && request.url.path.endsWith('/times/')) {
          times = (jsonDecode(request.body) as Map)['times'] as int;
          return jsonResponse({'stages': summaryBody(times: times)['stages']});
        }
        return jsonResponse(summaryBody(times: times));
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AttendanceOverviewPage(membership: principal, api: AttendanceApi(api: apiFor(server)), now: () => DateTime(2027, 1, 4)),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('Morning, Afternoon · set by Mrs Bello'), findsOneWidget);

      await tester.ensureVisible(find.text('1 a day'));
      await tester.tap(find.text('1 a day'));
      await tester.pumpAndSettle();
      expect(find.text('Secondary: 1 register a day?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Change'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pumpAndSettle();

      final posted = server.requests.where((r) => r.method == 'POST').single;
      expect(jsonDecode(posted.body), {'stage': 'Secondary', 'times': 1});
      expect(find.text('Secondary now calls 1 a day.'), findsOneWidget);
      expect(find.text('Morning · set by Mrs Bello'), findsOneWidget);
    });

    testWidgets('someone who is not the head sees the setting but cannot change it', (tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeServer((request) async => jsonResponse(summaryBody(mayChange: false)));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AttendanceOverviewPage(membership: principal, api: AttendanceApi(api: apiFor(server)))),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('Registers a day'), findsOneWidget);
      expect(find.text('1 a day'), findsNothing);
    });

    testWidgets('a person the attendance is not shown to is told so', (tester) async {
      final server = FakeServer((request) async =>
          http.Response(jsonEncode({'detail': 'The school\'s attendance is not shown to you.'}), 403));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AttendanceOverviewPage(membership: principal, api: AttendanceApi(api: apiFor(server)))),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('The school\'s attendance is not shown to you.'), findsOneWidget);
    });

    testWidgets('without a school connection nothing is made up', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AttendanceOverviewPage(membership: principal, api: null))));
      await tester.pumpAndSettle();
      expect(find.text('Connect to your school to see attendance.'), findsOneWidget);
    });

    testWidgets('the dashboard card counts the pupils in school today', (tester) async {
      final server = FakeServer((request) async => jsonResponse(summaryBody()));
      var opened = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AttendanceTodayCard(membership: principal, api: AttendanceApi(api: apiFor(server)), onOpen: () => opened++),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.text('Pupils in school today'), findsOneWidget);
      expect(find.text('28 of 58'), findsOneWidget);
      expect(find.textContaining('1 of 2 classes called the morning register · 2 absent'), findsOneWidget);
      expect(find.text('28/30'), findsOneWidget);
      expect(find.text('Not called yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('attendance-today-open')));
      expect(opened, 1);
    });

    testWidgets('the card shows nothing to someone the attendance is not shown to', (tester) async {
      final server = FakeServer((request) async => jsonResponse({'detail': 'No.'}, 403));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: AttendanceTodayCard(membership: principal, api: AttendanceApi(api: apiFor(server)))),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('attendance-today-card')), findsNothing);
    });
  });

  group('a parent sees each register of the day', () {
    test('a day with a morning and an afternoon mark says both', () {
      final day = StudentAttendanceDay.fromJson({
        'studentId': 'S1',
        'date': '2027-01-04',
        'status': 'present',
        'source': 'register',
        'sessions': {'morning': 'present', 'afternoon': 'absent'},
      })!;
      expect(day.sessions, {'morning': 'present', 'afternoon': 'absent'});
      expect(day.registersLabel, 'Morning present · Afternoon absent');
      final record = StudentAttendanceRecord([day], now: DateTime(2027, 1, 4, 15));
      expect(record.todayLabel, 'Morning present · Afternoon absent');
    });

    test('a day with one register reads as before', () {
      final day = StudentAttendanceDay.fromJson({
        'studentId': 'S1',
        'date': '2027-01-04',
        'status': 'absent',
        'sessions': {'morning': 'absent'},
      })!;
      expect(day.registersLabel, isNull);
      expect(StudentAttendanceRecord([day], now: DateTime(2027, 1, 4, 9)).todayLabel, 'Absent today');
    });
  });
}
