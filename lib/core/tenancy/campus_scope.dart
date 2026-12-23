import '../database/local_database.dart';
import '../../shared/models/school_membership.dart';

/// Mirrors `apps.owner.jobs.access`'s own entity type and payload shape - read here only, never
/// written; the proprietor gives a scoped assignment through the existing Job Assignments screen.
const campusScopeJobAssignmentEntityType = 'owner_job_assignment';

/// The same real `apps.structure` entity type `AcademicSection`/`Campus` already sync as - read
/// here only to resolve a sectionHead assignment's own real campus.
const campusScopeSectionEntityType = 'academic_section';

/// The school's campuses and classes, as `apps.structure` and `apps.academics` sync them.
const campusScopeCampusEntityType = 'campus';
const campusScopeClassEntityType = 'academic_class';

/// The one real campus this membership's authority is limited to, from a real active job
/// assignment the owner gave them - either a direct campus grant, or a sectionHead assignment
/// whose own section has a real campus. Null means whole-school: the default for everyone until
/// the owner sets a scoped assignment up, so nothing changes for a school that never does.
/// Mirrors `apps.owner.jobs.access.campus_scope_for` exactly - keep both in sync.
Future<String?> campusScopeFor(LocalDatabase database, SchoolMembership membership) async {
  // The owner always has the whole school (apps.owner.jobs.campus.scope).
  if (membership.role == SchoolRole.proprietor) return null;
  final records = await database.getLocalRecords(
    tenantId: membership.schoolId,
    entityType: campusScopeJobAssignmentEntityType,
  );
  for (final record in records) {
    final payload = record.payload;
    if (payload['status'] != 'active' || payload['membershipId'] != membership.id) continue;
    final campusId = payload['campusId'] as String?;
    if (campusId != null && campusId.isNotEmpty) return campusId;
    final sectionId = payload['sectionId'] as String?;
    if (sectionId == null || sectionId.isEmpty) continue;
    final section = await database.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: campusScopeSectionEntityType,
      entityId: sectionId,
    );
    final sectionCampusId = section?.payload['campusId'] as String?;
    if (sectionCampusId != null && sectionCampusId.isNotEmpty) return sectionCampusId;
  }
  return null;
}

/// The school's campuses, id to name, in name order. A school with fewer than two has nothing to
/// choose between, so screens show campus choices only when this has two or more.
Future<Map<String, String>> campusNamesFor(LocalDatabase database, String schoolId) async {
  final records = await database.getLocalRecords(
    tenantId: schoolId,
    entityType: campusScopeCampusEntityType,
  );
  final named = [
    for (final record in records)
      if ('${record.payload['id'] ?? ''}'.isNotEmpty && '${record.payload['name'] ?? ''}'.isNotEmpty)
        MapEntry('${record.payload['id']}', '${record.payload['name']}'),
  ]..sort((a, b) => a.value.compareTo(b.value));
  return Map.fromEntries(named);
}

/// Whether something placed on [campusId] ('' or null for no campus) is for someone limited to
/// [scope] (null for the whole school). Mirrors `apps.owner.jobs.campus.sees_campus`.
bool campusVisibleTo(String? scope, Object? campusId) =>
    scope == null || '${campusId ?? ''}' == scope;

/// How a class name is compared: class names are unique in a school with case ignored.
String campusClassKey(Object? className) => '${className ?? ''}'.trim().toLowerCase();

/// Whether records naming a class are this membership's to see, or null when they have the whole
/// school. A class not yet placed on any campus is nobody's campus: only the whole school sees it.
/// Mirrors `apps.owner.jobs.campus.sees_class` - keep both in sync.
Future<bool Function(Object? className)?> campusClassFilterFor(
  LocalDatabase database,
  SchoolMembership membership,
) async {
  final campusId = await campusScopeFor(database, membership);
  if (campusId == null) return null;
  final classes = await database.getLocalRecords(
    tenantId: membership.schoolId,
    entityType: campusScopeClassEntityType,
  );
  final onCampus = <String>{
    for (final record in classes)
      if (record.payload['campusId'] == campusId) campusClassKey(record.payload['name']),
  }..remove('');
  return (className) => onCampus.contains(campusClassKey(className));
}
