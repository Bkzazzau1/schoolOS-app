import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/billing/data/billing_repository.dart';
import 'package:schoolos_app/features/billing/presentation/billing_scope.dart';
import 'package:schoolos_app/features/staff_clock/data/staff_clock_device.dart';
import 'package:schoolos_app/features/staff_clock/data/staff_clock_repository.dart';
import 'package:schoolos_app/features/staff_clock/domain/staff_clock_models.dart';
import 'package:schoolos_app/features/staff_clock/presentation/staff_clock_page.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'fake_billing_api_client.dart';

const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);
const admin = SchoolMembership(id: 'm-admin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.administrator);
const owner = SchoolMembership(id: 'm-owner', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.proprietor);
const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);

const gate = StaffClockPlace(lat: 10.5105, lng: 7.4165, radiusM: 200, resumesAt: '07:30');
const carPark = ClockPosition(lat: 10.5109, lng: 7.4168, accuracyM: 12);
const acrossTown = ClockPosition(lat: 10.55, lng: 7.45, accuracyM: 20);

class FakeDevice implements StaffClockDevice {
  ClockIdentityAnswer identity = const ClockIdentityAnswer.confirmed(ClockCheck.biometric);
  ClockPositionAnswer where = const ClockPositionAnswer.found(carPark);
  int identityChecks = 0;

  @override
  Future<ClockIdentityAnswer> confirmIdentity(String reason) async {
    identityChecks++;
    return identity;
  }

  @override
  Future<ClockPositionAnswer> position() async => where;

  List<ClockWifi>? heard = const [
    ClockWifi(bssid: 'a4:91:b1:0c:22:fe', name: 'BrightGate Staff', level: -52),
    ClockWifi(bssid: '10:fe:ed:aa:bb:cc', name: 'Neighbour', level: -80),
  ];

  @override
  Future<List<ClockWifi>?> wifiInRange() async => heard;

