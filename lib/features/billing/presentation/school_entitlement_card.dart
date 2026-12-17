import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/billing_repository.dart';
import '../domain/school_entitlement_summary.dart';
import '../domain/subscription_checkout_policy.dart';

/// This specific school's own subscription and premium-entitlement status - never the
/// organization-wide [OrganizationSubscriptionCard]'s accessMode, which must not be read as
/// proof that this particular school has paid. Open to any proprietor/administrator who can
/// reach it; the payment action only ever appears when the server says this viewer has
/// billing authority for the school's organization.
class SchoolEntitlementCard extends StatefulWidget {
  const SchoolEntitlementCard({
    super.key,
    required this.schoolId,
    required this.repository,
  });

  final String schoolId;
  final BillingRepository repository;

  @override
  State<SchoolEntitlementCard> createState() => _SchoolEntitlementCardState();
}

class _SchoolEntitlementCardState extends State<SchoolEntitlementCard> {
  SchoolEntitlementSummary? _summary;
  String? _error;
  bool _loading = true;
  bool _payBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant SchoolEntitlementCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.schoolId != widget.schoolId) {
      // A switch away from the school an in-flight _pay()/_verify() call started for must
      // not leave this card stuck "busy" forever - that call's own completion is discarded
      // below (see _stale), so nothing else will ever clear this flag for the new school.
      _payBusy = false;
      _load();
    }
  }

  /// True once an async call's own result is no longer about the school on screen - either
  /// this State has been disposed, or [didUpdateWidget] has since swapped in a different
  /// [widget.schoolId] (the same State object is reused across that swap, so a resumed
  /// continuation from the old school would otherwise silently narrate or setState for the
  /// new one). Call this immediately after every `await` before touching state or showing
  /// a message.
  bool _stale(String startedForSchoolId) =>
      !mounted || widget.schoolId != startedForSchoolId;

  // Never cached: a viewer who paid moments ago, or whose school was just suspended, must
  // always see the server's current answer, not a stale in-memory one from before a payment.
  // The latest payment attempt - needed to recover a pending checkout after reopening this
  // screen - is read from this same response (summary.billing.latestPaymentAttempt), never
  // kept only in this widget's own memory, so losing that memory (a dropped app, a fresh
  // navigation) never loses the ability to recover it.
  Future<void> _load() async {
    final schoolId = widget.schoolId;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final summary = await widget.repository.schoolEntitlements(schoolId);
      if (_stale(schoolId)) return;
      setState(() => _summary = summary);
    } on ApiOfflineException {
      if (!_stale(schoolId)) {
        _setError("This school's subscription status is unavailable while SkulGen is offline.");
      }
    } on SessionExpiredException catch (error) {
      if (!_stale(schoolId)) _setError(error.message);
    } on ApiException catch (error) {
      if (!_stale(schoolId)) _setError(error.message);
    } finally {
      if (!_stale(schoolId)) setState(() => _loading = false);
    }
  }

  Future<void> _pay() async {
    final schoolId = widget.schoolId;
    final billing = _summary?.billing;
    if (billing == null || _payBusy || !subscriptionCheckoutAllowed) return;
    setState(() => _payBusy = true);
    try {
      final checkout = await widget.repository.initializeCheckout(
        organizationId: billing.organizationId,
        invoiceId: billing.invoiceId,
      );
      if (_stale(schoolId)) return;
      final rawUrl = checkout.payment.checkoutUrl;
      final uri = rawUrl == null ? null : Uri.tryParse(rawUrl);
      final opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
      if (_stale(schoolId)) return;
      if (!opened) {
        _message('The Paystack checkout could not be opened on this device.');
        return;
      }
      _message('Paystack checkout opened. Return here after payment and refresh the status.');
      // Picks up the attempt just created from the server's own record - the one source of
      // truth this card reads from now on, not a locally-remembered copy of it.
      await _load();
    } on ApiOfflineException {
      if (!_stale(schoolId)) _message('Could not reach SkulGen. Check your connection and try again.');
    } on SessionExpiredException catch (error) {
      if (!_stale(schoolId)) _message(error.message);
    } on ApiException catch (error) {
      if (!_stale(schoolId)) _message(error.message);
    } catch (_) {
      if (!_stale(schoolId)) _message('The payment checkout could not be opened.');
    } finally {
      if (!_stale(schoolId)) setState(() => _payBusy = false);
    }
  }

  /// Three separate confirmations, never collapsed into one "it worked" message (Stage 1.5,
  /// Task 1): (1) did the payment provider itself confirm the transaction, (2) has SkulGen
  /// settled the *correct* invoice as paid, (3) does this school's own entitlement API now
  /// actually report its premium capabilities as available. Verifying never creates a new
  /// charge - it only ever reads and conditionally settles the existing attempt - so it is
  /// always safe to call again.
  Future<void> _verify() async {
    final schoolId = widget.schoolId;
    final billing = _summary?.billing;
    final attempt = billing?.latestPaymentAttempt;
    if (billing == null || attempt == null || _payBusy) return;
    setState(() => _payBusy = true);
    try {
      final result = await widget.repository.verifyPayment(
        organizationId: billing.organizationId,
        reference: attempt.reference,
      );
      if (_stale(schoolId)) return;

      // (1) The payment provider's own confirmation.
      if (!result.payment.succeeded) {
        _message(
          result.payment.status == 'failed' || result.payment.status == 'cancelled'
              ? 'This payment was not completed. Start a new payment to try again.'
              : 'Payment has not been confirmed yet. If you completed checkout, check again '
                  'shortly.',
        );
        return;
      }

      // (2) SkulGen's own settlement of the correct invoice - never assume the first invoice
      // mentioned anywhere is the one this card is about.
      if (result.invoice.id != billing.invoiceId || !result.invoice.paid) {
        _message(
          'The payment provider confirmed the transaction, but this invoice has not '
          'settled yet. Check again in a moment.',
        );
        await _load();
        return;
      }

      // (3) The school's own entitlement API, reloaded fresh - never assumed from the
      // payment response alone, which knows nothing about plan entitlements.
      await _load();
      if (_stale(schoolId)) return;
      widget.repository.notifyEntitlementsChanged();
      final summary = _summary;
      if (summary == null || !summary.isPaid) {
        _message('Payment confirmed, but this school is not yet marked as paid. Check again '
            'shortly.');
        return;
      }
      // (4) Whether each premium capability is actually included in this organization's
      // plan - a payment that settled correctly must never be narrated as having unlocked
      // a capability the plan itself does not grant (Stage 2, Task 2).
      final stillLocked = summary.entitlements.values.where((capability) => !capability.available);
      if (stillLocked.isEmpty) {
        _message('Payment confirmed. Premium capabilities are now available.');
        return;
      }
      final pendingReflection = stillLocked.any((capability) => capability.planEnabled);
      _message(
        pendingReflection
            ? 'Payment confirmed for this school, but some premium capabilities have not '
                'been reflected yet. Check again shortly.'
            : "Payment confirmed for this school. The organization's plan does not include "
                'some premium capabilities - see below for why.',
      );
    } on ApiOfflineException {
      if (!_stale(schoolId)) _message('Could not reach SkulGen. Check your connection and try again.');
    } on SessionExpiredException catch (error) {
      if (!_stale(schoolId)) _message(error.message);
    } on ApiException catch (error) {
      if (!_stale(schoolId)) _message(error.message);
    } finally {
      if (!_stale(schoolId)) setState(() => _payBusy = false);
    }
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summary;

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.school_rounded, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "This school's subscription",
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (summary != null && summary.subscriptionApplies)
                  Chip(label: Text(summary.paymentStatusLabel)),
              ],
            ),
            if (_loading) ...[
              const SizedBox(height: 14),
              const LinearProgressIndicator(),
            ] else if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry'),
                ),
              ),
            ] else if (summary != null) ...[
              const SizedBox(height: 14),
              _SchoolEntitlementDetails(
                summary: summary,
                payBusy: _payBusy,
                onPay: _pay,
                onVerify: _verify,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SchoolEntitlementDetails extends StatelessWidget {
  const _SchoolEntitlementDetails({
    required this.summary,
    required this.payBusy,
    required this.onPay,
    required this.onVerify,
  });

  final SchoolEntitlementSummary summary;
  final bool payBusy;
  final VoidCallback onPay;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (!summary.subscriptionApplies) {
      return Text(
        'This school is not attached to a SkulGen SaaS account. Subscription billing does '
        'not apply, and every premium capability stays available.',
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      );
    }

    final term = summary.academicTerm;
    final enrollment = summary.enrollment;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 24,
          runSpacing: 16,
          children: [
            _Metric(label: 'Current term', value: term == null ? 'Not configured' : term.name),
            _Metric(
              label: 'Fixed bracket',
              value: enrollment == null
                  ? 'No roster census yet'
                  : enrollment.isPriceKnown
                      ? enrollment.pricingLabel
                      : (enrollment.undefinedReason ?? 'Not yet determined'),
            ),
            if (enrollment?.billableStudentCount != null)
              _Metric(label: 'Billable students', value: '${enrollment!.billableStudentCount}'),
            if (summary.census != null && (summary.census!.isFrozen || summary.census!.needsReview))
              _Metric(
                label: 'Census',
                value: summary.census!.isFrozen
                    ? 'Frozen${summary.census!.isEarly ? ' (early)' : ''} at '
                        '${summary.census!.billableStudentCount ?? enrollment?.billableStudentCount ?? '-'}'
                    : 'Needs review',
              ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _PremiumCapabilityChip(
              label: 'Publish CBT exams',
              capability: summary.capability('cbt_exam_publish'),
              enforced: summary.premiumEnforcementEnabled,
            ),
            _PremiumCapabilityChip(
              label: 'Generate report cards',
              capability: summary.capability('report_card_generation'),
              enforced: summary.premiumEnforcementEnabled,
            ),
          ],
        ),
        if (summary.canManageBilling) ...[
          const SizedBox(height: 16),
          _BillingSection(
            billing: summary.billing,
            payBusy: payBusy,
            onPay: onPay,
            onVerify: onVerify,
          ),
        ],
      ],
    );
  }
}

