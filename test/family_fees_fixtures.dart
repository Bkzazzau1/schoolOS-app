// JSON exactly as the SkulGen server sends it for family payment accounts, so the tests break if the app and the
// server stop agreeing about a field.

Map<String, Object?> payAccountJson({
  String id = 'acc-1',
  String provider = 'gtbank',
  String bankName = 'GTBank',
  String accountName = 'BRIGHTGATE / BELLO',
  String accountNumber = '0123456789',
  String numberLabel = 'Account number',
  List<Map<String, String>> details = const [],
  String note = '',
  String status = 'active',
  bool? canPay,
  bool isTest = false,
  bool staff = false,
  String purpose = 'fees',
}) {
  final payable = canPay ?? (status == 'active' || status == 'dormant');
  return {
    'id': id,
    'provider': provider,
    'purpose': purpose,
    'purposeLabel': purpose == 'store' ? 'Store items' : 'School fees',
    'bankName': bankName,
    'accountName': accountName,
    // The server withholds the number of an account a family cannot pay into right now.
    'accountNumber': payable ? accountNumber : '',
    'numberLabel': numberLabel,
    'details': payable ? details : <Object?>[],
    'status': status,
    'isTest': isTest,
    if (!staff) ...{'note': note, 'canPay': payable},
    if (staff) ...{'familyId': 'fam-1', 'connectionId': null, 'currency': 'NGN'},
  };
}

Map<String, Object?> familyPositionJson({
  int grossMinor = 30000000,
  int adjustmentsMinor = 0,
  int netMinor = 30000000,
  int paidMinor = 2000000,
  int outstandingMinor = 28000000,
  int overdueMinor = 0,
  int arrearsMinor = 0,
  int currentMinor = 28000000,
  int creditMinor = 0,
  int collectibleMinor = 28000000,
  int charges = 3,
}) =>
    {
      'grossMinor': grossMinor,
      'adjustmentsMinor': adjustmentsMinor,
      'netMinor': netMinor,
      'paidMinor': paidMinor,
      'outstandingMinor': outstandingMinor,
      'overdueMinor': overdueMinor,
      'arrearsMinor': arrearsMinor,
      'currentMinor': currentMinor,
      'creditMinor': creditMinor,
      'collectibleMinor': collectibleMinor,
      'charges': charges,
      'currency': 'NGN',
    };

Map<String, Object?> myFamilyJson({
  String id = 'fam-1',
  String code = 'FAM-K7Q2M9XA',
  String name = 'Bello family',
  List<Map<String, Object?>> accounts = const [],
  Map<String, Object?>? position,
  Map<String, Object?>? store,
}) =>
    {
      'id': id,
      'code': code,
      'displayName': name,
      'status': 'active',
      'createdAt': '2026-09-01T09:00:00+01:00',
      'mergedInto': null,
      'mergedAt': null,
      'position': position ?? familyPositionJson(),
      'collectionAccounts': accounts,
      'store': store ?? storeJson(accounts: [for (final a in accounts) if (a['purpose'] == 'store') a]),
    };

Map<String, Object?> myFamiliesJson(List<Map<String, Object?>> families) => {'families': families};

Map<String, Object?> verifiedAllocationJson({
  String studentId = 'stu-1',
  String studentName = 'Ahmad Bello',
  String purpose = 'tuition',
  int amountMinor = 12000000,
  String item = 'Tuition',
}) =>
    {'studentId': studentId, 'studentName': studentName, 'purpose': purpose, 'amountMinor': amountMinor, 'receivableId': 'rec-1', 'item': item};

