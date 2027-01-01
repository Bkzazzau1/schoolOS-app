import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/features/print/data/print_orders_api.dart';
import 'package:schoolos_app/features/print/domain/print_order.dart';
import 'package:schoolos_app/features/print/presentation/print_order_page.dart';
import 'package:schoolos_app/features/print/presentation/print_order_sections.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'print_feature_test.dart' show member;
import 'print_orders_test.dart' show orderJson;

/// A photo with a reported problem, and when an order should arrive with the term's order deadline (print.md 6).

final _png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4]);
final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 not a photo'));

Map<String, Object?> _asset(String id) => {
  'id': id,
  'ownerType': 'print_order_problem',
  'ownerId': 'o-1',
  'category': 'print_problem_photo',
  'fileName': 'box.png',
  'mimeType': 'image/png',
  'mediaType': 'image',
  'byteSize': 12,
  'visibility': 'private',
  'status': 'uploaded',
  'failureCode': '',
  'caption': '',
  'width': null,
  'height': null,
  'hasThumbnail': false,
  'uploadedByMembershipId': 'm-proprietor',
  'createdAt': '2027-01-01T11:00:00+01:00',
  'updatedAt': '2027-01-01T11:00:00+01:00',
  'version': 1,
};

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
  ...on,
};

Map<String, Object?> _delivered([Map<String, Object?> over = const {}]) => orderJson({
  'state': 'delivered',
  'stateLabel': 'Delivered',
  'approvedAt': '2027-01-01T10:00:00+01:00',
  'delivery': {
    'dueOn': '2027-01-10',
    'dispatchedAt': '2027-01-09T10:00:00+01:00',
    'carrier': 'GIG',
    'tracking': 'WB-1',
    'note': '',
    'deliveredAt': '2027-01-11T10:00:00+01:00',
  },
  'may': _may({'reportProblem': true}),
  ...over,
});

Map<String, Object?> _body(http.Request request) =>
    request.body.isEmpty ? const {} : Map<String, Object?>.from(jsonDecode(request.body) as Map);

Future<void> _note(WidgetTester tester, PrintTiming timing, {bool approved = false}) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: PrintTimingNote(timing: timing, approved: approved),
      ),
    ),
  ),
);

