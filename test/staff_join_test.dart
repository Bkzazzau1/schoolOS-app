import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/proprietor/data/staff_proposal_repository.dart';
import 'package:schoolos_app/features/proprietor/data/staff_server_api.dart';
import 'package:schoolos_app/features/proprietor/domain/staff_join_models.dart';
import 'package:schoolos_app/features/proprietor/presentation/owner_dialogs.dart';
import 'package:schoolos_app/features/proprietor/presentation/staff_invite_sheet.dart';
import 'package:schoolos_app/features/proprietor/presentation/staff_proposals_ui.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const owner = SchoolMembership(
  id: '55555555-5555-5555-5555-555555555555',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.proprietor,
);

const teacher = SchoolMembership(
  id: '99999999-9999-9999-9999-999999999999',
  schoolId: '22222222-2222-2222-2222-222222222222',
  schoolName: 'BrightGate',
  role: SchoolRole.teacher,
);

const link = 'https://api.skulgen.com/join/abc123/';

/// What someone who registered themselves looks like to the school: a pending proposal with no role.
StaffProposal selfRegistered() => StaffProposal.fromPayload('PROP-SELF-1', {
      'name': 'Hauwa Sule', 'roleTitle': 'Primary 3 class teacher', 'systemRole': '', 'workArea': 'Primary School',
      'email': 'hauwa@mail.ng', 'phone': '08031234567', 'nin': '12345678901', 'gross': 0, 'deductions': 0,
      'status': 'pending', 'proposedByMembershipId': '', 'proposedByRole': '', 'selfRegistered': true,
      'details': {
        'gender': 'Female', 'dateOfBirth': '1992-03-08', 'stateOfOrigin': 'Kaduna', 'address': '4 Ahmadu Bello Way',
        'nextOfKinName': 'Sule Bello', 'nextOfKinPhone': '08039876543',
        'academics': [
          {'level': 'Bachelor degree', 'institution': 'ABU Zaria', 'course': 'B.Ed. Primary Education', 'year': 2015},
        ],
      },
    });

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late FakeServer server;

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([owner, teacher]);
    await session.selectSchool(owner);
  });

  tearDown(() => db.close());

  /// A school server that keeps a shared link and email invitations, the way the real one does.
  StaffProposalRepository withServer({bool emailFails = false}) {
    Map<String, Object?>? shared;
    final invitations = <Map<String, Object?>>[];
    server = FakeServer((http.Request r) async {
      final path = r.url.path;
      if (path.endsWith('/staff-join/') && r.method == 'GET') {
        return jsonResponse({'sharedLink': shared, 'invitations': invitations, 'waitingForCode': 1});
      }
      if (path.endsWith('/staff-join/shared-link/') && r.method == 'POST') {
        final fresh = (jsonDecode(r.body) as Map)['fresh'] == true;
        shared = {'url': fresh ? 'https://api.skulgen.com/join/new456/' : link, 'expiresAt': '2027-02-01T10:00:00Z'};
        return jsonResponse(shared);
      }
      if (path.endsWith('/staff-join/shared-link/') && r.method == 'DELETE') {
        shared = null;
        return jsonResponse({'ok': true});
      }
      if (path.endsWith('/staff-join/invitations/') && r.method == 'POST') {
        final email = (jsonDecode(r.body) as Map)['email'] as String;
        if (email == 'taken@mail.ng') {
          return jsonResponse({'code': 'rejected', 'message': 'taken@mail.ng is already on your staff.'}, 422);
        }
        final item = {
          'id': 'I${invitations.length + 1}', 'email': email, 'status': emailFails ? 'notSent' : 'sent',
          'sentAt': emailFails ? null : '2027-01-02T09:00:00Z', 'expiresAt': '2027-01-16T09:00:00Z',
          'url': 'https://api.skulgen.com/join/mail${invitations.length + 1}/',
        };
        invitations.insert(0, item);
        return jsonResponse(item, 201);
      }
      if (r.method == 'DELETE' && path.contains('/staff-join/invitations/')) {
        invitations.first['status'] = 'cancelled';
        invitations.first['url'] = null;
        return jsonResponse({'ok': true});
      }
      return jsonResponse({'detail': 'not found'}, 404);
    });
    return StaffProposalRepository(database: db, session: session, remote: StaffServerApi(api: apiFor(server)));
  }

  group('talking to the server', () {
    test('the overview, the shared link, invitations and cancelling use the join endpoints', () async {
      final repo = withServer();
      expect((await repo.joinOverview()).sharedLink, isNull);
      final made = await repo.sharedJoinLink();
      expect(made.url, link);
      expect(body(server.requests.last), {'fresh': false});
      expect((await repo.sharedJoinLink(fresh: true)).url, endsWith('/new456/'));
      expect(body(server.requests.last), {'fresh': true});

      final sent = await repo.inviteToJoin(' musa@mail.ng ');
      expect((sent.email, sent.status, sent.canResend), ('musa@mail.ng', JoinInvitationStatus.sent, true));
      expect(server.requests.last.url.path, endsWith('/owner/schools/${owner.schoolId}/staff-join/invitations/'));
      await repo.cancelJoinInvitation(sent.id);
      expect(server.requests.last.method, 'DELETE');
      expect(server.requests.last.url.path, endsWith('/staff-join/invitations/I1/'));
      final overview = await repo.joinOverview();
      expect((overview.invitations.single.status, overview.invitations.single.url), (JoinInvitationStatus.cancelled, null));
      expect(overview.waitingForCode, 1);
    });

    test('only the owner, principal and administrator invite, and only with a server', () async {
      expect(withServer().canInvite, isTrue);
      expect(StaffProposalRepository(database: db, session: session).canInvite, isFalse);
      await session.selectSchool(teacher);
      expect(withServer().canInvite, isFalse);
    });
  });

  group('the Invite staff screen', () {
    Future<(List<String>, List<Uri>)> open(WidgetTester tester, StaffProposalRepository repo) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final copied = <String>[];
      final opened = <Uri>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StaffInvitePanel(repository: repo, openLink: (uri) async {
            opened.add(uri);
            return true;
          }),
        ),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      return (copied, opened);
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }

    testWidgets('gets a link to share, copies it and sends it on WhatsApp', (tester) async {
      final (copied, opened) = await open(tester, withServer());
      expect(find.text('Invite staff'), findsOneWidget);
      expect(find.textContaining('1 person registered but has not entered the code'), findsOneWidget);
      await tester.tap(find.byKey(const Key('staff-invite-get-link')));
      await settle(tester);
      expect(find.text(link), findsOneWidget);
      expect(find.textContaining('Works until 1 Feb 2027'), findsOneWidget);

      await tester.tap(find.byKey(const Key('staff-invite-copy')));
      await tester.pump();
      expect(copied, [link]);
      await tester.tap(find.byKey(const Key('staff-invite-whatsapp')));
      await tester.pump();
      expect(opened.single.host, 'wa.me');
      expect(opened.single.queryParameters['text'], allOf(contains('BrightGate'), contains(link)));

      await tester.tap(find.byKey(const Key('staff-invite-new-link')));
      await tester.pumpAndSettle();
      expect(find.textContaining('stops working'), findsOneWidget);
      await tester.tap(find.text('Make a new link'));
      await settle(tester);
      expect(find.text('https://api.skulgen.com/join/new456/'), findsOneWidget);

      await tester.tap(find.byKey(const Key('staff-invite-turn-off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off').last);
      await settle(tester);
      expect(find.byKey(const Key('staff-invite-get-link')), findsOneWidget);
    });

    testWidgets('emails an invitation and lists it; a bad or taken address is explained', (tester) async {
      await open(tester, withServer());
      await tester.enterText(find.byKey(const Key('staff-invite-email')), 'not-an-email');
      await tester.tap(find.byKey(const Key('staff-invite-send')));
      await tester.pump();
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      expect(server.to('/staff-join/invitations/'), isEmpty);

      await tester.enterText(find.byKey(const Key('staff-invite-email')), 'taken@mail.ng');
      await tester.tap(find.byKey(const Key('staff-invite-send')));
      await settle(tester);
      expect(find.text('taken@mail.ng is already on your staff.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('staff-invite-email')), 'musa@mail.ng');
      await tester.tap(find.byKey(const Key('staff-invite-send')));
      await settle(tester);
      expect(find.text('musa@mail.ng'), findsOneWidget);
      expect(find.textContaining('Sent 2 Jan 2027'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const Key('staff-invite-email'))).controller!.text, isEmpty);
    });

    testWidgets('an invitation whose email failed says so', (tester) async {
      await open(tester, withServer(emailFails: true));
      await tester.enterText(find.byKey(const Key('staff-invite-email')), 'musa@mail.ng');
      await tester.tap(find.byKey(const Key('staff-invite-send')));
      await settle(tester);
      expect(find.textContaining('Not sent: the email failed'), findsOneWidget);
    });
  });

  group('approving someone who registered themselves', () {
    Future<ApprovalChoice?> Function() dialog(WidgetTester tester, {required bool asOwner}) {
      ApprovalChoice? choice;
      late BuildContext opened;
      return () async {
        tester.view.physicalSize = const Size(412, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
          opened = context;
          return const Scaffold();
        })));
        final pending = askApproval(opened, selfRegistered(), owner: asOwner).then((c) => choice = c);
        await tester.pumpAndSettle();
        // Shows what they entered, and will not approve until a role is chosen.
        expect(find.textContaining('They registered themselves'), findsOneWidget);
        expect(find.text('1992-03-08', findRichText: true), findsNothing); // part of a longer line
        expect(find.textContaining('Bachelor degree, B.Ed. Primary Education, ABU Zaria, 2015', findRichText: true),
            findsOneWidget);
        expect(find.textContaining('Sule Bello · 08039876543', findRichText: true), findsOneWidget);
        expect(tester.widget<FilledButton>(find.byKey(const Key('approve-confirm'))).onPressed, isNull);
        await tester.tap(find.byKey(const Key('approve-role')));
        await tester.pumpAndSettle();
        expect(find.text('Finance officer'), asOwner ? findsWidgets : findsNothing);
        await tester.tap(find.text('Teacher').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('approve-confirm')));
        await tester.pumpAndSettle();
        await pending;
        return choice;
      };
    }

    testWidgets('the owner chooses any role', (tester) async {
      final choice = await dialog(tester, asOwner: true)();
      expect(choice?.systemRole, 'teacher');
    });

    testWidgets('someone the owner authorised chooses only the roles they may approve', (tester) async {
      final choice = await dialog(tester, asOwner: false)();
      expect(choice?.systemRole, 'teacher');
    });

    testWidgets('the staff panel puts Invite staff first and shows who registered themselves', (tester) async {
      tester.view.physicalSize = const Size(412, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await db.upsertLocalRecord(
        tenantId: owner.schoolId, entityType: 'staff_proposal', entityId: 'PROP-SELF-1', serverVersion: 1,
        payload: {
          'name': 'Hauwa Sule', 'roleTitle': 'Primary 3 class teacher', 'systemRole': '', 'workArea': 'Primary School',
          'email': 'hauwa@mail.ng', 'phone': '08031234567', 'nin': '12345678901', 'gross': 0, 'deductions': 0,
          'status': 'pending', 'proposedByMembershipId': '', 'proposedByRole': '', 'selfRegistered': true,
        },
      );
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: StaffProposalsPanel(repository: withServer(), onChanged: () {}))),
      ));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
      expect(find.byKey(const Key('staff-invite-open')), findsOneWidget);
      expect(find.text('No email? Add their details'), findsOneWidget);
      expect(find.text('Hauwa Sule · Primary 3 class teacher'), findsOneWidget);
      expect(find.textContaining('Registered themselves: waiting for approval'), findsOneWidget);
      expect(find.textContaining('proposed by'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
