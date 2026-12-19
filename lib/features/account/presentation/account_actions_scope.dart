import 'package:flutter/widgets.dart';

import '../data/message_preferences_api.dart';

/// What the signed-in person can do to their own account from any workspace:
/// sign out of this device, or delete the account altogether.
///
/// Placed above the navigator (see `app.dart`), so every role's workspace can
/// reach it without being handed the app's services.
class AccountActions {
  const AccountActions({required this.signOut, this.deleteAccount, this.messagePreferences});

  /// Ends the session on this device and returns to the sign-in page.
  final Future<void> Function() signOut;

  /// Deletes the account on the server, then ends the session here. Null when
  /// the app runs on demo data (there is no real account to delete). Throws
  /// what the server said when it refuses - a wrong password, for example.
  final Future<void> Function(String password)? deleteAccount;

  /// The phone number and news switches for SkulGen's own messages. Null on demo data.
  final MessagePreferencesApi? messagePreferences;
}

class AccountActionsScope extends InheritedWidget {
  const AccountActionsScope({super.key, required this.actions, required super.child});

  final AccountActions actions;

  static AccountActions? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AccountActionsScope>()?.actions;

  @override
  bool updateShouldNotify(AccountActionsScope oldWidget) => actions != oldWidget.actions;
}