void main() {
  final owner = member(SchoolRole.proprietor);

  test('timing and a problem photo are read, and an older server gives neither', () {
    final order = PrintOrder.fromJson(
      orderJson({
        'timing': {
          'arrivesAbout': '2027-01-12',
          'termEndsOn': '2026-12-18',
          'orderBy': '2026-12-04',
          'afterDeadline': true,
          'mayArriveAfterTermEnds': true,
        },
        'problem': {
          'kind': 'damaged',
          'kindLabel': 'Damaged',
          'description': 'Wet box',
          'status': 'open',
          'hasPhoto': true,
        },
      }),
    );
    expect(order.timing!.arrivesAbout, DateTime(2027, 1, 12));
    expect((order.timing!.orderBy, order.timing!.afterDeadline), (DateTime(2026, 12, 4), true));
    expect(order.problem!.hasPhoto, isTrue);
    final old = PrintOrder.fromJson(orderJson());
    expect(old.timing, isNull);
  });

  testWidgets('before the deadline the school is told the day to approve by', (tester) async {
    await _note(
      tester,
      PrintTiming(
        arrivesAbout: DateTime(2026, 11, 20),
        termEndsOn: DateTime(2026, 12, 18),
        orderBy: DateTime(2026, 12, 4),
      ),
    );
    expect(find.text('Should arrive about 20 Nov 2026.'), findsOneWidget);
    expect(find.text('Approve it by 4 Dec 2026 to be sure of it before the term ends 18 Dec 2026.'), findsOneWidget);
    expect(find.byKey(const Key('print-timing-late')), findsNothing);
  });

  testWidgets('after the deadline it is warned, not refused', (tester) async {
    final late = PrintTiming(
      arrivesAbout: DateTime(2026, 12, 21),
      termEndsOn: DateTime(2026, 12, 18),
      orderBy: DateTime(2026, 12, 4),
      afterDeadline: true,
      mayArriveAfterTermEnds: true,
    );
    await _note(tester, late);
    expect(find.textContaining('It is past the order deadline for this term (4 Dec 2026'), findsOneWidget);
    expect(find.textContaining('You can still order'), findsOneWidget);
    await _note(tester, late, approved: true);
    expect(find.textContaining('Approved after the order deadline'), findsOneWidget);
    expect(find.byKey(const Key('print-timing-order-by')), findsNothing);
  });

  testWidgets('with no printer free yet, SkulGen will say', (tester) async {
    await _note(tester, PrintTiming(termEndsOn: DateTime(2026, 12, 18), orderBy: DateTime(2026, 12, 4)));
    expect(find.text('SkulGen will say when it is given to a printer.'), findsOneWidget);
  });

  group('a problem with a photo', () {
    late FakeServer server;
    late int notReady;

    Future<void> open(WidgetTester tester, {required Uint8List picked}) async {
      await tester.binding.setSurfaceSize(const Size(900, 3000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      server = FakeServer((request) async {
        final path = request.url.path;
        if (path.contains('/media/assets/') && path.endsWith('/complete/')) {
          return jsonResponse({'asset': _asset('a-photo')});
        }
        if (path.endsWith('/media/assets/')) {
          return jsonResponse({
            'asset': _asset('a-photo'),
            'upload': {'mode': 'direct', 'uploadUrl': 'media/upload/a-photo/'},
          }, 201);
        }
        if (path.contains('/media/upload/')) return http.Response('', 204);
        if (path.endsWith('/report-problem/')) {
          if (notReady > 0) {
            notReady--;
            return jsonResponse({'code': 'photo_not_ready', 'message': 'The photo is still being checked.'}, 422);
          }
          return jsonResponse(
            _delivered({
              'state': 'disputed',
              'stateLabel': 'Problem reported',
              'may': _may({}),
              'problem': {
                'kind': 'damaged',
                'kindLabel': 'Damaged',
                'description': 'Wet box',
                'status': 'open',
                'hasPhoto': true,
              },
            }),
          );
        }
        return jsonResponse(_delivered());
      });
      await tester.pumpWidget(
        MaterialApp(
          home: PrintOrderPage(
            membership: owner,
            api: PrintOrdersApi(api: apiFor(server)),
            orderId: 'o-1',
            pickPhoto: () async => PickedProof(name: 'box.png', bytes: picked),
            photoRetryDelay: Duration.zero,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> describe(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('print-report-problem')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-problem-kind-damaged')));
      await tester.enterText(find.byKey(const Key('print-problem-description')), 'Wet box');
      await tester.pump();
    }

    testWidgets('is uploaded first, then sent with the problem, waiting while it is checked', (tester) async {
      notReady = 1;
      await open(tester, picked: _png);
      await describe(tester);
      await tester.tap(find.byKey(const Key('print-problem-photo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-problem-photo-name')), findsOneWidget);
      await tester.tap(find.byKey(const Key('print-problem-send')));
      await tester.pumpAndSettle();

      final initiate = _body(server.requests.firstWhere((r) => r.url.path.endsWith('/media/assets/')));
      expect(initiate['ownerType'], 'print_order_problem');
      expect(initiate['category'], 'print_problem_photo');
      expect(initiate['mimeType'], 'image/png');
      final reports = server.requests.where((r) => r.url.path.endsWith('/report-problem/')).toList();
      expect(reports, hasLength(2));
      expect(_body(reports.last), {'kind': 'damaged', 'description': 'Wet box', 'photoAssetId': 'a-photo'});
      expect(find.byKey(const Key('print-problem-has-photo')), findsOneWidget);
      expect(find.text('Sent. SkulGen will answer it here.'), findsOneWidget);
    });

    testWidgets('a file that is not a JPEG or PNG is refused, and the problem goes without it', (tester) async {
      notReady = 0;
      await open(tester, picked: _pdf);
      await describe(tester);
      await tester.tap(find.byKey(const Key('print-problem-photo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('print-problem-photo-refused')), findsOneWidget);
      expect(find.byKey(const Key('print-problem-photo-name')), findsNothing);
      await tester.tap(find.byKey(const Key('print-problem-send')));
      await tester.pumpAndSettle();
      expect(server.requests.where((r) => r.url.path.endsWith('/media/assets/')), isEmpty);
      final report = _body(server.requests.lastWhere((r) => r.url.path.endsWith('/report-problem/')));
      expect(report.containsKey('photoAssetId'), isFalse);
    });
  });
}
