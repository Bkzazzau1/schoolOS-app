import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../domain/staff_clock_models.dart';

class StaffClockRefused implements Exception {
  const StaffClockRefused(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Staff clocking in and out from their own phone. Each day is one record,
/// named for the person and the day, saved on the phone first and sent to the
/// school's server when there is a connection - so it works at a gate with no
/// signal. The server then says whose it is, when it arrived, and how far the
/// phone was from the school; nothing here is the final word on any of those.
class StaffClockRepository {
  StaffClockRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    DateTime Function()? clock,
  })  : _db = localDatabase,
        _session = schoolSession,
        _clock = clock ?? DateTime.now;

  static const dayEntityType = 'staff_clock_day';
  static const placeEntityType = 'staff_clock_place';
  static const placeId = 'school';

  final LocalDatabase _db;
  final SchoolSessionController _session;
  final DateTime Function() _clock;

  static String dateOf(DateTime moment) =>
      '${moment.year}-${moment.month.toString().padLeft(2, '0')}-${moment.day.toString().padLeft(2, '0')}';

  Future<StaffClockPlace?> place() async {
    final membership = _session.requireActiveMembership();
    final stored = await _db.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: placeEntityType,
      entityId: placeId,
    );
    return StaffClockPlace.maybeFromJson(stored?.payload);
  }

  Future<StaffClockSnapshot> load() async {
    final membership = _session.requireActiveMembership();
    final now = _clock();
    final todayDate = dateOf(now);
    final seesEveryone = staffClockRoleSeesEveryone(membership.role);
    final place = await this.place();

    final stored = await _db.getLocalRecords(tenantId: membership.schoolId, entityType: dayEntityType);
    final days = <StaffClockDay>[];
    for (final record in stored) {
      // A day made on this phone has no name on it until the server has seen it.
      final mine = record.entityId.startsWith('${membership.id}_');
      final day = StaffClockDay.maybeFromJson(
        {
          ...record.payload,
          if (mine) 'membershipId': membership.id,
        },
        confirmed: record.serverVersion != null && !record.isDirty,
      );
      if (day != null) days.add(day);
    }

    final myDays = days.where((day) => day.membershipId == membership.id).toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final everyoneToday = seesEveryone
        ? (days.where((day) => day.date == todayDate).toList()..sort((a, b) => a.arrived.at.compareTo(b.arrived.at)))
        : const <StaffClockDay>[];

    return StaffClockSnapshot(
      todayDate: todayDate,
      canClock: staffClockRoleClocks(membership.role),
      seesEveryone: seesEveryone,
      canSetPlace: staffClockRoleSetsPlace(membership.role),
      today: myDays.where((day) => day.date == todayDate).firstOrNull,
      myDays: myDays.take(31).toList(),
      place: place,
      everyoneToday: everyoneToday,
      month: seesEveryone ? _month(days, todayDate.substring(0, 7), place) : const [],
    );
  }

  List<StaffClockMonthLine> _month(List<StaffClockDay> days, String month, StaffClockPlace? place) {
    final byPerson = <String, List<StaffClockDay>>{};
    for (final day in days) {
      if (day.date.startsWith(month)) byPerson.putIfAbsent(day.membershipId, () => []).add(day);
    }
    final lines = [
      for (final own in byPerson.values)
        StaffClockMonthLine(
          name: own.first.name.isEmpty ? 'Staff member' : own.first.name,
          roleLabel: own.first.roleLabel,
          days: own.length,
          lateDays: own.where((day) => day.lateFor(place)).length,
          awayDays: own.where((day) => day.arrived.atSchool == false).length,
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return lines;
  }

  Map<String, Object?> _press(
    String which,
    DateTime at,
    ClockCheck check,
    ClockPosition? position,
    StaffClockPlace? place,
    List<ClockWifi>? wifiHeard,
    String deviceId,
  ) =>
      {
        '${which}At': at.toUtc().toIso8601String(),
        '${which}VerifiedBy': check.wire,
        '${which}Place': position?.toJson(),
        // Every router the phone could hear. The server says whether the school's
        // was one of them and keeps only that answer. Null: the phone could not look.
        '${which}WifiHeard': wifiHeard == null
            ? null
            : [for (final router in wifiHeard.take(60)) {'bssid': router.bssid, 'level': router.level}],
        '${which}Device': deviceId,
        // The phone's own working-out, shown until the server replaces it with its own.
        '${which}DistanceM': position == null || place == null ? null : place.metresFrom(position),
        '${which}AtSchool': position == null || place == null ? null : place.holds(position),
      };

  Future<void> clockIn({
    required ClockCheck check,
    ClockPosition? position,
    List<ClockWifi>? wifiHeard,
    String deviceId = '',
  }) async {
    final membership = _session.requireActiveMembership();
    if (!staffClockRoleClocks(membership.role)) {
      throw const StaffClockRefused('This login does not clock in.');
    }
    final now = _clock();
    final date = dateOf(now);
    final id = '${membership.id}_$date';
    final existing = await _db.getLocalRecord(tenantId: membership.schoolId, entityType: dayEntityType, entityId: id);
    if (existing != null) throw const StaffClockRefused('You have already clocked in today.');

    final payload = <String, Object?>{
      'id': id,
      'date': date,
      ..._press('in', now, check, position, await place(), wifiHeard, deviceId),
    };
    await _save(id, payload, existing: null);
  }

  Future<void> clockOut({
    required ClockCheck check,
    ClockPosition? position,
    List<ClockWifi>? wifiHeard,
    String deviceId = '',
  }) async {
    final membership = _session.requireActiveMembership();
    final now = _clock();
    final id = '${membership.id}_${dateOf(now)}';
    final existing = await _db.getLocalRecord(tenantId: membership.schoolId, entityType: dayEntityType, entityId: id);
    if (existing == null) throw const StaffClockRefused('Clock in first.');
    if (existing.payload['outAt'] != null) throw const StaffClockRefused('You have already clocked out today.');

    final payload = <String, Object?>{
      ...existing.payload,
      ..._press('out', now, check, position, await place(), wifiHeard, deviceId),
    };
    await _save(id, payload, existing: existing);
  }

  Future<void> _save(String id, Map<String, Object?> payload, {required LocalRecord? existing}) async {
    final membership = _session.requireActiveMembership();
    await _db.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: dayEntityType,
      entityId: id,
      payload: payload,
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await _db.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: dayEntityType,
      entityId: id,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: payload,
      baseVersion: existing?.serverVersion,
    );
  }

  Future<void> savePlace(StaffClockPlace place) async {
    final membership = _session.requireActiveMembership();
    if (!staffClockRoleSetsPlace(membership.role)) {
      throw const StaffClockRefused('Only the owner or the administrator sets the school\'s location.');
    }
    final existing = await _db.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: placeEntityType,
      entityId: placeId,
    );
    final payload = place.toJson();
    await _db.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: placeEntityType,
      entityId: placeId,
      payload: payload,
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await _db.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: placeEntityType,
      entityId: placeId,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: payload,
      baseVersion: existing?.serverVersion,
    );
  }
}
