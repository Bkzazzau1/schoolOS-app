import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../bankconnect/domain/bank_labels.dart' show formatMoneyMinor;
import '../../bankconnect/presentation/bank_widgets.dart' show describeBankError;
import '../../familyfees/data/family_fees_api.dart';
import '../../familyfees/domain/store_order_models.dart';
import '../domain/finance_store_models.dart';
import 'finance_store_family_accounts.dart' show StoreMoneyDialog, StoreMoneyEntry;

/// The orders parents place in the app, for the Finance Office: turning ordering on, the orders waiting to be paid,
/// the paid ones to hand over, and cancelling one.
///
/// PAY FIRST, THEN COLLECT: an order is handed over only once it is paid (into the family's store account, or at the
/// counter here). The ordered items are held for the family: the server takes them off the stock when the order is
/// placed, which is why "in stock" in the catalog does not count them, and puts them back if it is cancelled. It all
/// lives on the school's server, so this section needs that server and says so without it.
class FinanceStoreOrders extends StatefulWidget {
  const FinanceStoreOrders({super.key, required this.membership, this.items = const [], this.refreshToken = 0, this.onChanged});

  final SchoolMembership membership;

  /// The store's items, to name the ones held for orders.
  final List<StoreItem> items;

  /// Changes whenever the page changes something that may touch orders, so the list follows.
  final int refreshToken;

  /// Called after an order was handed over, paid or cancelled here, so the page can bring the stock and sales up to date.
  final Future<void> Function()? onChanged;

  @override
  State<FinanceStoreOrders> createState() => _FinanceStoreOrdersState();
}

const _filters = <(String, String)>[
  ('open', 'All open'),
  ('ready', 'To hand over'),
  ('awaiting_payment', 'Waiting for payment'),
  ('collected', 'Collected'),
  ('cancelled', 'Cancelled'),
];

