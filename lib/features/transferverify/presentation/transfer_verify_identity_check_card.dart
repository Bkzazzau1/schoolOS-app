import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../data/transfer_verify_network_api.dart';
import '../domain/network_models.dart';
import 'transfer_verify_admission_check.dart';

/// The admission draft's own TransferVerify step (§41 of the brief: embedded
/// here, never a standalone search page). Phone-only for now - clearly
/// labeled as a weaker, candidate-only signal until biometric matching ships
/// in a later phase; it never confirms identity by itself.
///
/// The registration form runs the same [check] by itself when the
/// registration is completed, so this card is where the answer is read and
/// acted on, not a step someone has to remember.
class TransferVerifyIdentityCheckCard extends StatefulWidget {
  const TransferVerifyIdentityCheckCard({
    super.key,
    required this.membership,
    required this.api,
    required this.guardianPhoneController,
    this.check,
  });

  final SchoolMembership membership;

  /// Null on demo data, or whenever there is no connected school server.
  final TransferVerifyNetworkApi? api;
  final TextEditingController guardianPhoneController;

  /// The form's own check, when the form also needs its answer.
  final TransferVerifyAdmissionCheck? check;

  @override
  State<TransferVerifyIdentityCheckCard> createState() => _TransferVerifyIdentityCheckCardState();
}

class _TransferVerifyIdentityCheckCardState extends State<TransferVerifyIdentityCheckCard> {
  TransferVerifyAdmissionCheck? _own;

  TransferVerifyAdmissionCheck get _check => widget.check ?? (_own ??= TransferVerifyAdmissionCheck());

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final api = widget.api;
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('TransferVerify identity check', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 4),
            const Text(
              'Runs by itself when you complete the registration. Checks whether a school in your association '
              'network has an unresolved case against this guardian phone. Phone alone is only ever a candidate '
              'signal, never confirmation on its own.',
            ),
            const SizedBox(height: 6),
            Text(
              'Fingerprint matching is not yet available - it needs a hardware sensor SDK this device does not have.',
              style: theme.textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic, color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 14),
            if (api == null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(10)),
                child: const Text('This check requires a connected school server. This device is running in demo mode.'),
              )
            else
              ListenableBuilder(
                listenable: Listenable.merge([_check, widget.guardianPhoneController]),
                builder: (context, _) {
                  final check = _check;
                  final results = check.results;
                  final stale = results != null && !check.isCurrentFor(widget.guardianPhoneController.text);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OutlinedButton.icon(
                        onPressed: check.checking
                            ? null
                            : () => check.run(api, widget.membership, widget.guardianPhoneController.text),
                        icon: check.checking
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.search, size: 18),
                        label: const Text('Check TransferVerify'),
                      ),
                      if (check.error != null) ...[
                        const SizedBox(height: 10),
                        Text(check.error!, style: TextStyle(color: theme.colorScheme.error)),
                      ],
                      if (stale) ...[
                        const SizedBox(height: 10),
                        const Text('The guardian phone has changed since this check. It will be checked again.'),
                      ] else if (results != null) ...[
                        const SizedBox(height: 14),
                        if (!check.inNetwork)
                          const Text(
                            'Your school has not joined an association network yet, so there was nothing to check '
                            'against. The owner can join one under TransferVerify.',
                          )
                        else if (results.isEmpty)
                          const Text('No matches found for this phone number.')
                        else
                          for (final candidate in results) ...[
                            _CandidateTile(
                              candidate: candidate,
                              requested: check.requested.contains(candidate.transferAlertId),
                              onAsk: () => check.ask(api, widget.membership, candidate),
                            ),
                            const SizedBox(height: 10),
                          ],
                      ],
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _CandidateTile extends StatelessWidget {
  const _CandidateTile({required this.candidate, required this.requested, required this.onAsk});

  final TransferVerifyCandidateMatch candidate;
  final bool requested;
  final VoidCallback onAsk;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(candidate.sourceSchoolName, style: const TextStyle(fontWeight: FontWeight.w800))),
              const Chip(label: Text('Candidate match · phone only'), visualDensity: VisualDensity.compact),
            ],
          ),
          const SizedBox(height: 6),
          Text('Status: ${candidate.status.replaceAll('_', ' ')}'),
          if (candidate.reason.trim().isNotEmpty) Text('Reason: ${candidate.reason.replaceAll('_', ' ')}'),
          const SizedBox(height: 10),
          requested
              ? const Text('Verification request sent - waiting for the source school to respond.')
              : OutlinedButton(onPressed: onAsk, child: Text('Ask ${candidate.sourceSchoolName} to verify')),
        ],
      ),
    );
  }
}
