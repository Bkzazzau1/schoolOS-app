import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/staff_proposal_repository.dart';
import '../domain/staff_join_models.dart';

/// Opens a link outside the app (WhatsApp). Screens take one so tests can see what would have opened.
typedef OpenLink = Future<bool> Function(Uri uri);

Future<bool> _launch(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Invite staff: share the school's link (copy it, or send it on WhatsApp) or email a link to one person. They fill
/// in their own details and choose their password; each one then waits in "Staff awaiting your approval".
Future<void> showStaffInviteSheet(BuildContext context, StaffProposalRepository repository, {OpenLink? openLink}) =>
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: StaffInvitePanel(repository: repository, openLink: openLink ?? _launch),
        ),
      ),
    );

class StaffInvitePanel extends StatefulWidget {
  const StaffInvitePanel({super.key, required this.repository, required this.openLink});

  final StaffProposalRepository repository;
  final OpenLink openLink;

  @override
  State<StaffInvitePanel> createState() => _StaffInvitePanelState();
}

class _StaffInvitePanelState extends State<StaffInvitePanel> {
  final _email = TextEditingController();
  StaffJoinOverview? _overview;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  String _problem(Object error) => switch (error) {
        ApiOfflineException() => 'Could not reach SkulGen. Check your connection and try again.',
        ApiException(:final message) => message,
        StateError(:final message) => message,
        _ => 'Something went wrong. Try again.',
      };

  Future<void> _load() async {
    try {
      final overview = await widget.repository.joinOverview();
      if (mounted) setState(() => _overview = overview);
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Runs [action], shows [done] when it worked, and reloads.
  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final done = await action();
      if (done != null) _tell(done);
      final overview = await widget.repository.joinOverview();
      if (mounted) setState(() => _overview = overview);
    } catch (error) {
      if (mounted) setState(() => _error = _problem(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _tell(String message) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));

  String _message(String url) =>
      'Join the staff of ${widget.repository.schoolName} on SkulGen. Open this link, fill in your details and '
      'choose your password; the school will then approve you: $url';

  Future<void> _copy(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    _tell('Link copied. Paste it in a message to your staff.');
  }

  Future<void> _whatsApp(String url) async {
    final opened = await widget.openLink(Uri.https('wa.me', '/', {'text': _message(url)}));
    if (!opened) _tell('WhatsApp could not be opened. Copy the link instead.');
  }

  Future<void> _newLink() async {
    final sure = await _confirm(
      'Make a new link?',
      'The link you shared before stops working. People who already registered are not affected.',
      'Make a new link',
    );
    if (!sure) return;
    await _run(() async {
      await widget.repository.sharedJoinLink(fresh: true);
      return 'New link ready. The old one no longer works.';
    });
  }

  Future<void> _turnOff() async {
    final sure = await _confirm(
      'Turn the link off?',
      'Nobody can register from it any more. You can get a new link whenever you need one.',
      'Turn off',
    );
    if (!sure) return;
    await _run(() async {
      await widget.repository.turnOffSharedJoinLink();
      return 'The link is off.';
    });
  }

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    await _run(() async {
      final sent = await widget.repository.inviteToJoin(email);
      _email.clear();
      return sent.status == JoinInvitationStatus.sent
          ? 'Invitation sent to ${sent.email}.'
          : 'Saved, but the email to ${sent.email} could not be sent. Try sending it again.';
    });
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
          ],
        ),
      ) ??
      false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final overview = _overview;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text('Invite staff', style: theme.textTheme.headlineSmall)),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          const Text(
            'They fill in their own details and choose their password. Each person then waits for you to approve '
            'them and choose their role.',
          ),
          const SizedBox(height: 12),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, key: const Key('staff-invite-error'), style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (overview != null) ...[
            const SizedBox(height: 8),
            _Section(
              icon: Icons.link_rounded,
              title: 'Share a link',
              children: [
                const Text(
                  'Post it in your staff WhatsApp group, or send it to anyone you hired. They confirm their email '
                  'with a code, and nobody joins until you approve them.',
                ),
                const SizedBox(height: 10),
                if (overview.sharedLink == null)
                  FilledButton.icon(
                    key: const Key('staff-invite-get-link'),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                              await widget.repository.sharedJoinLink();
                              return null;
                            }),
                    icon: const Icon(Icons.add_link_rounded),
                    label: const Text('Get a link to share'),
                  )
                else ...[
                  _LinkBox(url: overview.sharedLink!.url),
                  const SizedBox(height: 4),
                  Text('Works until ${_date(overview.sharedLink!.expiresAt)}.', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        key: const Key('staff-invite-copy'),
                        onPressed: _busy ? null : () => _copy(overview.sharedLink!.url),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy link'),
                      ),
                      OutlinedButton.icon(
                        key: const Key('staff-invite-whatsapp'),
                        onPressed: _busy ? null : () => _whatsApp(overview.sharedLink!.url),
                        icon: const Icon(Icons.chat_rounded, size: 18),
                        label: const Text('WhatsApp'),
                      ),
                      TextButton(
                        key: const Key('staff-invite-new-link'),
                        onPressed: _busy ? null : _newLink,
                        child: const Text('New link'),
                      ),
                      TextButton(
                        key: const Key('staff-invite-turn-off'),
                        onPressed: _busy ? null : _turnOff,
                        child: const Text('Turn off'),
                      ),
                    ],
                  ),
                ],
                if (overview.waitingForCode > 0) ...[
                  const SizedBox(height: 8),
                  Text(
                    overview.waitingForCode == 1
                        ? '1 person registered but has not entered the code emailed to them yet.'
                        : '${overview.waitingForCode} people registered but have not entered the code emailed to them yet.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 14),
            _Section(
              icon: Icons.mail_outline_rounded,
              title: 'Send by email',
              children: [
                const Text('SkulGen emails them a link that only they can use.'),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('staff-invite-email'),
                  controller: _email,
                  enabled: !_busy,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'Their email address'),
                  onSubmitted: (_) => _send(),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    key: const Key('staff-invite-send'),
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send_rounded, size: 18),
                    label: const Text('Send invitation'),
                  ),
                ),
                if (overview.invitations.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Sent recently', style: theme.textTheme.titleSmall),
                  for (final invitation in overview.invitations)
                    _InvitationRow(
                      invitation: invitation,
                      busy: _busy,
                      onCopy: invitation.url == null ? null : () => _copy(invitation.url!),
                      onResend: invitation.canResend
                          ? () => _run(() async {
                                final again = await widget.repository.resendJoinInvitation(invitation.id);
                                return again.status == JoinInvitationStatus.sent
                                    ? 'Sent again to ${again.email}.'
                                    : 'The email to ${again.email} could not be sent. Try again later.';
                              })
                          : null,
                      onCancel: invitation.canResend
                          ? () => _run(() async {
                                await widget.repository.cancelJoinInvitation(invitation.id);
                                return 'Invitation cancelled.';
                              })
                          : null,
                    ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title, required this.children});

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _LinkBox extends StatelessWidget {
  const _LinkBox({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(10),
      ),
      child: SelectableText(url, key: const Key('staff-invite-link'), style: theme.textTheme.bodySmall),
    );
  }
}

