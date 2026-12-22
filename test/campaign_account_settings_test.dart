import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/auth/auth_repository.dart';
import 'package:schoolos_app/core/auth/token_store.dart';
import 'package:schoolos_app/core/notifications/notifications_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/account/data/message_preferences_api.dart';
import 'package:schoolos_app/features/account/data/organization_repository.dart';
import 'package:schoolos_app/features/account/domain/organization_membership.dart';
import 'package:schoolos_app/features/account/presentation/create_school_page.dart';
import 'package:schoolos_app/features/account/presentation/message_preferences_page.dart';
import 'package:schoolos_app/features/account/presentation/school_place_prompt.dart';
import 'package:schoolos_app/features/notifications/presentation/notifications_page.dart';

import 'core/backend_test_support.dart';

const owner = OrganizationMembership(
  id: 'om-1',
  organizationId: 'org-1',
  organizationName: 'BrightGate Group',
  role: OrganizationRole.owner,
);

Map<String, Object?> bodyOf(http.Request request) => jsonDecode(request.body) as Map<String, Object?>;

OrganizationRepository organizationsFor(FakeServer server) {
  final tokens = MemoryTokenStore()..tokens = const AuthTokens(access: 'a', refresh: 'r');
  return OrganizationRepository(
    api: apiFor(server, tokens: tokens),
    auth: AuthRepository(
      api: apiFor(server, tokens: tokens),
      tokens: tokens,
      schoolSession: SchoolSessionController(store: FakeSessionStore()),
    ),
  );
}

