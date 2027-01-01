import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/print/presentation/print_duty_tile.dart';
import 'package:schoolos_app/features/proprietor/data/owner_staff_profile_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_assignment_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_profile_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_roster.dart';
import 'package:schoolos_app/features/teacher/domain/teacher_profile_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);

/// What a teacher sends is checked the way the school server checks it, so it is not refused after it leaves
/// the phone (the audit of 2027-01-01).
void main() {
  late LocalDatabase db;

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
  });
  tearDown(() {
    LocalDatabase.blockDemoSeeds = false;
    db.close();
  });

  group('an assignment\'s due date', () {
    final now = DateTime(2027, 1, 10, 9);
    String? problem(String raw, {bool publish = false}) =>
        TeacherAssignmentRepository.dueDateProblem(raw, required: publish, mustBeFuture: publish, now: now);

    test('a real date and time passes, with or without seconds, T or a space', () {
      for (final raw in ['2027-02-26T16:00', '2027-02-26 16:00', '2027-02-26T16:00:30', '2027-2-6T9:05', '2027-02-26T16:00Z']) {
        expect(problem(raw, publish: true), isNull, reason: raw);
      }
    });

    test('a date that does not exist is caught before the server sees it', () {
      for (final raw in ['2027-02-30T16:00', '2027-02-10T25:00', '2027-13-01T09:00', '2027-02-10T09:61']) {
        expect(problem(raw), contains('does not exist'), reason: raw);
      }
    });

    test('text that is not a date, and a past time when publishing', () {
      expect(problem('Friday 4pm'), contains('like 2027-02-26T16:00'));
      expect(problem('30/09/2027'), contains('like 2027-02-26T16:00'));
      expect(problem('2027-01-09T16:00'), isNull, reason: 'a draft may be in the past');
      expect(problem('2027-01-09T16:00', publish: true), 'Set a due date and time in the future.');
      expect(problem('', publish: true), 'Add a due date and time before publishing.');
      expect(problem(''), isNull);
    });
  });

  group('the outbox', () {
    test('a like taken back before it was sent is never sent', () async {
      await db.queueMutation(
        tenantId: 'school-1',
        membershipId: teacher.id,
        entityType: 'community_reaction',
        entityId: 'POST-1:m-teacher',
        operation: SyncOperation.create,
        payload: const {'postId': 'POST-1', 'kind': 'like'},
      );
      await db.queueMutation(
        tenantId: 'school-1',
        membershipId: teacher.id,
        entityType: 'community_reaction',
        entityId: 'POST-1:m-teacher',
        operation: SyncOperation.delete,
        payload: const {},
      );
      expect(await db.pendingMutations(tenantId: 'school-1'), isEmpty);
    });

    test('changes refused for an id with "|" go again; kinds no server takes leave the queue', () async {
      Future<String> queue(String type, String id) => db.queueMutation(
            tenantId: 'school-1',
            membershipId: teacher.id,
            entityType: type,
            entityId: id,
            operation: SyncOperation.create,
            payload: const {'x': 1},
          );
      final plan = await queue('teacher_lesson_plan', 'plan|e1|2027-01-04');
      final note = await queue('teacher_student_note', 'STU-1');
      final other = await queue('academic_assessment', 'assessment-1');
      await db.upsertLocalRecord(tenantId: 'school-1', entityType: 'teacher_student_note', entityId: 'STU-1', payload: const {}, isDirty: true);
      db.markMutationFailed(plan, 'entityId: ${LocalDatabase.refusedIdMessage}');
      db.markMutationFailed(other, 'Enter a title.');

      expect(db.repairRefusedChanges(tenantId: 'school-1'), 2);
      final pending = await db.pendingMutations(tenantId: 'school-1');
      expect(pending.map((m) => m.entityId), ['plan|e1|2027-01-04']);
      expect(pending.single.id, isNot(plan), reason: 'a new mutation id, as the server remembers its old answer');
      expect(pending.map((m) => m.id), isNot(contains(note)));
      expect((await db.getLocalRecord(tenantId: 'school-1', entityType: 'teacher_student_note', entityId: 'STU-1'))!.isDirty, isFalse);
      // A refusal for another reason is left for the teacher to see.
      expect(db.syncQueueItems(tenantId: 'school-1').where((item) => item.id == other), hasLength(1));
      expect(db.repairRefusedChanges(tenantId: 'school-1'), 0, reason: 'nothing is repaired twice');
    });
  });

  group('a teacher\'s contact details', () {
    late SchoolSessionController session;
    late TeacherProfileRepository profiles;

    Future<void> signIn() async {
      session = SchoolSessionController(store: FakeSessionStore());
      await session.setMemberships([teacher]);
      await session.selectSchool(teacher);
      profiles = TeacherProfileRepository(
        localDatabase: db,
        schoolSession: session,
        roster: TeacherRoster(
          database: db,
          session: session,
          students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
        ),
      );
    }

    const contact = TeacherProfileContact(
      phone: '08031234567',
      email: 'teacher@school.ng',
      address: '12 School Road',
      nextOfKin: 'Aisha Bello',
      emergencyPhone: '08039876543',
    );

    test('go to the teacher\'s own staff record, which the school office keeps', () async {
      await signIn();
      LocalDatabase.blockDemoSeeds = true;
      await db.upsertLocalRecord(
        tenantId: 'school-1',
        entityType: OwnerStaffProfileRepository.entityType,
        entityId: 'STF-1',
        serverVersion: 4,
        payload: {
          'staffId': 'STF-1',
          'linkedMembershipId': teacher.id,
          'personal': {'phone': '08000000000', 'nin': '12345678901', 'gender': 'Female'},
          'payment': {'bankName': 'Bank'},
        },
      );
      final result = await profiles.saveContact(contact);
      expect(result.success, isTrue, reason: result.message);

      final queued = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(queued.entityType, 'owner_staff_profile');
      expect(queued.entityId, 'STF-1');
      expect(queued.operation, SyncOperation.update);
      expect(queued.baseVersion, 4);
      final personal = queued.payload['personal'] as Map;
      expect(personal['phone'], '08031234567');
      expect(personal['nextOfKinName'], 'Aisha Bello');
      expect(personal['nextOfKinPhone'], '08039876543');
      expect(personal['nin'], '12345678901', reason: 'the rest of the record is kept as it was');
      expect(queued.payload['payment'], {'bankName': 'Bank'});

      final shown = (await profiles.load()).profile.contact;
      expect(shown.address, '12 School Road');
      expect(shown.pendingSync, isTrue);
    });

    test('without a linked staff record at a school, nothing is queued to be refused', () async {
      await signIn();
      LocalDatabase.blockDemoSeeds = true;
      final result = await profiles.saveContact(contact);
      expect(result.success, isFalse);
      expect(result.message, contains('not linked to a staff record'));
      expect(await db.pendingMutations(tenantId: 'school-1'), isEmpty);
    });
  });

  test('the print tile shows only to the roles the server takes orders and payments from', () {
    expect(holdsPrintDuty({printOrderDuty}, role: SchoolRole.principal), isTrue);
    expect(holdsPrintDuty({printPayDuty}, role: SchoolRole.accountant), isTrue);
    expect(holdsPrintDuty({printPayDuty}, role: SchoolRole.administrator), isTrue);
    expect(holdsPrintDuty({printOrderDuty, printPayDuty}, role: SchoolRole.teacher), isFalse);
    expect(holdsPrintDuty({printOrderDuty}, role: SchoolRole.accountant), isFalse);
  });
}
