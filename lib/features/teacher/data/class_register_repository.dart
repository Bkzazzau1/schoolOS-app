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

/// The class teacher's daily register: one mark per pupil per day, which the school turns into
/// each pupil's school day and a message to their parents (`apps/class_register`).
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

  /// This class's register for [day]: the draft being marked here, else what was sent, else a
  /// fresh register with every pupil unmarked.
  Future<ClassRegister> open(MyClassTeacherLink link, DateTime day) async {
    final membership = _requireTeacher();
    final date = isoDay(day);
    final id = registerIdFor(link.classId, date);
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
      entries: entries,
      state: state,
      submittedAt: submittedAt,
    );
  }

  /// What was last sent for each of the allowed days, so the screen can show which days still
  /// need their register.
  Future<Map<String, ClassRegisterState>> sentDays(MyClassTeacherLink link) async {
    final membership = _requireTeacher();
    final result = <String, ClassRegisterState>{};
    for (final day in allowedDays) {
      final id = registerIdFor(link.classId, isoDay(day));
      final sent = await _localDatabase.getLocalRecord(tenantId: membership.schoolId, entityType: registerType, entityId: id);
      final state = _stateOf(sent);
      if (state != null) result[isoDay(day)] = state;
    }
    return result;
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
    if (!register.everyoneMarked) {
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
          ? 'Changes queued. Parents of pupils whose mark changed will be told when it reaches the school.'
          : 'Register queued. Parents will be told when it reaches the school.',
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
