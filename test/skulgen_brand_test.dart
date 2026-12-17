import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/account/presentation/account_actions_scope.dart';
import 'package:schoolos_app/features/account/presentation/account_menu_button.dart';
import 'package:schoolos_app/shared/brand/skulgen_brand.dart';

void main() {
  test('the Skulgen colour scheme uses the brand cobalt and emerald', () {
    final scheme = skulgenColorScheme();
    expect(scheme.primary, const Color(0xFF2140AC));
    expect(scheme.secondary, const Color(0xFF0BB88B));
  });

  testWidgets('the lockup shows the emblem, the name and the tagline', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SkulgenBackdrop(child: Center(child: SkulgenLockup())))),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SkulgenEmblem), findsOneWidget);
    expect(find.text('Skulgen'), findsOneWidget);
    expect(find.text('YOUR SCHOOL, CONNECTED.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a school workspace account menu carries the Powered by Skulgen mark', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: AccountActionsScope(
          actions: AccountActions(signOut: () async {}),
          child: Scaffold(appBar: AppBar(actions: const [AccountMenuButton()])),
        ),
      ),
    );
    await tester.tap(find.byType(AccountMenuButton));
    await tester.pumpAndSettle();

    expect(find.byType(PoweredBySkulgen), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
  });
}
