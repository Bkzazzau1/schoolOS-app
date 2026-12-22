import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../data/gate_terminal_repository.dart';
import '../data/staff_clock_repository.dart' show StaffClockRefused;
import '../domain/gate_terminal_models.dart';

/// The gate terminals' part of the clock-in screen: what the terminal saw of
/// you, what it saw of everybody (for the people in charge), and - for the
/// owner and the administrator - the terminals SkulGen has activated, the
/// owner's orders for more, and everybody's terminal number.
class GateTerminalCards extends StatefulWidget {
  const GateTerminalCards({
    super.key,
    required this.localDatabase,
    required this.schoolSession,
    this.clock,
  });

  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final DateTime Function()? clock;

  @override
  State<GateTerminalCards> createState() => _GateTerminalCardsState();
}

class _GateTerminalCardsState extends State<GateTerminalCards>
    with SyncRefresh<GateTerminalCards> {
  late final GateTerminalRepository _repository;
  GateSnapshot? _snapshot;
  String? _said;
  bool _saidIsProblem = false;

  @override
  void initState() {
    super.initState();
    _repository = GateTerminalRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      clock: widget.clock,
    );
    _load();
  }

  @override
  void onSynced() => _load();

  Future<void> _load() async {
    final snapshot = await _repository.load();
    if (mounted) setState(() => _snapshot = snapshot);
  }

  Future<void> _do(Future<void> Function() action, String done) async {
    try {
      await action();
      await _load();
      if (!mounted) return;
      setState(() {
        _said = done;
        _saidIsProblem = false;
      });
      SyncScope.maybeOf(context)?.syncNow();
    } on StaffClockRefused catch (refused) {
      if (!mounted) return;
      setState(() {
        _said = refused.message;
        _saidIsProblem = true;
      });
    }
  }

  Future<void> _order() async {
    final phone = TextEditingController(), note = TextEditingController();
    var quantity = 1;
    final send = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Order a gate terminal'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SkulGen supplies the terminal, sets it up and activates it for your school. It is priced '
                  'separately from your subscription. SkulGen will call you with the price before anything is '
                  'delivered; placing an order does not charge you anything.',
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Expanded(child: Text('How many terminals')),
                    DropdownButton<int>(
                      value: quantity,
                      onChanged: (value) =>
                          setDialogState(() => quantity = value ?? 1),
                      items: [
                        for (
                          var n = 1;
                          n <= GateTerminalRepository.maxTerminals;
                          n++
                        )
                          DropdownMenuItem(value: n, child: Text('$n')),
                      ],
                    ),
                  ],
                ),
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Phone number SkulGen should call',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: note,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Anything SkulGen should know',
                    hintText: 'Which gates, best time to call',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Send order'),
            ),
          ],
        ),
      ),
    );
    if (send == true) {
      await _do(
        () => _repository.placeOrder(
          quantity: quantity,
          contactPhone: phone.text,
          note: note.text,
        ),
        'Order sent. SkulGen will call you to agree the price and delivery.',
      );
    }
  }

  Future<void> _cancelOrder(GateOrder order) async {
    final cancel = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Cancel this order?'),
        content: Text('${order.headline}. SkulGen will not call you about it.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Cancel order'),
          ),
        ],
      ),
    );
    if (cancel == true) {
      await _do(() => _repository.cancelOrder(order.id), 'Order cancelled.');
    }
  }

  Future<void> _changeNumber(GateNumber person) async {
    final number = TextEditingController(text: person.number);
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          '${person.name.isEmpty ? 'Staff member' : person.name}\'s number',
        ),
        content: TextField(
          controller: number,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Number on the terminal',
            helperText:
                'The user ID this person is enrolled under on the terminal.',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (save == true) {
      await _do(
        () => _repository.setNumber(
          membershipId: person.membershipId,
          number: number.text,
        ),
        'Number saved.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    if (snapshot == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot.clocks && snapshot.inUse) _mineCard(context, snapshot),
        if (snapshot.seesEveryone && snapshot.inUse)
          _everyoneCard(context, snapshot),
        if (snapshot.canManage) _setupCard(context, snapshot),
      ],
    );
  }

  Widget _card(BuildContext context, String title, List<Widget> children) =>
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              ...children,
            ],
          ),
        ),
      );

  Widget _mineCard(BuildContext context, GateSnapshot snapshot) {
    final text = Theme.of(context).textTheme;
    final today = snapshot.myToday;
    return _card(context, 'At the gate terminal', [
      Text(
        today == null
            ? 'Not seen at the terminal today.'
            : 'Today: ${today.summary}',
      ),
      if (snapshot.myNumber != null) ...[
        const SizedBox(height: 4),
        Text(
          'Your number on the terminal is ${snapshot.myNumber}.',
          style: text.bodySmall,
        ),
      ],
      for (final day in snapshot.myDays.take(7))
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(day.date),
          subtitle: Text(day.summary),
        ),
      const SizedBox(height: 8),
      Text(gateTerminalRule, style: text.bodySmall),
    ]);
  }

  Widget _everyoneCard(BuildContext context, GateSnapshot snapshot) {
    final text = Theme.of(context).textTheme;
    final people = snapshot.everyoneToday;
    return _card(context, 'Seen at the gate terminal today', [
      Text(
        people.isEmpty
            ? 'Nobody has been seen at a terminal yet today.'
            : '${people.length} arrived · ${people.where((day) => day.left != null).length} left',
      ),
      for (final day in people)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(day.name.isEmpty ? 'Staff member' : day.name),
          subtitle: Text([day.roleLabel, day.summary, ...day.notes].join('\n')),
          isThreeLine: true,
          trailing: day.notes.isEmpty
              ? null
              : Icon(
                  Icons.flag_outlined,
                  size: 20,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
        ),
      if (snapshot.phoneOnlyToday.isNotEmpty) ...[
        const Divider(height: 24),
        Row(
          children: [
            Icon(
              Icons.flag_outlined,
              size: 18,
              color: Theme.of(context).colorScheme.tertiary,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Clocked in on a phone, not seen at the terminal',
                style: text.titleSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          snapshot.phoneOnlyToday
              .map((day) => day.name.isEmpty ? 'Staff member' : day.name)
              .join(', '),
        ),
      ],
    ]);
  }

  Widget _setupCard(BuildContext context, GateSnapshot snapshot) {
    final text = Theme.of(context).textTheme,
        scheme = Theme.of(context).colorScheme;
    final now = (widget.clock ?? DateTime.now)();
    final shownOrders = [
      ...snapshot.terminalOrders.where((order) => order.isOpen || !order.confirmed),
      ...snapshot.terminalOrders
          .where((order) => !(order.isOpen || !order.confirmed))
          .take(3),
    ];
    return _card(context, 'Gate terminals', [
      Text(
        snapshot.terminals.isEmpty
            ? 'A fingerprint, card or face terminal at the gate records staff arrivals and departures by itself, '
                  'and nobody can change what it records. It is an add-on, priced separately from your SkulGen '
                  'subscription: SkulGen supplies the terminal, sets it up and activates it for your school.'
            : 'These terminals send every arrival and departure here by themselves. SkulGen activated them for your school.',
        style: text.bodySmall,
      ),
      for (final terminal in snapshot.terminals)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: const Icon(Icons.sensor_door_outlined),
          title: Text(terminal.label),
          subtitle: Text(
            [
              'Serial ${terminal.serial}',
              terminal.statusAt(now),
              if (terminal.clockAhead)
                'Its clock is ahead. Correct the date and time on the terminal.',
            ].join('\n'),
          ),
          isThreeLine: true,
        ),
      for (final order in shownOrders)
        ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: Icon(
            order.isOpen || !order.confirmed
                ? Icons.local_shipping_outlined
                : Icons.receipt_long_outlined,
          ),
          title: Text('Order: ${order.headline}'),
          subtitle: Text(
            [
              order.progress,
              if (order.statusNote.isNotEmpty) 'SkulGen: ${order.statusNote}',
            ].join('\n'),
          ),
          isThreeLine: order.statusNote.isNotEmpty,
          trailing: snapshot.canOrder && order.cancellable
              ? IconButton(
                  tooltip: 'Cancel this order',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => _cancelOrder(order),
                )
              : null,
        ),
      const SizedBox(height: 8),
      if (snapshot.canOrder)
        OutlinedButton.icon(
          onPressed: _order,
          icon: const Icon(Icons.add_shopping_cart_rounded),
          label: Text(
            snapshot.terminals.isEmpty && !snapshot.hasOpenOrder
                ? 'Order a terminal'
                : 'Order another terminal',
          ),
        )
      else if (snapshot.terminals.isEmpty && !snapshot.hasOpenOrder)
        Text(
          'The school owner can order a terminal from SkulGen in the app.',
          style: text.bodySmall,
        ),
      if (_said != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            _said!,
            style: TextStyle(color: _saidIsProblem ? scheme.error : null),
          ),
        ),
      if (snapshot.terminals.isNotEmpty || snapshot.numbers.isNotEmpty) ...[
        const Divider(height: 24),
        Text('Staff numbers', style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          snapshot.numbers.isEmpty
              ? 'The list of staff numbers arrives from the school\'s server once a terminal is active.'
              : 'Each person is enrolled on the terminal under this number (the terminal calls it the user ID). '
                    'If the terminal already has someone under another number, change it here to match.'
                    '${snapshot.numbersConfirmed ? '' : ' A change is waiting to reach the school\'s server.'}',
          style: text.bodySmall,
        ),
        for (final person in snapshot.numbers)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: CircleAvatar(
              radius: 16,
              child: Text(person.number, style: text.labelSmall),
            ),
            title: Text(person.name.isEmpty ? 'Staff member' : person.name),
            subtitle: Text(person.roleLabel),
            trailing: IconButton(
              tooltip:
                  'Change ${person.name.isEmpty ? 'this' : '${person.name}\'s'} number',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () => _changeNumber(person),
            ),
          ),
        if (snapshot.unmatched.isNotEmpty) ...[
          const Divider(height: 24),
          Text('Numbers that belong to nobody', style: text.titleSmall),
          const SizedBox(height: 4),
          Text(
            'A terminal recorded these numbers and nobody on the list has them. Give the number to the right '
            'person above and their records are filled in.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 4),
          for (final item in snapshot.unmatched)
            Text(
              '• Number ${item.number}: seen ${item.count} time${item.count == 1 ? '' : 's'}',
            ),
        ],
      ],
    ]);
  }
}
