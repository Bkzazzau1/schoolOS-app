import 'student_details.dart';

enum StudentRegistrationStatus {
  inProgress('Admission in progress'),
  active('Active');

  const StudentRegistrationStatus(this.label);
  final String label;

  static StudentRegistrationStatus fromLabel(String? value) {
    return values.firstWhere(
      (item) => item.label == value,
      orElse: () => StudentRegistrationStatus.inProgress,
    );
  }
}

class StudentRegistrationRecord {
  const StudentRegistrationRecord({
    required this.registrationId,
    required this.firstName,
    required this.surname,
    required this.otherName,
    required this.dateOfBirth,
    required this.gender,
    required this.academicSection,
    required this.proposedClass,
    required this.previousSchool,
    required this.address,
    required this.admissionNumber,
    required this.studentId,
    required this.status,
    required this.primaryGuardian,
    required this.relationship,
    required this.guardianPhone,
    required this.guardianEmail,
    required this.familyAccount,
    required this.siblingLink,
    required this.birthCertificateStatus,
    required this.previousSchoolRecordStatus,
    required this.guardianIdentificationStatus,
    required this.financeSetupStatus,
    required this.transportMealStatus,
    this.sourceApplicantReference,
    this.canonicalActive = false,
    this.canonicalStudentId = '',
    this.credentialsProvisioned = false,
    this.studentLoginId = '',
    this.parentLoginId = '',
    this.transferVerifyOverride,
    this.details = const StudentDetails(),
  });

  final String registrationId;
  final String firstName;
  final String surname;
  final String otherName;
  final String dateOfBirth;
  final String gender;
  final String academicSection;
  final String proposedClass;
  final String previousSchool;
  final String address;
  final String admissionNumber;
  final String studentId;
  final StudentRegistrationStatus status;
  final String primaryGuardian;
  final String relationship;
  final String guardianPhone;
  final String guardianEmail;
  final String familyAccount;
  final String siblingLink;
  final String birthCertificateStatus;
  final String previousSchoolRecordStatus;
  final String guardianIdentificationStatus;
  final String financeSetupStatus;
  final String transportMealStatus;
  final String? sourceApplicantReference;

  /// Server-owned confirmation that this registration has been materialized
  /// into the canonical Student + active Enrollment tables. Local completion
  /// never sets this flag by itself.
  final bool canonicalActive;

  /// Opaque canonical Student UUID returned only by the SkulGen server after
  /// activation. This is the safe identity for future QR/barcode references.
  final String canonicalStudentId;

  /// Server-owned confirmation that Student and Parent login identities and
  /// memberships were provisioned in the same activation transaction.
  final bool credentialsProvisioned;
  final String studentLoginId;
  final String parentLoginId;

  /// Set when this student was registered after TransferVerify showed a
  /// possible match, or could not be reached. Kept on the file for good.
  final TransferVerifyAdmissionNote? transferVerifyOverride;

  /// Origin, health, the other parent and the emergency contact.
  final StudentDetails details;

  String get fullName => [firstName, otherName, surname]
      .where((part) => part.trim().isNotEmpty)
      .join(' ');

  bool get isActive => status == StudentRegistrationStatus.active;
  bool get isCanonicalActive => isActive && canonicalActive;

  StudentRegistrationRecord copyWith({
    String? registrationId,
    String? firstName,
    String? surname,
    String? otherName,
    String? dateOfBirth,
    String? gender,
    String? academicSection,
    String? proposedClass,
    String? previousSchool,
    String? address,
    String? admissionNumber,
    String? studentId,
    StudentRegistrationStatus? status,
    String? primaryGuardian,
    String? relationship,
    String? guardianPhone,
    String? guardianEmail,
    String? familyAccount,
    String? siblingLink,
    String? birthCertificateStatus,
    String? previousSchoolRecordStatus,
    String? guardianIdentificationStatus,
    String? financeSetupStatus,
    String? transportMealStatus,
    String? sourceApplicantReference,
    bool? canonicalActive,
    String? canonicalStudentId,
    bool? credentialsProvisioned,
    String? studentLoginId,
    String? parentLoginId,
    TransferVerifyAdmissionNote? transferVerifyOverride,
    StudentDetails? details,
  }) {
    return StudentRegistrationRecord(
      registrationId: registrationId ?? this.registrationId,
      firstName: firstName ?? this.firstName,
      surname: surname ?? this.surname,
      otherName: otherName ?? this.otherName,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      gender: gender ?? this.gender,
      academicSection: academicSection ?? this.academicSection,
      proposedClass: proposedClass ?? this.proposedClass,
      previousSchool: previousSchool ?? this.previousSchool,
      address: address ?? this.address,
      admissionNumber: admissionNumber ?? this.admissionNumber,
      studentId: studentId ?? this.studentId,
      status: status ?? this.status,
      primaryGuardian: primaryGuardian ?? this.primaryGuardian,
      relationship: relationship ?? this.relationship,
      guardianPhone: guardianPhone ?? this.guardianPhone,
      guardianEmail: guardianEmail ?? this.guardianEmail,
      familyAccount: familyAccount ?? this.familyAccount,
      siblingLink: siblingLink ?? this.siblingLink,
      birthCertificateStatus:
          birthCertificateStatus ?? this.birthCertificateStatus,
      previousSchoolRecordStatus:
          previousSchoolRecordStatus ?? this.previousSchoolRecordStatus,
      guardianIdentificationStatus:
          guardianIdentificationStatus ?? this.guardianIdentificationStatus,
      financeSetupStatus: financeSetupStatus ?? this.financeSetupStatus,
      transportMealStatus: transportMealStatus ?? this.transportMealStatus,
      sourceApplicantReference:
          sourceApplicantReference ?? this.sourceApplicantReference,
      canonicalActive: canonicalActive ?? this.canonicalActive,
      canonicalStudentId: canonicalStudentId ?? this.canonicalStudentId,
      credentialsProvisioned:
          credentialsProvisioned ?? this.credentialsProvisioned,
      studentLoginId: studentLoginId ?? this.studentLoginId,
      parentLoginId: parentLoginId ?? this.parentLoginId,
      transferVerifyOverride: transferVerifyOverride ?? this.transferVerifyOverride,
      details: details ?? this.details,
    );
  }

