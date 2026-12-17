import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_store.dart';
import 'package:schoolos_app/features/administrator/data/administrator_staff_attendance_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_staff_repository.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_staff_attendance_models.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_website_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

class _Database implements LocalDatabase {
  final records = <String, LocalRecord>{};
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final a = invocation.namedArguments;
    final key = '${a[#tenantId]}/${a[#entityType]}/${a[#entityId]}';
    switch (invocation.memberName) {
      case #getLocalRecord:
        return Future<LocalRecord?>.value(records[key]);
      case #getLocalRecords:
        return Future<List<LocalRecord>>.value(
          records.values
              .where((r) => r.tenantId == a[#tenantId] && r.entityType == a[#entityType])
              .toList(),
        );
    }
    return super.noSuchMethod(invocation);
  }

  void put(String type, String id, Map<String, Object?> payload) {
    records['a/$type/$id'] = LocalRecord(
      tenantId: 'a',
      entityType: type,
      entityId: id,
      payload: payload,
      updatedAt: DateTime.now(),
      isDirty: false,
    );
  }
}

const _admin = SchoolMembership(
  id: 'admin', schoolId: 'a', schoolName: 'A', role: SchoolRole.administrator);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('staff on file with no attendance yet are listed, without invented figures', () async {
    final db = _Database()
      ..put(AdministratorStaffRepository.directoryEntityType, 'STAFF-1', {
        'id': 'STAFF-1', 'name': 'Review Teacher', 'role': 'Teacher', 'section': 'Primary',
      })
      ..put(AdministratorStaffRepository.directoryEntityType, 'STAFF-2', {
        'id': 'STAFF-2', 'name': 'Amina Yusuf', 'role': 'Teacher', 'section': 'Primary',
      })
      ..put(AdministratorStaffAttendanceRepository.recordEntityType, 'STAFF-2', const StaffAttendanceRecord(
        id: 'STAFF-2', name: 'Amina Yusuf', role: 'Teacher', section: 'Primary',
        expected: 22, present: 21, leave: 1, late: 0, unexplained: 0,
        status: StaffAttendanceReviewStatus.ready,
      ).toJson());
    FlutterSecureStorage.setMockInitialValues({});
    final session = SchoolSessionController(store: SchoolSessionStore());
    addTearDown(session.dispose);
    await session.setMemberships([_admin]);
    await session.selectSchool(_admin);

    final snapshot = await AdministratorStaffAttendanceRepository(
      localDatabase: db,
      schoolSession: session,
    ).load();

    expect(snapshot.staffOnRecord, 2);
    expect(snapshot.records.map((r) => r.id), ['STAFF-2']);
    expect(snapshot.awaitingAttendance.map((p) => p.name), ['Review Teacher']);
    // The payroll summary still carries only real attendance.
    expect(snapshot.summary.records.map((r) => r.id), ['STAFF-2']);
  });

  test('website settings saved with fields missing still open', () {
    final settings = AdministratorWebsiteSettings.fromJson({'heroHeadline': 'Welcome'});
    expect(settings.heroHeadline, 'Welcome');
    expect(settings.heroSupportingText, '');
    expect(settings.admissionsOpen, isFalse);
    expect(settings.admissionSession, '');
  });
}
