import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/fingerprint_reader.dart';
import '../data/fingerprint_repository.dart';
import '../data/fingerprint_station.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_widgets.dart';

/// Fingers most readers read best, first.
const _fingerOrder = [1, 6, 2, 7, 0, 5, 3, 8, 4, 9];

/// Registering pupils' and staff fingers on the connected reader (the owner and the administrator).
/// Online only: fingerprints go straight to the school's server, never through the sync queue.
class FingerprintRegisterPanel extends StatefulWidget {
  const FingerprintRegisterPanel({
    super.key,
    required this.station,
    required this.repository,
    required this.snapshot,
    required this.readerId,
    required this.onChanged,
  });

  final FingerprintStation station;
  final FingerprintRepository repository;
  final FingerprintSnapshot snapshot;
  final String readerId;
  final Future<void> Function() onChanged;

  @override
  State<FingerprintRegisterPanel> createState() => _FingerprintRegisterPanelState();
}

class _FingerprintRegisterPanelState extends State<FingerprintRegisterPanel> {
  EnrolCandidates? _candidates;
  bool _loading = false;
  FingerprintPersonKind _kind = FingerprintPersonKind.student;
  bool _onlyUnregistered = false;
  final _search = TextEditingController();
  final _consent = TextEditingController();
  EnrolCandidate? _chosen;
  bool _agreed = false;
  int? _finger;
  bool _working = false;
  String? _notice;
  bool _noticeIsProblem = false;

  @override
  void initState() {
    super.initState();
    _loadPeople();
  }

  @override
  void dispose() {
    if (_working) unawaited(widget.station.reader.cancel().catchError((_) {}));
    _search.dispose();
    _consent.dispose();
    super.dispose();
  }

  void _say(String message, {bool problem = false}) {
    if (mounted) {
      setState(() {
        _notice = message;
        _noticeIsProblem = problem;
      });
    }
  }

