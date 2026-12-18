import 'staff_clock_models.dart' show StaffClockDay;

/// Gate terminals: the fingerprint, card or face machines a school fixes to
/// the wall. They send what they see straight to the school's server, and the
/// app only ever reads the result - nobody can add or change a gate record
/// from a phone.

String gateTime(DateTime at) {
  final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
  return '$hour:${at.minute.toString().padLeft(2, '0')} ${at.hour < 12 ? 'am' : 'pm'}';
}

/// One recognition that counted: the arrival, or the departure.
class GateSide {
  const GateSide({required this.at, this.by = '', this.terminal = '', this.sentLate = false});

  final DateTime at;

  /// fingerprint, card, face, palm, password, or other.
  final String by;
  final String terminal;

  /// The terminal had no connection at the time and sent this afterwards.
  final bool sentLate;

  String get time => gateTime(at);

  String get label => by.isEmpty || by == 'other' ? time : '$time by $by';

  static GateSide? maybeFromJson(Map<String, Object?> json, String which) {
    final at = DateTime.tryParse(json['${which}At'] as String? ?? '');
    if (at == null) return null;
    return GateSide(
      at: at.toLocal(),
      by: json['${which}By'] as String? ?? '',
      terminal: json['${which}Terminal'] as String? ?? '',
      sentLate: json['${which}SentLate'] == true,
    );
  }
}

/// One person's day as the terminals saw it.
class GateDay {
  const GateDay({
    required this.membershipId,
    required this.name,
    required this.role,
    required this.date,
    required this.arrived,
    this.left,
    this.punches = 1,
  });

  final String membershipId;
  final String name;
  final String role;
  final String date;
  final GateSide arrived;
  final GateSide? left;
  final int punches;

  String get roleLabel => switch (role) {
        'accountant' => 'Finance Officer',
        '' => 'Staff',
        _ => '${role[0].toUpperCase()}${role.substring(1)}',
      };

  String get summary => 'In ${arrived.label}${left == null ? '' : ' · Out ${left!.label}'}';

  /// What a person reviewing the day should notice.
  List<String> get notes => [
        if (arrived.by == 'password' || left?.by == 'password') 'Used a typed password, not a fingerprint, card or face',
      ];

  static GateDay? maybeFromJson(Map<String, Object?> json) {
    final arrived = GateSide.maybeFromJson(json, 'in');
    final date = json['date'] as String? ?? '';
    if (arrived == null || date.isEmpty) return null;
    final punches = json['punches'];
    return GateDay(
      membershipId: json['membershipId'] as String? ?? '',
      name: json['name'] as String? ?? '',
      role: json['role'] as String? ?? '',
      date: date,
      arrived: arrived,
      left: GateSide.maybeFromJson(json, 'out'),
      punches: punches is num ? punches.toInt() : 1,
    );
  }
}

class GateTerminal {
  const GateTerminal({
    required this.serial,
    this.name = '',
    this.lastHeardAt,
    this.lastPunchAt,
    this.clockAhead = false,
    this.confirmed = true,
  });

  final String serial;
  final String name;
  final DateTime? lastHeardAt;
  final DateTime? lastPunchAt;

  /// The terminal sent a time in the future: its own clock is wrong.
  final bool clockAhead;

  /// False while the registration is still waiting to reach the school's server.
  final bool confirmed;

  String get label => name.isEmpty ? 'Terminal $serial' : name;

  /// The server notes that a terminal is alive every ten minutes or so, so
  /// anything inside half an hour is a terminal that is talking.
  String statusAt(DateTime now) {
    if (!confirmed) return 'Waiting to reach the school\'s server';
    final heard = lastHeardAt;
    if (heard == null) return 'Not heard from yet';
    if (now.difference(heard).inMinutes < 30) return 'Connected';
    final day = '${heard.year}-${heard.month.toString().padLeft(2, '0')}-${heard.day.toString().padLeft(2, '0')}';
    return 'Not connected. Last heard from on $day at ${gateTime(heard)}';
  }
}

/// A member of staff's number on the terminals.
class GateNumber {
  const GateNumber({required this.membershipId, required this.name, required this.role, required this.number});

  final String membershipId;
  final String name;
  final String role;
  final String number;

  String get roleLabel => switch (role) {
        'accountant' => 'Finance Officer',
        '' => 'Staff',
        _ => '${role[0].toUpperCase()}${role.substring(1)}',
      };

  Map<String, Object?> toJson() => {'membershipId': membershipId, 'name': name, 'role': role, 'number': number};

  static List<GateNumber> listFromJson(Object? raw) => [
        if (raw is List)
          for (final item in raw)
            if (item is Map && item['membershipId'] is String && item['number'] is String)
              GateNumber(
                membershipId: item['membershipId'] as String,
                name: item['name'] as String? ?? '',
                role: item['role'] as String? ?? '',
                number: item['number'] as String,
              ),
      ];
}

/// A number a terminal keeps sending that belongs to nobody on the staff list.
class GateUnmatched {
  const GateUnmatched({required this.number, required this.count});

  final String number;
  final int count;
}

class GateSnapshot {
  const GateSnapshot({
    required this.todayDate,
    required this.clocks,
    required this.seesEveryone,
    required this.canManage,
    this.myNumber,
    this.myToday,
    this.myDays = const [],
    this.everyoneToday = const [],
    this.phoneOnlyToday = const [],
    this.terminals = const [],
    this.numbers = const [],
    this.numbersConfirmed = true,
    this.unmatched = const [],
  });

  final String todayDate;
  final bool clocks;
  final bool seesEveryone;

  /// The owner and the administrator register terminals and change numbers.
  final bool canManage;

  /// This person's own number, or null where the school has no terminal.
  final String? myNumber;
  final GateDay? myToday;

  /// This person's earlier gate days, newest first.
  final List<GateDay> myDays;
  final List<GateDay> everyoneToday;

  /// People who clocked in on a phone or the website today and have not been
  /// seen at a terminal.
  final List<StaffClockDay> phoneOnlyToday;
  final List<GateTerminal> terminals;
  final List<GateNumber> numbers;
  final bool numbersConfirmed;
  final List<GateUnmatched> unmatched;

  /// Whether this school uses terminals at all, as far as this person can tell.
  bool get inUse => terminals.isNotEmpty || myNumber != null || numbers.isNotEmpty;
}

const gateTerminalRule =
    'A terminal record comes from the machine itself. Nobody can add or change one from a phone or the website.';
