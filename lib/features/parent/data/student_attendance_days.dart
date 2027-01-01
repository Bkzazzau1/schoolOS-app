import '../../../core/database/local_database.dart';

/// One pupil's school day as the school holds it: one record per pupil per day, made by the
/// class teacher's register or by the fingerprint reader at the gate (which also keeps the
/// times the pupil arrived and left). The server sends a parent only
/// their own children's days (`apps/class_register/handlers.py`).
class StudentAttendanceDay {
  const StudentAttendanceDay({
    required this.studentId,
    required this.studentName,
    required this.className,
    required this.date,
    required this.status,
    required this.source,
    required this.markedBy,
    this.markedAt,
    this.arrivedAt,
    this.leftAt,
    this.sessions = const {},
  });

  static const entityType = 'student_attendance_day';

  /// The pupil's student code.
  final String studentId;
  final String studentName;
  final String className;

  /// The school day, at midnight local time.
  final DateTime date;

  /// present, late, absent or excused.
  final String status;
  final String source;
  final String markedBy;
  final DateTime? markedAt;

  /// When the fingerprint reader at the gate saw the pupil arrive (the first time that day)
  /// and leave (the last time). Null without a reader.
  final DateTime? arrivedAt;
  final DateTime? leftAt;

  /// Each register of the day and how the child was marked in it: `{morning: present, afternoon: absent}`.
  /// The day's [status] is the first register's mark (or late, if absent and then in school).
  final Map<String, String> sessions;

  bool get countsAsPresent => status == 'present' || status == 'late';
  bool get isAbsent => status == 'absent';
  bool get isLate => status == 'late';
  bool get isExcused => status == 'excused';

  String get statusLabel => switch (status) {
        'present' => 'Present',
        'late' => 'Late',
        'absent' => 'Absent',
        'excused' => 'Excused',
        _ => status,
      };

  static String _markLabel(String mark) => switch (mark) {
        'present' => 'present',
        'late' => 'late',
        'absent' => 'absent',
        'excused' => 'excused',
        _ => mark,
      };

  /// "Morning present · Afternoon absent" when more than one register marked the child, else null.
  String? get registersLabel {
    if (sessions.length < 2) return null;
    return [
      for (final (time, name) in const [('morning', 'Morning'), ('afternoon', 'Afternoon'), ('evening', 'Evening')])
        if (sessions[time] != null) '$name ${_markLabel(sessions[time]!)}',
    ].join(' · ');
  }

  String get sourceLabel => switch (source) {
        'register' => 'Class register',
        'gate' => 'Fingerprint at the gate',
        _ => source.isEmpty ? 'School' : source,
      };

  static StudentAttendanceDay? fromJson(Map<String, Object?> json) {
    final date = DateTime.tryParse(json['date'] as String? ?? '');
    final studentId = json['studentId'] as String? ?? '';
    if (date == null || studentId.isEmpty) return null;
    return StudentAttendanceDay(
      studentId: studentId,
      studentName: json['studentName'] as String? ?? '',
      className: json['className'] as String? ?? '',
      date: DateTime(date.year, date.month, date.day),
      status: json['status'] as String? ?? '',
      source: json['source'] as String? ?? '',
      markedBy: json['markedBy'] as String? ?? '',
      markedAt: DateTime.tryParse(json['markedAt'] as String? ?? '')?.toLocal(),
      arrivedAt: DateTime.tryParse(json['arrivedAt'] as String? ?? '')?.toLocal(),
      leftAt: DateTime.tryParse(json['leftAt'] as String? ?? '')?.toLocal(),
      sessions: {
        if (json['sessions'] is Map)
          for (final entry in (json['sessions'] as Map).entries)
            if (entry.key is String && entry.value is String) entry.key as String: entry.value as String,
      },
    );
  }
}

/// A child's marked days, newest first, with the figures every parent screen shows.
class StudentAttendanceRecord {
  StudentAttendanceRecord(List<StudentAttendanceDay> days, {required DateTime now})
      : days = [...days]..sort((a, b) => b.date.compareTo(a.date)),
        _today = DateTime(now.year, now.month, now.day),
        _yearStart = schoolYearStart(now);

  /// Newest first.
  final List<StudentAttendanceDay> days;
  final DateTime _today;
  final DateTime _yearStart;

  static const empty = <StudentAttendanceDay>[];

  /// Nigerian school years begin in September.
  static DateTime schoolYearStart(DateTime now) => DateTime(now.month >= 9 ? now.year : now.year - 1, 9, 1);

  StudentAttendanceDay? get today => days.where((day) => day.date == _today).firstOrNull;

  /// This school year's days.
  List<StudentAttendanceDay> get thisYear => [
        for (final day in days)
          if (!day.date.isBefore(_yearStart)) day,
      ];

  int get presentDays => thisYear.where((day) => day.countsAsPresent).length;
  int get lateDays => thisYear.where((day) => day.isLate).length;
  int get absentDays => thisYear.where((day) => day.isAbsent).length;
  int get excusedDays => thisYear.where((day) => day.isExcused).length;

  /// Days that count towards the percentage: an excused day is not held against the child.
  int get countedDays => presentDays + absentDays;

  /// Null when no day has been marked yet this school year.
  int? get percent => countedDays == 0 ? null : (presentDays * 100 / countedDays).round();

  /// "Absent today", "Present today", "Left school at 15:05", ... or null when today is not
  /// marked yet.
  String? get todayLabel {
    final day = today;
    if (day == null) return null;
    if (day.leftAt != null) return 'Left school at ${clockLabel(day.leftAt)}';
    if (day.arrivedAt != null) return '${day.statusLabel} · arrived ${clockLabel(day.arrivedAt)}';
    final registers = day.registersLabel;
    if (registers != null) return registers;
    return '${day.statusLabel} today';
  }
}

/// Reads the marked days the school has sent to this device.
class StudentAttendanceDays {
  StudentAttendanceDays({required LocalDatabase localDatabase, DateTime Function()? now})
      : _localDatabase = localDatabase,
        _now = now ?? DateTime.now;

  final LocalDatabase _localDatabase;
  final DateTime Function() _now;

  DateTime now() => _now();

  /// Every child's record, keyed by student code.
  Future<Map<String, StudentAttendanceRecord>> byStudent(String tenantId) async {
    final records = await _localDatabase.getLocalRecords(tenantId: tenantId, entityType: StudentAttendanceDay.entityType);
    final grouped = <String, List<StudentAttendanceDay>>{};
    for (final record in records) {
      final day = StudentAttendanceDay.fromJson(record.payload);
      if (day != null) (grouped[day.studentId] ??= []).add(day);
    }
    final now = _now();
    return {for (final entry in grouped.entries) entry.key: StudentAttendanceRecord(entry.value, now: now)};
  }

  StudentAttendanceRecord emptyRecord() => StudentAttendanceRecord(StudentAttendanceRecord.empty, now: _now());
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today", "Yesterday" or "Tue 22 Dec".
String schoolDayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final date = DateTime(day.year, day.month, day.day);
  if (date == today) return 'Today';
  if (date == today.subtract(const Duration(days: 1))) return 'Yesterday';
  return '${_weekdays[date.weekday - 1]} ${date.day} ${_months[date.month - 1]}';
}

/// "08:14".
String clockLabel(DateTime? time) =>
    time == null ? '' : '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
