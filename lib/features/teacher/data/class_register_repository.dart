import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../principal/domain/class_teacher_models.dart';
import '../domain/class_register_models.dart';
import 'teacher_roster.dart';

class ClassRegisterResult {
  const ClassRegisterResult({required this.success, required this.message, this.register});
  final bool success;
  final String message;
  final ClassRegister? register;
}

/// The class teacher's registers: the school's one pupil attendance (`apps/class_register`,
/// docs/contracts/attendance-register.md). A class's stage calls one, two or three a day (morning,
/// afternoon, evening), as its head decides; each mark becomes part of the pupil's school day and,
/// where it matters, a message to their parents.
///
/// Marking happens on this phone first as a draft nobody else sees. Only "Send register"
/// queues it for the school, so parents are never told about a half-finished register.
class ClassRegisterRepository {
  ClassRegisterRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    required TeacherRoster roster,
    DateTime Function()? now,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession,
        _roster = roster,
        _now = now ?? DateTime.now;

  static const registerType = 'class_day_register';

  /// How many registers a day each stage calls, made by the school (id: the stage in lower case).
  static const timesType = 'register_times';

  /// Kept only on this phone (an underscore type is never synced).
  static const draftType = '_class_day_register_draft';

  /// The server refuses a register older than this (`apps/class_register/services.py`).
  static const backdateDays = 14;

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final TeacherRoster _roster;
  final DateTime Function() _now;

  DateTime get today {
    final now = _now();
    return DateTime(now.year, now.month, now.day);
  }

  /// Today and the [backdateDays] days before it, newest first.
  List<DateTime> get allowedDays => [
        for (var back = 0; back <= backdateDays; back++) DateTime(today.year, today.month, today.day - back),
      ];

  bool isAllowed(DateTime day) {
    final date = DateTime(day.year, day.month, day.day);
    return !date.isAfter(today) && !date.isBefore(allowedDays.last);
  }

