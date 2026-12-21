import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/models/school_membership.dart';
import '../../bankconnect/domain/bank_labels.dart' show formatMoneyMinor;
import '../../bankconnect/presentation/bank_widgets.dart' show describeBankError;
import '../../familyfees/data/family_fees_api.dart';
import '../../familyfees/domain/store_order_models.dart';
import 'family_payment_accounts_card.dart' show FamilyAccountTile;

String _naira(int naira) => formatMoneyMinor(naira * 100);

/// A parent ordering books, uniforms and other items from the school store.
///
/// PAY FIRST, THEN COLLECT: placing an order puts it on the family's STORE account straight away (its own account
/// number, never the school-fees account), and the items are collected from the Finance Office once the payment has
/// arrived. The ordered items are held for the family from the moment the order is placed. Prices, what is left and
/// each order's state all come from the school's server; without one the screen says so and shows nothing made up.
class ParentStorePage extends StatefulWidget {
  const ParentStorePage({super.key, required this.membership});

  final SchoolMembership membership;

  @override
  State<ParentStorePage> createState() => _ParentStorePageState();
}

class _ParentStorePageState extends State<ParentStorePage> {
  FamilyFeesApi? _api;
  ParentShop? _shop;
  Object? _error;
  bool _loading = true;
  bool _placing = false;
  String? _childId;
  final Map<String, int> _cart = {};
  final _note = TextEditingController();

  /// The same for every try of the same order, so a retry after a lost answer never makes a second order. A new
  /// one is made whenever the order itself changes.
  String _requestId = _newRequestId();