  Map<String, Object?> toJson() => {
        'registrationId': registrationId,
        'firstName': firstName,
        'surname': surname,
        'otherName': otherName,
        'dateOfBirth': dateOfBirth,
        'gender': gender,
        'academicSection': academicSection,
        'proposedClass': proposedClass,
        'previousSchool': previousSchool,
        'address': address,
        'admissionNumber': admissionNumber,
        'studentId': studentId,
        'status': status.label,
        'primaryGuardian': primaryGuardian,
        'relationship': relationship,
        'guardianPhone': guardianPhone,
        'guardianEmail': guardianEmail,
        'familyAccount': familyAccount,
        'siblingLink': siblingLink,
        'birthCertificateStatus': birthCertificateStatus,
        'previousSchoolRecordStatus': previousSchoolRecordStatus,
        'guardianIdentificationStatus': guardianIdentificationStatus,
        'financeSetupStatus': financeSetupStatus,
        'transportMealStatus': transportMealStatus,
        'sourceApplicantReference': sourceApplicantReference,
        'canonicalActive': canonicalActive,
        'canonicalStudentId': canonicalStudentId,
        'credentialsProvisioned': credentialsProvisioned,
        'studentLoginId': studentLoginId,
        'parentLoginId': parentLoginId,
        if (transferVerifyOverride != null) 'transferVerifyOverride': transferVerifyOverride!.toJson(),
        ...details.toJson(),
      };

  factory StudentRegistrationRecord.fromJson(Map<String, Object?> json) {
    return StudentRegistrationRecord(
      registrationId: json['registrationId'] as String? ?? 'REG-DRAFT-014',
      firstName: json['firstName'] as String? ?? '',
      surname: json['surname'] as String? ?? '',
      otherName: json['otherName'] as String? ?? '',
      dateOfBirth: json['dateOfBirth'] as String? ?? '',
      gender: json['gender'] as String? ?? 'Female',
      academicSection: json['academicSection'] as String? ?? 'Primary',
      proposedClass: json['proposedClass'] as String? ?? 'Primary 2',
      previousSchool: json['previousSchool'] as String? ?? '',
      address: json['address'] as String? ?? '',
      admissionNumber: json['admissionNumber'] as String? ?? '',
      studentId: json['studentId'] as String? ?? '',
      status: StudentRegistrationStatus.fromLabel(json['status'] as String?),
      primaryGuardian: json['primaryGuardian'] as String? ?? '',
      relationship: json['relationship'] as String? ?? 'Father',
      guardianPhone: json['guardianPhone'] as String? ?? '',
      guardianEmail: json['guardianEmail'] as String? ?? '',
      familyAccount: json['familyAccount'] as String? ?? 'Create new family account',
      siblingLink: json['siblingLink'] as String? ?? 'No existing sibling',
      birthCertificateStatus:
          json['birthCertificateStatus'] as String? ??
              'Received · pending verification',
      previousSchoolRecordStatus:
          json['previousSchoolRecordStatus'] as String? ?? 'Received',
      guardianIdentificationStatus:
          json['guardianIdentificationStatus'] as String? ?? 'Received',
      financeSetupStatus:
          json['financeSetupStatus'] as String? ??
              'Prepare after student activation',
      transportMealStatus:
          json['transportMealStatus'] as String? ?? 'Optional service setup',
      sourceApplicantReference: json['sourceApplicantReference'] as String?,
      canonicalActive: json['canonicalActive'] as bool? ?? false,
      canonicalStudentId: json['canonicalStudentId'] as String? ?? '',
      credentialsProvisioned: json['credentialsProvisioned'] as bool? ?? false,
      studentLoginId: json['studentLoginId'] as String? ?? '',
      parentLoginId: json['parentLoginId'] as String? ?? '',
      transferVerifyOverride: TransferVerifyAdmissionNote.maybeFromJson(json['transferVerifyOverride']),
      details: StudentDetails.fromJson(json),
    );
  }
}

