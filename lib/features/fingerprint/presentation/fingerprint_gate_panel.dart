import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/media/media_api.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../shared/models/school_membership.dart';
import '../data/fingerprint_reader.dart';
import '../data/fingerprint_repository.dart';
import '../data/fingerprint_station.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_widgets.dart';

/// The same person pressing again within this is shown, not recorded twice.
const gateRepeatWindow = Duration(seconds: 60);

/// One finger at the gate, as the screen shows it.
class GateSighting {
  const GateSighting({required this.at, this.person, this.direction, this.recorded = false, this.unsure = false});

  final DateTime at;

  /// Null when nobody was recognised.
  final KnownPerson? person;
  final GateDirection? direction;

  /// Whether it was recorded (false: the same person a moment ago, or nobody).
  final bool recorded;

  /// Somebody scored close, but not clearly enough to be sure.
  final bool unsure;
}

/// Fetches pupils' passport photographs once each, for the gate to show who was recognised.
class _Faces {
  _Faces(this.media, this.membership);

  final MediaApi? media;
  final SchoolMembership membership;
  final _known = <String, Uint8List?>{};
  final _asked = <String>{};

  Uint8List? of(KnownPerson person) => _known[person.key];

  Future<void> fetch(KnownPerson person, VoidCallback then) async {
    final api = media;
    if (api == null || person.kind != FingerprintPersonKind.student || !_asked.add(person.key)) return;
    try {
      _known[person.key] = await api.studentPassport(membership, person.personId).timeout(const Duration(seconds: 6));
      then();
    } catch (_) {
      // Offline or slow: the name is enough, and the next sighting tries again.
      _asked.remove(person.key);
    }
  }
}

class FingerprintGatePanel extends StatefulWidget {
  const FingerprintGatePanel({
    super.key,
    required this.station,
    required this.repository,
    required this.readerId,
    this.media,
    this.clock,
    this.onScanQueued,
  });

  final FingerprintStation station;
  final FingerprintRepository repository;
  final String readerId;
  final MediaApi? media;
  final DateTime Function()? clock;
  final VoidCallback? onScanQueued;

  @override
  State<FingerprintGatePanel> createState() => _FingerprintGatePanelState();
}

class _FingerprintGatePanelState extends State<FingerprintGatePanel> {
  late GateDirection _direction =
      _now().hour < 12 ? GateDirection.arriving : GateDirection.leaving;
  late final _Faces _faces = _Faces(widget.media, widget.repository.membership);
  bool _running = false;
  String? _problem;
  final List<GateSighting> _seen = [];
  final Map<String, DateTime> _lastRecorded = {};
  int _arrivals = 0, _departures = 0;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void dispose() {
    if (_running) {
      _running = false;
      unawaited(widget.station.reader.cancel().catchError((_) {}));
      // Not clearPrompt(): nothing may be told to rebuild while this panel is being taken away.
      widget.station.prompt = null;
    }
    super.dispose();
  }

  void _start() {
    if (_running) return;
    if (widget.station.loadedCount == 0) {
      setState(() => _problem = 'No fingerprints are loaded on this reader yet. Register fingers first, or press '
          'Update fingerprints.');
      return;
    }
    setState(() {
      _running = true;
      _problem = null;
    });
    unawaited(_loop());
  }

  void _stop() {
    if (!_running) return;
    _running = false;
    unawaited(widget.station.reader.cancel().catchError((_) {}));
    widget.station.clearPrompt();
    if (mounted) setState(() {});
  }

  void _halt(String message) {
    _running = false;
    widget.station.clearPrompt();
    if (mounted) setState(() => _problem = message);
  }

  Future<void> _loop() async {
    final station = widget.station;
    while (_running && mounted) {
      if (station.connected == null) {
        _halt('The reader is disconnected. Connect it again to carry on.');
        return;
      }
      String template;
      ReaderMatch? match;
      try {
        template = await station.reader.capture(timeoutSeconds: 0);
        if (!_running) return;
        match = await station.reader.identify(template);
      } on ReaderException catch (error) {
        if (!_running || error.wasCancelled) return;
        if (error.isDisconnected) {
          _halt(error.message);
          return;
        }
        if (error.code != 'timeout' && mounted) setState(() => _problem = error.message);
        await Future<void>.delayed(Duration(milliseconds: error.code == 'busy' ? 400 : 900));
        continue;
      }
      station.clearPrompt();
      if (!mounted || !_running) return;
      await _saw(match);
    }
  }

