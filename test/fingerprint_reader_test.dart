import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/network/api_exceptions.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/fingerprint/data/fingerprint_api.dart';
import 'package:schoolos_app/features/fingerprint/data/fingerprint_reader.dart';
import 'package:schoolos_app/features/fingerprint/data/fingerprint_repository.dart';
import 'package:schoolos_app/features/fingerprint/data/fingerprint_station.dart';
import 'package:schoolos_app/features/fingerprint/domain/fingerprint_models.dart';
import 'package:schoolos_app/features/fingerprint/presentation/fingerprint_page.dart';
import 'package:schoolos_app/features/fingerprint/presentation/fingerprint_registration_card.dart';
import 'package:schoolos_app/features/parent/data/student_attendance_days.dart';
import 'package:schoolos_app/features/staff_clock/data/gate_terminal_repository.dart';
import 'package:schoolos_app/features/staff_clock/domain/gate_terminal_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'fake_billing_api_client.dart';

const owner = SchoolMembership(id: 'm-owner', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.proprietor);
const admin = SchoolMembership(id: 'm-admin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.administrator);
const gateman = SchoolMembership(id: 'm-gate', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.staff);
const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);
const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);

const usbReader = ConnectedReader(readerId: 'FP0001ABCD', kind: ReaderKind.usb, name: 'USB fingerprint reader');

/// A reader that does what each test scripts: fingers to read, and who each one matches.
class FakeFingerprintReader implements FingerprintReader {
  FakeFingerprintReader({
    this.available = true,
    this.attached,
    this.attachable = const ReaderCapabilities(usb: true, bluetooth: true),
  });

  final ReaderCapabilities attachable;

  @override
  final bool available;
  ConnectedReader? attached;
  final _events = StreamController<ReaderEvent>.broadcast();

  /// Fingers still to be read, in order; once empty, a read waits until cancelled.
  final List<String> fingers = [];
  final Map<String, ReaderMatch?> matches = {};
  List<({String key, String template})> loaded = const [];
  String enrolTemplate = 'RU5ST0wtVEVNUExBVEU=';
  int cancels = 0;
  Completer<String>? _waiting;

  /// A finger pressed now: the read waiting for one gets it, otherwise the next read does.
  void press(String template) {
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(template);
    } else {
      fingers.add(template);
    }
  }

  void lose() {
    attached = null;
    _events.add(const ReaderEvent.disconnected('The reader was unplugged.'));
  }

  @override
  Stream<ReaderEvent> get events => _events.stream;

  @override
  Future<ReaderCapabilities> capabilities() async => attachable;

  @override
  Future<ConnectedReader?> status() async => attached;

  @override
  Future<ConnectedReader> connectUsb() async => attached = usbReader;

  @override
  Future<List<PairedDevice>> pairedBluetooth() async => const [PairedDevice(name: 'BT-FP', address: '00:11:22:33:44:55')];

  @override
  Future<ConnectedReader> connectBluetooth(String address) async =>
      attached = const ConnectedReader(readerId: 'BT001122334455', kind: ReaderKind.bluetooth, name: 'BT-FP');

  @override
  Future<ConnectedReader> connectComputer() async =>
      attached = const ConnectedReader(readerId: 'PC0123456789AB', kind: ReaderKind.computer, name: 'Reader on this computer');

  @override
  Future<void> disconnect() async => attached = null;

  @override
  Future<String> enrol() async {
    _events.add(const ReaderEvent.prompt(ReaderPrompt.place));
    return enrolTemplate;
  }

  @override
  Future<String> capture({int timeoutSeconds = 30}) {
    if (fingers.isNotEmpty) return Future.value(fingers.removeAt(0));
    return (_waiting = Completer<String>()).future;
  }

  @override
  Future<void> cancel() async {
    cancels++;
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.completeError(const ReaderException('cancelled', 'Stopped.'));
  }

  @override
  Future<int> load(List<({String key, String template})> templates) async {
    loaded = templates;
    return templates.length;
  }

  @override
  Future<ReaderMatch?> identify(String template) async => matches[template];
}