/// What the person registering saw from TransferVerify and went ahead anyway.
///
/// The device records what was seen; the server adds who decided and when,
/// and never lets a later edit change or remove it.
class TransferVerifyAdmissionNote {
  const TransferVerifyAdmissionNote({
    required this.kind,
    this.schools = const [],
    this.alertIds = const [],
    this.byName = '',
    this.at = '',
  });

  static const matchOverridden = 'match_overridden';
  static const checkUnavailable = 'check_unavailable';

  final String kind;
  final List<String> schools;
  final List<String> alertIds;

  /// Server-stamped. Empty until the registration has synced.
  final String byName;
  final String at;

  bool get isMatchOverride => kind == matchOverridden;

  String get summary {
    final what = isMatchOverride
        ? 'Registered after TransferVerify showed a possible match with ${schools.join(', ')}.'
        : 'Registered without a TransferVerify check - it could not be reached at the time.';
    if (byName.isEmpty) return '$what Not yet confirmed by the school server.';
    final when = DateTime.tryParse(at)?.toLocal();
    final day = when == null
        ? ''
        : ' on ${when.year}-${when.month.toString().padLeft(2, '0')}-${when.day.toString().padLeft(2, '0')}';
    return '$what Decided by $byName$day.';
  }

  Map<String, Object?> toJson() => {
        'kind': kind,
        'schools': schools,
        'alertIds': alertIds,
        if (byName.isNotEmpty) 'byName': byName,
        if (at.isNotEmpty) 'at': at,
      };

  static TransferVerifyAdmissionNote? maybeFromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    if (kind != matchOverridden && kind != checkUnavailable) return null;
    List<String> strings(Object? value) => [
          if (value is List)
            for (final item in value)
              if (item is String) item,
        ];
    return TransferVerifyAdmissionNote(
      kind: kind as String,
      schools: strings(raw['schools']),
      alertIds: strings(raw['alertIds']),
      byName: raw['byName'] as String? ?? '',
      at: raw['at'] as String? ?? '',
    );
  }
}

class RegistrationPermissions {
  const RegistrationPermissions({required this.canRegisterStudent});
  final bool canRegisterStudent;
}

/// The short code a school's generated identifiers start with.
///
/// The standalone demo school keeps the code its sample records were written
/// with. Every real school gets the initials of its own name ("Play Review
/// Academy" -> "PRA") - it used to be handed the demo school's code.
String schoolIdentifierCode(String schoolName) {
  final name = schoolName.trim();
  if (name.isEmpty || name.toLowerCase().startsWith('brightgate')) return 'BGA';
  final words = name.split(RegExp(r'[^A-Za-z0-9]+')).where((word) => word.isNotEmpty).toList();
  if (words.isEmpty) return 'SCH';
  if (words.length == 1) {
    final word = words.single.toUpperCase();
    return word.length <= 3 ? word : word.substring(0, 3);
  }
  final initials = words.map((word) => word[0].toUpperCase()).join();
  return initials.length <= 5 ? initials : initials.substring(0, 5);
}

/// "BGA/KD" for the demo school (its sample campus), otherwise the school's own code.
String admissionPrefixFor(String schoolName) {
  final code = schoolIdentifierCode(schoolName);
  final name = schoolName.trim();
  final demo = name.isEmpty || name.toLowerCase().startsWith('brightgate');
  return demo ? '$code/KD' : code;
}

String admissionSectionCode(String section) => switch (section) {
      'Primary' => 'PRI',
      'Secondary' => 'SEC',
      _ => 'EYR',
    };

String admissionNumberForSection(String section, {String schoolName = ''}) {
  final code = admissionSectionCode(section);
  final serial = section == 'Primary' ? '014' : '009';
  final year = (DateTime.now().year % 100).toString().padLeft(2, '0');
  return '${admissionPrefixFor(schoolName)}/$code/$year/$serial';
}

const registrationQrSafetyBoundary =
    'QR/barcode must use a safe opaque server identifier only. Do not encode date of birth, guardian phone, health information or fee balance directly.';

const registrationActivationBoundary =
    'Registration is pending until sync completes. Finance, transport and meals are set up separately.';