  Future<void> _saw(ReaderMatch? match) async {
    final now = _now();
    final person = match == null ? null : widget.station.person(match.key);
    if (match == null || person == null || !match.isConfident) {
      _show(GateSighting(at: now, unsure: match != null && match.score >= matchScoreNeeded));
      return;
    }
    final direction = _direction;
    final repeat = '${person.key}|${direction.wire}';
    final last = _lastRecorded[repeat];
    if (last != null && now.difference(last) < gateRepeatWindow) {
      _show(GateSighting(at: now, person: person, direction: direction));
      return;
    }
    try {
      await widget.repository.recordScan(readerId: widget.readerId, person: person, direction: direction);
    } on FingerprintRefused catch (refused) {
      _halt(refused.message);
      return;
    }
    _lastRecorded[repeat] = now;
    if (direction == GateDirection.arriving) {
      _arrivals++;
    } else {
      _departures++;
    }
    _show(GateSighting(at: now, person: person, direction: direction, recorded: true));
    widget.onScanQueued?.call();
    if (mounted) SyncScope.maybeOf(context)?.requestSync();
    unawaited(_faces.fetch(person, () {
      if (mounted) setState(() {});
    }));
  }

  void _show(GateSighting sighting) {
    if (!mounted) return;
    setState(() {
      _problem = null;
      _seen.insert(0, sighting);
      if (_seen.length > 40) _seen.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final latest = _seen.firstOrNull;
    final earlier = _seen.skip(1).where((item) => item.person != null).take(20).toList();
    return FingerprintSection(
      title: 'At the gate',
      children: [
        const Text(
          'Each recognised pupil is recorded and their parents are told the time. Each one reaches the school '
          'as soon as this phone is online, with the time it really happened.',
        ),
        const SizedBox(height: 12),
        SegmentedButton<GateDirection>(
          key: const ValueKey('fingerprint-direction'),
          segments: [
            for (final direction in GateDirection.values)
              ButtonSegment(
                value: direction,
                label: Text(direction.label),
                icon: Icon(direction == GateDirection.arriving ? Icons.login_rounded : Icons.logout_rounded),
              ),
          ],
          selected: {_direction},
          onSelectionChanged: (chosen) => setState(() => _direction = chosen.first),
        ),
        const SizedBox(height: 12),
        _running
            ? FilledButton.tonalIcon(
                key: const ValueKey('fingerprint-gate-stop'),
                onPressed: _stop,
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Stop'),
              )
            : FilledButton.icon(
                key: const ValueKey('fingerprint-gate-start'),
                onPressed: _start,
                icon: const Icon(Icons.fingerprint_rounded),
                label: Text('Start recording ${_direction == GateDirection.arriving ? 'arrivals' : 'departures'}'),
              ),
        const SizedBox(height: 8),
        if (_running)
          Text(
            widget.station.prompt ?? 'Waiting for a finger…',
            key: const ValueKey('fingerprint-gate-prompt'),
            style: text.titleSmall,
          ),
        if (_problem != null) ...[
          const SizedBox(height: 8),
          FingerprintNotice(message: _problem!, problem: true),
        ],
        if (latest != null) ...[
          const SizedBox(height: 12),
          _Latest(sighting: latest, photo: latest.person == null ? null : _faces.of(latest.person!)),
        ],
        if (_arrivals + _departures > 0) ...[
          const SizedBox(height: 8),
          Text(
            'Recorded here since this screen opened: $_arrivals arriving, $_departures leaving.',
            style: text.bodySmall,
          ),
        ],
        for (final item in earlier)
          ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            leading: FingerprintFace(name: item.person!.name, photo: _faces.of(item.person!), size: 30),
            title: Text(item.person!.name),
            subtitle: Text(
              [
                if (item.person!.detail.isNotEmpty) item.person!.detail,
                '${item.direction == GateDirection.leaving ? 'left' : 'arrived'} ${fingerprintTime(item.at)}',
                if (!item.recorded) 'already recorded',
              ].join(' · '),
            ),
          ),
      ],
    );
  }
}

class _Latest extends StatelessWidget {
  const _Latest({required this.sighting, this.photo});

