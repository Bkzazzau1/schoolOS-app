import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/media/media_api.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../staff_clock/data/gate_terminal_repository.dart';
import '../../staff_clock/data/staff_clock_repository.dart';
import '../../staff_clock/domain/gate_terminal_models.dart';
import '../data/fingerprint_api.dart';
import '../data/fingerprint_reader.dart';
import '../data/fingerprint_repository.dart';
import '../data/fingerprint_station.dart';
import '../data/helper_fingerprint_reader.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_gate_panel.dart';
import 'fingerprint_register_panel.dart';
import 'fingerprint_widgets.dart';

/// The school's fingerprint reader: ordering readers from SkulGen (the owner), connecting one to
/// this phone, tablet or Windows computer, recording pupils and staff at the gate, checking who
/// somebody is, and registering fingers (the owner and the administrator). Shown inside a workspace.
class FingerprintPage extends StatefulWidget {
  const FingerprintPage({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
    this.reader,
    this.api,
    this.clock,
    this.onMutationQueued,
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;

  /// The reader to use; when not given, the Android app's own, or on Windows the reader maker's
  /// helper program.
  final FingerprintReader? reader;

  /// The school server's fingerprint API; taken from [FingerprintScope] when not given.
  final FingerprintApi? api;
  final DateTime Function()? clock;
  final VoidCallback? onMutationQueued;

  @override
  State<FingerprintPage> createState() => _FingerprintPageState();
}

enum _Mode { gate, check, register }

class _FingerprintPageState extends State<FingerprintPage> with SyncRefresh<FingerprintPage> {
  late final FingerprintRepository _repository;
  late final GateTerminalRepository _orders;
  FingerprintStation? _station;
  FingerprintSnapshot? _snapshot;
  List<GateOrder> _readerOrders = const [];
  _Mode _mode = _Mode.gate;
  bool _busy = false;
  final _label = TextEditingController();

  String? _notice;
  bool _noticeIsProblem = false;

  @override
  void initState() {
    super.initState();
    _repository = FingerprintRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      clock: widget.clock,
    );
    _orders = GateTerminalRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      clock: widget.clock,
    );
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_station != null) return;
    final station = FingerprintStation(
      reader: widget.reader ?? defaultFingerprintReader(),
      repository: _repository,
      api: widget.api ?? FingerprintScope.maybeOf(context),
    );
    _station = station;
    station.addListener(_stationChanged);
    station.start().then((_) => _readyReader());
  }

  @override
  void dispose() {
    _station?.removeListener(_stationChanged);
    _station?.dispose();
    _label.dispose();
    super.dispose();
  }

  @override
  void onSynced() => _load();

  void _stationChanged() {
    final lost = _station?.lostMessage;
    if (lost != null && mounted) {
      _station!.lostMessage = null;
      _say(lost, problem: true);
    }
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final snapshot = await _repository.load();
    var orders = const <GateOrder>[];
    if (snapshot.canOrder || widget.membership.role == SchoolRole.administrator) {
      orders = (await _orders.load()).readerOrders;
    }
    if (!mounted) return;
    final hadReader = _registeredReader(_snapshot) != null;
    final before = _snapshot == null ? null : _registrations(_snapshot!);
    setState(() {
      _snapshot = snapshot;
      _readerOrders = orders;
    });
    if (_registeredReader(snapshot) == null) return;
    // The school's server has just accepted this reader, or somebody's fingers were registered or
    // removed elsewhere: the reader needs the school's fingerprints as they are now.
    if (!hadReader || (before != null && before != _registrations(snapshot))) _readyReader();
  }

  /// Who is registered with how many fingers, to notice a change.
  String _registrations(FingerprintSnapshot snapshot) =>
      [for (final person in snapshot.people) '${person.id}:${person.fingers.length}'].join(',');

  /// The connected reader, when the school's server has accepted it as one of the school's.
  SchoolReader? _registeredReader(FingerprintSnapshot? snapshot) {
    final id = _station?.connected?.readerId;
    if (id == null || snapshot == null) return null;
    final reader = snapshot.reader(id);
    return reader != null && reader.confirmed ? reader : null;
  }

  Future<void> _readyReader() async {
    final station = _station;
    if (station == null || station.connected == null || _registeredReader(_snapshot) == null) return;
    final problem = await station.refreshTemplates();
    if (problem != null) _say(problem, problem: station.templates == null);
  }

  void _say(String message, {bool problem = false}) {
    if (!mounted) return;
    setState(() {
      _notice = message;
      _noticeIsProblem = problem;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action();
    } on ReaderException catch (error) {
      if (!error.wasCancelled) _say(error.message, problem: true);
    } on FingerprintRefused catch (refused) {
      _say(refused.message, problem: true);
    } on StaffClockRefused catch (refused) {
      _say(refused.message, problem: true);
    } on StateError catch (error) {
      _say(error.message, problem: true);
    } on ApiOfflineException {
      _say('The school could not be reached. Check the internet connection and try again.', problem: true);
    } on ApiException catch (error) {
      _say(error.message, problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // -- connecting --------------------------------------------------------------------------------

  Future<void> _connectUsb() => _run(() async {
        final reader = await _station!.connectUsb();
        _say('${reader.name} is connected.');
        await _readyReader();
      });

  Future<void> _connectBluetooth() => _run(() async {
        final paired = await _station!.reader.pairedBluetooth();
        if (!mounted) return;
        if (paired.isEmpty) {
          _say(
            'No Bluetooth devices are paired with this phone. Turn the reader on, pair it in the phone\'s '
            'Bluetooth settings, then come back here.',
            problem: true,
          );
          return;
        }
        final chosen = await showDialog<PairedDevice>(
          context: context,
          builder: (dialogContext) => SimpleDialog(
            title: const Text('Choose the fingerprint reader'),
            children: [
              for (final device in paired)
                SimpleDialogOption(
                  key: ValueKey('fingerprint-paired-${device.address}'),
                  onPressed: () => Navigator.of(dialogContext).pop(device),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bluetooth_rounded),
                    title: Text(device.name),
                    subtitle: Text(device.address),
                  ),
                ),
            ],
          ),
        );
        if (chosen == null) return;
        final reader = await _station!.connectBluetooth(chosen.address);
        _say('${reader.name} is connected.');
        await _readyReader();
      });

  Future<void> _connectComputer() => _run(() async {
        final reader = await _station!.connectComputer();
        _say('${reader.name} is connected.');
        await _readyReader();
      });

  Future<void> _disconnect() => _run(() async {
        await _station!.disconnect();
        _say('The reader is disconnected.');
      });

  Future<void> _registerReader() => _run(() async {
        final reader = _station!.connected;
        if (reader == null) return;
        final queued = await _repository.registerReader(reader, label: _label.text);
        await _load();
        widget.onMutationQueued?.call();
        if (!queued || !mounted) return;
        final confirm = ServerConfirmScope.maybeOf(context);
        if (confirm != null) {
          await confirm.afterQueued(widget.membership.schoolId, FingerprintRepository.readerEntityType, reader.readerId);
          await _load();
        }
        _say(
          _registeredReader(_snapshot) != null
              ? 'This reader is now one of ${widget.membership.schoolName}\'s readers.'
              : 'Saved on this device. It becomes one of the school\'s readers as soon as this device is online.',
        );
      });

  // -- ordering ----------------------------------------------------------------------------------

  Future<void> _order() async {
    final order = await showFingerprintOrderDialog(context);
    if (order == null) return;
    await _run(() async {
      await _orders.placeOrder(
        kind: 'reader',
        quantity: order.quantity,
        contactPhone: order.phone,
        note: order.note,
      );
      await _load();
      widget.onMutationQueued?.call();
      if (mounted) SyncScope.maybeOf(context)?.syncNow();
      _say('Order sent. SkulGen will call you to agree the price and delivery.');
    });
  }

  Future<void> _cancelOrder(GateOrder order) async {
    final sure = await confirmFingerprintAction(
      context,
      title: 'Cancel this order?',
      message: '${order.headline}. SkulGen will not call you about it.',
      confirm: 'Cancel order',
    );
    if (!sure) return;
    await _run(() async {
      await _orders.cancelOrder(order.id);
      await _load();
      widget.onMutationQueued?.call();
      if (mounted) SyncScope.maybeOf(context)?.syncNow();
      _say('Order cancelled.');
    });
  }

  // -- own registration --------------------------------------------------------------------------

  Future<void> _removeMine(FingerprintPerson person) async {
    final api = _station?.api;
    if (api == null) return;
    final sure = await confirmFingerprintAction(
      context,
      title: 'Remove your fingerprints?',
      message: 'The reader will no longer recognise you, and the school is told. You can be registered again later.',
      confirm: 'Remove',
    );
    if (!sure) return;
    await _run(() async {
      final left = await api.remove(widget.membership, kind: person.kind, personId: person.personId);
      await _repository.keepPerson(left, kind: person.kind, personId: person.personId);
      await _load();
      _say('Your fingerprints are removed.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final snapshot = _snapshot;
    final station = _station;
    if (snapshot == null || station == null) return const Center(child: CircularProgressIndicator());
    final registered = _registeredReader(snapshot);
    final canUseReader = station.available && snapshot.canOperate && LocalDatabase.blockDemoSeeds;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Fingerprint Reader', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 4),
        const Text(
          'Pupils press a finger at the gate and their parents see the time they arrived and left. Staff can '
          'use it to clock in too. Fingerprints are kept locked on the school\'s server and only with '
          'agreement: a parent\'s for a pupil.',
        ),
        const SizedBox(height: 16),
        if (_notice != null) ...[
          FingerprintNotice(message: _notice!, problem: _noticeIsProblem),
          const SizedBox(height: 12),
        ],
        FingerprintReadersCard(
          snapshot: snapshot,
          orders: _readerOrders,
          busy: _busy,
          onOrder: snapshot.canOrder ? _order : null,
          onCancelOrder: snapshot.canOrder ? _cancelOrder : null,
        ),
        if (snapshot.canOperate && !station.available) ...[
          const SizedBox(height: 12),
          const FingerprintSection(
            title: 'This device',
            children: [Text(unavailableMessage)],
          ),
        ] else if (canUseReader && snapshot.hasPlaces) ...[
          const SizedBox(height: 12),
          _connectionCard(context, snapshot, station, registered),
        ],
        if (canUseReader && registered != null) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                key: const ValueKey('fingerprint-mode-gate'),
                label: const Text('At the gate'),
                selected: _mode == _Mode.gate,
                onSelected: (_) => setState(() => _mode = _Mode.gate),
              ),
              ChoiceChip(
                key: const ValueKey('fingerprint-mode-check'),
                label: const Text('Check who it is'),
                selected: _mode == _Mode.check,
                onSelected: (_) => setState(() => _mode = _Mode.check),
              ),
              if (snapshot.canEnrol)
                ChoiceChip(
                  key: const ValueKey('fingerprint-mode-register'),
                  label: const Text('Register fingers'),
                  selected: _mode == _Mode.register,
                  onSelected: (_) => setState(() => _mode = _Mode.register),
                ),
            ],
          ),
          const SizedBox(height: 12),
          switch (_mode) {
            _Mode.gate => FingerprintGatePanel(
                key: ValueKey('gate-${registered.id}'),
                station: station,
                repository: _repository,
                readerId: registered.id,
                media: MediaScope.maybeOf(context),
                clock: widget.clock,
                onScanQueued: widget.onMutationQueued,
              ),
            _Mode.check => FingerprintCheckPanel(
                key: ValueKey('check-${registered.id}'),
                station: station,
                media: MediaScope.maybeOf(context),
                membership: widget.membership,
              ),
            _Mode.register => FingerprintRegisterPanel(
                key: ValueKey('register-${registered.id}'),
                station: station,
                repository: _repository,
                snapshot: snapshot,
                readerId: registered.id,
                onChanged: _load,
              ),
          },
        ],
        if (snapshot.mine != null) ...[
          const SizedBox(height: 12),
          OwnFingerprintCard(
            person: snapshot.mine!,
            busy: _busy,
            onRemove: station.api == null ? null : () => _removeMine(snapshot.mine!),
          ),
        ],
      ],
    );
  }

  Widget _connectionCard(
    BuildContext context,
    FingerprintSnapshot snapshot,
    FingerprintStation station,
    SchoolReader? registered,
  ) {
    final text = Theme.of(context).textTheme;
    final reader = station.connected;
    if (reader == null) {
      return FingerprintSection(
        title: 'Connect the reader',
        children: [
          Text(
            [
              if (station.capabilities.usb)
                'Plug a USB reader into this phone or tablet (through an OTG adapter if its plug does not fit) and choose Allow when asked.',
              if (station.capabilities.bluetooth)
                'For a Bluetooth reader, turn it on and pair it in the phone\'s Bluetooth settings first.',
              if (station.capabilities.computer)
                'Plug the reader into this computer. The reader program SkulGen supplied must be installed and '
                    'running on it. If the browser asks whether app.skulgen.com may use devices on this computer, '
                    'choose Allow.',
              if (!station.capabilities.any) 'This device cannot attach a fingerprint reader.',
            ].join(' '),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (station.capabilities.usb)
                FilledButton.icon(
                  key: const ValueKey('fingerprint-connect-usb'),
                  onPressed: _busy ? null : _connectUsb,
                  icon: const Icon(Icons.usb_rounded),
                  label: const Text('Connect USB reader'),
                ),
              if (station.capabilities.bluetooth)
                OutlinedButton.icon(
                  key: const ValueKey('fingerprint-connect-bluetooth'),
                  onPressed: _busy ? null : _connectBluetooth,
                  icon: const Icon(Icons.bluetooth_rounded),
                  label: const Text('Connect Bluetooth reader'),
                ),
              if (station.capabilities.computer)
                FilledButton.icon(
                  key: const ValueKey('fingerprint-connect-computer'),
                  onPressed: _busy ? null : _connectComputer,
                  icon: const Icon(Icons.computer_rounded),
                  label: const Text('Connect the reader on this computer'),
                ),
            ],
          ),
        ],
      );
    }
    final known = snapshot.reader(reader.readerId);
    return FingerprintSection(
      title: known?.label.isNotEmpty == true ? known!.label : reader.name,
      children: [
        Text('${reader.kind.label} reader · ${reader.readerId}', style: text.bodySmall),
        const SizedBox(height: 8),
        if (known == null) ...[
          Text(
            'This reader is not one of ${widget.membership.schoolName}\'s yet. Using it here takes one of the '
            '${snapshot.readersAllowed} reader place${snapshot.readersAllowed == 1 ? '' : 's'} SkulGen activated '
            '(${snapshot.placesFree} free).',
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('fingerprint-reader-label'),
            controller: _label,
            maxLength: 60,
            decoration: const InputDecoration(labelText: 'Where it is used', hintText: 'Main gate'),
          ),
          FilledButton(
            key: const ValueKey('fingerprint-register-reader'),
            onPressed: _busy || snapshot.placesFree <= 0 ? null : _registerReader,
            child: const Text('Use this reader'),
          ),
        ] else if (registered == null)
          const Text('Waiting for the school\'s server to accept this reader. It is sent as soon as this device is online.')
        else
          Text(
            station.templates == null
                ? 'No fingerprints loaded yet.'
                : '${station.templates!.peopleCount} ${station.templates!.peopleCount == 1 ? 'person' : 'people'} '
                    'can be recognised (${station.loadedCount} finger${station.loadedCount == 1 ? '' : 's'}), '
                    '${station.templatesFromPhone ? 'from the copy kept on this device' : 'updated ${fingerprintTime(station.templates!.at ?? DateTime.now())}'}.',
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (registered != null)
              OutlinedButton.icon(
                key: const ValueKey('fingerprint-refresh'),
                onPressed: _busy ? null : () => _run(_readyReader),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Update fingerprints'),
              ),
            TextButton.icon(
              key: const ValueKey('fingerprint-disconnect'),
              onPressed: _busy ? null : _disconnect,
              icon: const Icon(Icons.link_off_rounded),
              label: const Text('Disconnect'),
            ),
          ],
        ),
      ],
    );
  }
}
