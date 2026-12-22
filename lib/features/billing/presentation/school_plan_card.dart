import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/billing_repository.dart';
import '../domain/school_plan.dart';
import '../domain/subscription_checkout_policy.dart';

/// The school's own SkulGen plan: the free start, what is paid, its price for its number of
/// students (per term, or per year with 10% off), paying, what locks once the free start is
/// over, what always stays open, and its bills.
///
/// Where this build may not take payment for SkulGen itself (the Android app, see
/// [subscriptionCheckoutAllowed]) it shows no prices and no way to pay - only the plan's state,
/// what locks, and the bills.
class SchoolPlanCard extends StatefulWidget {
  const SchoolPlanCard({super.key, required this.schoolId, required this.repository, this.openLink});

  final String schoolId;
  final BillingRepository repository;

  /// Opens Paystack's checkout page; tests stand in for the browser. Defaults to the real one.
  final Future<bool> Function(Uri url)? openLink;

  @override
  State<SchoolPlanCard> createState() => _SchoolPlanCardState();
}

class _SchoolPlanCardState extends State<SchoolPlanCard> with WidgetsBindingObserver {
  SchoolPlan? _plan;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  String _cadence = 'term';
  bool _openedCheckout = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void didUpdateWidget(covariant SchoolPlanCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.schoolId != widget.schoolId) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from Paystack: see whether it was paid, without the owner having to ask.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final reference = _plan?.pending?.reference;
    if (state == AppLifecycleState.resumed && _openedCheckout && reference != null && !_busy) {
      _check(reference, quiet: true);
    }
  }

  Future<void> _load() async {
    final schoolId = widget.schoolId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final plan = await widget.repository.schoolPlan(schoolId);
      if (!mounted || widget.schoolId != schoolId) return;
      setState(() {
        _plan = plan;
        final pending = plan.pending?.bill.cadence;
        if (pending == 'term' || pending == 'year') _cadence = pending!;
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _error = 'Your plan cannot be shown while SkulGen is offline.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pay() async {
    if (_busy || !subscriptionCheckoutAllowed) return;
    setState(() => _busy = true);
    try {
      final result = await widget.repository.payForPlan(widget.schoolId, _cadence);
      if (!mounted) return;
      if (result.paid) {
        _say('Paid with your free months. Thank you!');
        await _load();
        return;
      }
      final url = result.payment?.checkoutUrl;
      final opened = url != null && await _open(url);
      if (!mounted) return;
      _openedCheckout = opened;
      _say(opened
          ? 'Paystack is open. When you have paid, come back here.'
          : 'The payment page could not be opened on this device.');
      await _load();
    } on ApiOfflineException {
      _say('Could not reach SkulGen. Check your connection and try again.');
    } on ApiException catch (error) {
      _say(error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    try {
      return await (widget.openLink ?? _launch)(uri);
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _launch(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

  Future<void> _continue(String url) async {
    final opened = await _open(url);
    _openedCheckout = opened;
    if (!opened) _say('The payment page could not be opened on this device.');
  }

  Future<void> _check(String reference, {bool quiet = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.repository.checkPlanPayment(widget.schoolId, reference);
      if (!mounted) return;
      if (result.paid) {
        _openedCheckout = false;
        _say('Payment received. Thank you!');
        await _load();
      } else if (!quiet) {
        _say(result.payment?.status == 'failed' || result.payment?.status == 'cancelled'
            ? 'That payment did not go through. You can try again.'
            : 'Paystack has not confirmed it yet. If you have paid, check again in a minute.');
      }
    } on ApiOfflineException {
      if (!quiet) _say('Could not reach SkulGen. Check your connection and try again.');
    } on ApiException catch (error) {
      if (!quiet) _say(error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plan = _plan;
    return Card(
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            Row(
              children: [
                Icon(Icons.workspace_premium_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Your SkulGen plan',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                if (plan != null) Chip(label: Text(_stateLabel(plan))),
              ],
            ),
            if (_loading && plan == null)
              const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
            else if (_error != null && plan == null) ...[
              Text(_error!),
              Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _load, child: const Text('Retry'))),
            ] else if (plan != null) ...[
              Text(_statusLine(plan), style: theme.textTheme.bodyLarge),
              if (plan.canPay && plan.onAccount && !plan.isComplimentary)
                if (subscriptionCheckoutAllowed) _priceAndPay(context, plan) else const Text('Payment is not available in the Android app.'),
              _FeatureList(plan: plan),
              if (plan.bills.isNotEmpty) _Bills(bills: plan.bills),
            ],
          ],
        ),
      ),
    );
  }

  Widget _priceAndPay(BuildContext context, SchoolPlan plan) {
    final theme = Theme.of(context);
    final pending = plan.pending;
    final chosen = plan.option(_cadence);
    final who = plan.students == 0
        ? 'No students added yet, so the smallest price applies.'
        : 'For ${plan.students} ${plan.students == 1 ? 'student' : 'students'}'
            '${plan.bracketMin != null ? ' (the ${_range(plan.bracketMin!, plan.bracketMax)} students price)' : ''}.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text('Your price', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        if (plan.quote)
          const Text('Your school is larger than our standard prices cover. Write to hello@skulgen.com and we will send you a quote.')
        else ...[
          Text(who),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final option in plan.options)
                _OptionTile(
                  option: option,
                  selected: option.cadence == _cadence,
                  onTap: _busy ? null : () => setState(() => _cadence = option.cadence),
                ),
            ],
          ),
          if (chosen != null && chosen.rewardsMinor > 0)
            Text('Your free months and discounts take ${naira(chosen.rewardsMinor)} off: you pay ${naira(chosen.dueMinor)}.'),
          if (chosen != null && plan.isPaid && chosen.coversFrom != null)
            Text('Paying again adds time from ${dayLabel(chosen.coversFrom!)}.'),
          if (pending != null && pending.checkoutUrl != null && pending.reference != null)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('A payment of ${naira(pending.bill.amountMinor)} was started.'),
                OutlinedButton(onPressed: _busy ? null : () => _continue(pending.checkoutUrl!), child: const Text('Continue payment')),
                FilledButton.tonal(
                  onPressed: _busy ? null : () => _check(pending.reference!),
                  child: const Text("I've paid: check"),
                ),
              ],
            )
          else if (!plan.paymentsAvailable)
            Text(
              'Paying online is not switched on yet. We will tell you as soon as it is.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            )
          else if (chosen != null)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _busy ? null : _pay,
                icon: const Icon(Icons.lock_open_rounded, size: 18),
                label: Text(_busy
                    ? 'Please wait…'
                    : chosen.dueMinor == 0
                        ? 'Use my free months'
                        : 'Pay ${naira(chosen.dueMinor)} now'),
              ),
            ),
          _PriceTable(plan: plan),
        ],
        if (plan.terminalNote.isNotEmpty)
          Text(plan.terminalNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }

  static String _stateLabel(SchoolPlan plan) => switch (plan.state) {
        'free_start' => 'Free start',
        'paid' => 'Paid',
        'unpaid' => 'Not paid',
        'complimentary' => 'Free',
        _ => 'No plan',
      };

  static String _statusLine(SchoolPlan plan) {
    final free = plan.freeStart;
    return switch (plan.state) {
      'free_start' => free == null
          ? 'You are in your free start. Everything is open.'
          : 'Free start: ${free.daysLeft} ${free.daysLeft == 1 ? 'day' : 'days'} left (until ${dayLabel(free.endsAt)}). Everything is open${subscriptionCheckoutAllowed ? ', and you can pay at any time' : ''}.',
      'paid' => plan.paidUntil == null ? 'Your plan is paid.' : 'Your plan is paid until ${dayLabel(plan.paidUntil!)}.',
      'unpaid' => plan.anyLocked
          ? 'Your free 30 days are over. The features marked below are locked until the plan is paid.'
          : 'Your free 30 days are over and the plan is not paid yet.',
      'complimentary' => 'SkulGen does not charge this school. Everything is open.',
      _ => 'This school is not on a SkulGen account yet.',
    };
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({required this.option, required this.selected, required this.onTap});

  final PlanOption option;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 230,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 1),
            color: selected ? scheme.primaryContainer.withValues(alpha: 0.35) : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                children: [
                  Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, size: 18, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text(option.label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
                ],
              ),
              Text(naira(option.priceMinor), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
              Text('Covers ${option.months} months', style: theme.textTheme.bodySmall),
              if (option.savedMinor > 0)
                Text('You save ${naira(option.savedMinor)}', style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }
}