  final GateSighting sighting;
  final Uint8List? photo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final person = sighting.person;
    final good = person != null;
    final colour = good ? scheme.secondaryContainer : scheme.errorContainer;
    final ink = good ? scheme.onSecondaryContainer : scheme.onErrorContainer;
    return Container(
      key: const ValueKey('fingerprint-latest'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          if (person != null)
            FingerprintFace(name: person.name, photo: photo, size: 64)
          else
            Icon(Icons.help_outline_rounded, size: 48, color: ink),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  person?.name ?? (sighting.unsure ? 'Not sure who this is' : 'Not recognised'),
                  style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800, color: ink),
                ),
                if (person != null && person.detail.isNotEmpty)
                  Text('${person.kind.label} · ${person.detail}', style: TextStyle(color: ink)),
                const SizedBox(height: 4),
                Text(
                  person == null
                      ? 'Press the finger again, flat on the reader. If it is never recognised, the finger needs registering.'
                      : sighting.recorded
                          ? '${sighting.direction == GateDirection.leaving ? 'Left' : 'Arrived'} at ${fingerprintTime(sighting.at)}'
                          : 'Already recorded a moment ago.',
                  style: TextStyle(color: ink, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Reads one finger and says whose it is, without recording anything.
class FingerprintCheckPanel extends StatefulWidget {
  const FingerprintCheckPanel({super.key, required this.station, required this.membership, this.media});

  final FingerprintStation station;
  final SchoolMembership membership;
  final MediaApi? media;

  @override
  State<FingerprintCheckPanel> createState() => _FingerprintCheckPanelState();
}

class _FingerprintCheckPanelState extends State<FingerprintCheckPanel> {
  late final _Faces _faces = _Faces(widget.media, widget.membership);
  bool _reading = false;
  String? _problem;
  KnownPerson? _person;
  ReaderMatch? _match;
  bool _done = false;

  @override
  void dispose() {
    if (_reading) unawaited(widget.station.reader.cancel().catchError((_) {}));
    super.dispose();
  }

  Future<void> _check() async {
    final station = widget.station;
    if (station.loadedCount == 0) {
      setState(() => _problem = 'No fingerprints are loaded on this reader yet.');
      return;
    }
    setState(() {
      _reading = true;
      _problem = null;
      _done = false;
    });
    try {
      final template = await station.reader.capture(timeoutSeconds: 30);
      final match = await station.reader.identify(template);
      final person = match != null && match.isConfident ? station.person(match.key) : null;
      if (!mounted) return;
      setState(() {
        _match = match;
        _person = person;
        _done = true;
      });
      if (person != null) {
        await _faces.fetch(person, () {
          if (mounted) setState(() {});
        });
      }
    } on ReaderException catch (error) {
      if (mounted && !error.wasCancelled) setState(() => _problem = error.message);
    } finally {
      station.clearPrompt();
      if (mounted) setState(() => _reading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final person = _person;
    return FingerprintSection(
      title: 'Check who it is',
      children: [
        const Text(
          'For a visitor collecting a pupil, or anyone you need to be sure of. Nothing is recorded and nobody is told.',
        ),
        const SizedBox(height: 12),
        _reading
            ? FilledButton.tonalIcon(
                key: const ValueKey('fingerprint-check-cancel'),
                onPressed: () => unawaited(widget.station.reader.cancel().catchError((_) {})),
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Cancel'),
              )
            : FilledButton.icon(
                key: const ValueKey('fingerprint-check'),
                onPressed: _check,
                icon: const Icon(Icons.fingerprint_rounded),
                label: const Text('Check a finger'),
              ),
        if (_reading) ...[
          const SizedBox(height: 8),
          Text(widget.station.prompt ?? 'Place the finger flat on the reader.', style: text.titleSmall),
        ],
        if (_problem != null) ...[
          const SizedBox(height: 8),
          FingerprintNotice(message: _problem!, problem: true),
        ],
        if (_done) ...[
          const SizedBox(height: 12),
          if (person != null)
            Row(
              key: const ValueKey('fingerprint-check-result'),
              children: [
                FingerprintFace(name: person.name, photo: _faces.of(person), size: 72),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(person.name, style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                      Text('${person.kind.label}${person.detail.isEmpty ? '' : ' · ${person.detail}'}'),
                    ],
                  ),
                ),
              ],
            )
          else
            Text(
              _match != null && _match!.score >= matchScoreNeeded
                  ? 'Not sure who this is. Press the finger again, flat on the reader.'
                  : 'This finger is not registered at the school.',
              key: const ValueKey('fingerprint-check-result'),
              style: text.titleMedium,
            ),
          if (_match != null)
            Text(
              'Match strength ${_match!.score} (next best ${_match!.runnerUp}).',
              style: text.bodySmall,
            ),
        ],
      ],
    );
  }
}
