import '../../../core/identity/identity_normalizer.dart';
import '../../account/domain/nigerian_states.dart';

/// The same choices the server checks (apps/students/profile.py).
const studentReligions = ['Islam', 'Christianity', 'Other'];
const studentBloodGroups = ['A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];
const studentGenotypes = ['AA', 'AS', 'AC', 'SS', 'SC', 'CC'];

/// A student's full details beyond name and class: where they come from,
/// their health, their other parent and who to call in an emergency. Every
/// one is optional, so a child can be registered today and the rest filled in
/// when the family brings it.
///
/// Kept inside the student's registration record under the same flat keys the
/// server uses, and copied by the server onto the student.
class StudentDetails {
  const StudentDetails({
    this.nationality = '',
    this.stateOfOrigin = '',
    this.lgaOfOrigin = '',
    this.religion = '',
    this.nin = '',
    this.bloodGroup = '',
    this.genotype = '',
    this.allergies = '',
    this.medicalConditions = '',
    this.guardianOccupation = '',
    this.otherParentName = '',
    this.otherParentRelationship = '',
    this.otherParentPhone = '',
    this.otherParentOccupation = '',
    this.emergencyName = '',
    this.emergencyRelationship = '',
    this.emergencyPhone = '',
  });

  final String nationality;

  /// The server's state value, e.g. "kaduna" (see nigerian_states.dart).
  final String stateOfOrigin;
  final String lgaOfOrigin;
  final String religion;
  final String nin;
  final String bloodGroup;
  final String genotype;
  final String allergies;
  final String medicalConditions;
  final String guardianOccupation;
  final String otherParentName;
  final String otherParentRelationship;
  final String otherParentPhone;
  final String otherParentOccupation;
  final String emergencyName;
  final String emergencyRelationship;
  final String emergencyPhone;

  String get stateOfOriginLabel => nigerianStateLabel(stateOfOrigin);

  /// "Zaria, Kaduna" - or whichever part is known.
  String get origin => [lgaOfOrigin, stateOfOriginLabel].where((part) => part.isNotEmpty).join(', ');

  /// What the office still has to ask the family for, in plain words. The
  /// other parent is not counted: not every child has one to name.
  List<String> get missing => [
        if (stateOfOrigin.isEmpty) 'State of origin',
        if (lgaOfOrigin.isEmpty) 'LGA of origin',
        if (religion.isEmpty) 'Religion',
        if (bloodGroup.isEmpty) 'Blood group',
        if (genotype.isEmpty) 'Genotype',
        if (emergencyName.isEmpty || emergencyPhone.isEmpty) 'Emergency contact',
      ];

  /// The first problem a person must fix before saving, or null. The server
  /// checks the same things; this only says so before anything is queued.
  String? get problem {
    if (nin.isNotEmpty && normalizeNin(nin) == null) return 'The NIN must be exactly 11 digits.';
    if (otherParentPhone.isNotEmpty && normalizeNigerianPhone(otherParentPhone) == null) {
      return 'Enter the other parent\'s phone as an 11-digit Nigerian number, for example 0803 123 4567.';
    }
    if (emergencyPhone.isNotEmpty && normalizeNigerianPhone(emergencyPhone) == null) {
      return 'Enter the emergency phone as an 11-digit Nigerian number, for example 0803 123 4567.';
    }
    return null;
  }

  /// With numbers written the one way the server keeps them. Call only once
  /// [problem] is null.
  StudentDetails normalized() => _copy(
        nin: nin.isEmpty ? '' : normalizeNin(nin) ?? nin,
        otherParentPhone: otherParentPhone.isEmpty ? '' : normalizeNigerianPhone(otherParentPhone) ?? otherParentPhone,
        emergencyPhone: emergencyPhone.isEmpty ? '' : normalizeNigerianPhone(emergencyPhone) ?? emergencyPhone,
      );

  StudentDetails _copy({String? nin, String? otherParentPhone, String? emergencyPhone}) => StudentDetails(
        nationality: nationality,
        stateOfOrigin: stateOfOrigin,
        lgaOfOrigin: lgaOfOrigin,
        religion: religion,
        nin: nin ?? this.nin,
        bloodGroup: bloodGroup,
        genotype: genotype,
        allergies: allergies,
        medicalConditions: medicalConditions,
        guardianOccupation: guardianOccupation,
        otherParentName: otherParentName,
        otherParentRelationship: otherParentRelationship,
        otherParentPhone: otherParentPhone ?? this.otherParentPhone,
        otherParentOccupation: otherParentOccupation,
        emergencyName: emergencyName,
        emergencyRelationship: emergencyRelationship,
        emergencyPhone: emergencyPhone ?? this.emergencyPhone,
      );

  Map<String, Object?> toJson() => {
        'nationality': nationality,
        'stateOfOrigin': stateOfOrigin,
        'lgaOfOrigin': lgaOfOrigin,
        'religion': religion,
        'nin': nin,
        'bloodGroup': bloodGroup,
        'genotype': genotype,
        'allergies': allergies,
        'medicalConditions': medicalConditions,
        'guardianOccupation': guardianOccupation,
        'otherParentName': otherParentName,
        'otherParentRelationship': otherParentRelationship,
        'otherParentPhone': otherParentPhone,
        'otherParentOccupation': otherParentOccupation,
        'emergencyName': emergencyName,
        'emergencyRelationship': emergencyRelationship,
        'emergencyPhone': emergencyPhone,
      };

  factory StudentDetails.fromJson(Map<String, Object?> json) {
    String read(String key) => json[key] is String ? json[key] as String : '';
    return StudentDetails(
      nationality: read('nationality'),
      stateOfOrigin: read('stateOfOrigin'),
      lgaOfOrigin: read('lgaOfOrigin'),
      religion: read('religion'),
      nin: read('nin'),
      bloodGroup: read('bloodGroup'),
      genotype: read('genotype'),
      allergies: read('allergies'),
      medicalConditions: read('medicalConditions'),
      guardianOccupation: read('guardianOccupation'),
      otherParentName: read('otherParentName'),
      otherParentRelationship: read('otherParentRelationship'),
      otherParentPhone: read('otherParentPhone'),
      otherParentOccupation: read('otherParentOccupation'),
      emergencyName: read('emergencyName'),
      emergencyRelationship: read('emergencyRelationship'),
      emergencyPhone: read('emergencyPhone'),
    );
  }
}
