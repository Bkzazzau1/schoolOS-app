import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../billing/presentation/premium_capability_notice.dart';
import '../../fingerprint/presentation/fingerprint_registration_card.dart';
import '../data/staff_clock_device.dart';
import '../data/staff_clock_repository.dart';
import '../domain/staff_clock_models.dart';
import 'gate_terminal_cards.dart';

/// Clocking in and out with the phone's own fingerprint, and - for school
/// leadership - who has clocked in today.
class StaffClockPage extends StatefulWidget {
  const StaffClockPage({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
    this.device,
    this.clock,
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final StaffClockDevice? device;
  final DateTime Function()? clock;

  @override
  State<StaffClockPage> createState() => _StaffClockPageState();
}

class _StaffClockPageState extends State<StaffClockPage>
    with SyncRefresh<StaffClockPage> {
  late final StaffClockRepository _repository;
  late final StaffClockDevice _device;
  StaffClockSnapshot? _snapshot;
  bool _busy = false;

  /// What happened on the last press, good or bad, in words.
  String? _said;
  bool _saidIsProblem = false;

  /// Whether that was about the school's location (shown in that card) or about clocking.
  bool _saidAboutPlace = false;

  /// Whether SkulGen has phone clock-in locked for this school (its free start is over and the
  /// plan is not paid). Only ever true while SkulGen has the locks switched on.
  bool _clockLocked = false;

  // The location card's unsaved choices.
  ClockPosition? _newSpot;
  int? _radius;
  String? _resumes;
  List<ClockWifi>? _wifi;

  @override
  void initState() {
    super.initState();
    _repository = StaffClockRepository(
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
      clock: widget.clock,
    );
    _device = widget.device ?? PhoneStaffClockDevice();
    _load();
  }

  @override
  void onSynced() => _load();

  Future<void> _load() async {
    final snapshot = await _repository.load();
    if (mounted) setState(() => _snapshot = snapshot);
  }

  void _say(String message, {bool problem = false, bool aboutPlace = false}) {
    if (!mounted) return;
    setState(() {
      _said = message;
      _saidIsProblem = problem;
      _saidAboutPlace = aboutPlace;
    });
  }

  Future<void> _press({required bool arriving}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _said = null;
    });
    try {
      final identity = await _device.confirmIdentity(
        arriving
            ? 'Confirm it is you to clock in'
            : 'Confirm it is you to clock out',
      );
      final check = identity.check;
      if (check == null) {
        _say(identity.problem ?? 'Not confirmed. Try again.', problem: true);
        return;
      }
      final where = await _device.position();
      final heard = await _device.wifiInRange();
      final phone = await _device.deviceId();
      if (arriving) {
        await _repository.clockIn(
          check: check,
          position: where.position,
          wifiHeard: heard,
          deviceId: phone,
        );
      } else {
        await _repository.clockOut(
          check: check,
          position: where.position,
          wifiHeard: heard,
          deviceId: phone,
        );
      }
      await _load();
      final press = arriving
          ? _snapshot?.today?.arrived
          : _snapshot?.today?.left;
      _say(
        [
          '${arriving ? 'Clocked in' : 'Clocked out'} at ${press?.time ?? 'now'}.',
          if (where.position == null)
            '${where.problem} Recorded without your position.',
        ].join(' '),
      );
      if (mounted) SyncScope.maybeOf(context)?.syncNow();
    } on StaffClockRefused catch (refused) {
      _say(refused.message, problem: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _useWhereIAm() async {
    setState(() => _busy = true);
    final where = await _device.position();
    if (!mounted) return;
    setState(() => _busy = false);
    final spot = where.position;
    if (spot == null) {
      _say(
        where.problem ?? 'The phone could not find its position.',
        problem: true,
        aboutPlace: true,
      );
    } else if ((spot.accuracyM ?? 0) > 100) {
      _say(
        'The phone is only sure of its position to within ${spot.accuracyM} m. Stand outside, in the open, and try again.',
        problem: true,
        aboutPlace: true,
      );
    } else {
      setState(() {
        _newSpot = spot;
        _said = null;
      });
    }
  }

  Future<void> _addWifi(List<ClockWifi> registered) async {
    setState(() => _busy = true);
    final heard = await _device.wifiInRange();
    if (!mounted) return;
    setState(() => _busy = false);
    if (heard == null) {
      _say(
        'This phone could not look for Wi-Fi. Turn on Wi-Fi and Location, then try again.',
        problem: true,
        aboutPlace: true,
      );
      return;
    }
    final known = {for (final router in registered) router.bssid};
    final fresh = heard
        .where((router) => !known.contains(router.bssid))
        .toList();
    if (fresh.isEmpty) {
      _say(
        'No other Wi-Fi is in range of this phone right now.',
        problem: true,
        aboutPlace: true,
      );
      return;
    }
    final picked = await showDialog<ClockWifi>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Which one is the school\'s?'),
        children: [
          for (final router in fresh)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(router),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.wifi_rounded),
                title: Text(router.label),
                subtitle: Text(
                  [
                    router.strength,
                    'Router ${router.bssid}',
                  ].where((part) => part.isNotEmpty).join(' · '),
                ),
              ),
            ),
        ],
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        _wifi = [...registered, picked];
        _said = null;
      });
    }
  }

  Future<void> _pickResumption(String current) async {
    final parts = current.split(':');
    final picked = await showTimePicker(
      context: context,
      helpText: 'When does the working day start?',
      initialTime: parts.length == 2
          ? TimeOfDay(
              hour: int.tryParse(parts[0]) ?? 7,
              minute: int.tryParse(parts[1]) ?? 30,
            )
          : const TimeOfDay(hour: 7, minute: 30),
    );
    if (picked != null && mounted) {
      setState(
        () => _resumes =
            '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}',
      );
    }
  }

  Future<void> _savePlace() async {
    final current = _snapshot?.place;
    final lat = _newSpot?.lat ?? current?.lat,
        lng = _newSpot?.lng ?? current?.lng;
    if (lat == null || lng == null) return;
    try {
      await _repository.savePlace(
        StaffClockPlace(
          lat: lat,
          lng: lng,
          radiusM: _radius ?? current?.radiusM ?? 200,
          resumesAt: _resumes ?? current?.resumesAt ?? '',
          wifi: _wifi ?? current?.wifi ?? const [],
        ),
      );
      setState(() {
        _newSpot = null;
        _radius = null;
        _resumes = null;
        _wifi = null;
      });
      await _load();
      _say('School location saved.', aboutPlace: true);
      if (mounted) SyncScope.maybeOf(context)?.syncNow();
    } on StaffClockRefused catch (refused) {
      _say(refused.message, problem: true, aboutPlace: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          snapshot?.canClock == false ? 'Staff clock-in' : 'Clock in',
        ),
      ),
      body: snapshot == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (snapshot.canClock) _todayCard(context, snapshot),
                if (snapshot.canClock) _myDaysCard(context, snapshot),
                if (snapshot.seesEveryone) _everyoneCard(context, snapshot),
                if (snapshot.seesEveryone) _monthCard(context, snapshot),
                if (snapshot.canSetPlace) _placeCard(context, snapshot),
                GateTerminalCards(
                  localDatabase: widget.localDatabase,
                  schoolSession: widget.schoolSession,
                  clock: widget.clock,
                ),
                // Staff may also clock in at the school's fingerprint reader; theirs is removable here.
                if (LocalDatabase.blockDemoSeeds)
                  FingerprintRegistrationCard.own(
                    membership: widget.membership,
                    localDatabase: widget.localDatabase,
                    schoolSession: widget.schoolSession,
                    padding: const EdgeInsets.only(top: 12),
                  ),
              ],
            ),
    );
  }

  Widget _saidBanner(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            _saidIsProblem
                ? Icons.error_outline_rounded
                : Icons.check_circle_outline_rounded,
            size: 20,
            color: _saidIsProblem ? scheme.error : scheme.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _said!,
              style: TextStyle(color: _saidIsProblem ? scheme.error : null),
            ),
          ),
        ],
      ),
    );
  }

  Widget _todayCard(BuildContext context, StaffClockSnapshot snapshot) {
    final text = Theme.of(context).textTheme;
    final today = snapshot.today;
    final String headline;
    final String detail;
    if (today == null) {
      headline = 'Not clocked in today';
      detail = kIsWeb
          ? 'Press the button when you are at school. Allow the browser to use your location when it asks.'
          : snapshot.place == null
          ? 'Press the button and confirm with this phone\'s fingerprint.'
          : snapshot.place!.checksWifi
          ? 'Press the button at school, with this phone\'s Wi-Fi switched on, and confirm with your fingerprint. '
                'The school checks that its Wi-Fi is in range. You do not need the Wi-Fi password.'
          : 'Press the button at school and confirm with this phone\'s fingerprint.';
    } else if (today.left == null) {
      headline = 'Clocked in at ${today.arrived.time}';
      detail = today.arrived.placeLabel;
    } else {
      headline = 'Day complete';
      detail = 'In ${today.arrived.time} · Out ${today.left!.time}';
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(snapshot.todayDate, style: text.labelLarge),
            const SizedBox(height: 4),
            Text(
              headline,
              style: text.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(detail),
            if (today != null && !today.confirmed) ...[
              const SizedBox(height: 4),
              Text(
                kIsWeb
                    ? 'Saved here. It reaches the school as soon as there is a connection.'
                    : 'Saved on this phone. It reaches the school when the phone is online.',
                style: text.bodySmall,
              ),
            ],
            if (today != null)
              for (final note in today.notesFor(snapshot.place))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text('• $note', style: text.bodySmall),
                ),
            const SizedBox(height: 16),
            if (today?.left == null)
              PremiumCapabilityNotice(
                schoolId: widget.membership.schoolId,
                code: 'staff_phone_clock_in',
                featureLabel: 'Clocking in with the phone',
                onStatus: (enforced, available) {
                  final locked = enforced && !available;
                  if (mounted && locked != _clockLocked) setState(() => _clockLocked = locked);
                },
              ),
            if (today?.left == null)
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _busy || _clockLocked
                      ? null
                      : () => _press(arriving: today == null),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          kIsWeb
                              ? Icons.login_rounded
                              : Icons.fingerprint_rounded,
                        ),
                  label: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(today == null ? 'Clock in' : 'Clock out'),
                  ),
                ),
              ),
            if (_said != null && !_saidAboutPlace) _saidBanner(context),
            const SizedBox(height: 16),
            Text(
              kIsWeb ? staffClockWebNote : staffClockPrivacyNote,
              style: text.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _myDaysCard(BuildContext context, StaffClockSnapshot snapshot) {
    final earlier = snapshot.myDays
        .where((day) => day.date != snapshot.todayDate)
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your recent days',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (earlier.isEmpty)
              const Text('No earlier days yet.')
            else
              for (final day in earlier)
                _dayTile(context, day, snapshot.place, title: day.date),
          ],
        ),
      ),
    );
  }

  Widget _dayTile(
    BuildContext context,
    StaffClockDay day,
    StaffClockPlace? place, {
    required String title,
    String? under,
  }) {
    final notes = day.notesFor(place);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(title),
      subtitle: Text(
        [
          if (under != null) under,
          'In ${day.arrived.time}${day.left == null ? '' : ' · Out ${day.left!.time}'}',
          ...notes,
        ].join('\n'),
      ),
      isThreeLine: under != null || notes.isNotEmpty,
      trailing: notes.isEmpty
          ? null
          : Icon(
              Icons.flag_outlined,
              size: 20,
              color: Theme.of(context).colorScheme.tertiary,
            ),
    );
  }

  Widget _everyoneCard(BuildContext context, StaffClockSnapshot snapshot) {
    final text = Theme.of(context).textTheme;
    final people = snapshot.everyoneToday;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Staff clocked in today', style: text.titleMedium),
            const SizedBox(height: 4),
            Text(
              people.isEmpty
                  ? 'Nobody has clocked in yet today.'
                  : '${people.length} clocked in · ${people.where((day) => day.left != null).length} clocked out',
            ),
            for (final day in people)
              _dayTile(
                context,
                day,
                snapshot.place,
                title: day.name.isEmpty ? 'Staff member' : day.name,
                under: day.roleLabel,
              ),
            const SizedBox(height: 8),
            Text(staffClockReviewRule, style: text.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _monthCard(BuildContext context, StaffClockSnapshot snapshot) {
    if (snapshot.month.isEmpty) return const SizedBox.shrink();
    final hasStartTime = (snapshot.place?.resumesAt ?? '').isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('This month', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            for (final line in snapshot.month)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(line.name),
                subtitle: Text(
                  [
                    line.roleLabel,
                    '${line.days} day${line.days == 1 ? '' : 's'} clocked in',
                    if (hasStartTime)
                      '${line.lateDays} after ${snapshot.place!.resumesAt}',
                    if (line.awayDays > 0) '${line.awayDays} away from school',
                  ].join(' · '),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _placeCard(BuildContext context, StaffClockSnapshot snapshot) {
    final text = Theme.of(context).textTheme;
    final place = snapshot.place;
    final radius = _radius ?? place?.radiusM ?? 200;
    final resumes = _resumes ?? place?.resumesAt ?? '';
    final wifi = _wifi ?? place?.wifi ?? const <ClockWifi>[];
    final changed =
        _newSpot != null ||
        _radius != null ||
        _resumes != null ||
        _wifi != null;
    final hasSpot = _newSpot != null || place != null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Where the school is', style: text.titleMedium),
            const SizedBox(height: 4),
            Text(
              _newSpot != null
                  ? 'New spot taken from this phone. Save to use it.'
                  : place == null
                  ? 'Not set. Until it is, clock-ins are recorded without saying whether the person was at school.'
                  : 'Set${place.setByName.isEmpty ? '' : ' by ${place.setByName}'}. '
                        'A clock-in within ${clockDistanceLabel(place.radiusM)} counts as at school.',
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _busy ? null : _useWhereIAm,
              icon: const Icon(Icons.my_location_rounded),
              label: Text(
                hasSpot
                    ? 'Move it to where I am standing'
                    : 'Set it to where I am standing',
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Expanded(child: Text('Counts as at school within')),
                DropdownButton<int>(
                  value: StaffClockPlace.radiusChoices.contains(radius)
                      ? radius
                      : 200,
                  onChanged: (value) => setState(() => _radius = value),
                  items: [
                    for (final choice in StaffClockPlace.radiusChoices)
                      DropdownMenuItem(
                        value: choice,
                        child: Text(clockDistanceLabel(choice)),
                      ),
                  ],
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    resumes.isEmpty
                        ? 'Working day starts: not set'
                        : 'Working day starts at $resumes',
                  ),
                ),
                TextButton(
                  onPressed: () => _pickResumption(resumes),
                  child: Text(resumes.isEmpty ? 'Set' : 'Change'),
                ),
              ],
            ),
            const Divider(height: 24),
            Text('The school\'s Wi-Fi', style: text.titleSmall),
            const SizedBox(height: 4),
            Text(
              wifi.isEmpty
                  ? 'Not set. Add the school\'s router and every clock-in is checked against it: the phone must be in '
                        'range of that exact router. Staff do not need its password, and the router does not need internet.'
                  : 'Every clock-in is checked for ${wifi.length == 1 ? 'this router' : 'one of these routers'} being in range. '
                        'A different router with the same name does not count.',
              style: text.bodySmall,
            ),
            for (final router in wifi)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.wifi_rounded),
                title: Text(router.label),
                subtitle: Text('Router ${router.bssid}'),
                trailing: IconButton(
                  tooltip: 'Remove ${router.label}',
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => setState(
                    () => _wifi = wifi
                        .where((item) => item.bssid != router.bssid)
                        .toList(),
                  ),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _addWifi(wifi),
              icon: const Icon(Icons.wifi_find_rounded),
              label: const Text('Add a Wi-Fi this phone can hear'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: changed && hasSpot ? _savePlace : null,
              child: const Text('Save'),
            ),
            if (_said != null && _saidAboutPlace) _saidBanner(context),
            if (!hasSpot)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Stand at the school with this phone and set the location first.',
                  style: text.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