  Future<void> _loadPeople() async {
    final api = widget.station.api;
    if (api == null) {
      _say('Registering fingerprints needs your school\'s server.', problem: true);
      return;
    }
    setState(() => _loading = true);
    try {
      final candidates = await api.people(widget.repository.membership);
      if (mounted) setState(() => _candidates = candidates);
    } on ApiOfflineException {
      _say('Registering fingerprints needs the internet. Connect, then try again.', problem: true);
    } on ApiException catch (error) {
      _say(error.message, problem: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  FingerprintPerson? _registration(EnrolCandidate candidate) =>
      widget.snapshot.person(candidate.kind, candidate.id);

  List<int> _freeFingers(FingerprintPerson? person) {
    final taken = {for (final finger in person?.fingers ?? const <FingerprintFinger>[]) finger.finger};
    return [for (final finger in _fingerOrder) if (!taken.contains(finger)) finger];
  }

  /// The finger chosen, or the first free one when that is taken now.
  int? _fingerFor(EnrolCandidate candidate) {
    final free = _freeFingers(_registration(candidate));
    return free.contains(_finger) ? _finger : free.firstOrNull;
  }

  void _choose(EnrolCandidate candidate) {
    final existing = _registration(candidate);
    setState(() {
      _chosen = candidate;
      _agreed = false;
      _notice = null;
      _consent.text = candidate.kind == FingerprintPersonKind.staff ? candidate.name : '';
      _finger = _freeFingers(existing).firstOrNull;
    });
  }

  Future<void> _enrol() async {
    final candidate = _chosen, api = widget.station.api;
    final finger = candidate == null ? null : _fingerFor(candidate);
    if (candidate == null || finger == null || api == null || _working) return;
    final existing = _registration(candidate);
    if (existing == null && (_consent.text.trim().isEmpty || !_agreed)) {
      _say(
        candidate.kind == FingerprintPersonKind.student
            ? 'Write the name of the parent or guardian who agreed, and tick that they agreed.'
            : 'Write who agreed, and tick that they agreed.',
        problem: true,
      );
      return;
    }
    setState(() {
      _working = true;
      _notice = null;
    });
    try {
      final template = await widget.station.reader.enrol();
      final person = await api.enrol(
        widget.repository.membership,
        readerId: widget.readerId,
        kind: candidate.kind,
        personId: candidate.id,
        finger: finger,
        template: template,
        consentFrom: _consent.text,
      );
      await widget.repository.keepPerson(person, kind: candidate.kind, personId: candidate.id);
      await widget.onChanged();
      final problem = await widget.station.refreshTemplates();
      if (!mounted) return;
      setState(() {
        _agreed = false;
        _finger = _freeFingers(person).firstOrNull;
      });
      _say(
        [
          '${fingerNames[finger]} registered for ${candidate.name}.',
          if (candidate.kind == FingerprintPersonKind.student) 'Their parents have been told.',
          if (!person.isFull) 'Registering a second finger helps if this one is cut or dirty.',
          ?problem,
        ].join(' '),
        problem: problem != null,
      );
    } on ReaderException catch (error) {
      if (!error.wasCancelled) _say(error.message, problem: true);
    } on ApiOfflineException {
      _say('The school could not be reached, so the finger was not registered. Try again when online.', problem: true);
    } on ApiException catch (error) {
      _say(error.message, problem: true);
    } finally {
      widget.station.clearPrompt();
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _remove(EnrolCandidate candidate, {FingerprintFinger? finger}) async {
    final api = widget.station.api;
    if (api == null || _working) return;
    final sure = await confirmFingerprintAction(
      context,
      title: finger == null ? 'Remove all of ${candidate.name}\'s fingerprints?' : 'Remove the ${finger.label.toLowerCase()}?',
      message: finger == null
          ? 'The reader will no longer recognise ${candidate.name}.'
              '${candidate.kind == FingerprintPersonKind.student ? ' Their parents are told.' : ''}'
          : 'The reader will no longer recognise this finger.',
      confirm: 'Remove',
    );
    if (!sure) return;
    setState(() => _working = true);
    try {
      final left = await api.remove(
        widget.repository.membership,
        kind: candidate.kind,
        personId: candidate.id,
        finger: finger?.finger,
      );
      await widget.repository.keepPerson(left, kind: candidate.kind, personId: candidate.id);
      await widget.onChanged();
      await widget.station.refreshTemplates();
      if (!mounted) return;
      setState(() => _finger = _freeFingers(left).firstOrNull);
      _say(left == null ? '${candidate.name}\'s fingerprints are removed.' : 'Removed.');
    } on ApiOfflineException {
      _say('The school could not be reached. Try again when online.', problem: true);
    } on ApiException catch (error) {
      _say(error.message, problem: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final candidates = _candidates;
    final all = candidates == null
        ? const <EnrolCandidate>[]
        : (_kind == FingerprintPersonKind.student ? candidates.students : candidates.staff);
    final words = _search.text.trim().toLowerCase();
    final matching = [
      for (final candidate in all)
        if ((words.isEmpty ||
                candidate.name.toLowerCase().contains(words) ||
                candidate.detail.toLowerCase().contains(words) ||
                candidate.id.toLowerCase().contains(words)) &&
            (!_onlyUnregistered || _registration(candidate) == null))
          candidate,
    ];
    final registeredCount = widget.snapshot.people.where((person) => person.kind == _kind).length;
    final chosen = _chosen;
    return FingerprintSection(
      title: 'Register fingers',
      children: [
        Text(
          'A pupil\'s finger is registered only when a parent or guardian has agreed; the parents are told '
          'and can have it removed in their app. Two fingers each is best.',
        ),
        if (_notice != null) ...[
          const SizedBox(height: 8),
          FingerprintNotice(message: _notice!, problem: _noticeIsProblem),
        ],
        if (chosen != null) ...[
          const SizedBox(height: 12),
          _chosenCard(context, chosen),
        ],
        const SizedBox(height: 12),
        SegmentedButton<FingerprintPersonKind>(
          key: const ValueKey('fingerprint-register-kind'),
          segments: const [
            ButtonSegment(value: FingerprintPersonKind.student, label: Text('Pupils')),
            ButtonSegment(value: FingerprintPersonKind.staff, label: Text('Staff')),
          ],
          selected: {_kind},
          onSelectionChanged: (chosen) => setState(() => _kind = chosen.first),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('fingerprint-register-search'),
          controller: _search,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            labelText: _kind == FingerprintPersonKind.student ? 'Find a pupil by name, class or ID' : 'Find a member of staff',
          ),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _onlyUnregistered,
          onChanged: (value) => setState(() => _onlyUnregistered = value ?? false),
          title: const Text('Only those not registered yet'),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        Text('$registeredCount registered so far.', style: text.bodySmall),
        if (_loading) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
        if (candidates == null && !_loading)
          TextButton.icon(
            onPressed: _loadPeople,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try again'),
          ),
        for (final candidate in matching.take(40))
          ListTile(
            key: ValueKey('fingerprint-candidate-${candidate.key}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            selected: candidate.key == chosen?.key,
            title: Text(candidate.name),
            subtitle: candidate.detail.isEmpty ? null : Text(candidate.detail),
            trailing: switch (_registration(candidate)?.fingers.length ?? 0) {
              0 => null,
              final count => Chip(label: Text('$count finger${count == 1 ? '' : 's'}')),
            },
            onTap: _working ? null : () => _choose(candidate),
          ),
        if (matching.length > 40)
          Text('Showing 40 of ${matching.length}. Type more of the name to find others.', style: text.bodySmall),
        if (candidates != null && matching.isEmpty) const Text('Nobody matches.'),
      ],
    );
  }

  Widget _chosenCard(BuildContext context, EnrolCandidate candidate) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final existing = _registration(candidate);
    final free = _freeFingers(existing);
    final finger = _fingerFor(candidate);
    final pupil = candidate.kind == FingerprintPersonKind.student;
    return Container(
      key: const ValueKey('fingerprint-chosen'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(candidate.name, style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: _working ? null : () => setState(() => _chosen = null),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
          if (candidate.detail.isNotEmpty) Text('${candidate.kind.label} · ${candidate.detail}'),
          if (existing != null) ...[
            const SizedBox(height: 8),
            for (final finger in existing.fingers)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.fingerprint_rounded),
                title: Text(finger.label),
                subtitle: Text(
                  [
                    if (finger.enrolledAt != null) 'registered ${fingerprintDate(finger.enrolledAt!)}',
                    if (finger.enrolledByName.isNotEmpty) 'by ${finger.enrolledByName}',
                  ].join(' '),
                ),
                trailing: IconButton(
                  tooltip: 'Remove this finger',
                  onPressed: _working ? null : () => _remove(candidate, finger: finger),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ),
            if (existing.consentFrom.isNotEmpty)
              Text(
                'Agreed by ${existing.consentFrom}'
                '${existing.consentAt == null ? '' : ' on ${fingerprintDate(existing.consentAt!)}'}.',
                style: text.bodySmall,
              ),
          ],
          const SizedBox(height: 8),
          if (existing != null && existing.isFull)
            const Text('Two fingers are registered. Remove one to register a different finger.')
          else ...[
            if (existing == null) ...[
              TextField(
                key: const ValueKey('fingerprint-consent-from'),
                controller: _consent,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: pupil ? 'Parent or guardian who agreed' : 'Who agreed',
                ),
              ),
              CheckboxListTile(
                key: const ValueKey('fingerprint-consent-agreed'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _agreed,
                onChanged: _working ? null : (value) => setState(() => _agreed = value ?? false),
                title: Text(
                  pupil
                      ? 'They agreed that the school keeps this pupil\'s fingerprint to record arriving and leaving. '
                          'They can have it removed at any time.'
                      : 'They agreed that the school keeps their fingerprint to record arriving and leaving. '
                          'They can remove it at any time.',
                ),
              ),
            ],
            Row(
              children: [
                const Text('Finger'),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButton<int>(
                    key: const ValueKey('fingerprint-finger'),
                    isExpanded: true,
                    value: finger,
                    onChanged: _working ? null : (value) => setState(() => _finger = value),
                    items: [
                      for (final finger in free) DropdownMenuItem(value: finger, child: Text(fingerNames[finger])),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (_working) ...[
              Text(
                widget.station.prompt ?? 'Place the finger flat on the reader.',
                key: const ValueKey('fingerprint-enrol-prompt'),
                style: text.titleSmall,
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => unawaited(widget.station.reader.cancel().catchError((_) {})),
                icon: const Icon(Icons.stop_rounded),
                label: const Text('Cancel'),
              ),
            ] else
              FilledButton.icon(
                key: const ValueKey('fingerprint-enrol'),
                onPressed: finger == null ? null : _enrol,
                icon: const Icon(Icons.fingerprint_rounded),
                label: Text('Register ${finger == null ? 'finger' : fingerNames[finger].toLowerCase()}'),
              ),
          ],
          if (existing != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              key: const ValueKey('fingerprint-remove-all'),
              onPressed: _working ? null : () => _remove(candidate),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: const Text('Remove all fingerprints'),
            ),
          ],
        ],
      ),
    );
  }
}