  /// The classes the school has made this teacher the class teacher of.
  Future<List<MyClassTeacherLink>> myClasses() async {
    final membership = _requireTeacher();
    final link = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: classTeacherLinkEntityType,
      entityId: membership.id,
    );
    return [
      for (final raw in (link?.payload['classes'] as List? ?? const []))
        if (raw is Map) MyClassTeacherLink.fromJson(Map<String, dynamic>.from(raw)),
    ]..sort((a, b) => a.className.compareTo(b.className));
  }

  /// The registers this class's stage calls each day, morning first.
  Future<List<RegisterTime>> sessionsFor(MyClassTeacherLink link) async {
    final membership = _requireTeacher();
    final record = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: timesType,
      entityId: link.section.trim().toLowerCase(),
    );
    final times = record?.payload['times'];
    return RegisterTime.forTimes(times is int ? times : defaultRegisterTimes);
  }

  /// The register to open first, among those a stage calls: the latest one whose time has come
  /// (the afternoon from noon, the evening from four).
  RegisterTime likelySession(List<RegisterTime> sessions) {
    final hour = _now().hour;
    final wanted = hour >= 16 ? RegisterTime.evening : (hour >= 12 ? RegisterTime.afternoon : RegisterTime.morning);
    for (final time in RegisterTime.values.reversed) {
      if (time.index <= wanted.index && sessions.contains(time)) return time;
    }
    return sessions.isEmpty ? RegisterTime.morning : sessions.first;
  }

  /// This class's register for [day] and [session]: the draft being marked here, else what was sent,
  /// else a fresh register with every pupil unmarked.
  Future<ClassRegister> open(MyClassTeacherLink link, DateTime day, [RegisterTime session = RegisterTime.morning]) async {
    final membership = _requireTeacher();
    final date = isoDay(day);
    final id = registerIdFor(link.classId, date, session);
    final draft = await _localDatabase.getLocalRecord(tenantId: membership.schoolId, entityType: draftType, entityId: id);
    final sent = await _localDatabase.getLocalRecord(tenantId: membership.schoolId, entityType: registerType, entityId: id);

    final sentState = _stateOf(sent);
    final state = draft != null ? ClassRegisterState.draft : (sentState ?? ClassRegisterState.draft);
    final base = draft ?? sent;
    final marked = base == null ? null : ClassRegister.fromJson(base.payload, state: state);
    final marks = {for (final entry in marked?.entries ?? const <ClassRegisterEntry>[]) entry.studentId: entry};

    final pupils = await _pupils(membership, link);
    final entries = pupils.isEmpty
        ? (marked?.entries ?? const <ClassRegisterEntry>[])
        : [
            for (final pupil in pupils)
              ClassRegisterEntry(
                studentId: pupil.$1,
                studentName: pupil.$2,
                mark: marks[pupil.$1]?.mark ?? DayMark.unmarked,
              ),
          ];
    final submittedAt = sentState == null ? null : ClassRegister.fromJson(sent!.payload, state: state).submittedAt;
    return ClassRegister(
      classId: link.classId,
      className: link.className,
      date: date,
      session: session,
      entries: entries,
      state: state,
      submittedAt: submittedAt,
    );
  }

  /// Where each register of the allowed days stands, by register id, for those sent from here or
  /// received by the school: so the screen can show which still need calling.
  Future<Map<String, ClassRegisterState>> sent(MyClassTeacherLink link) async {
    final membership = _requireTeacher();
    final result = <String, ClassRegisterState>{};
    for (final day in allowedDays) {
      for (final session in RegisterTime.values) {
        final id = registerIdFor(link.classId, isoDay(day), session);
        final record = await _localDatabase.getLocalRecord(tenantId: membership.schoolId, entityType: registerType, entityId: id);
        final state = _stateOf(record);
        if (state != null) result[id] = state;
      }
    }
    return result;
  }

  /// Today's registers not sent yet, class by class (the evening one is for extra lessons, so it is never
  /// owed). Nothing on a Saturday or Sunday.
  Future<List<({MyClassTeacherLink link, RegisterTime session})>> dueToday() async {
    if (today.weekday > DateTime.friday) return const [];
    final due = <({MyClassTeacherLink link, RegisterTime session})>[];
    for (final link in await myClasses()) {
      final sentHere = await sent(link);
      for (final session in await sessionsFor(link)) {
        if (session == RegisterTime.evening) continue;
        if (!sentHere.containsKey(registerIdFor(link.classId, isoDay(today), session))) {
          due.add((link: link, session: session));
        }
      }
    }
    return due;
  }

  /// How this teacher kept their registers over the last [days] days: on each day they called any of a
  /// class's registers, how many of the morning and afternoon ones they called; and, class by class, how
  /// many of those marked were present (or late).
  Future<({int sent, int expected, Map<String, int> presentByClass})> recentCompletion({int days = 14}) async {
    final membership = _requireTeacher();
    var sentCount = 0;
    var expected = 0;
    final presentByClass = <String, int>{};
    for (final link in await myClasses()) {
      final owed = (await sessionsFor(link)).where((session) => session != RegisterTime.evening).toList();
      var present = 0;
      var counted = 0;
      for (var back = 0; back < days; back++) {
        final date = isoDay(DateTime(today.year, today.month, today.day - back));
        var called = 0;
        for (final session in owed) {
          final record = await _localDatabase.getLocalRecord(
            tenantId: membership.schoolId,
            entityType: registerType,
            entityId: registerIdFor(link.classId, date, session),
          );
          if (_stateOf(record) == null) continue;
          called++;
          final counts = record!.payload['counts'];
          if (counts is Map) {
            int n(String key) => (counts[key] as num?)?.toInt() ?? 0;
            present += n('present') + n('late');
            counted += n('present') + n('late') + n('absent');
          }
        }
        if (called > 0) {
          sentCount += called;
          expected += owed.length;
        }
      }
      if (counted > 0) presentByClass[link.className] = (present * 100 / counted).round();
    }
    return (sent: sentCount, expected: expected, presentByClass: presentByClass);
  }

  /// Waiting while this phone still has it to send, received once the school has it, and null
  /// when it was never sent (or the school refused it and nothing of it is left to send).
  static ClassRegisterState? _stateOf(LocalRecord? sent) {
    if (sent == null) return null;
    if (sent.isDirty) return ClassRegisterState.waiting;
    return sent.serverVersion == null ? null : ClassRegisterState.received;
  }

  /// Keeps a mark on this phone. Nobody is told anything until the register is sent.
  Future<ClassRegister> mark(ClassRegister register, String studentId, DayMark mark) async {
    final updated = register.copyWith(
      entries: [
        for (final entry in register.entries) entry.studentId == studentId ? entry.withMark(mark) : entry,
      ],
      state: ClassRegisterState.draft,
    );
    await _saveDraft(updated);
    return updated;
  }

  /// Marks every pupil not yet marked as present.
  Future<ClassRegister> markRestPresent(ClassRegister register) async {
    final updated = register.copyWith(
      entries: [
        for (final entry in register.entries) entry.mark == DayMark.unmarked ? entry.withMark(DayMark.present) : entry,
      ],
      state: ClassRegisterState.draft,
    );
    await _saveDraft(updated);
    return updated;
  }

  /// Throws away the changes made here and goes back to what was sent (or a blank register).
  Future<void> discardDraft(ClassRegister register) async {
    final membership = _requireTeacher();
    await _localDatabase.deleteLocalRecord(tenantId: membership.schoolId, entityType: draftType, entityId: register.id);
  }

  /// Queues the register for the school. Once it arrives the school tells each pupil's parents
  /// (and, after a correction, only the parents whose child's mark changed).
  Future<ClassRegisterResult> send(ClassRegister register) async {
    final membership = _requireTeacher();
    if (!LocalDatabase.blockDemoSeeds) {
      return const ClassRegisterResult(
        success: false,
        message: 'Connect to your school to send the class register.',
      );
    }
    final day = DateTime.tryParse(register.date);
    if (day == null || !isAllowed(day)) {
      return const ClassRegisterResult(
        success: false,
        message: 'A register can only be sent for today or the last $backdateDays days.',
      );
    }
    if (register.entries.isEmpty) {
      return const ClassRegisterResult(success: false, message: 'There are no pupils in this class to mark.');
    }
    if (!register.marksEveryone && register.marked == 0) {
      return const ClassRegisterResult(success: false, message: 'Mark the pupils at extra lessons before sending.');
    }
    if (register.marksEveryone && !register.everyoneMarked) {
      final left = register.unmarked;
      return ClassRegisterResult(
        success: false,
        message: 'Mark every pupil before sending: $left ${left == 1 ? 'pupil is' : 'pupils are'} not marked yet.',
      );
    }

    final existing = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: registerType,
      entityId: register.id,
    );
    final correcting = existing?.serverVersion != null;
    final sentAt = _now();
    final sending = register.copyWith(state: ClassRegisterState.waiting, submittedAt: sentAt);
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: registerType,
      entityId: register.id,
      payload: {
        ...?existing?.payload,
        ...sending.toLocalJson(),
        'counts': {for (final mark in DayMark.values.skip(1)) mark.wire: sending.count(mark)},
      },
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: registerType,
      entityId: register.id,
      operation: existing?.serverVersion == null ? SyncOperation.create : SyncOperation.update,
      payload: sending.toSyncJson(),
      baseVersion: existing?.serverVersion,
    );
    await _localDatabase.deleteLocalRecord(tenantId: membership.schoolId, entityType: draftType, entityId: register.id);
    return ClassRegisterResult(
      success: true,
      message: correcting
          ? 'Changes queued. Parents are told what changed when it reaches the school.'
          : register.session == RegisterTime.morning
              ? 'Register queued. Parents are told when it reaches the school.'
              : 'Register queued. Parents of absent pupils are told when it reaches the school.',
      register: sending,
    );
  }

  /// The school refused what was sent: keep the marks here as a draft to fix and send again,
  /// and forget a first sending the school never took.
  Future<void> keepAsDraft(ClassRegister register) async {
    final membership = _requireTeacher();
    final sent = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: registerType,
      entityId: register.id,
    );
    if (sent != null && sent.serverVersion == null) {
      await _localDatabase.deleteLocalRecord(tenantId: membership.schoolId, entityType: registerType, entityId: register.id);
    }
    await _saveDraft(register.copyWith(state: ClassRegisterState.draft));
  }

  Future<void> _saveDraft(ClassRegister register) async {
    final membership = _requireTeacher();
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: draftType,
      entityId: register.id,
      payload: register.toLocalJson(),
    );
  }

  /// (student code, name) for every pupil the school lists in this class.
  Future<List<(String, String)>> _pupils(SchoolMembership membership, MyClassTeacherLink link) async {
    final roster = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: TeacherRoster.rosterType,
      entityId: membership.id,
    );
    for (final item in (roster?.payload['classes'] as List? ?? const [])) {
      if (item is! Map || item['classId'] != link.classId) continue;
      return [
        for (final pupil in (item['students'] as List? ?? const []))
          if (pupil is Map && (pupil['id'] as String? ?? '').isNotEmpty)
            (pupil['id'] as String, pupil['name'] as String? ?? ''),
      ]..sort((a, b) => a.$2.compareTo(b.$2));
    }
    return [
      for (final student in await _roster.studentsIn(link.className)) (student.id, student.name),
    ];
  }

  SchoolMembership _requireTeacher() {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.teacher) {
      throw StateError('The class register needs an active Teacher membership.');
    }
    return membership;
  }
}
