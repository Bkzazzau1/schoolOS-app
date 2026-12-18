import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../domain/gate_terminal_models.dart';
import '../domain/staff_clock_models.dart';
import 'staff_clock_repository.dart';

/// The school's gate terminals as the app sees them. The terminals talk to
/// the school's server by themselves; the app registers them, keeps the list
/// of who has which number, and reads what they recorded.
class GateTerminalRepository {
  GateTerminalRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    DateTime Function()? clock,
  })  : _db = localDatabase,
        _session = schoolSession,
        _clock = clock ?? DateTime.now;

  static const terminalEntityType = 'staff_gate_terminal';
  static const numbersEntityType = 'staff_gate_numbers';
  static const dayEntityType = 'staff_gate_day';
  static const statusEntityType = 'staff_gate_status';
  static const schoolId = 'school';
  static const maxTerminals = 10;

  static final _serial = RegExp(r'^[A-Z0-9]{4,32}$');
  static final _number = RegExp(r'^[1-9][0-9]{0,8}$');

  final LocalDatabase _db;
  final SchoolSessionController _session;
  final DateTime Function() _clock;

  Future<GateSnapshot> load() async {
    final membership = _session.requireActiveMembership();
    final tenant = membership.schoolId;
    final today = StaffClockRepository.dateOf(_clock());
    final seesEveryone = staffClockRoleSeesEveryone(membership.role);

    final numbersRecord = await _db.getLocalRecord(tenantId: tenant, entityType: numbersEntityType, entityId: schoolId);
    final numbers = GateNumber.listFromJson(numbersRecord?.payload['numbers']);
    final status = (await _db.getLocalRecord(tenantId: tenant, entityType: statusEntityType, entityId: schoolId))?.payload;
    final heard = status?['terminals'];

    final terminals = <GateTerminal>[];
    for (final record in await _db.getLocalRecords(tenantId: tenant, entityType: terminalEntityType)) {
      final said = heard is Map ? heard[record.entityId] : null;
      DateTime? moment(String key) =>
          said is Map ? DateTime.tryParse(said[key] as String? ?? '')?.toLocal() : null;
      terminals.add(
        GateTerminal(
          serial: record.entityId,
          name: record.payload['name'] as String? ?? '',
          lastHeardAt: moment('lastHeardAt'),
          lastPunchAt: moment('lastPunchAt'),
          clockAhead: said is Map && said['clockAhead'] == true,
          confirmed: record.serverVersion != null && !record.isDirty,
        ),
      );
    }
    terminals.sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));

    final days = <GateDay>[];
    for (final record in await _db.getLocalRecords(tenantId: tenant, entityType: dayEntityType)) {
      final day = GateDay.maybeFromJson(record.payload);
      if (day != null) days.add(day);
    }
    final mine = days.where((day) => day.membershipId == membership.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final everyoneToday = seesEveryone
        ? (days.where((day) => day.date == today).toList()..sort((a, b) => a.arrived.at.compareTo(b.arrived.at)))
        : const <GateDay>[];

    // Clocked in on a phone today, never seen at the gate: worth a look.
    final phoneOnly = <StaffClockDay>[];
    if (seesEveryone && terminals.isNotEmpty) {
      final seen = {for (final day in everyoneToday) day.membershipId};
      for (final record in await _db.getLocalRecords(tenantId: tenant, entityType: StaffClockRepository.dayEntityType)) {
        final day = StaffClockDay.maybeFromJson(record.payload);
        if (day != null && day.date == today && !seen.contains(day.membershipId)) phoneOnly.add(day);
      }
      phoneOnly.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    final unmatched = status?['unmatched'];
    return GateSnapshot(
      todayDate: today,
      clocks: staffClockRoleClocks(membership.role),
      seesEveryone: seesEveryone,
      canManage: staffClockRoleSetsPlace(membership.role),
      myNumber: numbers.where((item) => item.membershipId == membership.id).firstOrNull?.number,
      myToday: mine.where((day) => day.date == today).firstOrNull,
      myDays: mine.where((day) => day.date != today).take(14).toList(),
      everyoneToday: everyoneToday,
      phoneOnlyToday: phoneOnly,
      terminals: terminals,
      numbers: seesEveryone ? numbers : const [],
      numbersConfirmed: numbersRecord == null || !numbersRecord.isDirty,
      unmatched: [
        if (unmatched is List)
          for (final item in unmatched)
            if (item is Map && item['number'] is String)
              GateUnmatched(number: item['number'] as String, count: (item['count'] as num?)?.toInt() ?? 1),
      ],
    );
  }

  void _requireManager() {
    if (!staffClockRoleSetsPlace(_session.requireActiveMembership().role)) {
      throw const StaffClockRefused('Only the owner or the administrator sets up the gate terminals.');
    }
  }

  /// Register a terminal by the serial number printed on it.
  Future<void> addTerminal({required String serial, String name = ''}) async {
    _requireManager();
    final membership = _session.requireActiveMembership();
    final id = serial.replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (!_serial.hasMatch(id)) {
      throw const StaffClockRefused(
        'Type the serial number exactly as it is printed on the terminal: letters and numbers only.',
      );
    }
    final listed = await _db.getLocalRecords(tenantId: membership.schoolId, entityType: terminalEntityType);
    if (listed.any((record) => record.entityId == id)) {
      throw const StaffClockRefused('That terminal is already on the list.');
    }
    if (listed.length >= maxTerminals) {
      throw const StaffClockRefused('A school can register up to $maxTerminals terminals.');
    }
    final payload = <String, Object?>{'id': id, 'name': name.trim().replaceAll(RegExp(r'\s+'), ' ')};
    await _db.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: terminalEntityType,
      entityId: id,
      payload: payload,
      isDirty: true,
    );
    await _db.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: terminalEntityType,
      entityId: id,
      operation: SyncOperation.create,
      payload: payload,
    );
  }

  /// Take a terminal off the list. Whatever it sends afterwards is refused.
  Future<void> removeTerminal(String serial) async {
    _requireManager();
    final membership = _session.requireActiveMembership();
    final existing = await _db.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: terminalEntityType,
      entityId: serial,
    );
    if (existing == null) return;
    await _db.deleteLocalRecord(tenantId: membership.schoolId, entityType: terminalEntityType, entityId: serial);
    await _db.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: terminalEntityType,
      entityId: serial,
      operation: SyncOperation.delete,
      payload: const {},
      baseVersion: existing.serverVersion,
    );
  }

  /// Change one person's number, to match what the terminal already has them under.
  Future<void> setNumber({required String membershipId, required String number}) async {
    _requireManager();
    final membership = _session.requireActiveMembership();
    final existing = await _db.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: numbersEntityType,
      entityId: schoolId,
    );
    if (existing == null || existing.serverVersion == null) {
      throw const StaffClockRefused('The staff numbers have not arrived from the school\'s server yet. Try again shortly.');
    }
    final wanted = number.trim().replaceFirst(RegExp(r'^0+'), '');
    if (!_number.hasMatch(wanted)) {
      throw const StaffClockRefused('A terminal number is 1 to 9 digits, and not zero.');
    }
    final numbers = GateNumber.listFromJson(existing.payload['numbers']);
    final other = numbers.where((item) => item.number == wanted && item.membershipId != membershipId).firstOrNull;
    if (other != null) {
      throw StaffClockRefused('Number $wanted is already ${other.name.isEmpty ? 'somebody else' : other.name}\'s.');
    }
    final payload = <String, Object?>{
      ...existing.payload,
      'numbers': [
        for (final item in numbers)
          item.membershipId == membershipId
              ? GateNumber(membershipId: item.membershipId, name: item.name, role: item.role, number: wanted).toJson()
              : item.toJson(),
      ],
    };
    await _db.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: numbersEntityType,
      entityId: schoolId,
      payload: payload,
      serverVersion: existing.serverVersion,
      isDirty: true,
    );
    await _db.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: numbersEntityType,
      entityId: schoolId,
      operation: SyncOperation.update,
      payload: payload,
      baseVersion: existing.serverVersion,
    );
  }
}