class _BillingSection extends StatelessWidget {
  const _BillingSection({
    required this.billing,
    required this.payBusy,
    required this.onPay,
    required this.onVerify,
  });

  final SchoolBillingDetail? billing;
  final bool payBusy;
  final VoidCallback onPay;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = billing;
    if (detail == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          "No invoice has been issued for this school's current period yet.",
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    final dueLabel = detail.dueAt == null ? null : _dateLabel(detail.dueAt!);
    final attempt = detail.latestPaymentAttempt;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                detail.invoiceNumber,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 3),
              Text(
                '${_money(detail.currency, detail.amountDueMinor)}'
                '${dueLabel == null ? '' : ' · due $dueLabel'}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (attempt != null && attempt.pending) ...[
                const SizedBox(height: 2),
                Text(
                  'A payment started earlier is awaiting confirmation.',
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ],
          ),
          if (detail.paid)
            const Chip(avatar: Icon(Icons.check_circle_rounded, size: 18), label: Text('Paid'))
          else if (attempt != null && attempt.succeeded)
            // The provider confirmed this attempt, but the invoice has not settled as paid
            // yet (e.g. a webhook still in flight) - never offer a fresh payment here, only
            // let the person check again on the existing one.
            OutlinedButton.icon(
              onPressed: payBusy ? null : onVerify,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Check payment status'),
            )
          else if (detail.payable)
            Wrap(
              spacing: 8,
              children: [
                if (attempt != null && attempt.pending)
                  OutlinedButton.icon(
                    onPressed: payBusy ? null : onVerify,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Refresh payment'),
                  ),
                if (subscriptionCheckoutAllowed)
                  FilledButton.icon(
                    onPressed: payBusy ? null : onPay,
                    icon: payBusy
                        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.open_in_browser_rounded),
                    label: Text(
                      attempt != null && attempt.pending ? 'Start a new payment' : 'Pay with Paystack',
                    ),
                  )
                else
                  Text(
                    subscriptionCheckoutUnavailableMessage,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// A capability's commercial status, worded so a *future* restriction (payment will be
/// required once SkulGen starts requiring it) never looks like a *current* lock on something
/// that is, in fact, fully usable today (Phase D Stage 1.5, Task 4) - and never mentions a
/// rollout flag or other implementation detail to the proprietor reading this page.
class _PremiumCapabilityChip extends StatelessWidget {
  const _PremiumCapabilityChip({
    required this.label,
    required this.capability,
    required this.enforced,
  });

  final String label;
  final SchoolEntitlementCapability capability;
  final bool enforced;

  @override
  Widget build(BuildContext context) {
    if (capability.available) {
      return Chip(
        avatar: const Icon(Icons.check_circle_rounded, size: 18),
        label: Text(label),
      );
    }
    if (!enforced) {
      // Not restricted today - this is a heads-up about the commercial term, not a lock.
      return Tooltip(
        message: 'Payment will be required for this once SkulGen starts requiring it here.',
        child: Chip(
          avatar: const Icon(Icons.info_outline_rounded, size: 18),
          label: Text('$label · payment will apply'),
        ),
      );
    }
    final chip = Chip(
      avatar: const Icon(Icons.lock_outline_rounded, size: 18),
      label: Text('$label · requires payment'),
    );
    if (capability.reason.isEmpty) return chip;
    return Tooltip(message: capability.reason, child: chip);
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 150, maxWidth: 260),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 3),
          Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

String _dateLabel(DateTime value) {
  final local = value.toLocal();
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${local.day} ${months[local.month - 1]} ${local.year}';
}

String _money(String currency, int minor) {
  final safeMinor = minor < 0 ? 0 : minor;
  final major = safeMinor ~/ 100;
  final cents = safeMinor.remainder(100);
  final digits = major.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  final symbol = currency == 'NGN' ? '₦' : '$currency ';
  return cents == 0 ? '$symbol$buffer' : '$symbol$buffer.${cents.toString().padLeft(2, '0')}';
}
