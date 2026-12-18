import 'dart:math' as math;

import '../../../shared/models/school_membership.dart';

/// How the phone made sure the right person was holding it.
enum ClockCheck {
  biometric('biometric', 'Fingerprint'),
  deviceLock('device_lock', 'Phone screen lock'),

  /// The website: the person is signed in, but a browser has no fingerprint
  /// check to make. Always flagged.
  web('web', 'Website, signed in only');

  const ClockCheck(this.wire, this.label);
  final String wire;
  final String label;

  static ClockCheck? fromWire(Object? value) {
    for (final item in values) {
      if (item.wire == value) return item;
    }
    return null;
  }
}

/// Where the phone was, once, at the moment of a press.
class ClockPosition {
  const ClockPosition({required this.lat, required this.lng, this.accuracyM, this.mocked = false});

  final double lat;
  final double lng;
  final int? accuracyM;

  /// The phone says this position came from a fake-location app, not its GPS.
  final bool mocked;

  Map<String, Object?> toJson() => {'lat': lat, 'lng': lng, 'accuracyM': accuracyM, 'mocked': mocked};
}

/// A Wi-Fi router, known by its hardware address. A home router or a phone
/// hotspot can copy a network's name; it does not have the same address.
class ClockWifi {
  const ClockWifi({required this.bssid, this.name = '', this.level});

  final String bssid;
  final String name;

  /// Signal strength in dBm when the phone heard it (nearer to 0 is stronger).
  final int? level;

  String get label => name.isEmpty ? 'Hidden network' : name;

  String get strength => switch (level) {
        null => '',
        >= -60 => 'Strong signal',
        >= -75 => 'Fair signal',
        _ => 'Weak signal',
      };

  Map<String, Object?> toJson() => {'bssid': bssid, 'name': name};

  static List<ClockWifi> listFromJson(Object? raw) => [
        if (raw is List)
          for (final item in raw)
            if (item is Map && item['bssid'] is String)
              ClockWifi(bssid: item['bssid'] as String, name: item['name'] as String? ?? ''),
      ];
}

/// Where the school is, how near counts as being there, and when the day starts.
class StaffClockPlace {
  const StaffClockPlace({
    required this.lat,
    required this.lng,
    required this.radiusM,
    this.resumesAt = '',
    this.setByName = '',
    this.wifi = const [],
    this.checksWifi = false,
  });

  /// The school's own routers. Only school leadership is sent this list.
  final List<ClockWifi> wifi;

  /// Whether the school checks for its Wi-Fi at each press. Staff are told
  /// that much, and not which router it is.
  final bool checksWifi;

  final double lat;
  final double lng;
  final int radiusM;

  /// "07:30", or empty when the school has not said when work starts.
  final String resumesAt;
  final String setByName;

  static const radiusChoices = [100, 200, 300, 500, 1000];

  int metresFrom(ClockPosition position) => metresBetween(lat, lng, position.lat, position.lng);

  /// The same allowance the server makes for a phone's own stated uncertainty.
  bool holds(ClockPosition position) =>
      metresFrom(position) <= radiusM + math.min(position.accuracyM ?? 0, 150);

  static StaffClockPlace? maybeFromJson(Map<String, Object?>? json) {
    final lat = json?['lat'], lng = json?['lng'], radius = json?['radiusM'];
    if (lat is! num || lng is! num || radius is! num) return null;
    return StaffClockPlace(
      lat: lat.toDouble(),
      lng: lng.toDouble(),
      radiusM: radius.toInt(),
      resumesAt: json?['resumesAt'] as String? ?? '',
      setByName: json?['setByName'] as String? ?? '',
      wifi: ClockWifi.listFromJson(json?['wifi']),
      checksWifi: json?['checksWifi'] == true || ClockWifi.listFromJson(json?['wifi']).isNotEmpty,
    );
  }

  Map<String, Object?> toJson() => {
        'id': 'school',
        'lat': lat,
        'lng': lng,
        'radiusM': radiusM,
        'resumesAt': resumesAt,
        'wifi': [for (final router in wifi) router.toJson()],
      };
}