class _FinanceStoreOrdersState extends State<FinanceStoreOrders> {
  FamilyFeesApi? _api;
  Future<StaffStoreOrders>? _future;
  String _state = 'open';
  bool _switching = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = FamilyFeesScope.maybeOf(context);
    if (api != _api || (_future == null && api != null)) {
      _api = api;
      _future = api?.storeOrders(widget.membership, state: _state);
    }
  }

  @override
  void didUpdateWidget(FinanceStoreOrders oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _reload();
  }

  void _reload() {
    final next = _api?.storeOrders(widget.membership, state: _state);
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
    if (!mounted) return;
    _reload();
    await widget.onChanged?.call();
  }

  Future<void> _setOrdering(bool value) async {
    final api = _api;
    if (api == null) return;
    setState(() => _switching = true);
    await _run(
      () => api.setParentsCanOrder(widget.membership, value),
      value ? 'Parents can now order from the store in the app.' : 'Parents can no longer place new orders. Orders already placed carry on.',
    );
    if (mounted) setState(() => _switching = false);
  }

  Future<void> _handOver(StoreOrderInfo order) async {
    final api = _api;
    if (api == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Hand over ${order.number}?'),
        content: Text('${order.description} for ${order.studentName}. It is paid; it is recorded as a sale on the family\'s account.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not yet')),
          FilledButton(key: const ValueKey('store-order-handover-confirm'), onPressed: () => Navigator.pop(context, true), child: const Text('Hand over')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => api.handOverStoreOrder(widget.membership, order.id), '${order.number} handed over to ${order.studentName}.');
  }

  Future<void> _takePayment(StoreOrderInfo order) async {
    final api = _api;
    if (api == null || order.chargeId.isEmpty) return;
    final entry = await showDialog<StoreMoneyEntry>(
      context: context,
      builder: (_) => StoreMoneyDialog(
        title: 'Payment for ${order.number}',
        hint: '${order.description} · ${formatMoneyMinor(order.outstandingMinor)} still to pay',
        initialNaira: order.outstandingMinor ~/ 100,
        action: 'Record payment',
      ),
    );
    if (entry == null || !mounted) return;
    await _run(
      () => api.storeCounterPayment(widget.membership, order.chargeId, amountNaira: entry.naira, method: entry.method, reference: entry.reference),
      'Payment recorded for ${order.number}.',
    );
  }

  Future<void> _cancel(StoreOrderInfo order) async {
    final api = _api;
    if (api == null) return;
    final reason = await showDialog<String>(context: context, builder: (_) => _CancelDialog(order: order));
    if (reason == null || !mounted) return;
    await _run(() => api.cancelStoreOrder(widget.membership, order.id, reason), '${order.number} cancelled. Its items are back in stock.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Parents\' orders', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const Text(
          'Orders parents place in the app. The family pays first, into its store account or at the counter here; hand an order '
          'over once it is paid. Ordered items are held for the family, so they are already off the stock.',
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
        key: ValueKey('store-orders-no-server'),
        text: 'Parents\' orders are kept on the school\'s server, and this device is not connected to one.',
      );
    }
    return FutureBuilder<StaffStoreOrders>(
      future: _future,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done) return const LinearProgressIndicator();
        if (state.hasError) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Hint(key: const ValueKey('store-orders-error'), text: describeBankError(state.error!)),
            const SizedBox(height: 8),
            OutlinedButton.icon(onPressed: _reload, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
          ]);
        }
        final page = state.data!;
        final muted = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant);
        final held = [
          for (final e in page.held.entries)
            if (e.value > 0) '${e.value} x ${widget.items.where((i) => i.id == e.key).firstOrNull?.name ?? 'an item no longer in the catalog'}',
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const ValueKey('store-orders-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Parents can order in the app', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(
                page.parentsCanOrder
                    ? (page.closedReason.isEmpty ? 'On: parents see the store\'s items and can order for their own children.' : page.closedReason)
                    : 'Off: parents cannot place orders.',
              ),
              value: page.parentsCanOrder,
              onChanged: _switching ? null : _setOrdering,
            ),
            if (held.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Held for orders (already off the stock): ${held.join(', ')}', key: const ValueKey('store-orders-held'), style: muted),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label) in _filters)
                  ChoiceChip(
                    key: ValueKey('store-orders-filter-$key'),
                    label: Text(switch (key) {
                      'ready' => '$label (${page.readyCount})',
                      'awaiting_payment' => '$label (${page.awaitingPaymentCount})',
                      _ => label,
                    }),
                    selected: _state == key,
                    onSelected: (_) {
                      _state = key;
                      _reload();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (page.orders.isEmpty)
              _Hint(
                key: const ValueKey('store-orders-none'),
                text: _state == 'ready' ? 'No paid orders are waiting to be handed over.' : 'No orders here.',
              ),
            for (final order in page.orders)
              _OrderCard(
                order: order,
                onHandOver: order.canHandOver ? () => _handOver(order) : null,
                onTakePayment: order.isAwaitingPayment ? () => _takePayment(order) : null,
                onCancel: order.canCancel ? () => _cancel(order) : null,
              ),
            if (page.count > page.orders.length)
              Padding(padding: const EdgeInsets.only(top: 6), child: Text('Showing ${page.orders.length} of ${page.count}.', style: muted)),
          ],
        );
      },
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, this.onHandOver, this.onTakePayment, this.onCancel});

  final StoreOrderInfo order;
  final VoidCallback? onHandOver;
  final VoidCallback? onTakePayment;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant);
    final tone = switch (order.state) {
      'ready' => const Color(0xFF1B7F3B),
      'awaiting_payment' => const Color(0xFF9A6700),
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };
    return Card(
      key: ValueKey('store-order-${order.id}'),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text('${order.number} · ${order.studentName} (${order.familyName})', style: const TextStyle(fontWeight: FontWeight.w900)),
            ),
            Text(order.stateLabel, key: ValueKey('store-order-state-${order.id}'), style: TextStyle(fontWeight: FontWeight.w800, color: tone)),
          ]),
          const SizedBox(height: 4),
          Text('${order.description} · ${formatMoneyMinor(order.amountMinor)}'),
          if (order.isAwaitingPayment && order.paidMinor > 0)
            Text('${formatMoneyMinor(order.paidMinor)} paid, ${formatMoneyMinor(order.outstandingMinor)} still to pay', style: muted),
          if (order.isAwaitingPayment && order.payBy != null)
            Text('Cancelled automatically on ${orderDay(order.payBy!)} if nothing is paid by then', style: muted),
          if (order.note.isNotEmpty) Text('Parent\'s note: ${order.note}', style: muted),
          if (order.receiptNumber.isNotEmpty) Text('Receipt ${order.receiptNumber}', style: muted),
          if (order.cancelReason.isNotEmpty) Text('Cancelled: ${order.cancelReason}', style: muted),
          if (onHandOver != null || onTakePayment != null || onCancel != null)
            Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
              if (onCancel != null)
                TextButton(key: ValueKey('store-order-cancel-${order.id}'), onPressed: onCancel, child: const Text('Cancel order')),
              if (onTakePayment != null)
                OutlinedButton(key: ValueKey('store-order-pay-${order.id}'), onPressed: onTakePayment, child: const Text('Take payment')),
              if (onHandOver != null)
                FilledButton.icon(
                  key: ValueKey('store-order-handover-${order.id}'),
                  onPressed: onHandOver,
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('Hand over'),
                ),
            ]),
        ]),
      ),
    );
  }
}

class _CancelDialog extends StatefulWidget {
  const _CancelDialog({required this.order});

  final StoreOrderInfo order;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return AlertDialog(
      title: Text('Cancel ${order.number}?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
          '${order.description} for ${order.studentName}. The items go back in stock'
          '${order.paidMinor > 0 ? ', and the ${formatMoneyMinor(order.paidMinor)} paid becomes the family\'s store credit' : ''}. '
          'The family is told why.',
        ),
        const SizedBox(height: 8),
        TextField(key: const ValueKey('store-order-cancel-reason'), controller: _reason, decoration: const InputDecoration(labelText: 'Reason')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Color(0xFFB3261E)))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep it')),
        FilledButton(
          key: const ValueKey('store-order-cancel-submit'),
          onPressed: () {
            final reason = _reason.text.trim();
            if (reason.isEmpty) {
              setState(() => _error = 'Say why the order is being cancelled.');
              return;
            }
            Navigator.pop(context, reason);
          },
          child: const Text('Cancel order'),
        ),
      ],
    );
  }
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