Map<String, Object?> templatesFromServer() => {
      'readerId': usbReader.readerId,
      'at': DateTime.utc(2026, 9, 14, 6).toIso8601String(),
      'people': [
        {
          'id': 'student:STU-001',
          'kind': 'student',
          'personId': 'STU-001',
          'name': 'Amina Bello',
          'detail': 'JSS 1A',
          'fingers': [
            {'finger': 1, 'readerKind': 'usb', 'template': 'QU1JTkEtUklHSFQ='},
            {'finger': 6, 'readerKind': 'usb', 'template': 'QU1JTkEtTEVGVA=='},
          ],
        },
        {
          'id': 'staff:m-teacher',
          'kind': 'staff',
          'personId': 'm-teacher',
          'name': 'Musa Teacher',
          'detail': 'Teacher',
          'fingers': [
            {'finger': 1, 'readerKind': 'usb', 'template': 'TVVTQQ=='},
          ],
        },
      ],
    };

Map<String, Object?> aminaRegistered({List<int> fingers = const [1]}) => {
      'id': 'student:STU-001',
      'kind': 'student',
      'personId': 'STU-001',
      'name': 'Amina Bello',
      'detail': 'JSS 1A',
      'fingers': [
        for (final finger in fingers)
          {
            'finger': finger,
            'label': fingerNames[finger],
            'enrolledAt': DateTime.utc(2026, 9, 1, 9).toIso8601String(),
            'enrolledByName': 'Ada Admin',
          },
      ],
      'consentFrom': 'Mrs Bello',
      'consentRecordedByName': 'Ada Admin',
      'consentAt': DateTime.utc(2026, 9, 1, 9).toIso8601String(),
    };

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late FakeApiClient server;
  late FingerprintApi api;
  final now = DateTime(2026, 9, 14, 7, 20);
  const base = 'schools/school-1/fingerprints/';

  FingerprintRepository repository() => FingerprintRepository(localDatabase: db, schoolSession: session, clock: () => now);

  Future<void> fromServer(String type, String id, Map<String, Object?> payload) => db.upsertLocalRecord(
        tenantId: 'school-1',
        entityType: type,
        entityId: id,
        payload: payload,
        serverVersion: 1,
        isDirty: false,
      );

  Future<void> readersActivated(int count) =>
      fromServer('fingerprint_setup', 'school', {'id': 'school', 'readersAllowed': count, 'readersInUse': 0});

  Future<void> readerInUse() => fromServer('fingerprint_reader', usbReader.readerId, {
        'id': usbReader.readerId,
        'kind': 'usb',
        'label': 'Main gate',
        'registeredByName': 'Ada Admin',
        'registeredAt': DateTime.utc(2026, 9, 1).toIso8601String(),
      });

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([owner, admin, gateman, teacher, parent]);
    await session.selectSchool(admin);
    server = FakeApiClient();
    api = FingerprintApi(api: server);
    LocalDatabase.blockDemoSeeds = true;
  });

  tearDown(() => LocalDatabase.blockDemoSeeds = false);

  group('ordering readers', () {
    test('a reader order says so, and counts the readers SkulGen activated', () {
      final order = GateOrder.maybeFromJson({
        'id': 'ORDER-1',
        'kind': 'reader',
        'quantity': 2,
        'status': 'activated',
        'activatedReaders': 2,
      })!;
      expect(order.isReader, isTrue);
      expect(order.headline, '2 fingerprint readers');
      expect(order.activated, 2);
      final terminal = GateOrder.maybeFromJson({'id': 'ORDER-2', 'quantity': 1, 'status': 'requested'})!;
      expect(terminal.isReader, isFalse);
      expect(terminal.headline, '1 terminal');
    });

    test('the owner orders readers, and they stay off the gate terminal card', () async {
      await session.selectSchool(owner);
      final orders = GateTerminalRepository(localDatabase: db, schoolSession: session, clock: () => now);
      await orders.placeOrder(kind: 'reader', quantity: 2, contactPhone: '0803 123 4567');
      final pending = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(pending.entityType, 'staff_gate_order');
      expect(pending.payload['kind'], 'reader');
      expect(pending.payload['quantity'], 2);
      final snapshot = await orders.load();
      expect(snapshot.readerOrders, hasLength(1));
      expect(snapshot.terminalOrders, isEmpty);
      expect(snapshot.hasOpenOrder, isFalse);
    });

    test('only the owner orders readers', () async {
      final orders = GateTerminalRepository(localDatabase: db, schoolSession: session, clock: () => now);
      await expectLater(
        orders.placeOrder(kind: 'reader', quantity: 1, contactPhone: '08031234567'),
        throwsA(isA<Object>().having((e) => e.toString(), 'message', contains('fingerprint readers'))),
      );
    });
  });

  group('the repository', () {
    test('reads the places SkulGen activated, the readers in use, and the people registered', () async {
      await readersActivated(2);
      await readerInUse();
      await fromServer('fingerprint_person', 'student:STU-001', aminaRegistered(fingers: [1, 6]));
      await fromServer('fingerprint_person', 'staff:m-admin', {
        'id': 'staff:m-admin', 'kind': 'staff', 'personId': 'm-admin', 'name': 'Ada Admin', 'detail': 'Administrator',
        'fingers': [{'finger': 0, 'label': 'Right thumb'}],
      });
      final snapshot = await repository().load();
      expect(snapshot.readersAllowed, 2);
      expect(snapshot.placesFree, 1);
      expect(snapshot.reader(usbReader.readerId)!.confirmed, isTrue);
      expect(snapshot.people.map((p) => p.name), ['Ada Admin', 'Amina Bello']);
      expect(snapshot.person(FingerprintPersonKind.student, 'STU-001')!.isFull, isTrue);
      expect(snapshot.mine!.fingers.single.label, 'Right thumb');
      expect(snapshot.canEnrol, isTrue);
      expect(snapshot.canOrder, isFalse);
    });

    test('connecting a reader takes a free place, once', () async {
      await expectLater(repository().registerReader(usbReader), throwsA(isA<FingerprintRefused>()));
      await readersActivated(1);
      expect(await repository().registerReader(usbReader, label: '  Main   gate '), isTrue);
      final pending = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(pending.entityType, 'fingerprint_reader');
      expect(pending.operation, SyncOperation.create);
      expect(pending.payload, {'id': usbReader.readerId, 'kind': 'usb', 'label': 'Main gate'});
      expect(await repository().registerReader(usbReader), isFalse);
      // The one place is taken now.
      await expectLater(
        repository().registerReader(const ConnectedReader(readerId: 'BT001122334455', kind: ReaderKind.bluetooth, name: 'BT')),
        throwsA(isA<FingerprintRefused>().having((e) => e.message, 'message', contains('all are in use'))),
      );
    });

    test('a teacher does not use the reader, and nothing works without the school server', () async {
      await readersActivated(1);
      await session.selectSchool(teacher);
      await expectLater(repository().registerReader(usbReader), throwsA(isA<FingerprintRefused>()));
      await session.selectSchool(admin);
      LocalDatabase.blockDemoSeeds = false;
      await expectLater(
        repository().registerReader(usbReader),
        throwsA(isA<FingerprintRefused>().having((e) => e.message, 'message', contains('Connect to your school'))),
      );
    });

    test('a finger at the gate is queued with the time it happened', () async {
      const amina = KnownPerson(
        key: 'student:STU-001', kind: FingerprintPersonKind.student, personId: 'STU-001', name: 'Amina Bello', detail: 'JSS 1A');
      final id = await repository().recordScan(readerId: usbReader.readerId, person: amina, direction: GateDirection.arriving);
      final pending = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(pending.entityId, id);
      expect(id, startsWith('SCAN-${usbReader.readerId}-'));
      expect(pending.payload, {
        'id': id,
        'readerId': usbReader.readerId,
        'kind': 'student',
        'personId': 'STU-001',
        'direction': 'in',
        'at': now.toUtc().toIso8601String(),
      });
    });

    test('downloaded fingerprints are kept on the phone only, and can be erased', () async {
      final set = TemplateSet.fromJson(templatesFromServer());
      await repository().keepTemplates(set);
      expect(await db.pendingMutations(tenantId: 'school-1'), isEmpty);
      final kept = (await repository().keptTemplates(usbReader.readerId))!;
      expect(kept.peopleCount, 2);
      expect(kept.templates, hasLength(3));
      expect(kept.people['student:STU-001']!.detail, 'JSS 1A');
      await repository().forgetTemplates(usbReader.readerId);
      expect(await repository().keptTemplates(usbReader.readerId), isNull);
    });

    test('what the server says about a person replaces this phone\'s copy, or removes it', () async {
      final person = FingerprintPerson.maybeFromJson(aminaRegistered())!;
      await repository().keepPerson(person, kind: person.kind, personId: person.personId);
      expect((await repository().load()).person(FingerprintPersonKind.student, 'STU-001')!.fingers.single.finger, 1);
      await repository().keepPerson(null, kind: person.kind, personId: person.personId);
      expect((await repository().load()).people, isEmpty);
    });
  });

  group('matching', () {
    test('a match needs a clear score and a clear lead over anybody else', () {
      expect(const ReaderMatch(key: 'a', score: 150, runnerUp: 20).isConfident, isTrue);
      expect(const ReaderMatch(key: 'a', score: 90, runnerUp: 0).isConfident, isFalse);
      expect(const ReaderMatch(key: 'a', score: 150, runnerUp: 140).isConfident, isFalse);
    });
  });

  group('the station', () {
    test('loads the school\'s fingerprints into the reader and keeps a copy', () async {
      server.respond('${base}templates/', templatesFromServer());
      final reader = FakeFingerprintReader(attached: usbReader);
      final station = FingerprintStation(reader: reader, repository: repository(), api: api);
      await station.start();
      expect(await station.refreshTemplates(), isNull);
      expect(station.loadedCount, 3);
      expect(reader.loaded.map((t) => t.key), contains('staff:m-teacher'));
      expect(station.person('student:STU-001')!.name, 'Amina Bello');
      expect(await repository().keptTemplates(usbReader.readerId), isNotNull);
      station.dispose();
    });

    test('offline, the copy on the phone is used and the person is told', () async {
      await repository().keepTemplates(TemplateSet.fromJson(templatesFromServer()));
      server.fail('${base}templates/', const ApiOfflineException());
      final reader = FakeFingerprintReader(attached: usbReader);
      final station = FingerprintStation(reader: reader, repository: repository(), api: api);
      await station.start();
      expect(await station.refreshTemplates(), contains('kept on this device'));
      expect(station.templatesFromPhone, isTrue);
      expect(station.loadedCount, 3);
      station.dispose();
    });

    test('a reader the school no longer uses keeps nothing of the school\'s', () async {
      await repository().keepTemplates(TemplateSet.fromJson(templatesFromServer()));
      server.fail(
        '${base}templates/',
        const ApiException(403, 'This reader is not one of the school\'s.', code: 'reader_not_active'),
      );
      final reader = FakeFingerprintReader(attached: usbReader);
      final station = FingerprintStation(reader: reader, repository: repository(), api: api);
      await station.start();
      expect(await station.refreshTemplates(), contains('not one of the school'));
      expect(station.loadedCount, 0);
      expect(reader.loaded, isEmpty);
      expect(await repository().keptTemplates(usbReader.readerId), isNull);
      station.dispose();
    });
  });

  group('parents see the gate', () {
    test('a day the gate saw carries the times the pupil arrived and left', () {
      final day = StudentAttendanceDay.fromJson({
        'studentId': 'STU-001',
        'date': '2026-09-14',
        'status': 'present',
        'source': 'gate',
        'markedBy': 'Gate Keeper',
        'markedAt': DateTime(2026, 9, 14, 7, 20).toUtc().toIso8601String(),
        'arrivedAt': DateTime(2026, 9, 14, 7, 20).toUtc().toIso8601String(),
        'leftAt': DateTime(2026, 9, 14, 15, 5).toUtc().toIso8601String(),
      })!;
      expect(day.sourceLabel, 'Fingerprint at the gate');
      expect(day.arrivedAt, DateTime(2026, 9, 14, 7, 20));
      final record = StudentAttendanceRecord([day], now: DateTime(2026, 9, 14, 16));
      expect(record.todayLabel, 'Left school at 15:05');
      final arrivedOnly = StudentAttendanceRecord([
        StudentAttendanceDay(
          studentId: 'STU-001', studentName: '', className: '', date: DateTime(2026, 9, 14), status: 'late',
          source: 'gate', markedBy: '', arrivedAt: DateTime(2026, 9, 14, 8, 10),
        ),
      ], now: DateTime(2026, 9, 14, 9));
      expect(arrivedOnly.todayLabel, 'Late · arrived 08:10');
    });
  });

  group('the screen', () {
    Future<FakeFingerprintReader> open(
      WidgetTester tester,
      SchoolMembership who, {
      FakeFingerprintReader? reader,
    }) async {
      await session.selectSchool(who);
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final used = reader ?? FakeFingerprintReader();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: FingerprintPage(
            membership: who,
            localDatabase: db,
            schoolSession: session,
            reader: used,
            api: api,
            clock: () => now,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return used;
    }

    testWidgets('the owner of a school without readers is offered them and orders some', (tester) async {
      await open(tester, owner);
      expect(find.textContaining('Fingerprint readers are an add-on'), findsOneWidget);
      expect(find.text('Connect USB reader'), findsNothing);
      await tester.tap(find.text('Order fingerprint readers'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fingerprint-order-quantity')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('fingerprint-order-phone')), '08031234567');
      await tester.tap(find.text('Send order'));
      await tester.pumpAndSettle();
      expect(find.text('Order sent. SkulGen will call you to agree the price and delivery.'), findsOneWidget);
      expect(find.textContaining('Order: 2 fingerprint readers'), findsOneWidget);
      expect(find.text('Order more readers'), findsOneWidget);
      final pending = (await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')))!.single;
      expect(pending.payload['kind'], 'reader');
    });

    testWidgets('staff at a school without readers are told the owner orders them', (tester) async {
      await open(tester, gateman);
      expect(find.text('The school owner can order readers from SkulGen in the app.'), findsOneWidget);
      expect(find.text('Order fingerprint readers'), findsNothing);
    });

    testWidgets('on an iPhone or a Mac the reader cannot be used, and the screen says where it can', (tester) async {
      await tester.runAsync(() => readersActivated(1));
      await open(tester, admin, reader: FakeFingerprintReader(available: false));
      expect(find.text(unavailableMessage), findsOneWidget);
      expect(find.text('Connect USB reader'), findsNothing);
    });

    testWidgets('the administrator connects a reader and makes it one of the school\'s', (tester) async {
      await tester.runAsync(() => readersActivated(1));
      await open(tester, admin);
      expect(find.textContaining('1 reader activated by SkulGen'), findsOneWidget);
      await tester.tap(find.text('Connect USB reader'));
      await tester.pumpAndSettle();
      expect(find.text('USB fingerprint reader is connected.'), findsOneWidget);
      expect(find.textContaining('is not one of BrightGate'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('fingerprint-reader-label')), 'Main gate');
      await tester.tap(find.text('Use this reader'));
      await tester.pumpAndSettle();
      expect(find.textContaining('as soon as this device is online'), findsWidgets);
      final pending = (await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')))!.single;
      expect(pending.payload['label'], 'Main gate');
      // Waiting for the server: no gate yet.
      expect(find.text('At the gate'), findsNothing);
    });

    testWidgets('on a Windows computer the reader plugged into it is connected and named a computer reader',
        (tester) async {
      await tester.runAsync(() => readersActivated(1));
      await open(
        tester,
        admin,
        reader: FakeFingerprintReader(attachable: const ReaderCapabilities(usb: false, bluetooth: false, computer: true)),
      );
      expect(find.text('Connect USB reader'), findsNothing);
      expect(find.textContaining('reader program SkulGen supplied'), findsOneWidget);
      await tester.tap(find.text('Connect the reader on this computer'));
      await tester.pumpAndSettle();
      expect(find.text('Reader on this computer is connected.'), findsOneWidget);
      expect(find.text('Computer reader · PC0123456789AB'), findsOneWidget);
      await tester.tap(find.text('Use this reader'));
      await tester.pumpAndSettle();
      final pending = (await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')))!.single;
      expect(pending.payload['kind'], 'pc');
      expect(pending.payload['label'], 'Computer reader');
    });

    testWidgets('at the gate a recognised pupil is recorded once, and a stranger is not', (tester) async {
      await tester.runAsync(() async {
        await readersActivated(1);
        await readerInUse();
      });
      server.respond('${base}templates/', templatesFromServer());
      final reader = FakeFingerprintReader(attached: usbReader)
        ..matches['probe-amina'] = const ReaderMatch(key: 'student:STU-001', score: 180, runnerUp: 30)
        ..matches['probe-stranger'] = const ReaderMatch(key: 'staff:m-teacher', score: 40, runnerUp: 10);
      await open(tester, gateman, reader: reader);
      expect(find.textContaining('2 people can be recognised (3 fingers)'), findsOneWidget);
      expect(find.text('Register fingers'), findsNothing); // support staff do not register fingers
      // Before noon the gate records arrivals.
      expect(find.text('Start recording arrivals'), findsOneWidget);

      reader.fingers.add('probe-amina');
      await tester.tap(find.text('Start recording arrivals'));
      await tester.pumpAndSettle();
      expect(find.text('Amina Bello'), findsOneWidget);
      expect(find.text('Arrived at 7:20 am'), findsOneWidget);

      reader.fingers.add('probe-stranger');
      reader.press('probe-amina');
      await tester.pumpAndSettle();
      expect(find.text('Not recognised'), findsOneWidget);
      expect(find.textContaining('already recorded'), findsOneWidget);

      final scans = (await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')))!
          .where((m) => m.entityType == 'fingerprint_scan')
          .toList();
      expect(scans, hasLength(1));
      expect(scans.single.payload['personId'], 'STU-001');
      expect(scans.single.payload['direction'], 'in');

      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      expect(find.text('Start recording arrivals'), findsOneWidget);
    });

    testWidgets('the reader going away stops the gate and says so', (tester) async {
      await tester.runAsync(() async {
        await readersActivated(1);
        await readerInUse();
      });
      server.respond('${base}templates/', templatesFromServer());
      final reader = FakeFingerprintReader(attached: usbReader);
      await open(tester, gateman, reader: reader);
      await tester.tap(find.text('Start recording arrivals'));
      await tester.pumpAndSettle();
      reader.lose();
      await tester.pumpAndSettle();
      expect(find.text('The reader was unplugged.'), findsOneWidget);
      expect(find.text('Connect USB reader'), findsOneWidget);
    });

    testWidgets('checking who it is records nothing', (tester) async {
      await tester.runAsync(() async {
        await readersActivated(1);
        await readerInUse();
      });
      server.respond('${base}templates/', templatesFromServer());
      final reader = FakeFingerprintReader(attached: usbReader)
        ..matches['probe'] = const ReaderMatch(key: 'staff:m-teacher', score: 160, runnerUp: 0)
        ..fingers.add('probe');
      await open(tester, admin, reader: reader);
      await tester.tap(find.text('Check who it is'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check a finger'));
      await tester.pumpAndSettle();
      expect(find.text('Musa Teacher'), findsOneWidget);
      expect(find.text('Staff · Teacher'), findsOneWidget);
      expect(await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')), isEmpty);
    });

    testWidgets('the administrator registers a pupil\'s finger with a parent\'s agreement', (tester) async {
      await tester.runAsync(() async {
        await readersActivated(1);
        await readerInUse();
      });
      server
        ..respond('${base}templates/', templatesFromServer())
        ..respond('${base}people/', {
          'students': [
            {'id': 'STU-001', 'name': 'Amina Bello', 'detail': 'JSS 1A'},
            {'id': 'STU-002', 'name': 'Bala Musa', 'detail': 'JSS 1B'},
          ],
          'staff': [
            {'id': 'm-teacher', 'name': 'Musa Teacher', 'detail': 'Teacher'},
          ],
        })
        ..respond('${base}enrol/', aminaRegistered());
      final reader = FakeFingerprintReader(attached: usbReader);
      await open(tester, admin, reader: reader);
      await tester.tap(find.text('Register fingers'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('fingerprint-register-search')), 'amina');
      await tester.pumpAndSettle();
      expect(find.text('Bala Musa'), findsNothing);
      await tester.tap(find.text('Amina Bello'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Register right index finger'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Write the name of the parent or guardian who agreed'), findsOneWidget);
      expect(server.callCount('${base}enrol/'), 0);

      await tester.enterText(find.byKey(const ValueKey('fingerprint-consent-from')), 'Mrs Bello');
      await tester.tap(find.byKey(const ValueKey('fingerprint-consent-agreed')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Register right index finger'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Right index finger registered for Amina Bello. Their parents have been told.'), findsOneWidget);
      final sent = server.calls.where((c) => c.path == '${base}enrol/').single.body! as Map;
      expect(sent['template'], reader.enrolTemplate);
      expect(sent['consentFrom'], 'Mrs Bello');
      expect(sent['finger'], 1);
      expect(sent['reader'], usbReader.readerId);
      // The phone now knows, without waiting for a sync, and the next finger offered is another one.
      expect(find.text('Register left index finger'), findsOneWidget);
      expect(find.text('1 finger'), findsOneWidget);
    });
  });

  group('removing one\'s own', () {
    Future<void> openCard(WidgetTester tester, Widget card) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: card))));
      await tester.pumpAndSettle();
    }

    testWidgets('a parent sees their child\'s registration and removes it', (tester) async {
      await tester.runAsync(() => fromServer('fingerprint_person', 'student:STU-001', aminaRegistered(fingers: [1, 6])));
      await session.selectSchool(parent);
      server.respond('${base}remove/', {'person': null});
      await openCard(
        tester,
        FingerprintRegistrationCard.child(
          membership: parent,
          localDatabase: db,
          schoolSession: session,
          studentCode: 'STU-001',
          childName: 'Amina Bello',
          api: api,
        ),
      );
      expect(find.text('Amina\'s fingerprint'), findsOneWidget);
      expect(find.textContaining('right index finger and left index finger'), findsOneWidget);
      expect(find.textContaining('Agreed by Mrs Bello'), findsOneWidget);
      await tester.tap(find.text('Remove my child\'s fingerprint'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('fingerprint-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Amina\'s fingerprint is removed, and the school has been told.'), findsOneWidget);
      expect(find.text('Remove my child\'s fingerprint'), findsNothing);
      final sent = server.calls.single.body! as Map;
      expect(sent, {'kind': 'student', 'personId': 'STU-001'});
    });

    testWidgets('nothing is shown when nothing is registered', (tester) async {
      await session.selectSchool(teacher);
      await openCard(
        tester,
        FingerprintRegistrationCard.own(membership: teacher, localDatabase: db, schoolSession: session, api: api),
      );
      expect(find.byType(Card), findsNothing);
    });
  });
}
