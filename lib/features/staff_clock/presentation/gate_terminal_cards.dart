import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/network/api_config.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../data/gate_terminal_repository.dart';
import '../data/staff_clock_repository.dart' show StaffClockRefused;
import '../domain/gate_terminal_models.dart';

/// The gate terminals' part of the clock-in screen: what the terminal saw of
/// you, what it saw of everybody (for the people in charge), and - for the
/// owner and the administrator - registering the machines themselves.
class GateTerminalCards extends StatefulWidget {
  const GateTerminalCards({
    super.key,
    required this.localDatabase,
    required this.schoolSession,
    this.clock,
    this.serverHost,
  });

  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final DateTime Function()? clock;

  /// The address a terminal is pointed at. Worked out from the app's own server when not given.
  final String? serverHost;

  @override
  State<GateTerminalCards> createState() => _GateTerminalCardsState();
}

class _GateTerminalCardsState extends State<GateTerminalCards> with SyncRefresh<GateTerminalCards> {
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

  String get _host {
    final given = widget.serverHost ?? Uri.tryParse(ApiConfig.fromEnvironment.baseUrl)?.host ?? '';
    return given.isEmpty ? 'api.skulgen.com' : given;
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

  Future<void> _addTerminal() async {
    final serial = TextEditingController(), name = TextEditingController();
    final add = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add a terminal'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: serial,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(
                labelText: 'Serial number',
                helperText: 'Printed on the back of the terminal, and in its menu under System Info.',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: name,
              decoration: const InputDecoration(labelText: 'Where it is', hintText: 'Main gate'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Add')),
        ],
      ),
    );
    if (add == true) {
      await _do(
        () => _repository.addTerminal(serial: serial.text, name: name.text),
        'Terminal added. Now point the terminal at the server address below.',
      );
    }
  }

  Future<void> _removeTerminal(GateTerminal terminal) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${terminal.label}?'),
        content: const Text(
          'Anything this terminal sends afterwards is refused. What it has already recorded stays.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Keep')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Remove')),
        ],
      ),
    );
    if (remove == true) await _do(() => _repository.removeTerminal(terminal.serial), 'Terminal removed.');
  }

  Future<void> _changeNumber(GateNumber person) async {
    final number = TextEditingController(text: person.number);
    final save = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('${person.name.isEmpty ? 'Staff member' : person.name}\'s number'),
        content: TextField(
          controller: number,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Number on the terminal',
            helperText: 'The user ID this person is enrolled under on the terminal.',
            helperMaxLines: 2,
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Save')),
        ],
      ),
    );
    if (save == true) {
      await _do(
        () => _repository.setNumber(membershipId: person.membershipId, number: number.text),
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
        if (snapshot.seesEveryone && snapshot.inUse) _everyoneCard(context, snapshot),
        if (snapshot.canManage) _setupCard(context, snapshot),
      ],
    );
  }

  Widget _card(BuildContext context, String title, List<Widget> children) => Card(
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
      Text(today == null ? 'Not seen at the terminal today.' : 'Today: ${today.summary}'),
      if (snapshot.myNumber != null) ...[
        const SizedBox(height: 4),
        Text('Your number on the terminal is ${snapshot.myNumber}.', style: text.bodySmall),
      ],
      for (final day in snapshot.myDays.take(7))
        ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text(day.date), subtitle: Text(day.summary)),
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
              : Icon(Icons.flag_outlined, size: 20, color: Theme.of(context).colorScheme.tertiary),
        ),
      if (snapshot.phoneOnlyToday.isNotEmpty) ...[
        const Divider(height: 24),
        Row(
          children: [
            Icon(Icons.flag_outlined, size: 18, color: Theme.of(context).colorScheme.tertiary),
            const SizedBox(width: 6),
            Expanded(child: Text('Clocked in on a phone, not seen at the terminal', style: text.titleSmall)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          snapshot.phoneOnlyToday.map((day) => day.name.isEmpty ? 'Staff member' : day.name).join(', '),
        ),
      ],
    ]);
  }

  Widget _setupCard(BuildContext context, GateSnapshot snapshot) {
    final text = Theme.of(context).textTheme, scheme = Theme.of(context).colorScheme;
    final now = (widget.clock ?? DateTime.now)();
    return _card(context, 'Gate terminals', [
      Text(
        snapshot.terminals.isEmpty
            ? 'A fingerprint, card or face terminal at the gate records staff by itself and sends it here. '
                'It works with the common ZKTeco-compatible terminals that have a network or Wi-Fi connection.'
            : 'These terminals send every arrival and departure here by themselves.',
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
              if (terminal.clockAhead) 'Its clock is ahead. Correct the date and time on the terminal.',
            ].join('\n'),
          ),
          isThreeLine: true,
          trailing: IconButton(
            tooltip: 'Remove ${terminal.label}',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => _removeTerminal(terminal),
          ),
        ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _addTerminal,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add a terminal'),
      ),
      if (_said != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_said!, style: TextStyle(color: _saidIsProblem ? scheme.error : null)),
        ),
      if (snapshot.terminals.isNotEmpty) ...[
        const Divider(height: 24),
        Text('Setting up the terminal', style: text.titleSmall),
        const SizedBox(height: 4),
        SelectableText(
          'On the terminal, open Menu, then Comm., then Cloud Server Setting (some call it ADMS):\n'
          '• Enable Domain Name: on\n'
          '• Server address: $_host\n'
          '• Server port: 80\n'
          '• Proxy server: off\n'
          'Connect the terminal to the internet by cable or Wi-Fi. Within a minute it shows as Connected here.',
          style: text.bodySmall,
        ),
        const Divider(height: 24),
        Text('Staff numbers', style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          snapshot.numbers.isEmpty
              ? 'The list of staff numbers arrives from the school\'s server once the terminal is registered.'
              : 'Enrol each person on the terminal under this number (the terminal calls it the user ID). '
                  'If the terminal already has someone under another number, change it here to match.'
                  '${snapshot.numbersConfirmed ? '' : ' A change is waiting to reach the school\'s server.'}',
          style: text.bodySmall,
        ),
        for (final person in snapshot.numbers)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: CircleAvatar(radius: 16, child: Text(person.number, style: text.labelSmall)),
            title: Text(person.name.isEmpty ? 'Staff member' : person.name),
            subtitle: Text(person.roleLabel),
            trailing: IconButton(
              tooltip: 'Change ${person.name.isEmpty ? 'this' : '${person.name}\'s'} number',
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
            Text('• Number ${item.number}: seen ${item.count} time${item.count == 1 ? '' : 's'}'),
        ],
      ],
    ]);
  }
}
