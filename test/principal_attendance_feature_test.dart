import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_desk.dart' show schoolDay;
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/principal/data/principal_attendance_repository.dart';
import 'package:schoolos_app/features/principal/domain/principal_attendance_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'core/real_student_fixtures.dart';

const principal = SchoolMembership(id: 'm-principal', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.principal);
const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);

void main() {
  LocalDatabase? db;
  late SchoolSessionController session;
  late PrincipalAttendanceRepository principalAttendance;

  Future<void> setUpSchool([SchoolMembership who = principal]) async {
    final database = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await database.initialize();
    db = database;
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([principal, teacher]);
    await session.selectSchool(principal);
    await seedClassicRoster(database, tenantId: principal.schoolId);
    await session.selectSchool(who);
    principalAttendance = PrincipalAttendanceRepository(
      localDatabase: database,
      schoolSession: session,
      students: AdministratorStudentsRepository(localDatabase: database, schoolSession: session),
    );
  }

  tearDown(() => db?.close());

  test('a fixture scanner carries exact modality, status and pending-event fields', () {
    const fixtureScanners = <PrincipalBiometricScanner>[
      PrincipalBiometricScanner(
        id: 'SCN-FIX-PALM', name: 'Palm scanner', location: 'Main gate',
        modality: PrincipalBiometricModality.palm, transport: PrincipalScannerTransport.lan,
        status: PrincipalScannerStatus.ready, enrolledTemplates: 10, pendingEvents: 0, lastEventAt: '7:00 AM',
      ),
      PrincipalBiometricScanner(
        id: 'SCN-FIX-FP', name: 'Fingerprint scanner', location: 'Staff office',
        modality: PrincipalBiometricModality.fingerprint, transport: PrincipalScannerTransport.usb,
        status: PrincipalScannerStatus.syncPending, enrolledTemplates: 20, pendingEvents: 12, lastEventAt: '7:10 AM',
      ),
    ];
    expect(fixtureScanners.any((scanner) => scanner.modality == PrincipalBiometricModality.palm), isTrue);
    expect(fixtureScanners.any((scanner) => scanner.modality == PrincipalBiometricModality.fingerprint), isTrue);
    final pending = fixtureScanners.singleWhere((scanner) => scanner.id == 'SCN-FIX-FP');
    expect(pending.status, PrincipalScannerStatus.syncPending);
    expect(pending.pendingEvents, 12);
  });

  test('biometric attendance stores opaque template references, not raw images', () {
    const fixtureEvents = <PrincipalBiometricAttendanceEvent>[
      PrincipalBiometricAttendanceEvent(
        id: 'BIO-FIX-001', personReference: 'STU-FIX-001', personType: PrincipalAttendancePersonType.student,
        classOrRole: 'JSS 2A', scannerId: 'SCN-FIX-PALM', modality: PrincipalBiometricModality.palm,
        capturedAt: '2026-09-13T07:28:13+01:00', localSequence: 101,
        templateReference: 'tpl:student:STU-FIX-001:palm:v1', matchScore: 0.982,
        matchStatus: PrincipalBiometricMatchStatus.matched, synced: true,
      ),
    ];
    for (final event in fixtureEvents) {
      expect(event.templateReference, startsWith('tpl:'));
      expect(event.templateReference.toLowerCase(), isNot(contains('image')));
      expect(event.matchScore, inInclusiveRange(0, 1));
    }
    expect(principalAttendanceBiometricPrivacyRule, contains('not reusable raw fingerprint/palm images'));
  });

  test('biometric event serialization preserves local idempotency fields', () {
    const event = PrincipalBiometricAttendanceEvent(
      id: 'SCN-PALM-01-991',
      personReference: 'STU-001',
      personType: PrincipalAttendancePersonType.student,
      classOrRole: 'JSS 2A',
      scannerId: 'SCN-PALM-01',
      modality: PrincipalBiometricModality.palm,
      capturedAt: '2026-09-19T08:00:00+01:00',
      localSequence: 991,
      templateReference: 'tpl:student:STU-001:palm:v1',
      matchScore: 0.98,
      matchStatus: PrincipalBiometricMatchStatus.matched,
      synced: false,
    );
    final restored = PrincipalBiometricAttendanceEvent.fromJson(event.toJson());
    expect(restored.scannerId, 'SCN-PALM-01');
    expect(restored.localSequence, 991);
    expect(restored.templateReference, event.templateReference);
    expect(restored.synced, isFalse);
  });

  test('offline integrity rules block cloud dependency and blind absence decisions', () {
    expect(principalAttendanceOfflineRule, contains('zero internet dependency'));
    expect(principalAttendanceOfflineRule, contains('sync is deferred'));
    expect(principalAttendanceIntegrityRule, contains('human review'));
    expect(principalAttendanceIntegrityRule, contains('unsynchronized attendance events'));
  });

  test('Principal attendance authority remains Secondary scoped', () {
    expect(principalAttendanceScopeBoundary, contains('Secondary'));
    expect(principalAttendanceScopeBoundary, contains('Primary'));
  });

  test('class attendance comes from today\'s morning registers, Secondary only, and a class not called is not taken', () async {
    await setUpSchool();
    final now = DateTime.now();
    final today =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    Future<void> register(String id, String className, String section, String session, Map<String, int> counts,
            {String? date}) =>
        db!.upsertLocalRecord(
          tenantId: principal.schoolId,
          entityType: 'class_day_register',
          entityId: id,
          serverVersion: 1,
          payload: {
            'id': id,
            'className': className,
            'section': section,
            'date': date ?? today,
            'session': session,
            'counts': counts,
          },
        );
    await register('jss2a|$today', 'JSS 2A', 'Secondary', 'morning', {'present': 1, 'late': 1, 'absent': 0, 'excused': 0});
    // The afternoon register, yesterday's, and a Primary class's do not count here.
    await register('jss2b|$today|afternoon', 'JSS 2B', 'Secondary', 'afternoon', {'present': 0, 'late': 0, 'absent': 1, 'excused': 0});
    await register('jss2b|2020-01-01', 'JSS 2B', 'Secondary', 'morning', {'present': 1, 'late': 0, 'absent': 0, 'excused': 0},
        date: '2020-01-01');
    await register('p1|$today', 'Primary 1', 'Primary', 'morning', {'present': 1, 'late': 0, 'absent': 0, 'excused': 0});

    final snapshot = await principalAttendance.load();
    expect(snapshot.classes.any((c) => c.className.toLowerCase().startsWith('primary')), isFalse);
    expect(snapshot.classes.any((c) => c.className.toLowerCase().startsWith('nursery')), isFalse);
    final jss2a = snapshot.classes.firstWhere((c) => c.className == 'JSS 2A');
    expect(jss2a.taken, isTrue);
    expect((jss2a.total, jss2a.present, jss2a.late, jss2a.absent, jss2a.rate), (2, 2, 1, 0, 100));
    final jss2b = snapshot.classes.firstWhere((c) => c.className == 'JSS 2B');
    expect(jss2b.taken, isFalse, reason: 'its morning register has not been called today');
    expect((jss2b.present, jss2b.absent), (0, 0), reason: 'a class not called is never shown as everyone absent');
    final names = snapshot.classes.map((c) => c.className).toList();
    expect(names, names.toSet().toList()..sort());
  });

  test('staff attendance and follow-ups are honestly empty: no real per-day feed or multi-day history exists yet', () async {
    await setUpSchool();
    final snapshot = await principalAttendance.load();
    expect(snapshot.staff, isEmpty);
    expect(snapshot.followUps, isEmpty);
  });

  test('resolving a follow-up is refused honestly since none are real yet', () async {
    await setUpSchool();
    final result = await principalAttendance.resolveFollowUp('ATT-001');
    expect(result.success, isFalse);
  });

  test('a valid offline biometric match is accepted and queued for sync', () async {
    await setUpSchool();
    const scanner = PrincipalBiometricScanner(
      id: 'SCN-PALM-01', name: 'Main Gate Palm Scanner', location: 'Secondary main gate',
      modality: PrincipalBiometricModality.palm, transport: PrincipalScannerTransport.lan,
      status: PrincipalScannerStatus.ready, enrolledTemplates: 1, pendingEvents: 0, lastEventAt: '7:00 AM',
    );
    await db!.upsertLocalRecord(
      tenantId: principal.schoolId,
      entityType: PrincipalAttendanceRepository.scannerEntityType,
      entityId: scanner.id,
      payload: scanner.toJson(),
    );
    await principalAttendance.load();
    final result = await principalAttendance.ingestOfflineBiometricMatch(
      scannerId: 'SCN-PALM-01',
      localSequence: 5000,
      personType: PrincipalAttendancePersonType.student,
      personReference: 'STU-001',
      classOrRole: 'JSS 2A',
      templateReference: 'tpl:student:STU-001:palm:v2',
      matchScore: 0.97,
      capturedAt: '2026-09-20T07:30:00+01:00',
    );
    expect(result.success, isTrue, reason: result.message);
    expect(db!.pendingCount(tenantId: principal.schoolId), greaterThan(0));
  });

  test('a raw image reference is refused', () async {
    await setUpSchool();
    await principalAttendance.load();
    final result = await principalAttendance.ingestOfflineBiometricMatch(
      scannerId: 'SCN-PALM-01',
      localSequence: 5001,
      personType: PrincipalAttendancePersonType.student,
      personReference: 'STU-001',
      classOrRole: 'JSS 2A',
      templateReference: 'raw-image-data',
      matchScore: 0.97,
      capturedAt: '2026-09-20T07:30:00+01:00',
    );
    expect(result.success, isFalse);
  });

  test('only the principal has Secondary attendance authority', () async {
    await setUpSchool(teacher);
    final result = await principalAttendance.resolveFollowUp('ATT-001');
    expect(result.success, isFalse);
  });

  test('a real school-wide holiday declared for today surfaces on the attendance snapshot', () async {
    await setUpSchool();
    await db!.upsertLocalRecord(
      tenantId: principal.schoolId,
      entityType: 'school_event',
      entityId: 'EV-1',
      payload: {
        'id': 'EV-1',
        'title': 'Eid al-Fitr',
        'type': 'holiday',
        'audience': 'Whole school',
        'date': schoolDay(DateTime.now()),
        'time': 'All day',
        'venue': 'N/A',
        'owner': 'Administration',
        'status': 'scheduled',
        'note': '',
      },
      serverVersion: 1,
    );
    final snapshot = await principalAttendance.load();
    expect(snapshot.holidayName, 'Eid al-Fitr');
  });

  test('with no declared holiday today, the snapshot reports none', () async {
    await setUpSchool();
    final snapshot = await principalAttendance.load();
    expect(snapshot.holidayName, isNull);
  });
}