int metresBetween(double lat1, double lng1, double lat2, double lng2) {
  double rad(double degrees) => degrees * math.pi / 180;
  final a = math.pow(math.sin(rad(lat2 - lat1) / 2), 2) +
      math.cos(rad(lat1)) * math.cos(rad(lat2)) * math.pow(math.sin(rad(lng2 - lng1) / 2), 2);
  return (6371000 * 2 * math.asin(math.min(1.0, math.sqrt(a)))).round();
}

String clockDistanceLabel(int metres) =>
    metres < 1000 ? '$metres m' : '${(metres / 1000).toStringAsFixed(metres < 10000 ? 1 : 0)} km';

/// One press of the button: arriving or leaving.
class StaffClockPress {
  const StaffClockPress({
    required this.at,
    required this.check,
    this.atSchool,
    this.distanceM,
    this.sentLate = false,
    this.wifi,
    this.mocked = false,
    this.newDevice = false,
    this.sharedWith = '',
  });

  /// The server's answer about the school Wi-Fi: 'seen', 'not_seen',
  /// 'not_checked', or null when the school has registered none (or the
  /// server has not answered yet).
  final String? wifi;

  /// A fake-location app was supplying the phone's position.
  final bool mocked;

  /// Not the phone this person clocked with last time.
  final bool newDevice;

  /// Whoever else clocked with this same phone today, or empty.
  final String sharedWith;

  /// In the phone's own time zone.
  final DateTime at;
  final ClockCheck? check;

  /// Null when the phone gave no position or the school has set no place.
  final bool? atSchool;
  final int? distanceM;

  /// Made offline and delivered to the school's server well after [at].
  final bool sentLate;

  String get time {
    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    return '$hour:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'am' : 'pm'}';
  }

  String get placeLabel {
    if (atSchool == true) return 'At school';
    if (atSchool == false) {
      return distanceM == null ? 'Away from school' : '${clockDistanceLabel(distanceM!)} from school';
    }
    return 'Place not checked';
  }

  static StaffClockPress? maybeFromJson(Map<String, Object?> json, String which) {
    final at = DateTime.tryParse(json['${which}At'] as String? ?? '');
    if (at == null) return null;
    final distance = json['${which}DistanceM'];
    return StaffClockPress(
      at: at.toLocal(),
      check: ClockCheck.fromWire(json['${which}VerifiedBy']),
      atSchool: json['${which}AtSchool'] as bool?,
      distanceM: distance is num ? distance.toInt() : null,
      sentLate: json['${which}SentLate'] == true,
      wifi: json['${which}Wifi'] as String?,
      mocked: json['${which}Mocked'] == true,
      newDevice: json['${which}NewDevice'] == true,
      sharedWith: json['${which}SharedWith'] as String? ?? '',
    );
  }
}

/// One person's working day.
class StaffClockDay {
  const StaffClockDay({
    required this.id,
    required this.membershipId,
    required this.name,
    required this.role,
    required this.date,
    required this.arrived,
    this.left,
    this.confirmed = true,
  });

  final String id;
  final String membershipId;
  final String name;
  final String role;

  /// "2026-09-14", the phone's own calendar day.
  final String date;
  final StaffClockPress arrived;
  final StaffClockPress? left;

  /// False while the record is still waiting to reach the school's server.
  final bool confirmed;

  String get roleLabel => switch (role) {
        'accountant' => 'Finance Officer',
        '' => 'Staff',
        _ => '${role[0].toUpperCase()}${role.substring(1)}',
      };

  /// Whether the arrival was after the time the school says work starts.
  /// Never true when the school has set no time: nothing is assumed.
  bool lateFor(StaffClockPlace? place) {
    final parts = (place?.resumesAt ?? '').split(':');
    if (parts.length != 2) return false;
    final hour = int.tryParse(parts[0]), minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return false;
    return arrived.at.hour * 60 + arrived.at.minute > hour * 60 + minute;
  }