  @override
  Future<String> deviceId() async => 'phone-1';
}

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  var now = DateTime(2026, 9, 14, 7, 12);

  StaffClockRepository repository() =>
      StaffClockRepository(localDatabase: db, schoolSession: session, clock: () => now);

  Future<void> fromServer(String type, String id, Map<String, Object?> payload) => db.upsertLocalRecord(
        tenantId: 'school-1',
        entityType: type,
        entityId: id,
        payload: payload,
        serverVersion: 1,
        isDirty: false,
      );

  Future<void> placeIsSet() => fromServer('staff_clock_place', 'school', {...gate.toJson(), 'setByName': 'Review Admin'});

  setUp(() async {
    now = DateTime(2026, 9, 14, 7, 12);
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([teacher, admin, owner, parent]);
    await session.selectSchool(teacher);
  });

  group('clocking in and out', () {
    test('a clock-in is saved on the phone and queued for the school, named for the person and the day', () async {
      await placeIsSet();
      await repository().clockIn(check: ClockCheck.biometric, position: carPark);

      final snapshot = await repository().load();
      expect(snapshot.clockedIn, isTrue);
      expect(snapshot.clockedOut, isFalse);
      expect(snapshot.today!.arrived.time, '7:12 am');
      expect(snapshot.today!.arrived.atSchool, isTrue);
      expect(snapshot.today!.confirmed, isFalse);

      final queued = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(queued.entityType, 'staff_clock_day');
      expect(queued.entityId, 'm-teacher_2026-09-14');
      expect(queued.operation, SyncOperation.create);
      expect(queued.payload['inVerifiedBy'], 'biometric');
      expect(queued.payload['inAt'], now.toUtc().toIso8601String());
      expect((queued.payload['inPlace']! as Map)['lat'], carPark.lat);
    });

    test('a second clock-in the same day is refused, and clocking out needs a clock-in first', () async {
      await expectLater(repository().clockOut(check: ClockCheck.biometric), throwsA(isA<StaffClockRefused>()));
      await repository().clockIn(check: ClockCheck.biometric);
      await expectLater(repository().clockIn(check: ClockCheck.biometric), throwsA(isA<StaffClockRefused>()));
    });

    test('clocking out before the clock-in was sent travels as one record carrying both times', () async {
      await repository().clockIn(check: ClockCheck.biometric);
      now = DateTime(2026, 9, 14, 15, 40);
      await repository().clockOut(check: ClockCheck.deviceLock);

      final queued = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect(queued.operation, SyncOperation.create);
      expect(queued.payload['outVerifiedBy'], 'device_lock');
      final today = (await repository().load()).today!;
      expect((today.arrived.time, today.left!.time), ('7:12 am', '3:40 pm'));
      await expectLater(repository().clockOut(check: ClockCheck.biometric), throwsA(isA<StaffClockRefused>()));
    });

    test('a new day starts clean and yesterday moves to recent days', () async {
      await repository().clockIn(check: ClockCheck.biometric);
      now = DateTime(2026, 9, 15, 7, 5);
      final snapshot = await repository().load();
      expect(snapshot.clockedIn, isFalse);
      expect(snapshot.myDays.single.date, '2026-09-14');
    });

    test('families and the owner do not clock in', () async {
      for (final who in [parent, owner]) {
        await session.selectSchool(who);
        expect((await repository().load()).canClock, isFalse);
        await expectLater(repository().clockIn(check: ClockCheck.biometric), throwsA(isA<StaffClockRefused>()));
      }
    });
  });

  group('what a day says', () {
    test('lateness is only ever measured against a start time the school has set', () async {
      now = DateTime(2026, 9, 14, 8, 2);
      await repository().clockIn(check: ClockCheck.biometric, position: carPark);
      var snapshot = await repository().load();
      expect(snapshot.today!.lateFor(snapshot.place), isFalse);

      await placeIsSet();
      snapshot = await repository().load();
      expect(snapshot.today!.lateFor(snapshot.place), isTrue);
      expect(snapshot.today!.notesFor(snapshot.place), contains('After 07:30'));
    });

    test('a clock-in away from school, by screen lock, and sent late are each said plainly', () async {
      await placeIsSet();
      await repository().clockIn(check: ClockCheck.deviceLock, position: acrossTown);
      final snapshot = await repository().load();
      final notes = snapshot.today!.notesFor(snapshot.place).join(' | ');
      expect(notes, contains('km from school'));
      expect(notes, contains('screen lock, not fingerprint'));

      final late = StaffClockDay.maybeFromJson({
        'id': 'x', 'date': '2026-09-14', 'inAt': '2026-09-14T06:00:00Z', 'inVerifiedBy': 'biometric', 'inSentLate': true,
      })!;
      expect(late.notesFor(gate).join(), contains('offline, time is the phone\'s own'));
    });

    test('with no position nothing is claimed about where the person was', () async {
      await placeIsSet();
      await repository().clockIn(check: ClockCheck.biometric);
      final today = (await repository().load()).today!;
      expect(today.arrived.atSchool, isNull);
      expect(today.arrived.placeLabel, 'Place not checked');
    });
  });

  group('making it hard to cheat', () {
    test('a press carries every router the phone could hear and the phone\'s own id', () async {
      await repository().clockIn(
        check: ClockCheck.biometric,
        position: const ClockPosition(lat: 10.5109, lng: 7.4168, accuracyM: 12, mocked: true),
        wifiHeard: const [ClockWifi(bssid: 'a4:91:b1:0c:22:fe', name: 'BrightGate Staff', level: -52)],
        deviceId: 'phone-1',
      );
      final sent = (await db.pendingMutations(tenantId: 'school-1')).single.payload;
      expect(sent['inWifiHeard'], [
        {'bssid': 'a4:91:b1:0c:22:fe', 'level': -52},
      ]);
      expect(sent['inDevice'], 'phone-1');
      expect((sent['inPlace']! as Map)['mocked'], isTrue);
    });

    test('a phone that could not look for Wi-Fi says so instead of sending an empty list', () async {
      await repository().clockIn(check: ClockCheck.biometric);
      final sent = (await db.pendingMutations(tenantId: 'school-1')).single.payload;
      expect(sent.containsKey('inWifiHeard'), isTrue);
      expect(sent['inWifiHeard'], isNull);
    });

    test('everything the server flags is said in plain words', () {
      final day = StaffClockDay.maybeFromJson({
        'id': 'x',
        'date': '2026-09-14',
        'inAt': '2026-09-14T06:00:00Z',
        'inVerifiedBy': 'biometric',
        'inAtSchool': true,
        'inWifi': 'not_seen',
        'inMocked': true,
        'inNewDevice': true,
        'inSharedWith': 'Musa Driver',
        'outAt': '2026-09-14T14:00:00Z',
        'outVerifiedBy': 'biometric',
        'outAtSchool': true,
        'outWifi': 'not_checked',
      })!;
      expect(day.notesFor(gate), [
        'Clocked in away from the school Wi-Fi',
        'Clocked in with a fake-location app on',
        'Clocked in on the same phone as Musa Driver',
        'Clocked in on a different phone from last time',
        'Clocked out without checking for the school Wi-Fi',
      ]);
    });

    test('a clean day at school on the usual phone has nothing to look at', () {
      final day = StaffClockDay.maybeFromJson({
        'id': 'x', 'date': '2026-09-14', 'inAt': DateTime(2026, 9, 14, 7, 10).toUtc().toIso8601String(),
        'inVerifiedBy': 'biometric', 'inAtSchool': true, 'inWifi': 'seen',
      })!;
      expect(day.notesFor(gate), isEmpty);
    });

    test('staff are told the school checks Wi-Fi without being sent the router', () async {
      await fromServer('staff_clock_place', 'school', {'id': 'school', 'lat': 10.5, 'lng': 7.4, 'radiusM': 200, 'checksWifi': true});
      final place = (await repository().load()).place!;
      expect(place.checksWifi, isTrue);
      expect(place.wifi, isEmpty);
    });
  });

  group('leadership', () {
    Map<String, Object?> day(String membershipId, String name, String role, String date, String inAt, {bool? atSchool}) => {
          'id': '${membershipId}_$date',
          'membershipId': membershipId,
          'name': name,
          'role': role,
          'date': date,
          'inAt': inAt,
          'inVerifiedBy': 'biometric',
          'inAtSchool': atSchool,
          'inDistanceM': atSchool == false ? 4300 : 40,
        };

    setUp(() async {
      await placeIsSet();
      final early = DateTime(2026, 9, 14, 7, 5).toUtc().toIso8601String();
      final lateIn = DateTime(2026, 9, 14, 8, 10).toUtc().toIso8601String();
      final before = DateTime(2026, 9, 11, 7, 0).toUtc().toIso8601String();
      for (final item in [
        day('m-teacher', 'Amina Bello', 'teacher', '2026-09-14', early, atSchool: true),
        day('m-driver', 'Musa Driver', 'driver', '2026-09-14', lateIn, atSchool: false),
        day('m-driver', 'Musa Driver', 'driver', '2026-09-11', before, atSchool: true),
      ]) {
        await fromServer('staff_clock_day', item['id']! as String, item);
      }
    });

    test('the administrator sees everyone today and each person\'s month', () async {
      await session.selectSchool(admin);
      final snapshot = await repository().load();
      expect(snapshot.everyoneToday.map((d) => d.name), ['Amina Bello', 'Musa Driver']);
      final musa = snapshot.month.firstWhere((line) => line.name == 'Musa Driver');
      expect((musa.days, musa.lateDays, musa.awayDays), (2, 1, 1));
      expect(snapshot.canSetPlace, isTrue);
    });

    test('a teacher sees only their own days', () async {
      final snapshot = await repository().load();
      expect(snapshot.seesEveryone, isFalse);
      expect(snapshot.everyoneToday, isEmpty);
      expect(snapshot.month, isEmpty);
      expect(snapshot.myDays.map((d) => d.name), ['Amina Bello']);
    });

    test('only the owner or administrator sets where the school is', () async {
      await expectLater(repository().savePlace(gate), throwsA(isA<StaffClockRefused>()));
      await session.selectSchool(owner);
      await repository().savePlace(const StaffClockPlace(lat: 10.6, lng: 7.5, radiusM: 300, resumesAt: '08:00'));
      final place = (await repository().load()).place!;
      expect((place.lat, place.radiusM, place.resumesAt), (10.6, 300, '08:00'));
      final queued = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect((queued.entityType, queued.entityId, queued.operation), ('staff_clock_place', 'school', SyncOperation.update));
    });
  });

  group('the screen', () {
    Future<FakeDevice> open(WidgetTester tester, SchoolMembership who, {FakeApiClient? billing}) async {
      await session.selectSchool(who);
      final device = FakeDevice();
      Widget page = StaffClockPage(membership: who, localDatabase: db, schoolSession: session, device: device, clock: () => now);
      if (billing != null) page = BillingScope(repository: BillingRepository(api: billing), child: page);
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pumpAndSettle();
      return device;
    }

    testWidgets('a teacher clocks in with the fingerprint, then out', (tester) async {
      await tester.runAsync(placeIsSet);
      final device = await open(tester, teacher);
      expect(find.text('Not clocked in today'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(device.identityChecks, 1);
      expect(find.text('Clocked in at 7:12 am'), findsOneWidget);
      expect(find.text('At school'), findsOneWidget);
      expect(find.textContaining('reaches the school when the phone is online'), findsOneWidget);

      now = DateTime(2026, 9, 14, 15, 30);
      await tester.tap(find.text('Clock out'));
      await tester.pumpAndSettle();
      expect(find.text('Day complete'), findsOneWidget);
      expect(find.text('In 7:12 am · Out 3:30 pm'), findsOneWidget);
      expect(find.text('Clock out'), findsNothing);
    });

    testWidgets('once the free start is over and the plan is unpaid, the button is locked and says why', (tester) async {
      await tester.runAsync(placeIsSet);
      Map<String, Object?> entitlements({required bool enforced}) => {
            'schoolId': teacher.schoolId,
            'premiumEnforcementEnabled': enforced,
            'entitlements': {
              'staff_phone_clock_in': {
                'planEnabled': true,
                'schoolPaid': false,
                'available': false,
                'reason': "This needs a paid SkulGen plan: the school's free 30 days are over and the plan is not paid yet.",
              },
            },
          };
      final billing = FakeApiClient()
        ..respond('schools/${teacher.schoolId}/billing/entitlements/', entitlements(enforced: true));
      final device = await open(tester, teacher, billing: billing);

      expect(find.textContaining('This needs a paid SkulGen plan'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(device.identityChecks, 0);
      expect(find.text('Not clocked in today'), findsOneWidget);
    });

    testWidgets('while SkulGen has the locks off, an unpaid school still clocks in', (tester) async {
      await tester.runAsync(placeIsSet);
      final billing = FakeApiClient()
        ..respond('schools/${teacher.schoolId}/billing/entitlements/', {
          'schoolId': teacher.schoolId,
          'premiumEnforcementEnabled': false,
          'entitlements': {
            'staff_phone_clock_in': {'planEnabled': true, 'schoolPaid': false, 'available': false, 'reason': 'x'},
          },
        });
      final device = await open(tester, teacher, billing: billing);

      expect(find.textContaining('paid SkulGen plan'), findsNothing);
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(device.identityChecks, 1);
    });

    testWidgets('a refused fingerprint records nothing and says why', (tester) async {
      final device = await open(tester, teacher);
      device.identity = const ClockIdentityAnswer.refused('Not confirmed. Try again.');
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Not confirmed. Try again.'), findsOneWidget);
      expect(find.text('Not clocked in today'), findsOneWidget);
      expect(await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')), isEmpty);
    });

    testWidgets('with location off the clock-in still counts and says it has no position', (tester) async {
      final device = await open(tester, teacher);
      device.where = const ClockPositionAnswer.unavailable('Location is switched off on this phone.');
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('Recorded without your position.'), findsOneWidget);
      expect(find.text('Place not checked'), findsOneWidget);
    });

    testWidgets('the owner has no clock-in button, only the staff list and the school\'s location', (tester) async {
      await open(tester, owner);
      expect(find.byIcon(Icons.fingerprint_rounded), findsNothing);
      expect(find.text('Staff clocked in today'), findsOneWidget);
      expect(find.text('Nobody has clocked in yet today.'), findsOneWidget);
      expect(find.text('Where the school is'), findsOneWidget);
      expect(find.text('Set it to where I am standing'), findsOneWidget);
    });

    testWidgets('the administrator sets the school\'s location from where the phone is', (tester) async {
      final device = await open(tester, admin);
      await tester.scrollUntilVisible(find.text('Set it to where I am standing'), 300);
      device.where = const ClockPositionAnswer.found(ClockPosition(lat: 10.5, lng: 7.4, accuracyM: 400));
      await tester.tap(find.text('Set it to where I am standing'));
      await tester.pumpAndSettle();
      expect(find.textContaining('only sure of its position to within 400 m'), findsOneWidget);

      device.where = const ClockPositionAnswer.found(carPark);
      await tester.tap(find.text('Set it to where I am standing'));
      await tester.pumpAndSettle();
      expect(find.text('New spot taken from this phone. Save to use it.'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Save'), 300);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final place = await tester.runAsync(() => repository().place());
      expect((place!.lat, place.radiusM), (carPark.lat, 200));
    });

    testWidgets('the administrator registers the school\'s router from the ones the phone can hear', (tester) async {
      await tester.runAsync(placeIsSet);
      await open(tester, admin);
      await tester.scrollUntilVisible(find.text('Add a Wi-Fi this phone can hear'), 300);
      await tester.ensureVisible(find.text('Add a Wi-Fi this phone can hear'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add a Wi-Fi this phone can hear'));
      await tester.pumpAndSettle();
      expect(find.text('Which one is the school\'s?'), findsOneWidget);
      expect(find.text('Neighbour'), findsOneWidget);
      await tester.tap(find.text('BrightGate Staff'));
      await tester.pumpAndSettle();
      expect(find.text('Router a4:91:b1:0c:22:fe'), findsOneWidget);

      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final place = await tester.runAsync(() => repository().place());
      expect(place!.wifi.single.bssid, 'a4:91:b1:0c:22:fe');
      expect(place.checksWifi, isTrue);
    });

    testWidgets('the screen sends the Wi-Fi reading and the phone id with the press', (tester) async {
      await open(tester, teacher);
      await tester.tap(find.byIcon(Icons.fingerprint_rounded));
      await tester.pumpAndSettle();
      final sent = (await tester.runAsync(() => db.pendingMutations(tenantId: 'school-1')))!.single.payload;
      expect((sent['inWifiHeard']! as List).length, 2);
      expect(sent['inDevice'], 'phone-1');
    });
  });
}
