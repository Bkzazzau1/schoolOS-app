import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/transferverify/data/bad_debt_classification_repository.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const admin = SchoolMembership(id: 'm-admin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.administrator);
const owner = SchoolMembership(id: 'm-owner', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.proprietor);

Map<String, Object?> registration(String id, String first, {Map<String, Object?>? note}) => {
      'registrationId': 'REG-$id',
      'firstName': first,
      'surname': 'Newcomer',
      'proposedClass': 'Primary 1',
      'academicSection': 'Primary',
      'studentId': 'PRI-$id',
      'status': 'Active',
      'primaryGuardian': 'Sample Guardian',
      'guardianPhone': '08031234567',
      'canonicalActive': true,
      if (note != null) 'transferVerifyOverride': note,
    };

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([admin, owner]);
    for (final payload in [
      registration('001', 'Plain'),
      registration('002', 'Flagged', note: {
        'kind': 'match_overridden',
        'schools': ['Greenwood Academy'],
        'alertIds': ['alert-1'],
        'byName': 'Review Admin',
        'at': '2026-12-18T10:00:00Z',
      }),
    ]) {
      await db.upsertLocalRecord(
        tenantId: 'school-1',
        entityType: 'student_registration',
        entityId: payload['registrationId']! as String,
        payload: payload,
        serverVersion: 1,
        isDirty: false,
      );
    }
  });

  test('the office sees the note on that student\'s file and on nobody else\'s', () async {
    await session.selectSchool(admin);
    final snapshot = await AdministratorStudentsRepository(localDatabase: db, schoolSession: session).load();
    final byId = {for (final student in snapshot.students) student.id: student};
    expect(byId['PRI-002']!.admissionNote, contains('possible match with Greenwood Academy'));
    expect(byId['PRI-002']!.admissionNote, contains('Decided by Review Admin on 2026-12-18'));
    expect(byId['PRI-001']!.admissionNote, isEmpty);
  });

  test('the owner gets a list of admissions that went past TransferVerify', () async {
    await session.selectSchool(owner);
    final snapshot = await BadDebtClassificationRepository(localDatabase: db, schoolSession: session).load();
    expect(snapshot.admissionOverrides, hasLength(1));
    expect(snapshot.admissionOverrides.single.student, 'Flagged Newcomer');
    expect(snapshot.admissionOverrides.single.className, 'Primary 1');
    expect(snapshot.admissionOverrides.single.note, contains('Greenwood Academy'));
  });
}
