/// How a pupil is marked in the class teacher's daily register.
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

/// One class's register for one day.
class ClassRegister {
  const ClassRegister({
    required this.classId,
    required this.className,
    required this.date,
    required this.entries,
    required this.state,
    this.submittedAt,
  });

  final String classId;
  final String className;

  /// YYYY-MM-DD.
  final String date;
  final List<ClassRegisterEntry> entries;
  final ClassRegisterState state;
  final DateTime? submittedAt;

  String get id => registerIdFor(classId, date);

  int count(DayMark mark) => entries.where((entry) => entry.mark == mark).length;
  int get unmarked => count(DayMark.unmarked);
  bool get everyoneMarked => entries.isNotEmpty && unmarked == 0;

  ClassRegister copyWith({List<ClassRegisterEntry>? entries, ClassRegisterState? state, DateTime? submittedAt}) =>
      ClassRegister(
        classId: classId,
        className: className,
        date: date,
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
        entries: [
          for (final item in (json['entries'] as List? ?? const []))
            if (item is Map) ClassRegisterEntry.fromJson(Map<String, Object?>.from(item)),
        ],
        state: state,
        submittedAt: DateTime.tryParse(json['submittedAt'] as String? ?? '')?.toLocal(),
      );
}

String registerIdFor(String classId, String date) => '$classId|$date';

/// A date as YYYY-MM-DD.
String isoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