  static String _newRequestId() => 'REQ-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = FamilyFeesScope.maybeOf(context);
    if (api != _api) {
      _api = api;
      _load();
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final shop = await api.shop(widget.membership);
      if (!mounted) return;
      _show(shop);
    } catch (error) {
      if (mounted) setState(() { _error = error; _loading = false; });
    }
  }

  void _show(ParentShop shop) {
    setState(() {
      _shop = shop;
      _error = null;
      _loading = false;
      if (_childId == null || !shop.children.any((c) => c.studentId == _childId)) {
        _childId = shop.children.length == 1 ? shop.children.single.studentId : null;
      }
      // Never keep more in the basket than is still free to order.
      for (final item in shop.items) {
        final wanted = _cart[item.id];
        if (wanted != null && wanted > item.available) _setQuantity(item.id, item.available, rebuild: false);
      }
      _cart.removeWhere((id, _) => !shop.items.any((i) => i.id == id));
    });
  }

  void _setQuantity(String itemId, int quantity, {bool rebuild = true}) {
    void apply() {
      if (quantity <= 0) {
        _cart.remove(itemId);
      } else {
        _cart[itemId] = quantity;
      }
      _requestId = _newRequestId();
    }

    rebuild ? setState(apply) : apply();
  }

  int get _totalNaira {
    final shop = _shop;
    if (shop == null) return 0;
    var total = 0;
    for (final item in shop.items) {
      total += item.price * (_cart[item.id] ?? 0);
    }
    return total;
  }

  Future<void> _copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$label copied')));
  }

  Future<void> _place() async {
    final shop = _shop;
    final api = _api;
    final child = shop?.children.where((c) => c.studentId == _childId).firstOrNull;
    if (shop == null || api == null || child == null || _cart.isEmpty) return;
    final lines = [
      for (final item in shop.items)
        if ((_cart[item.id] ?? 0) > 0) '${_cart[item.id]} x ${item.name}',
    ];
    final total = _totalNaira;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Order for ${child.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in lines) Text(line),
            const SizedBox(height: 10),
            Text('Total: ${_naira(total)}', style: const TextStyle(fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            Text(
              'This goes on your family\'s store account now, and the items are held for you. Pay into your store account '
              '(never the school-fees account) within ${shop.payWithinDays} days, then collect the items from the Finance Office '
              'once your payment has arrived. If nothing is paid in ${shop.payWithinDays} days, the order is cancelled and the '
              'items go back to the store.',
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          FilledButton(key: const ValueKey('shop-place-confirm'), onPressed: () => Navigator.pop(context, true), child: const Text('Place order')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _placing = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final next = await api.placeStoreOrder(
        widget.membership,
        studentId: child.studentId,
        quantities: Map.of(_cart),
        requestId: _requestId,
        note: _note.text,
      );
      if (!mounted) return;
      _cart.clear();
      _note.clear();
      _requestId = _newRequestId();
      _show(next);
      final placed = next.placed;
      messenger.showSnackBar(SnackBar(
        content: Text(
          placed == null
              ? 'Order placed.'
              : placed.isReady
                  ? 'Order ${placed.number} placed and already paid from your store credit. Collect it from the Finance Office.'
                  : 'Order ${placed.number} placed. Pay ${formatMoneyMinor(placed.outstandingMinor)} into your store account to collect it.',
        ),
      ));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeBankError(error))));
      await _load();
    } finally {
      if (mounted) setState(() => _placing = false);
    }
  }

  Future<void> _cancel(StoreOrderInfo order) async {
    final api = _api;
    if (api == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel ${order.number}?'),
        content: Text('${order.description} for ${order.studentName}. The items go back to the store and nothing more is owed for this order.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
          FilledButton(key: const ValueKey('shop-cancel-confirm'), onPressed: () => Navigator.pop(context, true), child: const Text('Cancel order')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      _show(await api.cancelMyStoreOrder(widget.membership, order.id));
      messenger.showSnackBar(SnackBar(content: Text('${order.number} cancelled.')));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeBankError(error))));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('School store')),
      body: RefreshIndicator(onRefresh: _load, child: _body(context)),
    );
  }

  Widget _body(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final children = <Widget>[
      Text('FAMILY FINANCE · SCHOOL STORE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: .8, color: scheme.primary)),
      const SizedBox(height: 5),
      const Text('School store', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
      const SizedBox(height: 5),
      Text(
        'Order books, uniforms and other items from the school. You pay first, into your family\'s store account - never the '
        'school-fees account - and collect the items from the Finance Office once your payment has arrived.',
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      const SizedBox(height: 16),
    ];
    if (_api == null) {
      children.add(const _Note(
        key: ValueKey('shop-no-server'),
        text: 'The school store needs your school\'s server, and this device is not connected to one. Nothing is made up here.',
      ));
    } else if (_loading && _shop == null) {
      children.add(const LinearProgressIndicator());
    } else if (_error != null && _shop == null) {
      children.addAll([
        _Note(key: const ValueKey('shop-error'), text: describeBankError(_error!)),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerLeft, child: OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again'))),
      ]);
    } else {
      final shop = _shop!;
      if (!shop.open) {
        children.add(_Note(key: const ValueKey('shop-closed'), text: shop.closedReason));
      } else if (shop.children.isEmpty) {
        children.add(const _Note(
          key: ValueKey('shop-no-children'),
          text: 'None of your children is linked to your account at this school yet, so nothing can be ordered. Please ask the school.',
        ));
      } else {
        children.addAll(_orderForm(context, shop, muted));
      }
      children.addAll(_orders(context, shop, muted));
      children.addAll(_whereToPay(context, shop, muted));
    }
    return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.fromLTRB(16, 20, 16, 40), children: children);
  }

  List<Widget> _orderForm(BuildContext context, ParentShop shop, TextStyle muted) {
    final total = _totalNaira;
    return [
      _Section(
        title: 'Order',
        children: [
          if (shop.children.length == 1)
            Text('For ${shop.children.single.name}${shop.children.single.className.isEmpty ? '' : ' (${shop.children.single.className})'}',
                key: const ValueKey('shop-child-only'), style: const TextStyle(fontWeight: FontWeight.w800))
          else ...[
            const Text('Which child is it for?', style: TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final child in shop.children)
                  ChoiceChip(
                    key: ValueKey('shop-child-${child.studentId}'),
                    label: Text(child.className.isEmpty ? child.name : '${child.name} (${child.className})'),
                    selected: _childId == child.studentId,
                    onSelected: (_) => setState(() { _childId = child.studentId; _requestId = _newRequestId(); }),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (shop.items.isEmpty)
            const _Note(key: ValueKey('shop-no-items'), text: 'The school store has nothing to order right now.')
          else
            for (final item in shop.items) _ItemRow(
              item: item,
              quantity: _cart[item.id] ?? 0,
              max: min(item.available, shop.maxQuantity),
              onChanged: (q) => _setQuantity(item.id, q),
            ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('shop-note'),
            controller: _note,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Note for the school (optional)', hintText: 'For example, sizes'),
          ),
          Row(
            children: [
              Expanded(child: Text('Total: ${_naira(total)}', key: const ValueKey('shop-total'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
              FilledButton.icon(
                key: const ValueKey('shop-place'),
                onPressed: _placing || _cart.isEmpty || _childId == null ? null : _place,
                icon: _placing
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.shopping_bag_outlined),
                label: const Text('Place order'),
              ),
            ],
          ),
          if (_childId == null && shop.children.length > 1)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text('Choose which child the order is for.', style: muted)),
        ],
      ),
      const SizedBox(height: 14),
    ];
  }

  List<Widget> _orders(BuildContext context, ParentShop shop, TextStyle muted) => [
        _Section(
          title: 'Your orders',
          children: [
            if (shop.orders.isEmpty) Text('No orders yet.', key: const ValueKey('shop-no-orders'), style: muted),
            for (final order in shop.orders) _OrderTile(order: order, onCancel: order.canCancel ? () => _cancel(order) : null),
          ],
        ),
        const SizedBox(height: 14),
      ];

  List<Widget> _whereToPay(BuildContext context, ParentShop shop, TextStyle muted) {
    final owing = shop.orders.any((o) => o.isAwaitingPayment);
    final tiles = <Widget>[];
    for (final family in shop.families) {
      final accounts = [for (final a in family.store.accounts) if (a.isStore) a];
      if (accounts.isEmpty && family.store.outstandingMinor == 0 && family.store.creditMinor == 0) continue;
      if (shop.families.length > 1) {
        tiles.add(Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(family.displayName, style: const TextStyle(fontWeight: FontWeight.w900))));
      }
      if (family.store.outstandingMinor > 0) {
        tiles.add(Text('To pay: ${formatMoneyMinor(family.store.outstandingMinor)}', key: ValueKey('shop-owed-${family.id}'), style: const TextStyle(fontWeight: FontWeight.w800)));
      }
      if (family.store.creditMinor > 0) {
        tiles.add(Text('Store credit: ${formatMoneyMinor(family.store.creditMinor)}, used for your next order.', style: muted));
      }
      tiles.add(const SizedBox(height: 8));
      for (final account in accounts) {
        tiles.add(Padding(padding: const EdgeInsets.only(bottom: 10), child: FamilyAccountTile(account: account, onCopy: _copy)));
      }
      if (accounts.isEmpty && family.store.outstandingMinor > 0) {
        tiles.add(_Note(
          key: ValueKey('shop-account-pending-${family.id}'),
          text: 'The school is still setting up your store account. Its number appears here when it is ready; until then you can pay at the '
              'Finance Office.',
        ));
      }
    }
    if (tiles.isEmpty && !owing) return const [];
    return [
      _Section(
        title: 'Where to pay',
        subtitle: 'Your store account is only for store items. School fees go into your family\'s fees account.',
        children: tiles.isEmpty ? [Text('Your store account appears here once the school has made it.', style: muted)] : tiles,
      ),
    ];
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item, required this.quantity, required this.max, required this.onChanged});

  final ShopItem item;
  final int quantity;
  final int max;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      key: ValueKey('shop-item-${item.id}'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(
                  item.soldOut ? '${_naira(item.price)} · Sold out' : '${_naira(item.price)} · ${item.available} available',
                  style: TextStyle(fontSize: 12, color: item.soldOut ? scheme.error : scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          IconButton(
            key: ValueKey('shop-remove-${item.id}'),
            tooltip: 'One fewer',
            onPressed: quantity > 0 ? () => onChanged(quantity - 1) : null,
            icon: const Icon(Icons.remove_circle_outline_rounded),
          ),
          SizedBox(
            width: 28,
            child: Text('$quantity', key: ValueKey('shop-qty-${item.id}'), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900)),
          ),
          IconButton(
            key: ValueKey('shop-add-${item.id}'),
            tooltip: 'One more',
            onPressed: quantity < max ? () => onChanged(quantity + 1) : null,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
        ],
      ),
    );
  }
}

class _OrderTile extends StatelessWidget {
  const _OrderTile({required this.order, this.onCancel});

  final StoreOrderInfo order;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 12, color: scheme.onSurfaceVariant);
    final (Color tone, String next) = switch (order.state) {
      'awaiting_payment' => (
          const Color(0xFF9A6700),
          order.paidMinor > 0
              ? '${formatMoneyMinor(order.paidMinor)} paid. Pay the other ${formatMoneyMinor(order.outstandingMinor)} into your store account to collect it.'
              : order.payBy != null
                  ? 'Pay ${formatMoneyMinor(order.outstandingMinor)} into your store account by ${orderDay(order.payBy!)}, then collect it '
                      'from the Finance Office. If it is not paid by then, the order is cancelled and its items go back to the store.'
                  : 'Pay ${formatMoneyMinor(order.outstandingMinor)} into your store account, then collect it from the Finance Office.',
        ),
      'ready' => (const Color(0xFF1B7F3B), 'Paid. Collect it from the Finance Office.'),
      'collected' => (scheme.onSurfaceVariant, order.receiptNumber.isEmpty ? 'Collected.' : 'Collected · receipt ${order.receiptNumber}'),
      'returned' => (scheme.onSurfaceVariant, 'Returned to the school store.'),
      _ => (scheme.onSurfaceVariant, order.cancelReason.isEmpty ? 'Cancelled.' : 'Cancelled: ${order.cancelReason}'),
    };
    return Container(
      key: ValueKey('shop-order-${order.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('${order.number} · ${order.studentName}', style: const TextStyle(fontWeight: FontWeight.w900))),
              Text(order.stateLabel, key: ValueKey('shop-order-state-${order.id}'), style: TextStyle(fontWeight: FontWeight.w800, color: tone)),
            ],
          ),
          const SizedBox(height: 4),
          Text('${order.description} · ${formatMoneyMinor(order.amountMinor)}'),
          if (order.note.isNotEmpty) Text('Note: ${order.note}', style: muted),
          const SizedBox(height: 4),
          Text(next, style: muted),
          if (onCancel != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(key: ValueKey('shop-cancel-${order.id}'), onPressed: onCancel, child: const Text('Cancel order')),
            ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.subtitle});

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              if (subtitle != null) ...[
                const SizedBox(height: 3),
                Text(subtitle!, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ],
              const SizedBox(height: 12),
              ...children,
            ],
          ),
        ),
      );
}

class _Note extends StatelessWidget {
  const _Note({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .45), borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: const TextStyle(height: 1.4)),
      );
}
