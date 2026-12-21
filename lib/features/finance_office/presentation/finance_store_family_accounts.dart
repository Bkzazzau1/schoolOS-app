import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../bankconnect/domain/bank_labels.dart' show formatMoneyMinor;
import '../../bankconnect/presentation/bank_widgets.dart' show describeBankError;
import '../../familyfees/data/family_fees_api.dart';
import '../../familyfees/domain/family_fees_models.dart';
import '../data/finance_billing.dart' show paymentMethods;

/// What families owe the school store for things they took on account, for the Finance Office: each family's store
/// account number (or why it could not be made yet), the sales still owed, payments taken at the counter, and refunds of
/// store credit. It all lives on the school's server - money paid into a family's store account only ever pays for store
/// items, never school fees - so this section needs that server and says so without it.
class FinanceStoreFamilyAccounts extends StatefulWidget {
  const FinanceStoreFamilyAccounts({super.key, required this.membership, this.refreshToken = 0});

  final SchoolMembership membership;

  /// Changes whenever the page records a sale, so a new sale on account shows here straight away.
  final int refreshToken;

  @override
  State<FinanceStoreFamilyAccounts> createState() => _FinanceStoreFamilyAccountsState();
}

class _FinanceStoreFamilyAccountsState extends State<FinanceStoreFamilyAccounts> {
  FamilyFeesApi? _api;
  Future<StoreFamiliesPage>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = FamilyFeesScope.maybeOf(context);
    if (api != _api || (_future == null && api != null)) {
      _api = api;
      _future = api?.storeFamilies(widget.membership);
    }
  }

  @override
  void didUpdateWidget(FinanceStoreFamilyAccounts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _reload();
  }

  void _reload() {
    final next = _api?.storeFamilies(widget.membership);
    setState(() {
      _future = next;
    });
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await action();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeBankError(error))));
    }
    if (mounted) _reload();
  }

  Future<void> _pay(StoreFamilyRow row, StoreChargeLine line) async {
    final api = _api;
    if (api == null) return;
    final entry = await showDialog<StoreMoneyEntry>(
      context: context,
      builder: (_) => StoreMoneyDialog(
        title: 'Payment for ${line.receiptNumber}',
        hint: '${line.description} · ${formatMoneyMinor(line.outstandingMinor)} owed',
        initialNaira: line.outstandingMinor ~/ 100,
        action: 'Record payment',
      ),
    );
    if (entry == null) return;
    await _run(
      () => api.storeCounterPayment(widget.membership, line.id, amountNaira: entry.naira, method: entry.method, reference: entry.reference),
      'Payment recorded for ${line.receiptNumber}.',
    );
  }

  Future<void> _refund(StoreFamilyRow row) async {
    final api = _api;
    if (api == null) return;
    final entry = await showDialog<StoreMoneyEntry>(
      context: context,
      builder: (_) => StoreMoneyDialog(
        title: 'Refund store credit',
        hint: '${row.name} has ${formatMoneyMinor(row.store.creditMinor)} of store credit.',
        initialNaira: row.store.creditMinor ~/ 100,
        action: 'Refund',
        needsReason: true,
      ),
    );
    if (entry == null) return;
    await _run(
      () => api.storeRefund(widget.membership, row.familyId, amountNaira: entry.naira, method: entry.method, reference: entry.reference, reason: entry.reason),
      'Store credit refunded to ${row.name}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Owed on family accounts', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const Text(
          'Things taken from the store on the family\'s account. Each family pays into its own store account number, never its '
          'school-fees account, or at the counter here.',
        ),
        const SizedBox(height: 10),
        _body(context),
      ],
    );
  }

  Widget _body(BuildContext context) {
    final api = _api;
    if (api == null) {
      return const _Hint(
        key: ValueKey('store-accounts-no-server'),
        text: 'What families owe the store is kept on the school\'s server, and this device is not connected to one.',
      );
    }
    return FutureBuilder<StoreFamiliesPage>(
      future: _future,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (state.hasError) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Hint(key: const ValueKey('store-accounts-error'), text: describeBankError(state.error!)),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _reload, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
          ]);
        }
        final page = state.data!;
        if (page.families.isEmpty) {
          return _Hint(
            key: const ValueKey('store-accounts-none'),
            text: page.hasProvider
                ? 'Nothing has been put on a family\'s account yet. Choose "$_onAccountLabel" when recording a sale.'
                : 'To put sales on a family\'s account, first connect a collection provider (Paystack or Monnify) in Smart Money '
                    'Collection: each family needs a store account number to pay into.',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Owed in total: ${formatMoneyMinor(page.owedMinor)}', style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            for (final row in page.families) _FamilyCard(
              row: row,
              onPay: (line) => _pay(row, line),
              onRefund: () => _refund(row),
              onRetry: () => _run(() => api.storeAccountRetry(widget.membership, row.familyId), 'Asked the provider again for ${row.name}\'s store account.'),
            ),
          ],
        );
      },
    );
  }
}

