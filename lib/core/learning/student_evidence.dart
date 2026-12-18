import '../database/local_database.dart';

/// Real per-student figures, worked out from the records the server sent this device.
/// A student with no evidence is simply absent from the map - never given a made-up 0%.

/// Each student's mean score, as a percentage, across the assessments held on this device.
Future<Map<String, int>> studentAverages(LocalDatabase database, String schoolId) async {
  final records = await database.getLocalRecords(tenantId: schoolId, entityType: 'academic_assessment');
  final percents = <String, List<double>>{};
  for (final record in records) {
    final maximum = (record.payload['maximumScore'] as num?)?.toDouble() ?? 0;
    for (final raw in (record.payload['entries'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final studentId = raw['studentId'] as String? ?? '';
      final score = (raw['score'] as num?)?.toDouble();
      var percent = (raw['percent'] as num?)?.toDouble();
      if (percent == null && score != null && maximum > 0) percent = score * 100 / maximum;
      if (studentId.isEmpty || percent == null) continue;
      percents.putIfAbsent(studentId, () => []).add(percent);
    }
  }
  return {
    for (final entry in percents.entries)
      entry.key: (entry.value.reduce((a, b) => a + b) / entry.value.length).round(),
  };
}

/// Each student's share of submitted lesson registers in which they were present or late.
Future<Map<String, int>> studentAttendanceRates(LocalDatabase database, String schoolId) async {
  final records = await database.getLocalRecords(tenantId: schoolId, entityType: 'teacher_lesson_attendance_register');
  final attended = <String, int>{};
  final marked = <String, int>{};
  for (final record in records) {
    final state = record.payload['state'] as String? ?? record.payload['submissionState'] as String? ?? 'draft';
    if (state == 'draft') continue;
    for (final raw in (record.payload['entries'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final studentId = raw['studentId'] as String? ?? '';
      final status = raw['status'] as String? ?? 'unmarked';
      if (studentId.isEmpty || status == 'unmarked') continue;
      marked[studentId] = (marked[studentId] ?? 0) + 1;
      if (status == 'present' || status == 'late') attended[studentId] = (attended[studentId] ?? 0) + 1;
    }
  }
  return {
    for (final entry in marked.entries) entry.key: ((attended[entry.key] ?? 0) * 100 / entry.value).round(),
  };
}

/// How many submitted lesson registers have marked each student at all. A rate drawn from one or
/// two lessons says little, so callers use this to decide whether a rate is worth acting on.
Future<Map<String, int>> studentMarkedLessons(LocalDatabase database, String schoolId) async {
  final records = await database.getLocalRecords(tenantId: schoolId, entityType: 'teacher_lesson_attendance_register');
  final marked = <String, int>{};
  for (final record in records) {
    final state = record.payload['state'] as String? ?? record.payload['submissionState'] as String? ?? 'draft';
    if (state == 'draft') continue;
    for (final raw in (record.payload['entries'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final studentId = raw['studentId'] as String? ?? '';
      if (studentId.isEmpty || (raw['status'] as String? ?? 'unmarked') == 'unmarked') continue;
      marked[studentId] = (marked[studentId] ?? 0) + 1;
    }
  }
  return marked;
}

/// Fewer marked lessons than this is too little to call a student an attendance concern.
const minimumLessonsForAttendanceConcern = 5;
