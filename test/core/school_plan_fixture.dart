/// A school plan as the server sends it (`GET schools/{id}/plan/`), for tests. Every field can
/// be changed; the defaults are a school of 80 students, 12 days into its free start, with locks
/// and payment both switched on, and three packages: Basic at ₦300 and Standard at ₦500 per
/// student a term, and Premium whose price is not final yet.
Map<String, Object?> planJson({
  String schoolId = 'school-1',
  String state = 'free_start',
  int students = 80,
  int daysLeft = 18,
  bool locksOn = true,
  bool paymentsAvailable = true,
  bool canPay = true,
  bool locked = false,
  int rewardsMinor = 0,
  Map<String, Object?>? pending,
  List<Map<String, Object?>> bills = const [],
  bool complimentary = false,
  bool enterprise = false,
  String? mode,
  String packageCode = '',
}) {
  final inForceMode = mode ??
      (packageCode.isNotEmpty
          ? 'package'
          : state == 'unpaid'
              ? 'basics'
              : 'everything');
  final reason = switch (state) {
    'free_start' => 'free_start',
    'unpaid' => 'unpaid',
    'paid' => enterprise ? 'enterprise' : 'paid',
    _ => 'no_account',
  };
  const names = {'basic': 'Basic', 'standard': 'Standard', 'premium': 'Premium'};
  const perStudent = {'basic': 30000, 'standard': 50000, 'premium': 80000};
  const positions = {'basic': 1, 'standard': 2, 'premium': 3};
  final charged = students < 50 ? 50 : students;
  Map<String, Object?> option(String cadence, int term) {
    final gross = cadence == 'year' ? term * 3 : term;
    final saved = cadence == 'year' ? gross ~/ 10 : 0;
    return {
      'cadence': cadence,
      'label': cadence == 'year' ? 'Per year' : 'Per term',
      'months': cadence == 'year' ? 12 : 4,
      'fullMinor': gross,
      'savedMinor': saved,
      'priceMinor': gross - saved,
      'rewardsMinor': rewardsMinor,
      'dueMinor': gross - saved - rewardsMinor,
      'coversFrom': '2027-01-10T12:00:00+00:00',
      'coversUntil': cadence == 'year' ? '2028-01-10T12:00:00+00:00' : '2027-05-10T12:00:00+00:00',
    };
  }

  final catalog = [
    ('student_records', 'Student records', 'Students and families', true, false, ['basic', 'standard', 'premium']),
    ('report_cards', 'Report cards', 'Results and exams', false, false, ['basic', 'standard', 'premium']),
    ('cbt', 'CBT exams', 'Results and exams', false, false, ['standard', 'premium']),
    ('payroll', 'Payroll', 'Money', false, false, ['premium']),
    ('skulgen_print', 'SkulGen Print', 'Ordered separately', false, true, <String>[]),
  ];
  return {
    'schoolId': schoolId,
    'schoolName': 'BrightGate',
    'state': state,
    'onAccount': true,
    'canPay': canPay,
    'students': students,
    'bracket': null,
    'quote': false,
    'options': const [],
    'packages': [
      for (final code in ['basic', 'standard', 'premium'])
        {
          'code': code,
          'name': names[code],
          'summary': '${names[code]} summary.',
          'position': positions[code],
          'features': [for (final f in catalog) if (!f.$4 && f.$6.contains(code)) f.$1],
          'perStudentMinor': perStudent[code],
          'minStudents': 50,
          'currency': 'NGN',
          'approved': code != 'premium',
          'chargedStudents': charged,
          'current': code == packageCode,
          'options': [
            if (packageCode.isNotEmpty && positions[code]! > positions[packageCode]!)
              {
                'cadence': 'upgrade',
                'label': 'Move up from ${names[packageCode]} now',
                'months': 0,
                'fullMinor': 1500000,
                'savedMinor': 0,
                'priceMinor': 1500000,
                'rewardsMinor': 0,
                'dueMinor': 1500000,
                'coversFrom': '2027-01-02T12:00:00+00:00',
                'coversUntil': '2027-05-10T12:00:00+00:00',
              },
            option('term', perStudent[code]! * charged),
            option('year', perStudent[code]! * charged),
          ],
        },
    ],
    'enterprise': enterprise,
    'inForce': {
      'mode': inForceMode,
      'reason': reason,
      'packageCode': packageCode,
      'packageName': names[packageCode] ?? '',
    },
    'catalog': [
      for (final f in catalog)
        {
          'code': f.$1,
          'name': f.$2,
          'summary': '${f.$2} summary.',
          'group': f.$3,
          'core': f.$4,
          'addOn': f.$5,
          'inPackages': f.$4 ? ['basic', 'standard', 'premium'] : f.$6,
          'included': inForceMode == 'everything' || f.$4 || (inForceMode == 'package' && f.$6.contains(packageCode)),
        },
    ],
    'freeStart': {
      'endsAt': complimentary ? '2099-12-31T00:00:00+00:00' : '2027-01-09T10:00:00+00:00',
      'active': state == 'free_start' || complimentary,
      'daysLeft': daysLeft,
      'complimentary': complimentary,
      'note': '',
    },
    'paidUntil': state == 'paid' ? '2027-05-10T12:00:00+00:00' : null,
    'locksOn': locksOn,
    'features': [
      {'code': 'staff_phone_clock_in', 'label': 'Wi-Fi clock-in for staff', 'locked': locked},
      {'code': 'report_card_generation', 'label': 'Making report cards', 'locked': locked},
      {'code': 'cbt_exam_publish', 'label': 'Publishing CBT exams', 'locked': locked},
      {'code': 'student_id_cards', 'label': 'Printing ID cards', 'locked': locked},
      {'code': 'parent_store_ordering', 'label': 'Parents ordering from the school store', 'locked': locked},
    ],
    'alwaysIncluded': [
      'Student and staff records',
      'Class attendance registers',
      'Entering scores',
      'Viewing and exporting all your data',
      'Parents paying school fees',
    ],
    'paymentsAvailable': paymentsAvailable,
    'pending': pending,
    'bills': bills,
    'prices': const [],
    'terminalNote': 'Fingerprint gate terminals are not included: they are ordered and paid for separately.',
  };
}

/// A school's rewards (`GET schools/{id}/rewards/`), for tests.
Map<String, Object?> rewardsJson({int monthsLeft = 0, List<String> invited = const []}) => {
      'rewards': [
        if (monthsLeft > 0)
          {
            'id': 'r1',
            'label': '$monthsLeft free months',
            'from': 'Promo code WELCOME',
            'months': monthsLeft,
            'monthsLeft': monthsLeft,
            'status': 'active',
          },
      ],
      'monthsLeft': monthsLeft,
      'codesUsed': const [],
      'invites': {
        'active': true,
        'code': 'BRIGHT7',
        'link': 'https://skulgen.com/?ref=BRIGHT7',
        'shareText': 'Join SkulGen with my code BRIGHT7',
        'referrerReward': '1 free month',
        'welcomeReward': '1 free month',
        'invited': [
          for (final name in invited) {'school': name, 'status': 'joined', 'statusLabel': 'Joined'},
        ],
        'invitedBy': null,
      },
      'message': '',
    };