const _onAccountLabel = 'Family account';

class _FamilyCard extends StatelessWidget {
  const _FamilyCard({required this.row, required this.onPay, required this.onRefund, required this.onRetry});

  final StoreFamilyRow row;
  final void Function(StoreChargeLine line) onPay;
  final VoidCallback onRefund;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final store = row.store;
    final muted = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant);
    final account = store.accounts.where((a) => a.canPay).firstOrNull ?? store.accounts.firstOrNull;
    final request = store.request;
    return Card(
      key: ValueKey('store-family-${row.familyId}'),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${row.name} · ${row.code}', style: const TextStyle(fontWeight: FontWeight.w900))),
            Text(
              store.outstandingMinor > 0 ? 'Owes ${formatMoneyMinor(store.outstandingMinor)}' : 'Paid up',
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
          ]),
          const SizedBox(height: 4),
          if (account != null && account.canPay)
            Text('Store account: ${account.accountNumber} · ${account.bankLabel}', key: ValueKey('store-family-account-${row.familyId}'))
          else if (account != null)
            Text('Store account: ${account.statusLabel}', style: muted)
          else if (request != null && request.failed) ...[
            Text(request.errorMessage, key: ValueKey('store-family-account-error-${row.familyId}'), style: const TextStyle(color: Color(0xFFB3261E))),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('store-account-retry-${row.familyId}'),
                onPressed: onRetry,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Try again'),
              ),
            ),
          ] else
            Text('Store account number is being made by the provider.', style: muted),
          for (final line in store.owing)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(children: [
                Expanded(child: Text('${line.receiptNumber} · ${line.studentName}: ${line.description}')),
                Text(formatMoneyMinor(line.outstandingMinor), style: const TextStyle(fontWeight: FontWeight.w800)),
                TextButton(key: ValueKey('store-charge-pay-${line.id}'), onPressed: () => onPay(line), child: const Text('Record payment')),
              ]),
            ),
          if (store.creditMinor > 0)
            Row(children: [
              Expanded(child: Text('Store credit: ${formatMoneyMinor(store.creditMinor)}', style: muted)),
              TextButton(key: ValueKey('store-family-refund-${row.familyId}'), onPressed: onRefund, child: const Text('Refund')),
            ]),
        ]),
      ),
    );
  }
}

/// What the Finance Office entered in a [StoreMoneyDialog]: an amount in whole naira, how it was paid, and its reference/reason.
class StoreMoneyEntry {
  const StoreMoneyEntry({required this.naira, required this.method, required this.reference, required this.reason});

  final int naira;
  final String method;
  final String reference;
  final String reason;
}

/// Asks for money taken or given back at the counter: amount, method, reference (not for cash) and, when asked, a reason.
class StoreMoneyDialog extends StatefulWidget {
  const StoreMoneyDialog({super.key, required this.title, required this.hint, required this.initialNaira, required this.action, this.needsReason = false});

  final String title;
  final String hint;
  final int initialNaira;
  final String action;
  final bool needsReason;

  @override
  State<StoreMoneyDialog> createState() => _StoreMoneyDialogState();
}

class _StoreMoneyDialogState extends State<StoreMoneyDialog> {
  late final _amount = TextEditingController(text: '${widget.initialNaira}');
  final _reference = TextEditingController();
  final _reason = TextEditingController();
  String _method = paymentMethods.first;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final naira = int.tryParse(_amount.text.trim()) ?? 0;
    final problem = naira <= 0
        ? 'Enter an amount above zero.'
        : _method != 'Cash' && _reference.text.trim().isEmpty
            ? 'Enter the reference so the payment can be reconciled.'
            : widget.needsReason && _reason.text.trim().isEmpty
                ? 'Say why.'
                : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.pop(context, StoreMoneyEntry(naira: naira, method: _method, reference: _reference.text.trim(), reason: _reason.text.trim()));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.hint),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('store-money-amount'),
              controller: _amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Amount (₦)'),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const ValueKey('store-money-method'),
              initialValue: _method,
              decoration: const InputDecoration(labelText: 'Method'),
              items: [for (final m in paymentMethods) DropdownMenuItem(value: m, child: Text(m))],
              onChanged: (v) => setState(() => _method = v ?? _method),
            ),
            if (_method != 'Cash')
              TextField(key: const ValueKey('store-money-reference'), controller: _reference, decoration: const InputDecoration(labelText: 'Reference')),
            if (widget.needsReason)
              TextField(key: const ValueKey('store-money-reason'), controller: _reason, decoration: const InputDecoration(labelText: 'Reason')),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Color(0xFFB3261E)))),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('store-money-submit'), onPressed: _submit, child: Text(widget.action)),
        ],
      );
}

class _Hint extends StatelessWidget {
  const _Hint({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(12)),
        child: Text(text),
      );
}
