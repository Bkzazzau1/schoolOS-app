import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/auth/auth_repository.dart';
import 'package:schoolos_app/core/auth/token_store.dart';
import 'package:schoolos_app/core/network/api_exceptions.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/account/presentation/account_actions_scope.dart';
import 'package:schoolos_app/features/account/presentation/account_menu_button.dart';
import 'package:schoolos_app/features/account/presentation/delete_account_page.dart';

import 'core/backend_test_support.dart';

Widget _menuApp(AccountActions? actions) {
  const page = Scaffold(body: Center(child: AccountMenuButton()));
  return MaterialApp(
    builder: (context, child) =>
        actions == null ? child! : AccountActionsScope(actions: actions, child: child!),
    home: page,
  );
}

/// The page is a lazy list; a tall screen builds all of it at once.
void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  group('AuthRepository.deleteAccount', () {
    test('sends the password and forgets the session once the server agrees', () async {
      final server = FakeServer((request) async => jsonResponse({'deleted': true}));
      final tokens = MemoryTokenStore()
        ..tokens = const AuthTokens(access: 'access-1', refresh: 'refresh-1');
      final session = SchoolSessionController(store: FakeSessionStore());
      final auth = AuthRepository(
        api: apiFor(server, tokens: tokens),
        tokens: tokens,
        schoolSession: session,
      );

      await auth.deleteAccount('my-password');

      final sent = server.to('auth/account/delete/').single;
      expect(jsonDecode(sent.body), {'password': 'my-password'});
      expect(sent.headers['authorization'], 'Bearer access-1');
      expect(await tokens.read(), isNull);
    });

    test('a refusal keeps the session exactly as it was', () async {
      final server = FakeServer(
        (request) async => jsonResponse({'password': 'That password is not correct.'}, 400),
      );
      final tokens = MemoryTokenStore()
        ..tokens = const AuthTokens(access: 'access-1', refresh: 'refresh-1');
      final auth = AuthRepository(
        api: apiFor(server, tokens: tokens),
        tokens: tokens,
        schoolSession: SchoolSessionController(store: FakeSessionStore()),
      );

      await expectLater(auth.deleteAccount('wrong'), throwsA(isA<ApiException>()));
      expect(await tokens.read(), isNotNull);
    });
  });

  group('DeleteAccountPage', () {
    testWidgets('says what is deleted and what a school keeps', (tester) async {
      _tallScreen(tester);
      await tester.pumpWidget(MaterialApp(home: DeleteAccountPage(onDelete: (_) async {})));
      expect(find.text('What is deleted'), findsOneWidget);
      expect(find.text('What a school keeps'), findsOneWidget);
    });

    testWidgets('needs both the password and the confirmation before it can delete', (tester) async {
      _tallScreen(tester);
      final passwords = <String>[];
      await tester.pumpWidget(
        MaterialApp(home: DeleteAccountPage(onDelete: (password) async => passwords.add(password))),
      );
      final button = find.widgetWithText(FilledButton, 'Delete my account');
      await tester.ensureVisible(button);

      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(passwords, isEmpty);

      await tester.enterText(find.byType(TextField), 'my-password');
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();
      expect(passwords, isEmpty);

      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      expect(passwords, ['my-password']);
    });

    testWidgets('shows the server\'s own words when it refuses, and lets the person try again', (tester) async {
      _tallScreen(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: DeleteAccountPage(
            onDelete: (_) async => throw const ApiException(400, 'That password is not correct.'),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'wrong');
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Delete my account');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();

      expect(find.text('That password is not correct.'), findsOneWidget);
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
    });

    testWidgets('explains being offline instead of failing silently', (tester) async {
      _tallScreen(tester);
      await tester.pumpWidget(
        MaterialApp(home: DeleteAccountPage(onDelete: (_) async => throw const ApiOfflineException())),
      );
      await tester.enterText(find.byType(TextField), 'my-password');
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      final button = find.widgetWithText(FilledButton, 'Delete my account');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();

      expect(find.textContaining('could not reach the server'), findsOneWidget);
    });
  });

  group('AccountMenuButton', () {
    testWidgets('is absent where the app gives it nothing to do', (tester) async {
      await tester.pumpWidget(_menuApp(null));
      expect(find.byIcon(Icons.account_circle_outlined), findsNothing);
    });

    testWidgets('offers the privacy policy, sign out and delete account', (tester) async {
      await tester.pumpWidget(
        _menuApp(AccountActions(signOut: () async {}, deleteAccount: (_) async {})),
      );
      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Privacy policy'), findsOneWidget);
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.text('Delete account'), findsOneWidget);
    });

    testWidgets('hides delete account on demo data, where there is no real account', (tester) async {
      await tester.pumpWidget(_menuApp(AccountActions(signOut: () async {})));
      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      expect(find.text('Sign out'), findsOneWidget);
      expect(find.text('Delete account'), findsNothing);
    });

    testWidgets('signs out only after the person confirms', (tester) async {
      var signedOut = 0;
      await tester.pumpWidget(_menuApp(AccountActions(signOut: () async => signedOut += 1)));

      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(signedOut, 0);

      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sign out'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
      await tester.pumpAndSettle();
      expect(signedOut, 1);
    });

    testWidgets('delete account opens the confirmation page rather than deleting at once', (tester) async {
      var deleted = 0;
      await tester.pumpWidget(
        _menuApp(AccountActions(signOut: () async {}, deleteAccount: (_) async => deleted += 1)),
      );
      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete account'));
      await tester.pumpAndSettle();
      expect(find.byType(DeleteAccountPage), findsOneWidget);
      expect(deleted, 0);
    });
  });
}
