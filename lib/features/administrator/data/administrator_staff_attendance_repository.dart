import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/administrator_staff_attendance_models.dart';
import '../domain/administrator_staff_models.dart';
import 'administrator_staff_repository.dart';

class AdministratorStaffAttendanceSnapshot {
  const AdministratorStaffAttendanceSnapshot({
    required this.records,
    required this.devices,
    required this.summary,
    required this.permissions,
    this.awaitingAttendance = const [],
  });

  final List<StaffAttendanceRecord> records;

  /// Staff the school has on file who have no attendance recorded for this period yet.
  /// They are listed so the register is never mistaken for "this school has no staff",
  /// but they carry no figures: none have been recorded, so none are invented.
  final List<AdministratorStaffRecord> awaitingAttendance;

  int get staffOnRecord => records.length + awaitingAttendance.length;
  final List<StaffAttendanceDevice> devices;
  final PayrollAttendanceSummary summary;
  final StaffAttendancePermissions permissions;
}

class AdministratorStaffAttendanceActionResult {
  const AdministratorStaffAttendanceActionResult({
    required this.success,
    required this.message,
    this.summary,
  });

  final bool success;
  final String message;
  final PayrollAttendanceSummary? summary;
}

class AdministratorStaffAttendanceRepository {
  AdministratorStaffAttendanceRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession;

  static const recordEntityType = 'administrator_staff_attendance';
  static const _recordEntityType = recordEntityType;
  static const _summaryEntityType = 'payroll_attendance_summary';
  static const _summaryId = 'PAYROLL-ATT-2026-09';

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;

  StaffAttendancePermissions permissionsFor(SchoolMembership membership) {
    final allowed = membership.role == SchoolRole.administrator;
    return StaffAttendancePermissions(
      canViewAttendance: allowed,
      canSendPayrollSummary: allowed,
    );
  }

  Future<AdministratorStaffAttendanceSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final storedRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _recordEntityType,
    );

    final records = storedRecords
        .map((item) => StaffAttendanceRecord.fromJson(item.payload))
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    final storedSummary = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: _summaryEntityType,
      entityId: _summaryId,
    );
    final summary = storedSummary == null
        ? PayrollAttendanceSummary(
            id: _summaryId,
            sent: false,
            records: records,
          )
        : PayrollAttendanceSummary.fromJson(storedSummary.payload);

    final recordedIds = {for (final record in records) record.id};
    final directory = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: AdministratorStaffRepository.directoryEntityType,
    );
    final awaiting = directory
        .map((item) => AdministratorStaffRecord.fromJson(item.payload))
        .where((person) => person.id.isNotEmpty && !recordedIds.contains(person.id))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return AdministratorStaffAttendanceSnapshot(
      records: records,
      awaitingAttendance: awaiting,
      devices: const [],
      summary: PayrollAttendanceSummary(
        id: summary.id,
        sent: summary.sent,
        records: records,
      ),
      permissions: permissionsFor(membership),
    );
  }

  Future<AdministratorStaffAttendanceActionResult> sendPayrollSummary(
    List<StaffAttendanceRecord> records,
  ) async {
    final membership = _schoolSession.requireActiveMembership();
    if (!permissionsFor(membership).canSendPayrollSummary) {
      return const AdministratorStaffAttendanceActionResult(
        success: false,
        message: 'This membership cannot send the payroll attendance summary.',
      );
    }

    final summary = PayrollAttendanceSummary(
      id: _summaryId,
      sent: true,
      records: records,
    );
    final existing = await _localDatabase.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: _summaryEntityType,
      entityId: _summaryId,
    );

    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _summaryEntityType,
      entityId: _summaryId,
      payload: summary.toJson(),
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _summaryEntityType,
      entityId: _summaryId,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: summary.toJson(),
      baseVersion: existing?.serverVersion,
    );

    return AdministratorStaffAttendanceActionResult(
      success: true,
      message:
          'Attendance summary sent offline and queued for sync. Review holds remain holds; no salary deduction or employment action was created.',
      summary: summary,
    );
  }

  String buildExportPreview(List<StaffAttendanceRecord> records) {
    final buffer = StringBuffer(
      'Staff ID,Name,Role,Section,Expected,Present,Leave,Late,Unexplained,Payroll State\n',
    );
    for (final record in records) {
      buffer.writeln([
        record.id,
        record.name,
        record.role,
        record.section,
        record.expected,
        record.present,
        record.leave,
        record.late,
        record.unexplained,
        record.payrollState,
      ].join(','));
    }
    return buffer.toString().trimRight();
  }
}
