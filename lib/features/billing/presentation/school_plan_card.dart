import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/billing_repository.dart';
import '../domain/school_plan.dart';
import '../domain/subscription_checkout_policy.dart';
import 'school_feature_list.dart';

/// The school's own SkulGen plan: the free start, what is paid, the packages with their price
/// for the school's number of students (per term, or per year with 10% off, or moving up now),
/// paying, every SkulGen feature with the school's own ticked, and its bills.
///
/// Where this build may not take payment for SkulGen itself (the Android app, see
/// [subscriptionCheckoutAllowed]) it shows no prices and no way to pay - only the plan's state,
/// the features with the school's own ticked, and the bills.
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
  String? _packageCode;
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
        _adopt(plan);
      });
    } on ApiOfflineException {
      if (mounted) setState(() => _error = 'Your plan cannot be shown while SkulGen is offline.');
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Which package and way of paying to show: a payment already started, else the one chosen
  /// before (when it is still offered), else the school's own package, else the first with a price.
  void _adopt(SchoolPlan plan) {
    final started = plan.pending?.bill;
    if (started != null && plan.package(started.packageCode) != null) {
      _packageCode = started.packageCode;
      _cadence = started.cadence;
      return;
    }
    if (_packageCode != null && plan.package(_packageCode!) != null) return;
    final pick = plan.currentPackage ?? plan.packages.where((p) => p.priced).firstOrNull ?? plan.packages.firstOrNull;
    _packageCode = pick?.code;
    _cadence = pick?.options.firstOrNull?.cadence ?? 'term';
  }

  void _say(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pay() async {
    final plan = _plan;
    final package = plan == null ? null : _chosenPackage(plan);
    final option = package == null ? null : _chosenOption(package);
    if (_busy || !subscriptionCheckoutAllowed || package == null || option == null) return;
    setState(() => _busy = true);
    try {
      final result = await widget.repository.payForPlan(widget.schoolId, option.cadence, package: package.code);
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
              if (plan.canPay && plan.onAccount && !plan.isComplimentary && !plan.enterprise)
                if (subscriptionCheckoutAllowed) _choose(context, plan) else const Text('Payment is not available in the Android app.'),
              SchoolFeatureList(plan: plan),
              if (plan.bills.isNotEmpty) _Bills(bills: plan.bills),
              if (plan.terminalNote.isNotEmpty)
                Text(plan.terminalNote, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }

  PlanPackage? _chosenPackage(SchoolPlan plan) => _packageCode == null ? null : plan.package(_packageCode!);

  PlanOption? _chosenOption(PlanPackage package) => package.option(_cadence) ?? package.options.firstOrNull;

  /// The packages with their prices for this school, then the ways to pay for the one chosen.
  Widget _choose(BuildContext context, SchoolPlan plan) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    if (plan.quote || plan.packages.isEmpty) {
      return const Text('Write to hello@skulgen.com and we will send your school a price.');
    }
    final chosen = _chosenPackage(plan);
    final option = chosen == null ? null : _chosenOption(chosen);
    final current = plan.currentPackage;
    final pending = plan.pending;
    final minimum = plan.packages.map((p) => p.minStudents).whereType<int>().fold<int?>(null, (a, b) => a == null || b < a ? b : a);
    final who = plan.students == 0
        ? 'No students added yet.'
        : 'Your school has ${plan.students} ${plan.students == 1 ? 'student' : 'students'}.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text('Packages', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        Text('$who Each package is priced per student for a term${minimum == null ? '' : ', for at least $minimum students'}. '
            'A year is three terms with 10% off.'),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final package in plan.packages)
              _PackageTile(
                package: package,
                students: plan.students,
                selected: package.code == chosen?.code,
                onTap: _busy
                    ? null
                    : () => setState(() {
                          _packageCode = package.code;
                          _cadence = package.options.firstOrNull?.cadence ?? 'term';
                        }),
              ),
          ],
        ),
        if (chosen != null && !chosen.priced)
          Text('The price of ${chosen.name} is not final yet, so paying is not open. SkulGen will tell you as soon as it is.', style: muted)
        else if (chosen != null) ...[
          Text('Pay for ${chosen.name}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final o in chosen.options)
                _OptionTile(
                  option: o,
                  selected: o.cadence == option?.cadence,
                  onTap: _busy ? null : () => setState(() => _cadence = o.cadence),
                ),
            ],
          ),
          if (option != null && option.cadence == 'upgrade' && current != null)
            Text('${chosen.name} starts now. You pay only the difference for the time your ${current.name} package has left.')
          else if (option != null && current != null && chosen.position < current.position && option.coversFrom != null)
            Text('${chosen.name} starts when your ${current.name} time ends, on ${dayLabel(option.coversFrom!)}.')
          else if (option != null && plan.isPaid && option.coversFrom != null)
            Text('Paying again adds time from ${dayLabel(option.coversFrom!)}.'),
          if (option != null && option.rewardsMinor > 0)
            Text('Your free months and discounts take ${naira(option.rewardsMinor)} off: you pay ${naira(option.dueMinor)}.'),
          if (pending != null && pending.checkoutUrl != null && pending.reference != null)
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('A payment of ${naira(pending.bill.amountMinor)}'
                    '${pending.bill.packageName.isEmpty ? '' : ' for ${pending.bill.packageName}'} was started.'),
                OutlinedButton(onPressed: _busy ? null : () => _continue(pending.checkoutUrl!), child: const Text('Continue payment')),
                FilledButton.tonal(
                  onPressed: _busy ? null : () => _check(pending.reference!),
                  child: const Text("I've paid: check"),
                ),
              ],
            )
          else if (!plan.paymentsAvailable)
            Text('Paying online is not switched on yet. We will tell you as soon as it is.', style: muted)
          else if (option != null)
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.icon(
                onPressed: _busy ? null : _pay,
                icon: const Icon(Icons.lock_open_rounded, size: 18),
                label: Text(_busy
                    ? 'Please wait…'
                    : option.dueMinor == 0
                        ? 'Use my free months'
                        : 'Pay ${naira(option.dueMinor)} now'),
              ),
            ),
        ],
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
    final package = plan.inForce.packageName;
    if (plan.enterprise && plan.onAccount) {
      return 'Your school has its own agreement with SkulGen, which includes every feature.';
    }
    return switch (plan.state) {
      'free_start' => free == null
          ? 'You are in your free start. Every feature is open.'
          : 'Free start: ${free.daysLeft} ${free.daysLeft == 1 ? 'day' : 'days'} left (until ${dayLabel(free.endsAt)}). '
              'Every feature is open${subscriptionCheckoutAllowed ? ', and you can choose a package at any time' : ''}.',
      'paid' => [
          package.isEmpty ? 'Your plan is paid' : 'Your school has the $package package',
          if (plan.paidUntil != null) package.isEmpty ? ' until ${dayLabel(plan.paidUntil!)}' : ', paid until ${dayLabel(plan.paidUntil!)}',
          '.',
        ].join(),
      'unpaid' => plan.basicsOnly
          ? (subscriptionCheckoutAllowed
              ? 'Your free 30 days are over. Until a package is paid, only the features every school keeps are open.'
              : 'Your free 30 days are over, so only the features every school keeps are open.')
          : 'Your free 30 days are over and no package is paid yet.',
      'complimentary' => 'SkulGen does not charge this school. Every feature is open.',
      _ => 'This school is not on a SkulGen account yet.',
    };
  }
}

