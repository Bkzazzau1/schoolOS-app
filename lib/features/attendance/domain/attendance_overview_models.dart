import '../../teacher/domain/class_register_models.dart';

int _int(Object? value) => value is num ? value.toInt() : 0;
String _text(Object? value) => value is String ? value : '';
Map<String, Object?> _map(Object? value) => value is Map ? Map<String, Object?>.from(value) : const {};

/// How many registers a day a stage calls, and whether this person may change it
/// (`GET attendance/times/`, docs/contracts/attendance-register.md).
class StageTimes {
  const StageTimes({
    required this.stage,
    required this.name,
    required this.times,
    required this.setBy,
    required this.setAt,
    required this.mayChange,
  });

  /// The stage in lower case, as the server keys it.
  final String stage;
  final String name;
  final int times;
  final String setBy;
  final DateTime? setAt;
  final bool mayChange;

  List<RegisterTime> get sessions => RegisterTime.forTimes(times);

  factory StageTimes.fromJson(Map<String, Object?> json) => StageTimes(
    stage: _text(json['stage']),
    name: _text(json['name']).isEmpty ? _text(json['stage']) : _text(json['name']),
    times: _int(json['times']).clamp(1, 3),
    setBy: _text(json['setBy']),
    setAt: DateTime.tryParse(_text(json['setAt']))?.toLocal(),
    mayChange: json['mayChange'] == true,
  );

  static List<StageTimes> listFrom(Object? raw) => [
    for (final item in (raw is List ? raw : const []))
      if (item is Map) StageTimes.fromJson(Map<String, Object?>.from(item)),
  ];
}

/// One register of one class: whether it was called, and how many of each mark.
class SessionCount {
  const SessionCount({
    required this.taken,
    this.present = 0,
    this.late = 0,
    this.absent = 0,
    this.excused = 0,
    this.by = '',
    this.at,
  });

  final bool taken;
  final int present;
  final int late;
  final int absent;
  final int excused;
  final String by;
  final DateTime? at;

  /// Came to school: present or late.
  int get inSchool => present + late;
  int get marked => present + late + absent + excused;

  factory SessionCount.fromJson(Map<String, Object?> json) => SessionCount(
    taken: json['taken'] == true,
    present: _int(json['present']),
    late: _int(json['late']),
    absent: _int(json['absent']),
    excused: _int(json['excused']),
    by: _text(json['by']),
    at: DateTime.tryParse(_text(json['at']))?.toLocal(),
  );
}

/// A class on the heads' attendance overview, with each register its stage calls.
class ClassAttendanceRow {
  const ClassAttendanceRow({
    required this.id,
    required this.name,
    required this.section,
    required this.pupils,
    required this.classTeacher,
    required this.sessions,
  });

  final String id;
  final String name;
  final String section;
  final int pupils;
  final String classTeacher;

  /// Only the registers this class's stage calls, morning first.
  final Map<RegisterTime, SessionCount> sessions;

  factory ClassAttendanceRow.fromJson(Map<String, Object?> json) {
    final raw = _map(json['sessions']);
    return ClassAttendanceRow(
      id: _text(json['id']),
      name: _text(json['name']),
      section: _text(json['section']),
      pupils: _int(json['pupils']),
      classTeacher: _text(json['classTeacher']),
      sessions: {
        for (final time in RegisterTime.values)
          if (raw[time.wire] is Map) time: SessionCount.fromJson(_map(raw[time.wire])),
      },
    );
  }
}

/// One register time across every class: how many classes call it, how many called it, and the marks.
class SessionTotals {
  const SessionTotals({
    required this.classes,
    required this.taken,
    required this.present,
    required this.late,
    required this.absent,
    required this.excused,
  });

  final int classes;
  final int taken;
  final int present;
  final int late;
  final int absent;
  final int excused;

  int get inSchool => present + late;

  factory SessionTotals.fromJson(Map<String, Object?> json) => SessionTotals(
    classes: _int(json['classes']),
    taken: _int(json['taken']),
    present: _int(json['present']),
    late: _int(json['late']),
    absent: _int(json['absent']),
    excused: _int(json['excused']),
  );
}

/// `GET attendance/summary/`: every class this person sees, on one day.
class AttendanceSummary {
  const AttendanceSummary({
    required this.date,
    required this.stages,
    required this.classes,
    required this.pupils,
    required this.totals,
  });

  /// YYYY-MM-DD.
  final String date;
  final List<StageTimes> stages;
  final List<ClassAttendanceRow> classes;

  /// Pupils in every class shown.
  final int pupils;

  /// Only the register times some class calls.
  final Map<RegisterTime, SessionTotals> totals;

  factory AttendanceSummary.fromJson(Map<String, Object?> json) {
    final totals = _map(json['totals']);
    return AttendanceSummary(
      date: _text(json['date']),
      stages: StageTimes.listFrom(json['stages']),
      classes: [
        for (final item in (json['classes'] is List ? json['classes'] as List : const []))
          if (item is Map) ClassAttendanceRow.fromJson(Map<String, Object?>.from(item)),
      ],
      pupils: _int(totals['pupils']),
      totals: {
        for (final time in RegisterTime.values)
          if (totals[time.wire] is Map) time: SessionTotals.fromJson(_map(totals[time.wire])),
      },
    );
  }
}

/// One pupil on a register a head is looking at.
class RegisterDetailEntry {
  const RegisterDetailEntry({required this.studentId, required this.studentName, required this.mark});

  final String studentId;
  final String studentName;

  /// [DayMark.unmarked] when this register did not mark them.
  final DayMark mark;
}

/// `GET attendance/register/`: one class's register, pupil by pupil.
class RegisterDetail {
  const RegisterDetail({
    required this.classId,
    required this.className,
    required this.section,
    required this.date,
    required this.session,
    required this.taken,
    required this.by,
    required this.at,
    required this.entries,
  });

  final String classId;
  final String className;
  final String section;
  final String date;
  final RegisterTime session;
  final bool taken;
  final String by;
  final DateTime? at;
  final List<RegisterDetailEntry> entries;

  int count(DayMark mark) => entries.where((entry) => entry.mark == mark).length;

  factory RegisterDetail.fromJson(Map<String, Object?> json) => RegisterDetail(
    classId: _text(json['classId']),
    className: _text(json['className']),
    section: _text(json['section']),
    date: _text(json['date']),
    session: RegisterTime.fromWire(json['session']),
    taken: json['taken'] == true,
    by: _text(json['by']),
    at: DateTime.tryParse(_text(json['at']))?.toLocal(),
    entries: [
      for (final item in (json['entries'] is List ? json['entries'] as List : const []))
        if (item is Map)
          RegisterDetailEntry(
            studentId: _text(item['studentId']),
            studentName: _text(item['studentName']),
            mark: DayMark.fromWire(item['status']),
          ),
    ],
  );
}
