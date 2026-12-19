import 'package:flutter/material.dart';

import '../../../core/legal/legal_links.dart';
import '../../../core/legal/privacy_policy_link.dart';
import '../../../shared/brand/skulgen_brand.dart';
import 'account_actions_scope.dart';
import 'delete_account_page.dart';
import 'message_preferences_page.dart';

enum _AccountAction { messages, privacy, signOut, delete }

/// The "my account" menu in every workspace's top bar: the privacy policy,
/// signing out of this device, and deleting the account.
class AccountMenuButton extends StatelessWidget {
  const AccountMenuButton({super.key});

  @override
  Widget build(BuildContext context) {
    final actions = AccountActionsScope.maybeOf(context);
    if (actions == null) return const SizedBox.shrink();
    final danger = Theme.of(context).colorScheme.error;

    return PopupMenuButton<_AccountAction>(
      tooltip: 'Your account',
      icon: const Icon(Icons.account_circle_outlined),
      onSelected: (action) => _run(context, actions, action),
      itemBuilder: (_) => [
        if (actions.messagePreferences != null)
          const PopupMenuItem(
            value: _AccountAction.messages,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.campaign_outlined),
              title: Text('SkulGen messages'),
            ),
          ),
        const PopupMenuItem(
          value: _AccountAction.privacy,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.privacy_tip_outlined),
            title: Text('Privacy policy'),
          ),
        ),
        const PopupMenuItem(
          value: _AccountAction.signOut,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout_rounded),
            title: Text('Sign out'),
          ),
        ),
        if (actions.deleteAccount != null) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _AccountAction.delete,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.delete_forever_outlined, color: danger),
              title: Text('Delete account', style: TextStyle(color: danger)),
            ),
          ),
        ],
        const PopupMenuDivider(),
        const PopupMenuItem(
          enabled: false,
          child: PoweredBySkulgen(),
        ),
      ],
    );
  }

  Future<void> _run(BuildContext context, AccountActions actions, _AccountAction action) async {
    switch (action) {
      case _AccountAction.messages:
        final api = actions.messagePreferences;
        if (api == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => MessagePreferencesPage(api: api)),
        );
      case _AccountAction.privacy:
        await openLegalPage(context, privacyPolicyUrl);
      case _AccountAction.signOut:
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Sign out?'),
            content: const Text(
              'Work already saved on the server stays safe. Anything still waiting to sync on this device will be lost.',
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Sign out')),
            ],
          ),
        );
        if (confirmed == true) await actions.signOut();
      case _AccountAction.delete:
        final delete = actions.deleteAccount;
        if (delete == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => DeleteAccountPage(onDelete: delete)),
        );
    }
  }
}
