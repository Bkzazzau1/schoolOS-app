import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/data/administrator_attendance_desk.dart'
    show sectionOfClass;
import '../../administrator/data/administrator_attendance_repository.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../administrator/domain/administrator_students_models.dart';
import '../../finance_office/data/finance_ledger_repository.dart';
import '../domain/parent_children_models.dart';
import 'student_attendance_days.dart';

const _notRecorded = 'Not recorded yet';

String _orNotRecorded(Object? value) {
  final text = value is String ? value.trim() : '';
  return text.isEmpty ? _notRecorded : text;
}

String _initialsOf(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '';
  return parts.length == 1
      ? parts.first[0].toUpperCase()
      : (parts.first[0] + parts.last[0]).toUpperCase();
}

String _progressionDescription(Map<String, Object?> item) {
  final workflow = item['workflow'] as String? ?? 'Class update';
  final from = item['fromClass'] as String? ?? '';
  final to = item['toClass'] as String? ?? '';
  if (from.isNotEmpty && to.isNotEmpty) {
    if (workflow == 'Repeat' && from.toLowerCase() == to.toLowerCase()) {
      return 'Repeat · remains in $from';
    }
    return '$workflow · $from → $to';
  }
  if (from.isNotEmpty) return '$workflow · $from';
  if (to.isNotEmpty) return '$workflow · $to';
  return workflow;
}

String _dateLabel(Object? value) {
  if (value is! String || value.isEmpty) return '';
  final parsed = DateTime.tryParse(value);
  if (parsed == null) return value;
  return '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
}

List<ParentChildSubjectProgress> _canonicalSubjects(
  Map<String, Object?>? canonical,
) {
  if (canonical == null) return const [];
  final rawEligibility = canonical['subjectEligibility'];
  if (rawEligibility is! Map) return const [];
  final eligibility = Map<String, Object?>.from(rawEligibility);
  return [
    for (final raw in (eligibility['eligibleSubjects'] as List? ?? const []))
      if (raw is Map)
        () {
          final subject = Map<String, Object?>.from(raw);
          final name = subject['name'] as String? ?? '';
          final requirement = subject['requirement'] as String? ?? 'compulsory';
          final periods = subject['periodsPerWeek'] as int? ?? 0;
          final status = requirement == 'elective'
              ? 'Selected elective'
              : 'Compulsory';
          final periodLabel = periods > 0 ? ' · $periods periods/week' : '';
          return ParentChildSubjectProgress(
            subject: name.isEmpty ? (subject['code'] as String? ?? 'Subject') : name,
            progress: '$status$periodLabel',
          );
        }(),
  ];
}

