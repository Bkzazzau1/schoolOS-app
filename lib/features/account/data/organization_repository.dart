import '../../../core/auth/auth_repository.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/organization_membership.dart';
import '../domain/organization_school_summary.dart';

enum SchoolKind {
  nursery,
  primary,
  secondary,
  nurseryPrimary,
  primarySecondary,
  nurseryPrimarySecondary,
  college,
  other,
}

extension SchoolKindDetails on SchoolKind {
  String get apiValue => switch (this) {
        SchoolKind.nursery => 'nursery',
        SchoolKind.primary => 'primary',
        SchoolKind.secondary => 'secondary',
        SchoolKind.nurseryPrimary => 'nursery_primary',
        SchoolKind.primarySecondary => 'primary_secondary',
        SchoolKind.nurseryPrimarySecondary => 'nursery_primary_secondary',
        SchoolKind.college => 'college',
        SchoolKind.other => 'other',
      };

  String get label => switch (this) {
        SchoolKind.nursery => 'Nursery',
        SchoolKind.primary => 'Primary',
        SchoolKind.secondary => 'Secondary',
        SchoolKind.nurseryPrimary => 'Nursery + Primary',
        SchoolKind.primarySecondary => 'Primary + Secondary',
        SchoolKind.nurseryPrimarySecondary => 'Nursery + Primary + Secondary',
        SchoolKind.college => 'College',
        SchoolKind.other => 'Other',
      };
}

class CreateSchoolDraft {
  const CreateSchoolDraft({
    required this.name,
    required this.kind,
    required this.location,
    this.state = '',
    this.lga = '',
    this.code = '',
  });

  final String name;
  final SchoolKind kind;
  final String location;

  /// The state's value from [nigerianStates], and the LGA as typed.
  final String state;
  final String lga;

  /// A promo code or another school's invite code, typed while creating the school. A code the
  /// server cannot use stops the creation, so the owner can correct or clear it.
  final String code;

  Map<String, Object?> toJson() => {
        'name': name.trim(),
        'schoolType': kind.apiValue,
        'location': location.trim(),
        if (state.isNotEmpty) 'state': state,
        if (lga.trim().isNotEmpty) 'lga': lga.trim(),
        if (code.trim().isNotEmpty) 'code': code.trim(),
      };
}

/// Server-backed account operations that sit above an individual school tenant.
///
/// School creation is deliberately online-only. The server is responsible for
/// atomically creating the tenant, linking it to the organization, creating the
/// proprietor membership and applying the initial school defaults.
class OrganizationRepository {
  OrganizationRepository({
    required ApiClient api,
    required AuthRepository auth,
  })  : _api = api,
        _auth = auth;

  final ApiClient _api;
  final AuthRepository _auth;

  Future<SchoolMembership> createSchool(
    OrganizationMembership organization,
    CreateSchoolDraft draft, {
    /// Told what the school's code gave it (for example "2 free months"), when it gave anything.
    void Function(String message)? onCodeMessage,
  }) async {
    if (!organization.canCreateSchools) {
      throw const ApiException(
        403,
        'Your account role cannot create schools for this organization.',
      );
    }

    final data = await _api.post(
      'organizations/${organization.organizationId}/schools/',
      body: draft.toJson(),
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }

    final response = Map<String, dynamic>.from(data);
    final codeMessage = response['codeMessage'];
    if (codeMessage is String && codeMessage.trim().isNotEmpty) onCodeMessage?.call(codeMessage.trim());
    final rawMembership = response['membership'] ?? response['schoolMembership'];
    if (rawMembership is! Map) {
      throw const ApiException(
        500,
        'The school was created, but its account membership was not returned.',
      );
    }

    final created = SchoolMembership.fromJson(
      Map<String, dynamic>.from(rawMembership),
    );

    // Refresh the canonical person/session membership list before the new school
    // is opened. This prevents a locally-created membership from bypassing the
    // server-authorized session list enforced by SchoolSessionController.
    final profile = await _auth.refreshProfile();
    return profile.memberships.firstWhere(
      (membership) => membership.id == created.id,
      orElse: () => profile.memberships.firstWhere(
        (membership) => membership.schoolId == created.schoolId,
        orElse: () => throw const ApiException(
          409,
          'The school was created, but your access is not ready yet. Sign in again to refresh it.',
        ),
      ),
    );
  }

  /// Records which state and LGA one of the organization's schools is in.
  Future<OrganizationSchoolSummary> setSchoolPlace(
    String organizationId,
    String schoolId, {
    required String state,
    required String lga,
  }) async {
    final data = await _api.put(
      'organizations/$organizationId/schools/$schoolId/place/',
      body: {'state': state, 'lga': lga.trim()},
    );
    if (data is! Map || data['school'] is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return OrganizationSchoolSummary.fromJson(Map<String, dynamic>.from(data['school'] as Map));
  }

  /// Every school in this organization's own roster - for a billing administrator who may
  /// hold no school-level membership at all, so [AuthProfile.memberships] alone cannot tell
  /// them which schools exist. Read-only; implies no operational permission at any of them.
  Future<List<OrganizationSchoolSummary>> schools(String organizationId) async {
    final data = await _api.get('organizations/$organizationId/schools/');
    if (data is! Map || data['schools'] is! List) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return [
      for (final item in data['schools'] as List)
        if (item is Map) OrganizationSchoolSummary.fromJson(Map<String, dynamic>.from(item)),
    ];
  }
}