Map<String, Object?> verifiedPaymentJson({
  String transactionId = 'tx-1',
  String date = '2026-10-12T09:30:00+01:00',
  String provider = 'paystack',
  String reference = 'PSK-4471',
  int amountMinor = 12000000,
  String status = 'matched',
  bool countsTowardBalance = true,
  List<Map<String, Object?>>? allocations,
  int allocatedMinor = 12000000,
  int creditMinor = 0,
  int unappliedMinor = 0,
}) =>
    {
      'transactionId': transactionId,
      'date': date,
      'provider': provider,
      'reference': reference,
      'amountMinor': amountMinor,
      'status': status,
      'countsTowardBalance': countsTowardBalance,
      'allocations': allocations ?? [verifiedAllocationJson()],
      'allocatedMinor': allocatedMinor,
      'creditMinor': creditMinor,
      'unappliedMinor': unappliedMinor,
    };

Map<String, Object?> verifiedPaymentsJson(List<Map<String, Object?>> payments) => {'payments': payments};

Map<String, Object?> familyRowJson({
  String id = 'fam-1',
  String code = 'FAM-K7Q2M9XA',
  String name = 'Bello family',
  String status = 'active',
  String? mergedInto,
  List<String> students = const ['Ahmad Bello', 'Aisha Bello', 'Maryam Bello'],
  List<Map<String, Object?>> accounts = const [],
}) =>
    {
      'id': id,
      'code': code,
      'displayName': name,
      'status': status,
      'createdAt': '2026-09-01T09:00:00+01:00',
      'mergedInto': mergedInto,
      'mergedAt': null,
      'students': [
        for (final (i, s) in students.indexed) {'id': '$id-s$i', 'name': s, 'studentCode': 'BG-$i', 'status': 'active'},
      ],
      'collectionAccounts': accounts,
    };

Map<String, Object?> familyPageJson(List<Map<String, Object?>> families, {bool hasMore = false, bool canDecideBilling = false}) => {
      'families': families,
      'hasMore': hasMore,
      'permissions': {'canDecideBilling': canDecideBilling},
    };

Map<String, Object?> mergePreviewJson({List<Map<String, String>> problems = const []}) => {
      'preview': {
        'problems': problems,
        'source': {
          'id': 'fam-2', 'code': 'FAM-SANI', 'name': 'Sani family', 'status': 'active',
          'students': ['Yusuf Sani'], 'outstandingMinor': 9000000, 'creditMinor': 0, 'charges': 1,
        },
        'into': {
          'id': 'fam-1', 'code': 'FAM-K7Q2M9XA', 'name': 'Bello family', 'status': 'active',
          'students': ['Ahmad Bello', 'Aisha Bello', 'Maryam Bello'], 'outstandingMinor': 30000000, 'creditMinor': 500000, 'charges': 3,
        },
        'moves': {'students': 1, 'charges': 1, 'creditEntries': 0, 'payments': 2, 'statements': 0, 'payers': 1},
        'accountsMoved': [
          {'provider': 'uba', 'bankName': 'UBA'},
        ],
        'accountsKeptAsIs': [
          {'provider': 'gtbank', 'bankName': 'GTBank'},
        ],
        'irreversible': true,
      },
    };

/// One store sale on a family's account, as the server sends it.
Map<String, Object?> storeChargeJson({
  String id = 'chg-1',
  String receiptNumber = 'STR-000001',
  String studentName = 'Maryam Abdullahi',
  String description = '2 x Mathematics textbook',
  int amountMinor = 1000000,
  int paidMinor = 0,
  String status = 'open',
}) =>
    {
      'id': id,
      'saleId': 'SALE-$id',
      'receiptNumber': receiptNumber,
      'studentId': 'stu-1',
      'studentName': studentName,
      'description': description,
      'amountMinor': amountMinor,
      'paidMinor': paidMinor,
      'outstandingMinor': status == 'void' ? 0 : amountMinor - paidMinor,
      'status': status,
      'createdAt': '2026-12-21T10:00:00+01:00',
      'voidReason': '',
    };

/// What a family owes the school store, as the server sends it (with `accountRequest` on the Finance Office's side only).
Map<String, Object?> storeJson({
  List<Map<String, Object?>> charges = const [],
  List<Map<String, Object?>> accounts = const [],
  int creditMinor = 0,
  Map<String, Object?>? request,
  bool staff = false,
}) {
  final owed = charges.fold<int>(0, (sum, c) => sum + (c['outstandingMinor'] as int));
  return {
    'outstandingMinor': owed,
    'creditMinor': creditMinor,
    'openCharges': charges.where((c) => c['status'] == 'open').length,
    'charges': charges,
    'accounts': accounts,
    if (staff) 'accountRequest': request,
  };
}

