import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_reader.dart';

/// Refused, in words to show the person.
class FingerprintRefused implements Exception {
  const FingerprintRefused(this.message);

  final String message;

  @override
  String toString() => message;
}

/// What this phone holds about the school's readers and registered fingerprints, and the
/// records it sends: a reader connected for the first time, and each finger recognised at
/// the gate. The fingerprints themselves are fetched from the server (see FingerprintApi)
/// and kept here only in the app's own encrypted store, for working without the internet.
class FingerprintRepository {
  FingerprintRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    DateTime Function()? clock,
  })  : _db = localDatabase,
        _session = schoolSession,
        _clock = clock ?? DateTime.now;

  static const setupEntityType = 'fingerprint_setup';
  static const readerEntityType = 'fingerprint_reader';
  static const personEntityType = 'fingerprint_person';
  static const scanEntityType = 'fingerprint_scan';

  /// The school's registered fingerprints as last downloaded for a reader. Local only (never
  /// synced), encrypted like everything the app keeps, and erased when the person signs out.
  static const templatesEntityType = '_fingerprint_templates';
  static const schoolId = 'school';
  static final _readerId = RegExp(r'^[A-Z0-9]{4,29}$');

  final LocalDatabase _db;
  final SchoolSessionController _session;
  final DateTime Function() _clock;

  SchoolMembership get membership => _session.requireActiveMembership();

  /// Whether the app is connected to the school's server (a demo school has no readers).
  bool get live => LocalDatabase.blockDemoSeeds;

  Future<FingerprintSnapshot> load() async {
    final m = membership;
    final setup = await _db.getLocalRecord(tenantId: m.schoolId, entityType: setupEntityType, entityId: schoolId);
    final readers = <SchoolReader>[
      for (final record in await _db.getLocalRecords(tenantId: m.schoolId, entityType: readerEntityType))
        if (SchoolReader.maybeFromJson(record.payload, confirmed: record.serverVersion != null && !record.isDirty)
            case final reader?)
          reader,
    ]..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    final people = <FingerprintPerson>[
      for (final record in await _db.getLocalRecords(tenantId: m.schoolId, entityType: personEntityType))
        if (FingerprintPerson.maybeFromJson(record.payload) case final person?) person,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final mine = people.where((person) => person.kind == FingerprintPersonKind.staff && person.personId == m.id).firstOrNull;
    return FingerprintSnapshot(
      role: m.role,
      readersAllowed: (setup?.payload['readersAllowed'] as num?)?.toInt() ?? 0,
      readers: readers,
      people: people,
      mine: mine,
    );
  }

  /// The signed-in person's own registration, or their children's (for a parent).
  Future<List<FingerprintPerson>> ownRegistrations() async {
    final m = membership;
    return [
      for (final record in await _db.getLocalRecords(tenantId: m.schoolId, entityType: personEntityType))
        if (FingerprintPerson.maybeFromJson(record.payload) case final person?) person,
    ];
  }

  /// Makes [reader] one of the school's readers, the first time it is connected. It takes one of
  /// the places SkulGen activated; the server refuses when none is free. Already registered: nothing
  /// to do. Returns whether anything was queued.
  Future<bool> registerReader(ConnectedReader reader, {String label = ''}) async {
    final m = membership;
    if (!fingerprintRoleOperates(m.role)) {
      throw const FingerprintRefused('Only the school owner, administrator, principal or support staff use the reader.');
    }
    if (!live) throw const FingerprintRefused('Connect to your school to use a fingerprint reader.');
    if (!_readerId.hasMatch(reader.readerId)) {
      throw const FingerprintRefused('This reader\'s id could not be read. Unplug it and connect it again.');
    }
    final existing = await _db.getLocalRecord(tenantId: m.schoolId, entityType: readerEntityType, entityId: reader.readerId);
    if (existing != null) return false;
    final snapshot = await load();
    if (!snapshot.hasPlaces) {
      throw FingerprintRefused(
        snapshot.canOrder
            ? 'Fingerprint readers are an add-on. Order one from SkulGen below; once SkulGen activates it, connect it here.'
            : 'Fingerprint readers are an add-on. Ask the school owner to order one from SkulGen.',
      );
    }
    if (snapshot.placesFree <= 0) {
      throw FingerprintRefused(
        'Your school has ${snapshot.readersAllowed} fingerprint reader${snapshot.readersAllowed == 1 ? '' : 's'} '
        'activated, and all are in use. The school owner can order another from SkulGen.',
      );
    }
    final name = label.trim().replaceAll(RegExp(r'\s+'), ' ');
    final payload = <String, Object?>{
      'id': reader.readerId,
      'kind': reader.kind.wire,
      'label': name.isEmpty
          ? switch (reader.kind) {
              ReaderKind.usb => 'USB reader',
              ReaderKind.bluetooth => 'Bluetooth reader',
              ReaderKind.computer => 'Computer reader',
            }
          : name,
    };
    await _db.upsertLocalRecord(
      tenantId: m.schoolId,
      entityType: readerEntityType,
      entityId: reader.readerId,
      payload: payload,
      isDirty: true,
    );
    await _db.queueMutation(
      tenantId: m.schoolId,
      membershipId: m.id,
      entityType: readerEntityType,
      entityId: reader.readerId,
      operation: SyncOperation.create,
      payload: payload,
    );
    return true;
  }

  /// One finger recognised at the gate. Queued: it reaches the school (and the parents) as soon as
  /// this phone is online, with the time it really happened. Returns the scan's id.
  Future<String> recordScan({
    required String readerId,
    required KnownPerson person,
    required GateDirection direction,
  }) async {
    final m = membership;
    if (!fingerprintRoleOperates(m.role)) {
      throw const FingerprintRefused('Only the school owner, administrator, principal or support staff use the reader.');
    }
    final at = _clock();
    final id = 'SCAN-$readerId-${at.microsecondsSinceEpoch}';
    await _db.queueMutation(
      tenantId: m.schoolId,
      membershipId: m.id,
      entityType: scanEntityType,
      entityId: id,
      operation: SyncOperation.create,
      payload: {
        'id': id,
        'readerId': readerId,
        'kind': person.kind.wire,
        'personId': person.personId,
        'direction': direction.wire,
        'at': at.toUtc().toIso8601String(),
      },
    );
    return id;
  }

  /// Keeps the fingerprints just downloaded for a reader, for working without the internet.
  Future<void> keepTemplates(TemplateSet set) => _db.upsertLocalRecord(
        tenantId: membership.schoolId,
        entityType: templatesEntityType,
        entityId: set.readerId,
        payload: set.toJson(),
      );

  /// Erases this phone's copy for a reader the school no longer uses.
  Future<void> forgetTemplates(String readerId) =>
      _db.deleteLocalRecord(tenantId: membership.schoolId, entityType: templatesEntityType, entityId: readerId);

  /// The fingerprints last downloaded for [readerId], if any.
  Future<TemplateSet?> keptTemplates(String readerId) async {
    final record = await _db.getLocalRecord(
      tenantId: membership.schoolId,
      entityType: templatesEntityType,
      entityId: readerId,
    );
    return record == null ? null : TemplateSet.fromJson(record.payload);
  }

  /// Puts what the server now says about one person in place, straight after a change made online.
  Future<void> keepPerson(FingerprintPerson? person, {required FingerprintPersonKind kind, required String personId}) async {
    final id = personKey(kind, personId);
    if (person == null) {
      await _db.deleteLocalRecord(tenantId: membership.schoolId, entityType: personEntityType, entityId: id);
      return;
    }
    final existing = await _db.getLocalRecord(tenantId: membership.schoolId, entityType: personEntityType, entityId: id);
    await _db.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: personEntityType,
      entityId: id,
      payload: _personJson(person),
      // Keeps the version the server last sent, so its next copy still replaces this one.
      serverVersion: existing?.serverVersion ?? 0,
    );
  }

  Map<String, Object?> _personJson(FingerprintPerson person) => {
        'id': person.id,
        'kind': person.kind.wire,
        'personId': person.personId,
        'name': person.name,
        'detail': person.detail,
        'fingers': [
          for (final finger in person.fingers)
            {
              'finger': finger.finger,
              'label': finger.label,
              'enrolledAt': finger.enrolledAt?.toUtc().toIso8601String(),
              'enrolledByName': finger.enrolledByName,
            },
        ],
        'consentFrom': person.consentFrom,
        'consentRecordedByName': person.consentRecordedByName,
        'consentAt': person.consentAt?.toUtc().toIso8601String(),
      };
}
