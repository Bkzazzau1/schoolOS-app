import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_students_models.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_attendance_repository.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/familyfees/data/family_fees_api.dart';
import 'package:schoolos_app/features/finance_office/data/finance_ledger_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_children_repository.dart';
import 'package:schoolos_app/features/parent/data/parent_finance_repository.dart';
import 'package:schoolos_app/features/parent/presentation/parent_finance_page.dart';
import 'package:schoolos_app/features/proprietor/data/concession_repository.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;
import 'core/real_finance_fixtures.dart';
import 'core/real_student_fixtures.dart';
import 'family_fees_fixtures.dart';

const parent = SchoolMembership(id: 'm-parent', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.parent);
const teacher = SchoolMembership(id: 'm-teacher', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.teacher);
const accountant = SchoolMembership(id: 'm-accountant', schoolId: 'school-1', schoolName: 'BrightGate', role: SchoolRole.accountant);

void main() {
  LocalDatabase? db;
  late SchoolSessionController session;
  late ParentFinanceRepository finance;
  late FinanceLedgerRepository ledger;

  Future<void> setUpFamily([SchoolMembership who = parent]) async {
    final database = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await database.initialize();
    db = database;
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([parent, teacher, accountant]);
    await session.selectSchool(parent);
    for (final s in const [
      (id: 'STU-001', name: 'Maryam Abdullahi', className: 'JSS 2A', guardian: 'Alhaji Abdullahi Musa'),
      (id: 'PRI-003', name: 'Hafsa Abdullahi', className: 'Primary 3', guardian: 'Alhaji Abdullahi Sani'),
    ]) {
      await seedRealStudent(database, tenantId: parent.schoolId, id: s.id, name: s.name, className: s.className, guardian: s.guardian);
    }
    final students = AdministratorStudentsRepository(localDatabase: database, schoolSession: session);
    final children = ParentChildrenRepository(
      localDatabase: database,
      schoolSession: session,
      students: students,
      attendance: AdministratorAttendanceRepository(localDatabase: database, schoolSession: session),
      ledger: FinanceLedgerRepository(
        database: database,
        session: session,
        students: students,
        concessions: ConcessionRepository(localDatabase: database, schoolSession: session),
      ),
    );
    await children.replaceLinkedChildren(childIds: const ['STU-001', 'PRI-003']);
    await session.selectSchool(who);
    ledger = FinanceLedgerRepository(
      database: database,
      session: session,
      students: students,
      concessions: ConcessionRepository(localDatabase: database, schoolSession: session),
    );
    finance = ParentFinanceRepository(
      localDatabase: database,
      schoolSession: session,
      children: children,
      ledger: ledger,
    );
  }

  tearDown(() => db?.close());

  test('child accounts match the same real ledger Finance Office reads, never a disconnected number', () async {
    await setUpFamily();
    final view = await finance.load();
    final accounts = await ledger.accounts();
    expect(view.snapshot.children.map((c) => c.id).toList(), ['STU-001', 'PRI-003']);
    for (final child in view.snapshot.children) {
      final real = accounts.singleWhere((a) => a.student.id == child.id);
      expect(child.grossFees, real.gross);
      expect(child.paidAmount, real.paid);
      expect(child.balance, real.balance);
      expect(child.netFees, child.paidAmount + child.balance);
    }
  });

  test('a child has no account number: where a family pays belongs to the family, never to a child', () async {
    await setUpFamily();
    final view = await finance.load();
    // Nothing that describes a child carries an account number, so a child's internal id can never be shown as one.
    expect(jsonEncode(view.snapshot.toJson()), isNot(contains('accountNumber')));
    expect(view.snapshot.children, hasLength(2));
  });

  test('receipts and ledger entries are the real payments, with a reconciling running balance', () async {
    await setUpFamily();
    final view = await finance.load();
    final accounts = await ledger.accounts();
    for (final child in view.snapshot.children) {
      final real = accounts.singleWhere((a) => a.student.id == child.id);
      final realPaymentCount = real.payments.where((p) => !p.isVoided).length;
      final receipts = view.snapshot.receipts.where((r) => r.childId == child.id).toList();
      final entries = view.snapshot.ledger.where((e) => e.childId == child.id).toList();
      expect(receipts.length, realPaymentCount);
      expect(entries.length, realPaymentCount);
      for (final receipt in receipts) {
        expect(receipt.previousBalance - receipt.amount, receipt.newBalance);
        expect(receipt.admissionNumber, 'Not recorded yet');
      }
    }
  });

  testWidgets('a real receipt shows the real connected school\'s own name, never a fixed one', (tester) async {
    await setUpFamily();
    await session.selectSchool(accountant);
    await seedFeeStructures(db!, tenantId: parent.schoolId);
    final result = await ledger.recordPayment(
      student: const AdministratorStudentRecord(
        id: 'STU-001',
        name: 'Maryam Abdullahi',
        className: 'JSS 2A',
        primaryGuardian: 'Alhaji Abdullahi Musa',
        status: AdministratorStudentStatus.active,
      ),
      amount: 50000,
      method: 'Cash',
    );
    expect(result.success, isTrue, reason: result.message);
    await session.selectSchool(parent);
    final view = await finance.load();
    expect(view.snapshot.receipts, isNotEmpty, reason: 'the payment just recorded should produce a real receipt');

    const realSchoolName = 'Example International School';
    await tester.pumpWidget(MaterialApp(
      home: ParentFinanceReceiptsPage(snapshot: view.snapshot, schoolName: realSchoolName),
    ));
    await tester.pumpAndSettle();

    expect(find.text(realSchoolName), findsWidgets);
    expect(find.textContaining('BrightGate Academy'), findsNothing);
    expect(find.textContaining('Kaduna Campus'), findsNothing);
  });

  test('reminders are scoped to the linked children and use the real reminder level label', () async {
    await setUpFamily();
    final view = await finance.load();
    final linkedIds = view.snapshot.children.map((c) => c.id).toSet();
    for (final reminder in view.snapshot.reminders) {
      expect(linkedIds, contains(reminder.childId));
      expect(reminder.status, isNot('Not recorded yet'));
    }
  });

  test('reminder history and store orders are honestly empty: no real source exists for either', () async {
    await setUpFamily();
    final view = await finance.load();
    expect(view.snapshot.reminderHistory, isEmpty);
    expect(view.snapshot.storeOrders, isEmpty);
  });

  test('only a Parent membership can load family finance', () async {
    await setUpFamily(teacher);
    expect(finance.load(), throwsStateError);
  });

  testWidgets(
    'the page renders for a fresh family with no linked children configured, without crashing',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpFamily();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ParentFinancePage(repository: finance, onQueueChanged: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Your children'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a manual ledger receipt and a verified collection coexist, shown separately, never summed', (tester) async {
    tester.view.physicalSize = const Size(1600, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await setUpFamily();
    await session.selectSchool(accountant);
    await seedFeeStructures(db!, tenantId: parent.schoolId);
    final result = await ledger.recordPayment(
      student: const AdministratorStudentRecord(
        id: 'STU-001', name: 'Maryam Abdullahi', className: 'JSS 2A', primaryGuardian: 'Alhaji Abdullahi Musa',
        status: AdministratorStudentStatus.active,
      ),
      amount: 50000, // the manual ledger's own unit: whole naira, not kobo
      method: 'Cash',
    );
    expect(result.success, isTrue, reason: result.message);
    await session.selectSchool(parent);

    final server = FakeServer((request) async {
      if (request.url.path.endsWith('/payments/')) return jsonResponse(verifiedPaymentsJson([verifiedPaymentJson()]));
      return jsonResponse(myFamiliesJson([myFamilyJson(accounts: [payAccountJson()], position: familyPositionJson(paidMinor: 12000000))]));
    });
    await tester.pumpWidget(
      FamilyFeesScope(
        api: FamilyFeesApi(api: apiFor(server)),
        child: MaterialApp(home: Scaffold(body: ParentFinancePage(repository: finance, onQueueChanged: () {}))),
      ),
    );
    await tester.pumpAndSettle();

    // The manual record's own figure (₦50,000, whole naira) and the verified one's (120,000,000 kobo =
    // ₦120,000) both appear, each in its own section, and neither screen shows their sum (₦170,000).
    expect(find.textContaining('₦50,000'), findsWidgets);
    expect(find.textContaining('₦120,000'), findsWidgets);
    expect(find.textContaining('₦170,000'), findsNothing);
    expect(find.text('Your children'), findsOneWidget);
    expect(find.text('Verified Smart Money Collection'), findsOneWidget);
  });

  group('where the family pays', () {
    Future<void> pumpPage(WidgetTester tester, {Future<http.Response> Function(http.Request)? server}) async {
      tester.view.physicalSize = const Size(1600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpFamily();
      Widget page = MaterialApp(home: Scaffold(body: ParentFinancePage(repository: finance, onQueueChanged: () {})));
      if (server != null) page = FamilyFeesScope(api: FamilyFeesApi(api: apiFor(FakeServer(server))), child: page);
      await tester.pumpWidget(page);
      await tester.pumpAndSettle();
    }

    Future<http.Response> families(List<Map<String, Object?>> accounts) async => jsonResponse(myFamiliesJson([myFamilyJson(accounts: accounts)]));

    testWidgets('with no school server it says no account can be shown and makes none up', (tester) async {
      await pumpPage(tester);
      expect(find.byKey(const ValueKey('family-account-no-server')), findsOneWidget);
      expect(find.text('Your family\'s payment account'), findsOneWidget);
      // A child's internal id is never offered as somewhere to pay.
      for (final id in ['STU-001', 'PRI-003']) {
        expect(find.text(id), findsNothing);
      }
      expect(find.text('Student term accounts'), findsNothing);
    });

    testWidgets('the family account is shown once for all the children, under the bank\'s own word for the number', (tester) async {
      await pumpPage(tester, server: (_) => families([payAccountJson()]));
      expect(find.text('0123456789'), findsOneWidget);
      expect(find.text('Account number'), findsOneWidget);
      expect(find.text('GTBank'), findsOneWidget);
      expect(find.text('Account name: BRIGHTGATE / BELLO'), findsOneWidget);
      // One account for the family, not one per child: two children, one number.
      expect(find.byKey(const ValueKey('family-account-acc-1')), findsOneWidget);
    });

    testWidgets('school fees and store items have separate accounts, each saying what it is for, with what the store is owed', (tester) async {
      final store = payAccountJson(id: 'acc-store', bankName: 'Wema Bank', accountNumber: '9988776655', purpose: 'store');
      await pumpPage(
        tester,
        server: (_) async => jsonResponse(myFamiliesJson([
          myFamilyJson(
            accounts: [payAccountJson(), store],
            store: storeJson(charges: [storeChargeJson()], accounts: [store], creditMinor: 50000),
          ),
        ])),
      );
      expect(find.text('0123456789'), findsOneWidget);
      expect(find.text('9988776655'), findsOneWidget);
      final fees = tester.widget<Text>(find.byKey(const ValueKey('family-account-purpose-acc-1')));
      final items = tester.widget<Text>(find.byKey(const ValueKey('family-account-purpose-acc-store')));
      expect(fees.data, 'FOR SCHOOL FEES ONLY');
      expect(items.data, 'FOR STORE ITEMS ONLY');
      expect(find.text('You owe the school store ₦10,000'), findsOneWidget);
      expect(find.text('STR-000001 · Maryam Abdullahi: 2 x Mathematics textbook'), findsOneWidget);
      expect(find.text('Store credit: ₦500, used for your next store purchase.'), findsOneWidget);
      // The store account sits with what the store is owed, after the fees account - never mixed into it.
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('family-account-acc-1'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const ValueKey('family-account-acc-store'))).dy),
      );
    });

    testWidgets('store items owed before the store account is ready say where to pay meanwhile', (tester) async {
      await pumpPage(
        tester,
        server: (_) async => jsonResponse(myFamiliesJson([
          myFamilyJson(accounts: [payAccountJson()], store: storeJson(charges: [storeChargeJson()])),
        ])),
      );
      expect(find.textContaining('still setting up your store account'), findsOneWidget);
    });

    testWidgets('a bank whose account is not a plain number shows what that bank gives, and its extra facts to quote', (tester) async {
      await pumpPage(
        tester,
        server: (_) => families([
          payAccountJson(
            id: 'acc-2', provider: 'moniepoint', bankName: 'Moniepoint', accountNumber: 'MP-4471-2209', numberLabel: 'Payment code',
            details: [
              {'label': 'Payment reference', 'value': 'BG-0042'},
              {'label': 'Sort code', 'value': '090405'},
            ],
            note: 'Pay from any bank app.',
          ),
        ]),
      );
      expect(find.text('Payment code'), findsOneWidget);
      expect(find.text('MP-4471-2209'), findsOneWidget);
      expect(find.text('Payment reference: BG-0042'), findsOneWidget);
      expect(find.text('Sort code: 090405'), findsOneWidget);
      expect(find.text('Pay from any bank app.'), findsOneWidget);
      expect(find.text('Account number'), findsNothing);
    });

    testWidgets('a family may hold accounts with several banks, each shown', (tester) async {
      await pumpPage(
        tester,
        server: (_) => families([
          payAccountJson(),
          payAccountJson(id: 'acc-2', provider: 'uba', bankName: 'UBA', accountNumber: '1000000001'),
        ]),
      );
      expect(find.text('0123456789'), findsOneWidget);
      expect(find.text('1000000001'), findsOneWidget);
      expect(find.text('GTBank'), findsOneWidget);
      expect(find.text('UBA'), findsOneWidget);
    });

    testWidgets('an account still being set up, or paused by the school, shows no number to pay into', (tester) async {
      await pumpPage(
        tester,
        server: (_) => families([
          payAccountJson(id: 'acc-1', status: 'provisioning'),
          payAccountJson(id: 'acc-2', provider: 'uba', bankName: 'UBA', accountNumber: '1000000001', status: 'suspended'),
        ]),
      );
      expect(find.textContaining('still setting this account up'), findsOneWidget);
      expect(find.textContaining('paused this account'), findsOneWidget);
      expect(find.text('0123456789'), findsNothing);
      expect(find.text('1000000001'), findsNothing);
    });

    testWidgets('a test account is labelled as one', (tester) async {
      await pumpPage(tester, server: (_) => families([payAccountJson(provider: 'sandbox', bankName: 'SkulGen Test Bank', isTest: true)]));
      expect(find.text('Test account'), findsOneWidget);
    });

    testWidgets('a family with no account yet is told so, and nothing else is offered', (tester) async {
      await pumpPage(tester, server: (_) => families(const []));
      expect(find.byKey(const ValueKey('family-account-none')), findsOneWidget);
      expect(find.textContaining('has not set up a payment account for your family yet'), findsOneWidget);
    });

    testWidgets('when the server cannot be reached it says so and can be asked again', (tester) async {
      var calls = 0;
      await pumpPage(tester, server: (_) async {
        calls++;
        return calls == 1 ? jsonResponse({'message': 'The school server is having trouble.'}, 500) : families([payAccountJson()]);
      });
      expect(find.byKey(const ValueKey('family-account-error')), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();
      expect(find.text('0123456789'), findsOneWidget);
    });

    testWidgets('it asks the school\'s server only about this parent\'s own family, never another', (tester) async {
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/payments/')) return jsonResponse(verifiedPaymentsJson(const []));
        return families([payAccountJson()]);
      });
      tester.view.physicalSize = const Size(1600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpFamily();
      await tester.pumpWidget(
        FamilyFeesScope(
          api: FamilyFeesApi(api: apiFor(server)),
          child: MaterialApp(home: Scaffold(body: ParentFinancePage(repository: finance, onQueueChanged: () {}))),
        ),
      );
      await tester.pumpAndSettle();
      // Two cards, both honestly scoped to this family: the payment accounts above, and verified
      // collections below. Every request names this parent and this family, and nothing else.
      for (final request in server.requests) {
        expect(request.method, 'GET');
        expect(request.url.path, startsWith('/api/v1/schools/school-1/receivables/me/families/'));
        expect(request.url.queryParameters['membership'], 'm-parent');
      }
      expect(server.requests.map((r) => r.url.path), contains('/api/v1/schools/school-1/receivables/me/families/'));
    });

    testWidgets('verified collections are shown separately from the manual ledger, never added to it', (tester) async {
      final server = FakeServer((request) async {
        if (request.url.path.endsWith('/payments/')) {
          return jsonResponse(verifiedPaymentsJson([
            verifiedPaymentJson(),
            verifiedPaymentJson(transactionId: 'tx-2', status: 'reversed', countsTowardBalance: false, allocations: const [], allocatedMinor: 0),
          ]));
        }
        return families([payAccountJson()]);
      });
      tester.view.physicalSize = const Size(1600, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await setUpFamily();
      await tester.pumpWidget(
        FamilyFeesScope(
          api: FamilyFeesApi(api: apiFor(server)),
          child: MaterialApp(home: Scaffold(body: ParentFinancePage(repository: finance, onQueueChanged: () {}))),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Verified Smart Money Collection'), findsOneWidget);
      expect(find.byKey(const ValueKey('verified-payment-tx-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('verified-payment-tx-2')), findsOneWidget);
      expect(find.text('This payment no longer counts toward your balance.'), findsOneWidget);
      // Separate section, separate figures: never folded into "Your children"'s manual-ledger totals.
      expect(find.text('Outstanding'), findsWidgets);
      expect(find.text('Your children'), findsOneWidget);
      // A receipt is offered for the payment that still counts, never for the reversed one.
      expect(find.text('Download receipt'), findsOneWidget);
    });

    testWidgets('an overpayment is worded as a point-in-time fact, never a claim about the current balance', (tester) async {
      await pumpPage(tester, server: (request) async {
        if (request.url.path.endsWith('/payments/')) {
          return jsonResponse(verifiedPaymentsJson([verifiedPaymentJson(amountMinor: 15000000, allocatedMinor: 12000000, creditMinor: 3000000)]));
        }
        return jsonResponse(myFamiliesJson([myFamilyJson(accounts: [payAccountJson()], position: familyPositionJson(creditMinor: 500000))]));
      });
      // Found in independent review: the old wording ("Held as family credit") read as a live balance.
      // Credit is shared across every charge, so what one payment created may since have been spent
      // elsewhere - the wording must say so, and must never be confused with the family's current credit.
      expect(find.textContaining('Became family credit at the time'), findsOneWidget);
      expect(find.textContaining('may since have been applied'), findsOneWidget);
      expect(find.text('Held as family credit'), findsNothing);
      // The current balance (from the family's real position, not this one payment) is shown separately.
      expect(find.text('Credit held'), findsOneWidget);
    });

    testWidgets('with no payments yet, verified collections says so honestly rather than showing nothing', (tester) async {
      await pumpPage(tester, server: (request) async {
        if (request.url.path.endsWith('/payments/')) return jsonResponse(verifiedPaymentsJson(const []));
        return families([payAccountJson()]);
      });
      expect(find.byKey(const ValueKey('verified-collections-no-payments')), findsOneWidget);
    });

    testWidgets('paying for several children at once gives one total to transfer, and no payment request is queued', (tester) async {
      await pumpPage(tester, server: (_) => families([payAccountJson()]));
      expect(find.text('Pay for several children at once'), findsOneWidget);
      expect(find.text('Total to transfer'), findsOneWidget);
      expect(find.text('Copy total'), findsOneWidget);
      expect(find.textContaining('queued'), findsNothing);
      expect(find.textContaining('SkulGen does not receive or hold your payment'), findsWidgets);
    });
  });
}
