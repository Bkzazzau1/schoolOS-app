/// When in the day a register is called. A stage calls the first one, two or three of these; its head
/// decides how many (`register_times`, docs/contracts/attendance-register.md).
enum RegisterTime {
  morning('morning', 'Morning'),
  afternoon('afternoon', 'Afternoon'),
  evening('evening', 'Evening');

  const RegisterTime(this.wire, this.label);

  final String wire;
  final String label;

  static RegisterTime fromWire(Object? value) =>
      RegisterTime.values.firstWhere((time) => time.wire == value, orElse: () => RegisterTime.morning);

  /// The registers a stage calls when it calls [times] a day.
  static List<RegisterTime> forTimes(int times) => RegisterTime.values.take(times.clamp(1, 3)).toList();
}

/// How many registers a day a stage calls when its head has not said: the morning and the afternoon.
const defaultRegisterTimes = 2;

/// How a pupil is marked in the class teacher's register.
enum DayMark {
  unmarked('', 'Not marked'),
  present('present', 'Present'),
  late('late', 'Late'),
  absent('absent', 'Absent'),
  excused('excused', 'Excused');

  const DayMark(this.wire, this.label);

  /// The value the server stores ('' for unmarked, which is never sent).
  final String wire;
  final String label;

  static DayMark fromWire(Object? value) =>
      DayMark.values.firstWhere((mark) => mark.wire == value && mark != DayMark.unmarked, orElse: () => DayMark.unmarked);
}

class ClassRegisterEntry {
  const ClassRegisterEntry({required this.studentId, required this.studentName, required this.mark});

  /// The pupil's student code.
  final String studentId;
  final String studentName;
  final DayMark mark;

  ClassRegisterEntry withMark(DayMark value) =>
      ClassRegisterEntry(studentId: studentId, studentName: studentName, mark: value);

  Map<String, Object?> toJson() => {'studentId': studentId, 'studentName': studentName, 'status': mark.wire};

  factory ClassRegisterEntry.fromJson(Map<String, Object?> json) => ClassRegisterEntry(
        studentId: json['studentId'] as String? ?? '',
        studentName: json['studentName'] as String? ?? '',
        mark: DayMark.fromWire(json['status']),
      );
}

/// Where a register stands.
enum ClassRegisterState {
  /// Being marked on this phone; nobody has been told anything.
  draft,

  /// Submitted on this phone and waiting to reach the school.
  waiting,

  /// The school has it, and the parents have been told.
  received,
}

/// One class's register for one day and one time of day.
class ClassRegister {
  const ClassRegister({
    required this.classId,
    required this.className,
    required this.date,
    required this.entries,
    required this.state,
    this.session = RegisterTime.morning,
    this.submittedAt,
  });

  final String classId;
  final String className;

  /// YYYY-MM-DD.
  final String date;
  final RegisterTime session;
  final List<ClassRegisterEntry> entries;
  final ClassRegisterState state;
  final DateTime? submittedAt;

  String get id => registerIdFor(classId, date, session);

  /// The evening register marks only the pupils at extra lessons; the others mark everyone.
  bool get marksEveryone => session != RegisterTime.evening;

  int count(DayMark mark) => entries.where((entry) => entry.mark == mark).length;
  int get unmarked => count(DayMark.unmarked);
  int get marked => entries.length - unmarked;
  bool get everyoneMarked => entries.isNotEmpty && unmarked == 0;

  /// Whether it can be sent: everyone marked, or in the evening, at least one pupil.
  bool get readyToSend => marksEveryone ? everyoneMarked : marked > 0;

  /// Present or late, out of those marked (excused left out), as a whole percent.
  int get presentPercent {
    final counted = marked - count(DayMark.excused);
    return counted <= 0 ? 0 : ((count(DayMark.present) + count(DayMark.late)) * 100 / counted).round();
  }

  ClassRegister copyWith({List<ClassRegisterEntry>? entries, ClassRegisterState? state, DateTime? submittedAt}) =>
      ClassRegister(
        classId: classId,
        className: className,
        date: date,
        session: session,
        entries: entries ?? this.entries,
        state: state ?? this.state,
        submittedAt: submittedAt ?? this.submittedAt,
      );

  /// What is kept on the phone.
  Map<String, Object?> toLocalJson() => {
        'id': id,
        'classId': classId,
        'className': className,
        'date': date,
        'session': session.wire,
        'entries': [for (final entry in entries) entry.toJson()],
        if (submittedAt != null) 'submittedAt': submittedAt!.toUtc().toIso8601String(),
      };

  /// What is sent to the school: the server works out names and who called it itself.
  Map<String, Object?> toSyncJson() => {
        'id': id,
        'entries': [
          for (final entry in entries)
            if (entry.mark != DayMark.unmarked) {'studentId': entry.studentId, 'status': entry.mark.wire},
        ],
      };

  factory ClassRegister.fromJson(Map<String, Object?> json, {required ClassRegisterState state}) => ClassRegister(
        classId: json['classId'] as String? ?? '',
        className: json['className'] as String? ?? '',
        date: json['date'] as String? ?? '',
        session: RegisterTime.fromWire(json['session']),
        entries: [
          for (final item in (json['entries'] as List? ?? const []))
            if (item is Map) ClassRegisterEntry.fromJson(Map<String, Object?>.from(item)),
        ],
        state: state,
        submittedAt: DateTime.tryParse(json['submittedAt'] as String? ?? '')?.toLocal(),
      );
}

/// The morning register's id names no time of day (the one register before there were three a day):
/// `<classId>|<date>`; the others add it: `<classId>|<date>|afternoon`.
String registerIdFor(String classId, String date, [RegisterTime session = RegisterTime.morning]) =>
    session == RegisterTime.morning ? '$classId|$date' : '$classId|$date|${session.wire}';

/// A date as YYYY-MM-DD.
String isoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