class _FeatureList extends StatelessWidget {
  const _FeatureList({required this.plan});

  final SchoolPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget row(IconData icon, Color color, String text, {String? note}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(child: Text(text)),
              if (note != null) Text(note, style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700)),
            ],
          ),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          plan.isComplimentary ? 'Included' : 'Needs a paid plan after the free start',
          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        for (final feature in plan.features)
          feature.locked
              ? row(Icons.lock_rounded, scheme.error, feature.label, note: 'Locked')
              : row(Icons.check_circle_outline_rounded, scheme.primary, feature.label),
        const SizedBox(height: 12),
        Text('Always included, paid or not', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        for (final item in plan.alwaysIncluded) row(Icons.check_rounded, scheme.onSurfaceVariant, item),
      ],
    );
  }
}

class _PriceTable extends StatelessWidget {
  const _PriceTable({required this.plan});

  final SchoolPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('All prices'),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: [
          for (final step in plan.prices)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(child: Text('${_range(step.minStudents, step.maxStudents)} students')),
                  Expanded(child: Text('${naira(step.termMinor)} a term')),
                  Expanded(child: Text('${naira(step.yearMinor)} a year')),
                ],
              ),
            ),
          if (plan.prices.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'More than ${plan.prices.last.maxStudents ?? plan.prices.last.minStudents} students: we send a quote.',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _Bills extends StatelessWidget {
  const _Bills({required this.bills});

  final List<PlanBill> bills;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Bills', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        for (final bill in bills)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text('${naira(bill.amountMinor)} · ${bill.cadence == 'year' ? 'one year' : bill.cadence == 'term' ? 'one term' : 'bill'}'),
            subtitle: Text([
              bill.number,
              if (bill.periodStart != null && bill.periodEnd != null)
                '${dayLabel(bill.periodStart!)} to ${dayLabel(bill.periodEnd!)}',
            ].join(' · ')),
            trailing: Text(
              bill.paid ? 'Paid' : 'Not paid',
              style: theme.textTheme.labelLarge?.copyWith(
                color: bill.paid ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}

String _range(int min, int? max) => max == null ? '$min+' : '$min–$max';

/// Kobo as naira, for example 4000000 → ₦40,000.
String naira(int kobo) {
  final raw = (kobo ~/ 100).toString();
  final buffer = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    if (i > 0 && (raw.length - i) % 3 == 0) buffer.write(',');
    buffer.write(raw[i]);
  }
  return '₦$buffer';
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// For example 21 Jan 2027.
String dayLabel(DateTime day) => '${day.day} ${_months[day.month - 1]} ${day.year}';