/// A parent's store order, as the server sends it (with `chargeId`/`canHandOver` on the Finance Office's side only).
Map<String, Object?> storeOrderJson({
  String id = 'ord-1',
  String number = 'ORD-000001',
  String state = 'awaiting_payment',
  String studentName = 'Maryam Bello',
  int quantity = 2,
  int unitPrice = 5000,
  int paidMinor = 0,
  bool? canCancel,
  bool staff = false,
  String note = '',
  String cancelReason = '',
}) {
  final amount = quantity * unitPrice * 100;
  final open = state == 'awaiting_payment' || state == 'ready';
  return {
    'id': id,
    'number': number,
    'state': state,
    'stateLabel': switch (state) {
      'awaiting_payment' => 'Waiting for payment',
      'ready' => 'Paid, ready to collect',
      'collected' => 'Collected',
      'returned' => 'Returned',
      _ => 'Cancelled',
    },
    'studentId': 'BG-0001',
    'studentName': studentName,
    'familyId': 'fam-1',
    'familyName': 'Bello family',
    'lines': [
      {'itemId': 'ITEM-1', 'itemName': 'Mathematics textbook', 'quantity': quantity, 'unitPrice': unitPrice},
    ],
    'amountMinor': amount,
    'paidMinor': state == 'ready' || state == 'collected' ? amount : paidMinor,
    'outstandingMinor': state == 'awaiting_payment' ? amount - paidMinor : 0,
    'note': note,
    'placedAt': '2026-12-21T10:00:00+01:00',
    'receiptNumber': state == 'collected' ? 'STR-000004' : '',
    'collectedAt': null,
    'cancelledAt': null,
    'cancelReason': cancelReason,
    'canCancel': canCancel ?? (staff ? open : state == 'awaiting_payment' && paidMinor == 0),
    'payBy': state == 'awaiting_payment' && paidMinor == 0 ? '2026-12-28T10:00:00+01:00' : null,
    if (staff) ...{'chargeId': 'chg-$id', 'canHandOver': state == 'ready'},
  };
}

/// A parent's store screen, as the server sends it.
Map<String, Object?> shopJson({
  bool open = true,
  String closedReason = '',
  List<Map<String, Object?>>? items,
  List<Map<String, Object?>>? children,
  List<Map<String, Object?>> orders = const [],
  List<Map<String, Object?>> families = const [],
  Map<String, Object?>? order,
}) =>
    {
      'open': open,
      'closedReason': open ? '' : closedReason,
      'items': open
          ? items ??
              [
                {'id': 'ITEM-1', 'name': 'Mathematics textbook', 'price': 5000, 'available': 3},
                {'id': 'ITEM-2', 'name': 'Sweater', 'price': 7000, 'available': 0},
              ]
          : <Object?>[],
      'children': children ??
          [
            {'studentId': 'BG-0001', 'name': 'Maryam Bello', 'className': 'Primary 3'},
          ],
      'orders': orders,
      'families': families,
      'maxQuantity': 100,
      'payWithinDays': 7,
      if (order != null) 'order': order,
    };

/// The Finance Office's list of parents' orders, as the server sends it.
Map<String, Object?> staffOrdersJson(
  List<Map<String, Object?>> orders, {
  bool parentsCanOrder = true,
  String closedReason = '',
  Map<String, int> held = const {'ITEM-1': 2},
}) =>
    {
      'orders': orders,
      'count': orders.length,
      'readyCount': orders.where((o) => o['state'] == 'ready').length,
      'awaitingPaymentCount': orders.where((o) => o['state'] == 'awaiting_payment').length,
      'held': held,
      'parentsCanOrder': parentsCanOrder,
      'closedReason': closedReason,
    };