void main() {
  group('SkulGen messages', () {
    testWidgets('shows the settings, refuses a bad number and saves', (tester) async {
      final server = FakeServer((r) async {
        if (r.method == 'GET') {
          return jsonResponse({
            'phone': '', 'marketingEmails': true, 'marketingSms': true,
            'email': 'ada@example.ng', 'emailUsable': true,
          });
        }
        final body = bodyOf(r);
        return jsonResponse({...body, 'phone': '08031234567', 'email': 'ada@example.ng', 'emailUsable': true});
      });
      await tester.pumpWidget(MaterialApp(home: MessagePreferencesPage(api: MessagePreferencesApi(api: apiFor(server)))));
      await tester.pumpAndSettle();

      expect(find.text('To ada@example.ng'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('messages-phone')), '12345');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter an 11-digit number, e.g. 08031234567'), findsOneWidget);
      expect(server.to('me/messages/').where((r) => r.method == 'PUT'), isEmpty);

      await tester.enterText(find.byKey(const ValueKey('messages-phone')), '0803 123 4567');
      await tester.tap(find.byKey(const ValueKey('messages-sms')));
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final put = server.to('me/messages/').singleWhere((r) => r.method == 'PUT');
      expect(bodyOf(put), {'phone': '0803 123 4567', 'marketingEmails': true, 'marketingSms': false});
      expect(find.text('Saved.'), findsOneWidget);
    });

    testWidgets('someone without an email cannot switch email on', (tester) async {
      final server = FakeServer((r) async => jsonResponse({
            'phone': '08030000002', 'marketingEmails': true, 'marketingSms': true, 'email': '', 'emailUsable': false,
          }));
      await tester.pumpWidget(MaterialApp(home: MessagePreferencesPage(api: MessagePreferencesApi(api: apiFor(server)))));
      await tester.pumpAndSettle();

      final emailSwitch = tester.widget<SwitchListTile>(find.byKey(const ValueKey('messages-email')));
      expect(emailSwitch.onChanged, isNull);
      expect(find.textContaining('without an email address'), findsOneWidget);
    });
  });

  group('Where are your schools', () {
    testWidgets('asks for schools missing their state or LGA and saves them', (tester) async {
      var placed = false;
      final server = FakeServer((r) async {
        if (r.method == 'PUT') {
          placed = true;
          return jsonResponse({'school': {'id': 's1', 'name': 'BrightGate Academy', 'state': 'kaduna', 'lga': 'Chikun'}});
        }
        return jsonResponse({
          'schools': [
            {'id': 's1', 'name': 'BrightGate Academy', 'location': 'Kaduna', 'state': placed ? 'kaduna' : '', 'lga': placed ? 'Chikun' : ''},
            {'id': 's2', 'name': 'Placed Already', 'state': 'kano', 'lga': 'Fagge'},
          ],
        });
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SchoolPlacePrompt(organization: owner, repository: organizationsFor(server))),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Where are your schools?'), findsOneWidget);
      expect(find.text('BrightGate Academy'), findsOneWidget);
      expect(find.text('Placed Already'), findsNothing);

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Choose the state'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('school-state')));
      await tester.pumpAndSettle();
      // The first state on the list: the menu shows only a few at a time.
      await tester.tap(find.text('Abia').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('school-lga')), 'Chikun');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final put = server.to('organizations/org-1/schools/s1/place/').single;
      expect(bodyOf(put), {'state': 'abia', 'lga': 'Chikun'});
      expect(find.text('Where are your schools?'), findsNothing);
    });

    testWidgets('a billing administrator is not asked', (tester) async {
      final server = FakeServer((r) async => jsonResponse({'schools': [{'id': 's1', 'name': 'X'}]}));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SchoolPlacePrompt(
            organization: const OrganizationMembership(
              id: 'om-2', organizationId: 'org-1', organizationName: 'G', role: OrganizationRole.billingAdministrator,
            ),
            repository: organizationsFor(server),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Where are your schools?'), findsNothing);
      expect(server.requests, isEmpty);
    });
  });

  test('a new school sends its state and LGA, and leaves them out when not given', () {
    const withPlace = CreateSchoolDraft(
      name: ' Second Campus ', kind: SchoolKind.primary, location: 'Zaria', state: 'kaduna', lga: ' Zaria ',
    );
    expect(withPlace.toJson(), {
      'name': 'Second Campus', 'schoolType': 'primary', 'location': 'Zaria', 'state': 'kaduna', 'lga': 'Zaria',
    });
    const without = CreateSchoolDraft(name: 'X', kind: SchoolKind.other, location: 'Y', code: '  ');
    expect(without.toJson().containsKey('state'), isFalse);
    expect(without.toJson().containsKey('code'), isFalse, reason: 'a blank code is left out');
    const withCode = CreateSchoolDraft(name: 'X', kind: SchoolKind.other, location: 'Y', code: ' BRIGHT7 ');
    expect(withCode.toJson()['code'], 'BRIGHT7');
  });

  testWidgets('creating a school asks for its state and LGA and sends them', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = FakeServer((r) async => jsonResponse({'message': 'Stopped here by the test.'}, 400));
    await tester.pumpWidget(MaterialApp(
      home: CreateSchoolPage(organization: owner, repository: organizationsFor(server)),
    ));
    await tester.enterText(find.widgetWithText(TextFormField, 'School name'), 'Second Campus');
    await tester.tap(find.widgetWithText(DropdownButtonFormField<SchoolKind>, 'School type'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Primary').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue').hitTestable().first);
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextFormField, 'Address'), '4 Zaria Road');
    await tester.tap(find.text('Continue').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('Choose the state'), findsOneWidget);
    expect(find.text('Enter the LGA'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('school-state')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abia').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('school-lga')), 'Aba North');
    await tester.tap(find.text('Continue').hitTestable().first);
    await tester.pumpAndSettle();
    expect(find.text('4 Zaria Road, Aba North, Abia'), findsOneWidget);

    expect(find.byKey(const ValueKey('create-school-code')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('create-school-code')), 'BRIGHT7');
    await tester.tap(find.text('Create school').hitTestable().first);
    await tester.pumpAndSettle();
    final sent = bodyOf(server.to('organizations/org-1/schools/').single);
    expect(sent['code'], 'BRIGHT7');
    expect(sent['state'], 'abia');
    expect(sent['lga'], 'Aba North');
    expect(sent['location'], '4 Zaria Road');
    expect(find.text('Stopped here by the test.'), findsOneWidget);
  });

  testWidgets('a campaign in the inbox shows its button', (tester) async {
    final server = FakeServer((r) async => jsonResponse({
          'notifications': [
            {
              'id': 1, 'kind': 'campaign', 'title': 'Two months free', 'message': 'Pay for the year.',
              'createdAt': '2026-12-19T09:00:00Z', 'read': false,
              'data': {'campaignId': 'c1', 'buttonLabel': 'See the offer', 'buttonUrl': 'https://skulgen.com/offer', 'pictureUrl': ''},
            },
          ],
          'unread': 1,
        }));
    final notifications = NotificationsController(api: apiFor(server), store: MemorySyncStore());
    await notifications.refresh(teacher);
    await tester.pumpWidget(MaterialApp(home: NotificationsPage(notifications: notifications, membership: teacher)));
    await tester.pumpAndSettle();

    expect(find.text('Two months free'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'See the offer'), findsOneWidget);
    expect(find.byIcon(Icons.campaign_outlined), findsOneWidget);
  });
}
