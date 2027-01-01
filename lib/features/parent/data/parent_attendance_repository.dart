import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/data/administrator_attendance_repository.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../administrator/domain/administrator_attendance_models.dart';
import '../domain/parent_attendance_models.dart';
import 'parent_children_repository.dart';
import 'student_attendance_days.dart';

const _notRecorded = 'Not recorded yet';

class ParentAttendanceRepository {
  /// [localDatabase] is accepted for constructor consistency with every other Parent
  /// repository, even though this one is a pure read-side roll-up of real attendance data and
  /// never touches the local database directly.
  ParentAttendanceRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required ParentChildrenRepository children,
    required AdministratorStudentsRepository students,
    required AdministratorAttendanceRepository attendance,
  })  : _schoolSession = schoolSession,
        _children = children,
        _students = students,
        _attendance = attendance;

  final SchoolSessionController _schoolSession;
  final ParentChildrenRepository _children;
  final AdministratorStudentsRepository _students;
  final AdministratorAttendanceRepository _attendance;

  static String _key(String name) => name.trim().toLowerCase();

  /// The class teacher's daily register is the school's own record of each day (see
  /// `apps/class_register`); a child with marked days is summarised from those. A child the
  /// register has not reached yet falls back to the front desk's check-in, which only keeps
  /// today, so that summary is honestly a single-day window rather than a made-up percentage.
  Future<ParentAttendanceSnapshot> load() async {
    final membership = _requireParentMembership();
    final linked = (await _children.load()).children;
    final register = (await _students.load()).students;
    final events = (await _attendance.load(students: register)).events;
    final markedDays = await _children.attendanceDays.byStudent(membership.schoolId);
    final now = _children.attendanceDays.now();

    final childSummaries = <ParentAttendanceChildSummary>[];
    final history = <(DateTime, ParentAttendanceEvent)>[];
    final told = <(DateTime, ParentAttendanceNotification)>[];
    final today = DateTime(now.year, now.month, now.day);
    for (final child in linked) {
      AdministratorAttendanceEvent? event;
      for (final e in events) {
        if (!e.isUnknown && _key(e.student) == _key(child.name)) {
          event = e;
          break;
        }
      }
      final record = markedDays[child.id];
      final days = record?.thisYear ?? const <StudentAttendanceDay>[];
      final markedToday = record?.today;

      if (days.isEmpty) {
        final present = event?.countsAsPresent ?? false;
        childSummaries.add(ParentAttendanceChildSummary(
          childId: child.id,
          name: child.name,
          className: child.className,
          attendancePercent: present ? 100 : 0,
          presentDays: present ? 1 : 0,
          totalSchoolDays: 1,
          lateArrivals: event?.status == AdministratorAttendanceEventStatus.late ? 1 : 0,
          latestCheckInLabel: event == null ? _notRecorded : 'Today · ${event.time}',
          captureDevice: event?.device ?? _notRecorded,
          checkedInToday: present,
        ));
      } else {
        final latest = days.first;
        childSummaries.add(ParentAttendanceChildSummary(
          childId: child.id,
          name: child.name,
          className: child.className,
          attendancePercent: record!.percent ?? 0,
          presentDays: record.presentDays,
          totalSchoolDays: record.countedDays,
          lateArrivals: record.lateDays,
          latestCheckInLabel: [
            schoolDayLabel(latest.date, now),
            latest.statusLabel,
            if (latest.arrivedAt != null) 'arrived ${clockLabel(latest.arrivedAt)}',
            if (latest.leftAt != null) 'left ${clockLabel(latest.leftAt)}',
          ].join(' · '),
          captureDevice: _markedByLabel(latest),
          checkedInToday: markedToday?.countsAsPresent ?? event?.countsAsPresent ?? false,
          absentDays: record.absentDays,
          absentToday: markedToday?.isAbsent ?? false,
          hasMarkedDays: record.countedDays > 0,
        ));
      }

      for (final day in days) {
        // The gate reader's time is the real arrival time; otherwise today's front-desk time, if any.
        final arrived = day.arrivedAt != null
            ? clockLabel(day.arrivedAt)
            : (day.date == today && event != null && day.countsAsPresent ? event.time : '—');
        history.add((
          day.date,
          ParentAttendanceEvent(
            dateLabel: schoolDayLabel(day.date, now),
            childId: child.id,
            childName: child.name,
            checkIn: arrived,
            checkOut: day.leftAt == null ? '—' : clockLabel(day.leftAt),
            gate: day.registersLabel ?? day.sourceLabel,
            captureMethod: day.markedBy.isEmpty ? clockLabel(day.markedAt) : day.markedBy,
            status: day.statusLabel,
          ),
        ));
        if ((day.isAbsent || day.isLate) && today.difference(day.date).inDays <= 30) {
          told.add((day.date, _notice(child.name, day, now)));
        }
      }
      if (markedToday == null && event != null) {
        history.add((
          today,
          ParentAttendanceEvent(
            dateLabel: 'Today',
            childId: child.id,
            childName: child.name,
            checkIn: event.time,
            checkOut: '—',
            gate: event.device,
            captureMethod: event.method,
            status: event.status.label,
          ),
        ));
      }
    }

    // Newest first; a stable sort keeps the children in the family's order within a day.
    _newestFirst(history);
    _newestFirst(told);
    return ParentAttendanceSnapshot(
      familyAccountId: membership.id,
      children: childSummaries,
      events: [for (final item in history.take(_historyLimit)) item.$2],
      notifications: [for (final item in told.take(_noticeLimit)) item.$2],
    );
  }

  static const _historyLimit = 120;
  static const _noticeLimit = 20;

  static void _newestFirst<T>(List<(DateTime, T)> items) {
    final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
    indexed.sort((a, b) {
      final byDate = b.$2.$1.compareTo(a.$2.$1);
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
    items
      ..clear()
      ..addAll(indexed.map((item) => item.$2));
  }

  static String _markedByLabel(StudentAttendanceDay day) =>
      day.markedBy.isEmpty ? day.sourceLabel : '${day.sourceLabel} · ${day.markedBy}';

  /// The same words the school sent to the family inbox (`apps/class_register/telling.py`).
  static ParentAttendanceNotification _notice(String name, StudentAttendanceDay day, DateTime now) {
    final first = name.trim().split(RegExp(r'\s+')).first;
    final when = schoolDayLabel(day.date, now);
    final isToday = when == 'Today';
    final title = day.isAbsent
        ? (isToday ? '$first is absent today' : '$first was absent ${when == 'Yesterday' ? 'yesterday' : 'on $when'}')
        : (isToday ? '$first came late today' : '$first came late ${when == 'Yesterday' ? 'yesterday' : 'on $when'}');
    final by = day.markedBy.isEmpty ? '' : ' by ${day.markedBy}';
    final at = day.markedAt == null ? '' : ' at ${clockLabel(day.markedAt)}';
    if (day.source == 'gate' && day.isLate) {
      return ParentAttendanceNotification(
        title: title,
        detail: 'Recognised by fingerprint arriving at school at ${clockLabel(day.arrivedAt ?? day.markedAt)}, '
            'and marked late.',
      );
    }
    final detail = day.isAbsent
        ? 'Marked absent in the ${day.sourceLabel.toLowerCase()}$by$at. If you did not know about this, please contact the school.'
        : 'Marked late in the ${day.sourceLabel.toLowerCase()}$by$at.';
    return ParentAttendanceNotification(title: title, detail: detail);
  }

  SchoolMembership _requireParentMembership() {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.parent) {
      throw StateError('Family attendance requires an active Parent membership.');
    }
    return membership;
  }
}