class _InvitationRow extends StatelessWidget {
  const _InvitationRow({
    required this.invitation,
    required this.busy,
    required this.onCopy,
    required this.onResend,
    required this.onCancel,
  });

  final JoinInvitation invitation;
  final bool busy;
  final VoidCallback? onCopy;
  final VoidCallback? onResend;
  final VoidCallback? onCancel;

  String get _status => switch (invitation.status) {
        JoinInvitationStatus.sent =>
          'Sent${invitation.sentAt == null ? '' : ' ${_date(invitation.sentAt!)}'} · works until ${_date(invitation.expiresAt)}',
        JoinInvitationStatus.notSent => 'Not sent: the email failed. Send it again.',
        JoinInvitationStatus.registered => 'Registered: see Staff awaiting approval',
        JoinInvitationStatus.expired => 'Ran out before they registered',
        JoinInvitationStatus.cancelled => 'Cancelled',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = invitation.status == JoinInvitationStatus.notSent;
    return Container(
      key: Key('staff-invite-row-${invitation.id}'),
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(invitation.email, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis),
                Text(_status, style: theme.textTheme.bodySmall?.copyWith(color: failed ? theme.colorScheme.error : null)),
              ],
            ),
          ),
          if (onCopy != null || onResend != null || onCancel != null)
            PopupMenuButton<String>(
              key: Key('staff-invite-menu-${invitation.id}'),
              enabled: !busy,
              tooltip: 'More',
              onSelected: (action) => switch (action) {
                'copy' => onCopy?.call(),
                'resend' => onResend?.call(),
                _ => onCancel?.call(),
              },
              itemBuilder: (context) => [
                if (onCopy != null) const PopupMenuItem(value: 'copy', child: Text('Copy their link')),
                if (onResend != null) const PopupMenuItem(value: 'resend', child: Text('Send again')),
                if (onCancel != null) const PopupMenuItem(value: 'cancel', child: Text('Cancel invitation')),
              ],
            ),
        ],
      ),
    );
  }
}