class ParentChildrenRepository {
  ParentChildrenRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required AdministratorStudentsRepository students,
    required AdministratorAttendanceRepository attendance,
    required FinanceLedgerRepository ledger,
    DateTime Function()? now,
  }) : _localDatabase = localDatabase,
       _schoolSession = schoolSession,
       _students = students,
       _attendance = attendance,
       _ledger = ledger,
       attendanceDays = StudentAttendanceDays(localDatabase: localDatabase, now: now);

  static const _linkEntityType = 'parent_family_link';

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final AdministratorStudentsRepository _students;
  final AdministratorAttendanceRepository _attendance;
  final FinanceLedgerRepository _ledger;

  /// Each child's marked school days (class register, later the gate reader).
  final StudentAttendanceDays attendanceDays;

  Future<Map<String, Object?>?> _familyPayload(
    SchoolMembership membership,
  ) async {
    final existing = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: _linkEntityType,
      entityId: membership.id,
    );
    if (existing != null) {
      return Map<String, Object?>.from(existing.payload);
    }
    return null;
  }

  Future<List<String>> _linkedChildIds(SchoolMembership membership) async {
    final payload = await _familyPayload(membership);
    return List<String>.from(
      payload?['childIds'] as List? ?? const <String>[],
    );
  }

  Future<ParentChildrenSnapshot> load() async {
    final membership = _requireParentMembership();
    final familyPayload = await _familyPayload(membership);
    final canonicalChildren = [
      for (final item in (familyPayload?['children'] as List? ?? const []))
        if (item is Map) Map<String, Object?>.from(item),
    ];
    final childIds = canonicalChildren.isNotEmpty
        ? canonicalChildren
            .map((item) => item['studentId'] as String? ?? '')
            .where((id) => id.isNotEmpty)
            .toList(growable: false)
        : await _linkedChildIds(membership);

    final register = (await _students.load()).students;
    final accounts = await _ledger.accounts();
    final attendanceSnapshot = await _attendance.load(students: register);
    final markedDays = await attendanceDays.byStudent(membership.schoolId);

    String key(String name) => name.trim().toLowerCase();
    final children = <ParentLinkedChild>[];
    for (final id in childIds) {
      AdministratorStudentRecord? student;
      for (final candidate in register) {
        if (candidate.id == id) {
          student = candidate;
          break;
        }
      }
      Map<String, Object?>? canonical;
      for (final candidate in canonicalChildren) {
        if (candidate['studentId'] == id) {
          canonical = candidate;
          break;
        }
      }
      if (student == null && canonical == null) continue;

      final name = canonical != null
          ? (canonical['name'] as String? ?? '')
          : student!.name;
      if (name.isEmpty) continue;
      final className = canonical != null
          ? (canonical['className'] as String? ?? '')
          : (student?.className ?? '');
      final section = canonical != null
          ? (canonical['academicSection'] as String? ?? _notRecorded)
          : (className.isEmpty ? _notRecorded : sectionOfClass(className));
      final account = accounts.where((item) => item.student.id == id).firstOrNull;
      final todayEvent = attendanceSnapshot.events
          .where(
            (event) => !event.isUnknown && key(event.student) == key(name),
          )
          .firstOrNull;
      // The school's own mark for the day wins; the front desk's check-in is the fallback.
      final days = markedDays[id] ?? attendanceDays.emptyRecord();
      final markedToday = days.today;
      final attendanceLabel = days.todayLabel ??
          (todayEvent == null
              ? _notRecorded
              : (todayEvent.countsAsPresent
                    ? 'Present today'
                    : todayEvent.status.label));
      final progression = [
        for (final item in (canonical?['progressionHistory'] as List? ?? const []))
          if (item is Map) Map<String, Object?>.from(item),
      ];

      children.add(
        ParentLinkedChild(
          id: id,
          canonicalStudentId: canonical != null ? (canonical['canonicalStudentId'] as String? ?? '') : '',
          name: name,
          initials: _initialsOf(name),
          className: className.isEmpty ? _notRecorded : className,
          section: section,
          admissionNumber: canonical != null
              ? (canonical['admissionNumber'] as String? ?? _notRecorded)
              : _notRecorded,
          classTeacher: _orNotRecorded(canonical?['classTeacher']),
          attendanceLabel: attendanceLabel,
          learningLabel: _notRecorded,
          house: _notRecorded,
          currentBalance: account?.balance ?? 0,
          transport: _notRecorded,
          paymentAccount: _notRecorded,
          paymentPlan: _notRecorded,
          activities: _notRecorded,
          subjects: _canonicalSubjects(canonical),
          timeline: [
            for (final event in progression)
              ParentChildTimelineEvent(
                dateLabel: _dateLabel(
                  event['completedAt'] ?? event['requestedAt'],
                ),
                description: _progressionDescription(event),
              ),
          ],
          active: canonical != null
              ? (canonical['active'] as bool? ?? false)
              : (student?.status == AdministratorStudentStatus.active),
          presentToday: markedToday?.countsAsPresent ?? todayEvent?.countsAsPresent ?? false,
          absentToday: markedToday?.isAbsent ?? false,
          attendancePercent: days.percent,
        ),
      );
    }

    return ParentChildrenSnapshot(
      familyAccountId: membership.id,
      academicPeriod: canonicalChildren.isNotEmpty
          ? 'Enrollment history'
          : _notRecorded,
      children: children,
      guardianName: (familyPayload?['guardianName'] as String? ?? '').trim(),
    );
  }

  Future<ParentLinkedChild> childById(String childId) async {
    if (childId.trim().isEmpty) {
      throw ArgumentError.value(childId, 'childId', 'Child id is required.');
    }

    final snapshot = await load();
    for (final child in snapshot.children) {
      if (child.id == childId) return child;
    }

    throw StateError(
      'The requested child is not linked to the active guardian membership.',
    );
  }

  Future<void> replaceLinkedChildren({
    required List<String> childIds,
  }) async {
    final membership = _requireParentMembership();
    final ids = <String>{};
    for (final id in childIds) {
      if (id.trim().isEmpty || !ids.add(id)) {
        throw StateError(
          'Server family payload contains an invalid linked child id.',
        );
      }
    }
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _linkEntityType,
      entityId: membership.id,
      payload: {'childIds': childIds},
      isDirty: false,
    );
  }

  SchoolMembership _requireParentMembership() {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.parent) {
      throw StateError(
        'Linked family records require an active Parent membership.',
      );
    }
    return membership;
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    if (!iterator.moveNext()) return null;
    return iterator.current;
  }
}