  /// What a person reviewing the day should notice, in plain words.
  List<String> notesFor(StaffClockPlace? place) => [
        if (lateFor(place)) 'After ${place!.resumesAt}',
        ..._pressNotes(arrived, 'Clocked in', place),
        if (left != null) ..._pressNotes(left!, 'Clocked out', place),
      ];

  static List<String> _pressNotes(StaffClockPress press, String did, StaffClockPlace? place) => [
        if (press.wifi == 'not_seen') '$did away from the school Wi-Fi',
        if (press.wifi == 'not_checked') '$did without checking for the school Wi-Fi',
        if (press.atSchool == false) '$did ${press.placeLabel}',
        if (press.atSchool == null && place != null) '$did with no position',
        if (press.mocked) '$did with a fake-location app on',
        if (press.sharedWith.isNotEmpty) '$did on the same phone as ${press.sharedWith}',
        if (press.newDevice) '$did on a different phone from last time',
        if (press.sentLate) '$did offline, time is the phone\'s own',
        if (press.check == ClockCheck.deviceLock) '$did with screen lock, not fingerprint',
        if (press.check == ClockCheck.web) '$did on the website, with no fingerprint check',
      ];

  static StaffClockDay? maybeFromJson(Map<String, Object?> json, {bool confirmed = true}) {
    final arrived = StaffClockPress.maybeFromJson(json, 'in');
    final date = json['date'] as String? ?? '';
    if (arrived == null || date.isEmpty) return null;
    return StaffClockDay(
      id: json['id'] as String? ?? '',
      membershipId: json['membershipId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      role: json['role'] as String? ?? '',
      date: date,
      arrived: arrived,
      left: StaffClockPress.maybeFromJson(json, 'out'),
      confirmed: confirmed,
    );
  }
}

/// A person's month, counted from their own days and nothing else.
class StaffClockMonthLine {
  const StaffClockMonthLine({
    required this.name,
    required this.roleLabel,
    required this.days,
    required this.lateDays,
    required this.awayDays,
  });

  final String name;
  final String roleLabel;
  final int days;
  final int lateDays;
  final int awayDays;
}

class StaffClockSnapshot {
  const StaffClockSnapshot({
    required this.todayDate,
    required this.canClock,
    required this.seesEveryone,
    required this.canSetPlace,
    this.today,
    this.myDays = const [],
    this.place,
    this.everyoneToday = const [],
    this.month = const [],
  });

  final String todayDate;

  /// This person clocks in and out themselves.
  final bool canClock;

  /// School leadership: sees every member of staff's days.
  final bool seesEveryone;
  final bool canSetPlace;

  final StaffClockDay? today;

  /// This person's own recent days, newest first, today included.
  final List<StaffClockDay> myDays;
  final StaffClockPlace? place;
  final List<StaffClockDay> everyoneToday;
  final List<StaffClockMonthLine> month;

  bool get clockedIn => today != null;
  bool get clockedOut => today?.left != null;
}

bool staffClockRoleClocks(SchoolRole role) => const {
      SchoolRole.administrator,
      SchoolRole.principal,
      SchoolRole.teacher,
      SchoolRole.accountant,
      SchoolRole.staff,
      SchoolRole.driver,
    }.contains(role);

bool staffClockRoleSeesEveryone(SchoolRole role) => const {
      SchoolRole.proprietor,
      SchoolRole.principal,
      SchoolRole.administrator,
    }.contains(role);

bool staffClockRoleSetsPlace(SchoolRole role) =>
    role == SchoolRole.proprietor || role == SchoolRole.administrator;

const staffClockWebNote =
    'On the website there is no fingerprint check, and the school is told so. Your position is taken once, at the '
    'moment you press the button, and at no other time. For a clock-in the school can fully rely on, use the '
    'SkulGen app on your Android phone.';

const staffClockPrivacyNote =
    'Your fingerprint never leaves this phone and the school never receives it. The phone only tells the '
    'school that it checked. Your position is taken once, at the moment you press the button, and at no other time.';

const staffClockReviewRule =
    'These are records for a person to look at. A late arrival or a clock-in away from school does not by itself '
    'change anyone\'s pay or standing.';
