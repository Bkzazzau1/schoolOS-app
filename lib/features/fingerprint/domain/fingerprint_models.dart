import '../../../shared/models/school_membership.dart';

/// Fingers in the order the server numbers them (0 right thumb ... 9 left little finger).
const fingerNames = [
  'Right thumb',
  'Right index finger',
  'Right middle finger',
  'Right ring finger',
  'Right little finger',
  'Left thumb',
  'Left index finger',
  'Left middle finger',
  'Left ring finger',
  'Left little finger',
];

/// Two fingers each: if one is cut or dirty, the other still works.
const maxFingers = 2;

/// Whose fingerprint: a pupil or a member of staff.
enum FingerprintPersonKind {
  student('student', 'Pupil'),
  staff('staff', 'Staff');

  const FingerprintPersonKind(this.wire, this.label);

  final String wire;
  final String label;

  static FingerprintPersonKind? fromWire(Object? value) => values.where((kind) => kind.wire == value).firstOrNull;
}

String personKey(FingerprintPersonKind kind, String personId) => '${kind.wire}:$personId';

/// Arriving at school, or leaving it.
enum GateDirection {
  arriving('in', 'Arriving'),
  leaving('out', 'Leaving');

  const GateDirection(this.wire, this.label);

  final String wire;
  final String label;
}

/// Who may do what with the reader (the server decides again; this only shapes the screen).
bool fingerprintRoleOperates(SchoolRole role) =>
    role == SchoolRole.proprietor ||
    role == SchoolRole.administrator ||
    role == SchoolRole.principal ||
    role == SchoolRole.staff;

bool fingerprintRoleEnrols(SchoolRole role) => role == SchoolRole.proprietor || role == SchoolRole.administrator;

class FingerprintFinger {
  const FingerprintFinger({
    required this.finger,
    required this.label,
    required this.enrolledAt,
    required this.enrolledByName,
  });

  final int finger;
  final String label;
  final DateTime? enrolledAt;
  final String enrolledByName;
}

/// One person whose fingers are registered (never the fingerprints themselves).
class FingerprintPerson {
  const FingerprintPerson({
    required this.id,
    required this.kind,
    required this.personId,
    required this.name,
    required this.detail,
    required this.fingers,
    required this.consentFrom,
    required this.consentRecordedByName,
    required this.consentAt,
  });

  final String id;
  final FingerprintPersonKind kind;
  final String personId;
  final String name;

  /// The pupil's class, or the staff member's role.
  final String detail;
  final List<FingerprintFinger> fingers;
  final String consentFrom;
  final String consentRecordedByName;
  final DateTime? consentAt;

  bool get isFull => fingers.length >= maxFingers;

  static FingerprintPerson? maybeFromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = FingerprintPersonKind.fromWire(raw['kind']);
    final personId = raw['personId'];
    if (kind == null || personId is! String) return null;
    final fingers = <FingerprintFinger>[
      for (final item in raw['fingers'] is List ? raw['fingers'] as List : const [])
        if (item is Map && item['finger'] is num)
          FingerprintFinger(
            finger: (item['finger'] as num).toInt(),
            label: item['label'] as String? ?? '',
            enrolledAt: DateTime.tryParse(item['enrolledAt'] as String? ?? '')?.toLocal(),
            enrolledByName: item['enrolledByName'] as String? ?? '',
          ),
    ]..sort((a, b) => a.finger.compareTo(b.finger));
    return FingerprintPerson(
      id: raw['id'] as String? ?? personKey(kind, personId),
      kind: kind,
      personId: personId,
      name: raw['name'] as String? ?? '',
      detail: raw['detail'] as String? ?? '',
      fingers: fingers,
      consentFrom: raw['consentFrom'] as String? ?? '',
      consentRecordedByName: raw['consentRecordedByName'] as String? ?? '',
      consentAt: DateTime.tryParse(raw['consentAt'] as String? ?? '')?.toLocal(),
    );
  }
}

/// A reader the school has connected.
class SchoolReader {
  const SchoolReader({
    required this.id,
    required this.kind,
    required this.label,
    required this.registeredByName,
    required this.registeredAt,
    required this.confirmed,
  });

  final String id;
  final String kind;
  final String label;
  final String registeredByName;
  final DateTime? registeredAt;

  /// The server has accepted it (it is not only on this phone yet).
  final bool confirmed;

  static SchoolReader? maybeFromJson(Object? raw, {required bool confirmed}) {
    if (raw is! Map || raw['id'] is! String) return null;
    return SchoolReader(
      id: raw['id'] as String,
      kind: raw['kind'] as String? ?? 'usb',
      label: raw['label'] as String? ?? '',
      registeredByName: raw['registeredByName'] as String? ?? '',
      registeredAt: DateTime.tryParse(raw['registeredAt'] as String? ?? '')?.toLocal(),
      confirmed: confirmed,
    );
  }
}

