import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/billing_repository.dart';
import '../domain/school_rewards.dart';

/// Free months and discounts on the school's SkulGen bills: using a promo code or another
/// school's invite code, and inviting other schools with this school's own code. Shown only
/// to whoever pays the school's bills (the server refuses anyone else).
class RewardsCard extends StatefulWidget {
  const RewardsCard({super.key, required this.schoolId, required this.repository, this.onChanged});

  final String schoolId;
  final BillingRepository repository;

  /// Called after a code is used, so the price shown elsewhere can take the new months off.
  final VoidCallback? onChanged;

  @override
  State<RewardsCard> createState() => _RewardsCardState();
}

class _RewardsCardState extends State<RewardsCard> {
  final _code = TextEditingController();
  SchoolRewards? _rewards;
  bool _hidden = false;
  bool _busy = false;
  String? _codeError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rewards = await widget.repository.rewards(widget.schoolId);
      if (mounted) setState(() => _rewards = rewards);
    } on ApiException {
      // Not someone who pays for this school, or offline: the card simply isn't shown.
      if (mounted) setState(() => _hidden = true);
    }
  }

  Future<void> _use() async {
    final code = _code.text.trim();
    if (code.isEmpty) {
      setState(() => _codeError = 'Enter the code.');
      return;
    }
    setState(() {
      _busy = true;
      _codeError = null;
    });
    try {
      final rewards = await widget.repository.useCode(widget.schoolId, code);
      if (!mounted) return;
      _code.clear();
      setState(() => _rewards = rewards);
      if (rewards.message.isNotEmpty) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(rewards.message)));
      }
      widget.onChanged?.call();
    } on ApiOfflineException {
      if (mounted) setState(() => _codeError = 'Could not reach SkulGen. Check your connection and try again.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _codeError = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Copied.')));
    }
  }

  Future<void> _whatsApp(String text) async {
    final uri = Uri.https('wa.me', '/', {'text': text});
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('WhatsApp could not be opened. Copy the message instead.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rewards = _rewards;
    if (_hidden || rewards == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final invites = rewards.invites;
    final active = rewards.rewards.where((r) => r.active).toList();
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              children: [
                Icon(Icons.card_giftcard_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Free months and invites',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            Text(rewards.monthsLeft > 0
                ? 'You have ${rewards.monthsLeft} ${rewards.monthsLeft == 1 ? 'month' : 'months'} of rewards waiting. They come off your next SkulGen bill.'
                : 'Free months and discounts you earn come off your SkulGen bills.'),
            for (final reward in active)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.redeem_rounded),
                title: Text(reward.label),
                subtitle: Text('${reward.from} · ${reward.monthsLeft} of ${reward.months} ${reward.months == 1 ? 'month' : 'months'} left'),
              ),
            Text('Have a promo or invite code?', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _code,
                    enabled: !_busy,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(labelText: 'Code', errorText: _codeError),
                    onSubmitted: (_) => _use(),
                  ),
                ),
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: FilledButton(onPressed: _busy ? null : _use, child: Text(_busy ? 'Please wait…' : 'Use code')),
                ),
              ],
            ),
            if (invites.invitedBy != null) Text('You joined SkulGen with an invite from ${invites.invitedBy}.'),
            if (invites.active && invites.code.isNotEmpty) ...[
              const Divider(),
              Text('Invite another school', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
              Text([
                if (invites.welcomeReward.isNotEmpty) 'They get ${invites.welcomeReward}.',
                if (invites.referrerReward.isNotEmpty) 'You get ${invites.referrerReward} when they pay their first bill.',
              ].join(' ')),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SelectableText(
                    invites.code,
                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 2),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _copy(invites.shareText.isNotEmpty ? invites.shareText : invites.code),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Copy invite'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => _whatsApp(invites.shareText.isNotEmpty ? invites.shareText : invites.link),
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const Text('Share on WhatsApp'),
                  ),
                ],
              ),
              if (invites.invited.isNotEmpty) ...[
                Text('Schools you invited', style: theme.textTheme.labelLarge),
                for (final school in invites.invited)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(school.status == 'rewarded' ? Icons.check_circle_rounded : Icons.hourglass_top_rounded),
                    title: Text(school.school),
                    trailing: Text(school.statusLabel),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