/// A package with its price for this school, or word that the price is not final yet.
class _PackageTile extends StatelessWidget {
  const _PackageTile({required this.package, required this.students, required this.selected, required this.onTap});

  final PlanPackage package;
  final int students;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final term = package.option('term');
    final charged = package.chargedStudents;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 260,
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
                  Expanded(child: Text(package.name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
                  if (package.current)
                    Text('Your package', style: theme.textTheme.labelMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800)),
                ],
              ),
              if (package.summary.isNotEmpty) Text(package.summary, style: theme.textTheme.bodySmall),
              if (package.priced) ...[
                Text('${naira(package.perStudentMinor!)} per student a term',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w900)),
                if (term != null)
                  Text(
                    '${naira(term.fullMinor)} a term for $charged students'
                    '${charged > students ? ' (the smallest we charge for)' : ''}',
                    style: theme.textTheme.bodySmall,
                  ),
              ] else
                Text('Price not final yet', style: theme.textTheme.titleSmall?.copyWith(color: scheme.onSurfaceVariant, fontWeight: FontWeight.w700)),
              Text('${package.features.length} ${package.features.length == 1 ? 'feature' : 'features'} on top of the basics', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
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
                  Expanded(child: Text(option.label, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800))),
                ],
              ),
              Text(naira(option.priceMinor), style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
              Text(
                option.cadence == 'upgrade' && option.coversUntil != null
                    ? 'Until ${dayLabel(option.coversUntil!)}'
                    : 'Covers ${option.months} months',
                style: theme.textTheme.bodySmall,
              ),
              if (option.savedMinor > 0)
                Text('You save ${naira(option.savedMinor)}', style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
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
            title: Text([
              naira(bill.amountMinor),
              if (bill.packageName.isNotEmpty) bill.packageName,
              switch (bill.cadence) { 'year' => 'one year', 'term' => 'one term', 'upgrade' => 'moving up', _ => 'bill' },
            ].join(' · ')),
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
