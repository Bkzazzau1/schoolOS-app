import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/staff_clock/data/gate_terminal_repository.dart';
import 'package:schoolos_app/features/staff_clock/data/staff_clock_repository.dart';
import 'package:schoolos_app/features/staff_clock/presentation/gate_terminal_cards.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);
const admin = SchoolMembership(id: 'm-admin', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.administrator);
const principal = SchoolMembership(id: 'm-principal', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.principal);
const owner = SchoolMembership(id: 'm-owner', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.proprietor);
const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  final now = DateTime(2026, 9, 14, 16, 0);

  GateTerminalRepository repository() =>
      GateTerminalRepository(localDatabase: db, schoolSession: session, clock: () => now);

  Future<void> fromServer(String type, String id, Map<String, Object?> payload) => db.upsertLocalRecord(
        tenantId: 'school-1',
        entityType: type,
        entityId: id,
        payload: payload,
        serverVersion: 1,
        isDirty: false,
      );

  String at(int hour, int minute) => DateTime(2026, 9, 14, hour, minute).toUtc().toIso8601String();

  /// A school with one terminal, three people on the list, and the teacher seen in and out.
  Future<void> schoolWithTerminal() async {
    await fromServer('staff_gate_terminal', 'CKJF201260123', {'id': 'CKJF201260123', 'name': 'Main gate'});
    await fromServer('staff_gate_numbers', 'school', {
      'id': 'school',
      'highest': 3,
      'numbers': [
        {'membershipId': 'm-admin', 'name': 'Ada Admin', 'role': 'administrator', 'number': '1'},
        {'membershipId': 'm-teacher', 'name': 'Musa Teacher', 'role': 'teacher', 'number': '2'},
        {'membershipId': 'm-driver', 'name': 'Dan Driver', 'role': 'driver', 'number': '3'},
      ],
    });
    await fromServer('staff_gate_status', 'school', {
      'id': 'school',
      'terminals': {
        'CKJF201260123': {'lastHeardAt': at(15, 55), 'lastPunchAt': at(15, 40), 'clockAhead': false},
      },
      'unmatched': [
        {'number': '77', 'count': 2, 'lastAt': at(7, 1)},
      ],
    });
    await fromServer('staff_gate_day', 'm-teacher_2026-09-14', {
      'id': 'm-teacher_2026-09-14', 'membershipId': 'm-teacher', 'name': 'Musa Teacher', 'role': 'teacher',
      'date': '2026-09-14', 'punches': 2,
      'inAt': at(7, 2), 'inBy': 'fingerprint', 'inTerminal': 'Main gate', 'inSentLate': false,
      'outAt': at(15, 40), 'outBy': 'card', 'outTerminal': 'Main gate', 'outSentLate': false,
    });
    // The driver clocked in on a phone and never passed the terminal.
    await fromServer('staff_clock_day', 'm-driver_2026-09-14', {
      'id': 'm-driver_2026-09-14', 'membershipId': 'm-driver', 'name': 'Dan Driver', 'role': 'driver',
      'date': '2026-09-14', 'inAt': at(7, 30), 'inVerifiedBy': 'biometric',
    });
  }

  setUp(() async {
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([teacher, admin, principal, owner, parent]);
    await session.selectSchool(admin);
  });

  group('what each person is shown', () {
    test('a school with no terminal shows nothing about terminals to staff', () async {
      await session.selectSchool(teacher);
      final snapshot = await repository().load();
      expect(snapshot.inUse, isFalse);
      expect(snapshot.canManage, isFalse);
    });

    test('a teacher sees their own number and their own gate day', () async {
      await schoolWithTerminal();
      // Staff are only ever sent their own line of the list.
      await fromServer('staff_gate_numbers', 'school', {
        'id': 'school',
        'numbers': [
          {'membershipId': 'm-teacher', 'name': 'Musa Teacher', 'role': 'teacher', 'number': '2'},
        ],
      });
      await session.selectSchool(teacher);
      final snapshot = await repository().load();
      expect(snapshot.myNumber, '2');
      expect(snapshot.myToday!.summary, 'In 7:02 am by fingerprint · Out 3:40 pm by card');
      expect(snapshot.numbers, isEmpty);
      expect(snapshot.everyoneToday, isEmpty);
    });

    test('the people in charge see everyone, the terminal, and who only used a phone', () async {
      await schoolWithTerminal();
      await session.selectSchool(principal);
      final snapshot = await repository().load();
      expect(snapshot.everyoneToday.single.name, 'Musa Teacher');
      expect(snapshot.phoneOnlyToday.single.name, 'Dan Driver');
      expect(snapshot.terminals.single.statusAt(now), 'Connected');
      expect(snapshot.unmatched.single.number, '77');
      expect(snapshot.canManage, isFalse);
    });

    test('a terminal that has gone quiet says when it was last heard from', () async {
      await schoolWithTerminal();
      final later = DateTime(2026, 9, 15, 9, 0);
      final snapshot = await repository().load();
      expect(snapshot.terminals.single.statusAt(later), 'Not connected. Last heard from on 2026-09-14 at 3:55 pm');
    });
  });

  group('setting up', () {
    test('the owner orders terminals from SkulGen, and nobody else can', () async {
      for (final who in [admin, principal, teacher]) {
        await session.selectSchool(who);
        expect(
          () => repository().placeOrder(quantity: 1, contactPhone: '08031234567'),
          throwsA(isA<StaffClockRefused>()),
        );
      }
      await session.selectSchool(owner);
      await repository().placeOrder(quantity: 2, contactPhone: '0803 123 4567', note: '  Main  and back gate ');
      final sent = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect((sent.entityType, sent.operation), ('staff_gate_order', SyncOperation.create));
      expect(sent.entityId, startsWith('ORDER-'));
      expect(
        (sent.payload['quantity'], sent.payload['contactPhone'], sent.payload['note']),
        (2, '08031234567', 'Main and back gate'),
      );
      final order = (await repository().load()).orders.single;
      expect(order.progress, 'Waiting to reach SkulGen. It is sent as soon as this device is online.');
      expect(order.cancellable, isFalse);
    });

    test('an order must say how many and give a phone number', () async {
      await session.selectSchool(owner);
      for (final quantity in [0, 11]) {
        expect(
          () => repository().placeOrder(quantity: quantity, contactPhone: '08031234567'),
          throwsA(isA<StaffClockRefused>()),
        );
      }
      expect(() => repository().placeOrder(quantity: 1, contactPhone: '123'), throwsA(isA<StaffClockRefused>()));
      expect(await db.pendingMutations(tenantId: 'school-1'), isEmpty);
    });

    test('the owner and administrator follow the order as SkulGen moves it on', () async {
      await fromServer('staff_gate_order', 'ORDER-1', {
        'id': 'ORDER-1', 'quantity': 2, 'contactPhone': '08031234567', 'status': 'requested',
        'orderedAt': at(9, 0), 'activatedSerials': <String>[],
      });
      expect((await repository().load()).orders.single.progress,
          'SkulGen will call you on 08031234567 to agree the price and delivery.');
      await fromServer('staff_gate_order', 'ORDER-1', {
        'id': 'ORDER-1', 'quantity': 2, 'status': 'in_progress', 'statusNote': 'Delivery on Monday',
        'activatedSerials': ['CKJF201260123'],
      });
      final order = (await repository().load()).orders.single;
      expect((order.progress, order.statusNote, order.cancellable),
          ('SkulGen is arranging this order. 1 of 2 active.', 'Delivery on Monday', false));
      await session.selectSchool(principal);
      expect((await repository().load()).orders, isEmpty);
    });

    test('the owner cancels an order until SkulGen starts on it', () async {
      await fromServer('staff_gate_order', 'ORDER-1', {
        'id': 'ORDER-1', 'quantity': 1, 'contactPhone': '08031234567', 'status': 'requested',
      });
      await fromServer('staff_gate_order', 'ORDER-2', {'id': 'ORDER-2', 'quantity': 1, 'status': 'in_progress'});
      await session.selectSchool(owner);
      expect(() => repository().cancelOrder('ORDER-2'), throwsA(isA<StaffClockRefused>()));
      await repository().cancelOrder('ORDER-1');
      final sent = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect((sent.entityId, sent.operation, sent.payload['status'], sent.baseVersion),
          ('ORDER-1', SyncOperation.update, 'cancelled', 1));
    });

    test('nobody but the owner or administrator changes a number', () async {
      await schoolWithTerminal();
      for (final who in [teacher, principal]) {
        await session.selectSchool(who);
        expect(() => repository().setNumber(membershipId: 'm-teacher', number: '9'), throwsA(isA<StaffClockRefused>()));
      }
      expect(await db.pendingMutations(tenantId: 'school-1'), isEmpty);
    });

    test('changing a number sends the whole list, and two people cannot share one', () async {
      await schoolWithTerminal();
      await repository().setNumber(membershipId: 'm-driver', number: '077');
      final sent = (await db.pendingMutations(tenantId: 'school-1')).single;
      expect((sent.entityType, sent.operation, sent.baseVersion), ('staff_gate_numbers', SyncOperation.update, 1));
      expect([for (final item in sent.payload['numbers']! as List) (item as Map)['number']], ['1', '2', '77']);

      expect(
        () => repository().setNumber(membershipId: 'm-driver', number: '2'),
        throwsA(isA<StaffClockRefused>().having((e) => e.message, 'message', contains('Musa Teacher'))),
      );
      for (final bad in ['0', 'abc', '', '1234567890']) {
        expect(() => repository().setNumber(membershipId: 'm-driver', number: bad), throwsA(isA<StaffClockRefused>()));
      }
    });
  });

  group('the cards', () {
    Future<void> open(WidgetTester tester, SchoolMembership who) async {
      await session.selectSchool(who);
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: GateTerminalCards(localDatabase: db, schoolSession: session, clock: () => now),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a parent, and staff at a school with no terminal, see nothing', (tester) async {
      await open(tester, parent);
      expect(find.byType(Card), findsNothing);
      await open(tester, teacher);
      expect(find.byType(Card), findsNothing);
    });

    testWidgets('a teacher sees what the terminal saw of them and their number', (tester) async {
      await tester.runAsync(schoolWithTerminal);
      await open(tester, teacher);
      expect(find.text('Today: In 7:02 am by fingerprint · Out 3:40 pm by card'), findsOneWidget);
      expect(find.text('Your number on the terminal is 2.'), findsOneWidget);
      expect(find.text('Gate terminals'), findsNothing);
    });

    testWidgets('the administrator sees the terminal, the numbers and the flags, but cannot add or order one', (tester) async {
      await tester.runAsync(schoolWithTerminal);
      await open(tester, admin);
      expect(find.text('Main gate'), findsOneWidget);
      expect(find.textContaining('Connected'), findsWidgets);
      expect(find.textContaining('Server address'), findsNothing);
      expect(find.text('Clocked in on a phone, not seen at the terminal'), findsOneWidget);
      expect(find.text('Dan Driver'), findsNWidgets(2)); // in the flag, and in the numbers list
      expect(find.text('• Number 77: seen 2 times'), findsOneWidget);
      expect(find.textContaining('Order'), findsNothing);
      expect(find.byTooltip('Remove Main gate'), findsNothing);
    });

    testWidgets('at a school with no terminal the administrator is told the owner orders one', (tester) async {
      await open(tester, admin);
      expect(find.textContaining('It is an add-on, priced separately'), findsOneWidget);
      expect(find.text('The school owner can order a terminal from SkulGen in the app.'), findsOneWidget);
      expect(find.text('Order a terminal'), findsNothing);
    });

    testWidgets('the owner orders a terminal from the screen and can cancel it once SkulGen has it', (tester) async {
      await open(tester, owner);
      await tester.tap(find.text('Order a terminal'));
      await tester.pumpAndSettle();
      expect(find.textContaining('placing an order does not charge you anything'), findsOneWidget);
      await tester.tap(find.text('Send order'));
      await tester.pumpAndSettle();
      expect(find.text('Give a phone number SkulGen can call you on.'), findsOneWidget);

      await tester.tap(find.text('Order a terminal'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Phone number SkulGen should call'), '08031234567');
      await tester.tap(find.text('Send order'));
      await tester.pumpAndSettle();
      expect(find.text('Order sent. SkulGen will call you to agree the price and delivery.'), findsOneWidget);
      expect(find.textContaining('Waiting to reach SkulGen'), findsOneWidget);
      expect(find.text('Order another terminal'), findsOneWidget);
      expect(find.byTooltip('Cancel this order'), findsNothing); // not until SkulGen has it

      await tester.runAsync(() async {
        final pending = (await db.pendingMutations(tenantId: 'school-1')).single;
        await fromServer('staff_gate_order', pending.entityId, {
          ...pending.payload, 'contactPhone': '08031234567', 'status': 'requested',
        });
      });
      await tester.pumpWidget(const SizedBox());
      await open(tester, owner);
      expect(find.textContaining('SkulGen will call you on 08031234567'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel this order'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel order'));
      await tester.pumpAndSettle();
      expect(find.text('Order cancelled.'), findsOneWidget);
    });

    testWidgets('the administrator changes a number from the screen', (tester) async {
      await tester.runAsync(schoolWithTerminal);
      await open(tester, admin);
      await tester.tap(find.byTooltip('Change Dan Driver\'s number'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Number on the terminal'), '2');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already Musa Teacher\'s'), findsOneWidget);
    });
  });
}
