import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import 'dart:math';
import '../../../core/tenancy/campus_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../proprietor/data/owner_staff_profile_repository.dart';
import '../../proprietor/domain/owner_staff_profile_models.dart';
import '../domain/administrator_staff_models.dart';
import '../domain/support_staff_roles.dart';

class AdministratorStaffSnapshot {
  const AdministratorStaffSnapshot({
    required this.staff,
    required this.permissions,
    this.campuses = const {},
    this.canPlaceOnCampus = false,
    this.staffCampuses = const {},
  });

  final List<AdministratorStaffRecord> staff;
  final AdministratorStaffPermissions permissions;

  /// The school's campuses, id to name. Campus details show only when there are two or more.
  final Map<String, String> campuses;

  /// Whether this person may move staff between campuses: the owner, in a school with two or more.
  final bool canPlaceOnCampus;

  /// Each staff member's campus (by staff id): their own, or else their section's ('' for neither).
  final Map<String, String> staffCampuses;

  bool get showsCampus => campuses.length >= 2;
}

class AdministratorStaffRepository {
  AdministratorStaffRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession;

  static const directoryEntityType = 'administrator_staff_directory';
  static const _entityType = directoryEntityType;

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;

  AdministratorStaffPermissions permissionsFor(SchoolMembership membership) {
    final allowed = membership.role == SchoolRole.administrator || membership.role == SchoolRole.proprietor;
    return AdministratorStaffPermissions(
      canViewDirectory: allowed,
      canReviewOperationalFile: allowed,
    );
  }

  Future<AdministratorStaffSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final records = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _entityType,
    );

    // Someone the owner limited to one campus sees that campus's staff only (as the server sends).
    final scope = await campusScopeFor(_localDatabase, membership);
    // A staff member with no campus of their own is on the campus of the section they work in.
    final campusOf = await staffCampusResolverFor(_localDatabase, membership.schoolId);
    final everyone = records.map((record) => AdministratorStaffRecord.fromJson(record.payload));
    final staffCampuses = {for (final person in everyone) person.id: campusOf(person.campusId, person.section)};
    final staff = everyone
        .where((person) => campusVisibleTo(scope, staffCampuses[person.id]))
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final campuses = await campusNamesFor(_localDatabase, membership.schoolId);

    return AdministratorStaffSnapshot(
      staff: staff,
      permissions: permissionsFor(membership),
      campuses: campuses,
      canPlaceOnCampus: membership.role == SchoolRole.proprietor && campuses.length >= 2,
      staffCampuses: staffCampuses,
    );
  }

  /// The owner places a staff member on a campus ('' takes them off every campus, so only people
  /// with the whole school see them). Someone limited to that campus then sees them, and they are
  /// counted with that campus.
  Future<void> setCampus({required String staffId, required String campusId}) async {
    final member = _schoolSession.requireActiveMembership();
    if (member.role != SchoolRole.proprietor) {
      throw StateError('Only the owner moves staff between campuses.');
    }
    final existing = await _localDatabase.getLocalRecord(
      tenantId: member.schoolId,
      entityType: _entityType,
      entityId: staffId,
    );
    if (existing == null) throw StateError('That staff member is not on this device yet.');
    final campuses = await campusNamesFor(_localDatabase, member.schoolId);
    if (campusId.isNotEmpty && !campuses.containsKey(campusId)) {
      throw ArgumentError('Choose a campus in this school.');
    }
    if ((existing.payload['campusId'] ?? '') == campusId) return;
    final payload = <String, Object?>{...existing.payload, 'campusId': campusId};
    await _localDatabase.upsertLocalRecord(
      tenantId: member.schoolId,
      entityType: _entityType,
      entityId: staffId,
      payload: payload,
      serverVersion: existing.serverVersion,
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: member.schoolId,
      membershipId: member.id,
      entityType: _entityType,
      entityId: staffId,
      operation: SyncOperation.update,
      payload: payload,
      baseVersion: existing.serverVersion,
    );
  }

  /// With an [email], also queues an onboarding request asking the new staff
  /// member to fill in their details and provide documents. The email itself
  /// is sent by the school backend once connected.
  Future<void> registerSupportStaff({required String name, required String role,
    required String workArea, String email = '', String campusId = ''}) async {
    final member = _schoolSession.requireActiveMembership();
    if (member.role != SchoolRole.proprietor) {
      throw StateError('Only the owner can add staff directly. Others propose staff for the owner to approve.');
    }
    if (name.trim().isEmpty || workArea.trim().isEmpty || !supportStaffRoles.containsKey(role)) {
      throw ArgumentError('Enter a name, support role and assigned work area.');
    }
    if (campusId.isNotEmpty && !(await campusNamesFor(_localDatabase, member.schoolId)).containsKey(campusId)) {
      throw ArgumentError('Choose a campus in this school.');
    }
    final id = 'STAFF-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(0x7fffffff)}';
    final record = AdministratorStaffRecord(id: id, name: name.trim(),
      role: supportStaffRoles[role]!, section: workArea.trim(),
      fileStatus: AdministratorStaffFileStatus.missingDocument, campusId: campusId);
    final payload = <String, Object?>{...record.toJson(),
      'staffCategory': 'support', 'supportRole': role,
      'createdByMembershipId': member.id,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    final contact = email.trim().toLowerCase();
    if (contact.isNotEmpty && !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(contact)) {
      throw ArgumentError('Enter a valid email address.');
    }
    await _localDatabase.upsertLocalRecord(tenantId: member.schoolId,
      entityType: _entityType, entityId: id, payload: payload, isDirty: true);
    await _localDatabase.queueMutation(tenantId: member.schoolId, membershipId: member.id,
      entityType: _entityType, entityId: id, operation: SyncOperation.create, payload: payload);
    if (contact.isNotEmpty) {
      final onboarding = <String, Object?>{
        ...StaffProfile(
          staffId: id,
          onboardingEmail: contact,
          onboardingStatus: StaffOnboardingStatus.invitePending,
          documents: [for (final n in defaultRequiredDocuments) StaffRequiredDocument(name: n)],
        ).toJson(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
        'updatedByMembershipId': member.id,
      };
      await _localDatabase.upsertLocalRecord(tenantId: member.schoolId,
        entityType: OwnerStaffProfileRepository.entityType, entityId: id, payload: onboarding, isDirty: true);
      await _localDatabase.queueMutation(tenantId: member.schoolId, membershipId: member.id,
        entityType: OwnerStaffProfileRepository.entityType, entityId: id, operation: SyncOperation.create, payload: onboarding);
    }
  }
}
