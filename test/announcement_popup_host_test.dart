import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/app/announcement_popup_host.dart';
import 'package:schoolos_app/core/announcements/announcements_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';

import 'core/backend_test_support.dart';

Map<String, Object?> announcement(String id, {String title = 'Title', String body = 'Body'}) => {
      'id': id, 'title': title, 'body': body, 'startsAt': '2026-09-21T08:00:00Z',
    };

void main() {
  testWidgets('shows an unseen announcement as a dialog, once', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final controller = AnnouncementsController(
      api: apiFor(FakeServer((r) async => jsonResponse({
            'announcements': [announcement('a1', title: 'Annual plan sale', body: 'Save 10% before Dec 1.')],
          }))),
      store: MemorySyncStore(),
    );
    final schoolSession = SchoolSessionController(store: FakeSessionStore());
    await schoolSession.selectSchool(teacher);
    await controller.refresh(teacher);

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: AnnouncementPopupHost(
        controller: controller,
        schoolSession: schoolSession,
        navigatorKey: navigatorKey,
        child: const Scaffold(body: Text('home')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Annual plan sale'), findsOneWidget);
    expect(find.text('Save 10% before Dec 1.'), findsOneWidget);

    await tester.tap(find.text('Dismiss'));
    await tester.pumpAndSettle();

    expect(find.text('Annual plan sale'), findsNothing);
    expect(controller.toShow, isEmpty);
  });

  testWidgets('shows nothing when there is nothing to show', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final controller = AnnouncementsController(
      api: apiFor(FakeServer((r) async => jsonResponse({'announcements': const []}))),
      store: MemorySyncStore(),
    );
    final schoolSession = SchoolSessionController(store: FakeSessionStore());
    await schoolSession.selectSchool(teacher);
    await controller.refresh(teacher);

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: AnnouncementPopupHost(
        controller: controller,
        schoolSession: schoolSession,
        navigatorKey: navigatorKey,
        child: const Scaffold(body: Text('home')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(CampaignPopup), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('with no school chosen it never tries to show one', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final controller = AnnouncementsController(
      api: apiFor(FakeServer((r) async => jsonResponse({
            'announcements': [announcement('a1')],
          }))),
      store: MemorySyncStore(),
    );
    final schoolSession = SchoolSessionController(store: FakeSessionStore());
    // No selectSchool() call: activeMembership stays null.

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: AnnouncementPopupHost(
        controller: controller,
        schoolSession: schoolSession,
        navigatorKey: navigatorKey,
        child: const Scaffold(body: Text('home')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(CampaignPopup), findsNothing);
  });

  testWidgets('a campaign with a button opens its link, and SkulGen is told it was seen and pressed', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final server = FakeServer((r) async {
      if (r.url.path.endsWith('/active/')) {
        return jsonResponse({
          'announcements': [
            {
              ...announcement('c1', title: 'Two months free', body: 'Pay for the year.'),
              'pictureUrl': '',
              'buttonLabel': 'See the offer',
              'buttonUrl': 'https://skulgen.com/offer',
            },
          ],
        });
      }
      return http.Response('', 204);
    });
    final controller = AnnouncementsController(api: apiFor(server), store: MemorySyncStore());
    final schoolSession = SchoolSessionController(store: FakeSessionStore());
    await schoolSession.selectSchool(teacher);
    await controller.refresh(teacher);
    final opened = <Uri>[];

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: AnnouncementPopupHost(
        controller: controller,
        schoolSession: schoolSession,
        navigatorKey: navigatorKey,
        openLink: (url) async {
          opened.add(url);
          return true;
        },
        child: const Scaffold(body: Text('home')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Two months free'), findsOneWidget);
    expect(find.text('Close'), findsOneWidget);
    expect(server.to('/announcements/c1/seen/'), hasLength(1));

    await tester.tap(find.text('See the offer'));
    await tester.pumpAndSettle();

    expect(opened, [Uri.parse('https://skulgen.com/offer')]);
    expect(server.to('/announcements/c1/clicked/'), hasLength(1));
    expect(server.to('/announcements/c1/clicked/').single.method, 'POST');
    expect(find.text('Two months free'), findsNothing);
    expect(controller.toShow, isEmpty);
  });

  testWidgets('a picture that cannot load leaves the message showing', (tester) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    final controller = AnnouncementsController(
      api: apiFor(FakeServer((r) async => r.url.path.endsWith('/active/')
          ? jsonResponse({
              'announcements': [
                {...announcement('p1', title: 'With a picture'), 'pictureUrl': 'https://api.skulgen.test/p.png'},
              ],
            })
          : http.Response('', 204))),
      store: MemorySyncStore(),
    );
    final schoolSession = SchoolSessionController(store: FakeSessionStore());
    await schoolSession.selectSchool(teacher);
    await controller.refresh(teacher);

    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: AnnouncementPopupHost(
        controller: controller,
        schoolSession: schoolSession,
        navigatorKey: navigatorKey,
        child: const Scaffold(body: Text('home')),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('campaign-picture')), findsOneWidget);
    expect(find.text('With a picture'), findsOneWidget);
    expect(find.text('Dismiss'), findsOneWidget);
  });
}
