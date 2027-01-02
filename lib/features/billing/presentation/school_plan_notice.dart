import 'package:flutter/material.dart';

import '../data/billing_repository.dart';
import '../domain/school_plan.dart';
import '../domain/subscription_checkout_policy.dart';
import 'school_plan_card.dart' show dayLabel;

/// A short notice on the owner's home screen, shown only when the school's plan needs them:
/// the free start ends within a week, or it is over and only the basic features are open. Otherwise, and
/// whenever the plan cannot be loaded, it takes no space at all.
///
/// In the Android app it never mentions paying (Google Play rules); it only says what is
/// happening and opens the Subscriptions page.
class SchoolPlanNotice extends StatefulWidget {
  const SchoolPlanNotice({
    super.key,
    required this.repository,
    required this.schoolId,
    required this.onOpen,
  });

  final BillingRepository repository;
  final String schoolId;
  final VoidCallback onOpen;

  @override
  State<SchoolPlanNotice> createState() => _SchoolPlanNoticeState();
}

class _SchoolPlanNoticeState extends State<SchoolPlanNotice> {
  SchoolPlan? _plan;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final plan = await widget.repository.schoolPlan(widget.schoolId);
      if (mounted) setState(() => _plan = plan);
    } catch (_) {
      // The notice is a convenience; the Subscriptions page shows any problem.
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    if (plan == null || !plan.needsAttention) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final locked = plan.isUnpaid;
    final message = noticeText(plan, canPay: subscriptionCheckoutAllowed && plan.paymentsAvailable);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Card(
        elevation: 0,
        color: locked ? scheme.errorContainer : scheme.tertiaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 12,
            children: [
              Icon(
                locked ? Icons.lock_outline_rounded : Icons.hourglass_bottom_rounded,
                color: locked ? scheme.onErrorContainer : scheme.onTertiaryContainer,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Text(
                      message.title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: locked ? scheme.onErrorContainer : scheme.onTertiaryContainer,
                      ),
                    ),
                    Text(
                      message.body,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: locked ? scheme.onErrorContainer : scheme.onTertiaryContainer,
                      ),
                    ),
                    FilledButton.tonal(onPressed: widget.onOpen, child: const Text('Open Subscriptions')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The notice's words. [canPay] is false in the Android app, where the words never mention
/// paying, and while SkulGen cannot take payment online yet.
({String title, String body}) noticeText(SchoolPlan plan, {required bool canPay}) {
  if (plan.catalog.isNotEmpty) return _packageNotice(plan, canPay: canPay);
  if (plan.isUnpaid) {
    final names = listInSentence([for (final f in plan.features) if (f.locked) f.label]);
    return (
      title: 'Some features are locked',
      body: canPay
          ? 'Your free 30 days are over, so $names stay locked until the plan is paid. '
              'Your records and everything else keep working.'
          : 'Your free 30 days are over, so $names are locked. Your records and everything else keep working.',
    );
  }
  final lockable = listInSentence([for (final f in plan.features) f.label]);
  final free = plan.freeStart;
  final days = free?.daysLeft ?? 0;
  final when = days <= 0
      ? 'today'
      : days == 1
          ? 'tomorrow'
          : 'in $days days';
  final on = free == null ? '' : ' (${dayLabel(free.endsAt)})';
  return (
    title: 'Your free start ends $when$on',
    body: canPay
        ? 'Pay now so that $lockable stay open after it ends. Your records and everything else always keep working.'
        : 'When it ends, $lockable lock. Your records and everything else always keep working.',
  );
}

/// The words for a server with packages: after the free start a school keeps the features of the
/// package it pays for, and the features every school keeps.
({String title, String body}) _packageNotice(SchoolPlan plan, {required bool canPay}) {
  const kept = 'Your records, registers, scores and fees always keep working.';
  if (plan.isUnpaid) {
    return (
      title: 'Only the basic features are open',
      body: canPay
          ? 'Your free 30 days are over, so only the features every school keeps are open until a package is paid. $kept'
          : 'Your free 30 days are over, so only the features every school keeps are open. $kept',
    );
  }
  final free = plan.freeStart;
  final days = free?.daysLeft ?? 0;
  final when = days <= 0
      ? 'today'
      : days == 1
          ? 'tomorrow'
          : 'in $days days';
  final on = free == null ? '' : ' (${dayLabel(free.endsAt)})';
  return (
    title: 'Your free start ends $when$on',
    body: canPay
        ? 'Choose a package and pay now, so that the features your school uses stay open after it ends. $kept'
        : 'When it ends, your school keeps the features of its package and the ones every school keeps. $kept',
  );
}

/// Labels such as "Making report cards" joined to read inside a sentence: "making report
/// cards, publishing CBT exams and Wi-Fi clock-in for staff". Names like "Wi-Fi" keep their
/// capitals.
String listInSentence(List<String> labels) {
  final words = [
    for (final label in labels)
      label.length > 1 && !label.split(' ').first.contains(RegExp(r'[^A-Za-z]')) &&
              label[1] == label[1].toLowerCase()
          ? label[0].toLowerCase() + label.substring(1)
          : label,
  ];
  if (words.isEmpty) return 'some features';
  if (words.length == 1) return words.single;
  return '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';
}
