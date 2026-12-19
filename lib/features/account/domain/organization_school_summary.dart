/// One school in an organization's own roster, as a billing administrator sees it - never a
/// [SchoolMembership]: holding this does not imply any school-level role or operational
/// permission (Phase D Stage 1.5, Task 5).
class OrganizationSchoolSummary {
  const OrganizationSchoolSummary({
    required this.id,
    required this.name,
    this.organizationId,
    this.schoolType = '',
    this.location = '',
    this.state = '',
    this.lga = '',
    this.isActive = true,
  });

  final String id;
  final String? organizationId;
  final String name;
  final String schoolType;
  final String location;

  /// Which state (a value from nigerianStates) and LGA it is in; empty until given.
  final String state;
  final String lga;
  final bool isActive;

  bool get placeMissing => state.isEmpty || lga.isEmpty;

  factory OrganizationSchoolSummary.fromJson(Map<String, dynamic> json) =>
      OrganizationSchoolSummary(
        id: json['id'] as String? ?? '',
        organizationId: json['organizationId'] as String?,
        name: json['name'] as String? ?? 'School',
        schoolType: json['schoolType'] as String? ?? '',
        location: json['location'] as String? ?? '',
        state: json['state'] as String? ?? '',
        lga: json['lga'] as String? ?? '',
        isActive: json['isActive'] as bool? ?? true,
      );
}