/// Somebody the reader can recognise, as the gate shows them.
class KnownPerson {
  const KnownPerson({
    required this.key,
    required this.kind,
    required this.personId,
    required this.name,
    required this.detail,
  });

  final String key;
  final FingerprintPersonKind kind;
  final String personId;
  final String name;
  final String detail;
}

/// The school's registered fingers as a reader downloads them, with when.
class TemplateSet {
  const TemplateSet({required this.readerId, required this.at, required this.people, required this.templates});

  final String readerId;
  final DateTime? at;
  final Map<String, KnownPerson> people;
  final List<({String key, String template})> templates;

  int get peopleCount => people.length;

  /// Back into the server's shape, for keeping on this phone.
  Map<String, Object?> toJson() => {
        'readerId': readerId,
        'at': at?.toUtc().toIso8601String(),
        'people': [
          for (final person in people.values)
            {
              'id': person.key,
              'kind': person.kind.wire,
              'personId': person.personId,
              'name': person.name,
              'detail': person.detail,
              'fingers': [
                for (final item in templates)
                  if (item.key == person.key) {'template': item.template},
              ],
            },
        ],
      };

  static TemplateSet fromJson(Map<String, Object?> raw) {
    final people = <String, KnownPerson>{};
    final templates = <({String key, String template})>[];
    for (final item in raw['people'] is List ? raw['people'] as List : const []) {
      if (item is! Map) continue;
      final kind = FingerprintPersonKind.fromWire(item['kind']);
      final personId = item['personId'];
      if (kind == null || personId is! String) continue;
      final key = item['id'] as String? ?? personKey(kind, personId);
      people[key] = KnownPerson(
        key: key,
        kind: kind,
        personId: personId,
        name: item['name'] as String? ?? '',
        detail: item['detail'] as String? ?? '',
      );
      for (final finger in item['fingers'] is List ? item['fingers'] as List : const []) {
        if (finger is Map && finger['template'] is String) {
          templates.add((key: key, template: finger['template'] as String));
        }
      }
    }
    return TemplateSet(
      readerId: raw['readerId'] as String? ?? '',
      at: DateTime.tryParse(raw['at'] as String? ?? '')?.toLocal(),
      people: people,
      templates: templates,
    );
  }
}

/// Everything the Fingerprint Reader screen shows, from what this phone holds.
class FingerprintSnapshot {
  const FingerprintSnapshot({
    required this.role,
    required this.readersAllowed,
    required this.readers,
    required this.people,
    required this.mine,
  });

  final SchoolRole role;
  final int readersAllowed;
  final List<SchoolReader> readers;
  final List<FingerprintPerson> people;

  /// The signed-in person's own registration, if any.
  final FingerprintPerson? mine;

  bool get canOperate => fingerprintRoleOperates(role);
  bool get canEnrol => fingerprintRoleEnrols(role);
  bool get canOrder => role == SchoolRole.proprietor;
  bool get hasPlaces => readersAllowed > 0;
  int get placesFree => (readersAllowed - readers.length).clamp(0, readersAllowed);

  SchoolReader? reader(String id) => readers.where((reader) => reader.id == id).firstOrNull;

  FingerprintPerson? person(FingerprintPersonKind kind, String personId) =>
      people.where((person) => person.kind == kind && person.personId == personId).firstOrNull;
}

/// Somebody whose fingers can be registered.
class EnrolCandidate {
  const EnrolCandidate({required this.kind, required this.id, required this.name, required this.detail});

  final FingerprintPersonKind kind;

  /// The pupil's school code, or the staff member's membership id.
  final String id;
  final String name;
  final String detail;

  String get key => personKey(kind, id);
}

class EnrolCandidates {
  const EnrolCandidates({required this.students, required this.staff});

  final List<EnrolCandidate> students;
  final List<EnrolCandidate> staff;

  static EnrolCandidates fromJson(Map<String, Object?> raw) {
    List<EnrolCandidate> read(Object? list, FingerprintPersonKind kind) => [
          for (final item in list is List ? list : const [])
            if (item is Map && item['id'] is String)
              EnrolCandidate(
                kind: kind,
                id: item['id'] as String,
                name: item['name'] as String? ?? '',
                detail: item['detail'] as String? ?? '',
              ),
        ];
    return EnrolCandidates(
      students: read(raw['students'], FingerprintPersonKind.student),
      staff: read(raw['staff'], FingerprintPersonKind.staff),
    );
  }
}
