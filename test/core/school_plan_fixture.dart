/// A school plan as the server sends it (`GET schools/{id}/plan/`), for tests. Every field can
/// be changed; the defaults are a school of 80 students, 12 days into its free start, with locks
/// and payment both switched on.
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
}) =>
    {
      'schoolId': schoolId,
      'schoolName': 'BrightGate',
      'state': state,
      'onAccount': true,
      'canPay': canPay,
      'students': students,
      'bracket': {'minStudents': 51, 'maxStudents': 100},
      'quote': false,
      'options': [
        {
          'cadence': 'term',
          'label': 'Per term',
          'months': 4,
          'fullMinor': 4000000,
          'savedMinor': 0,
          'priceMinor': 4000000,
          'rewardsMinor': rewardsMinor,
          'dueMinor': 4000000 - rewardsMinor,
          'coversFrom': '2027-01-01T00:00:00+00:00',
          'coversUntil': '2027-05-01T00:00:00+00:00',
        },
        {
          'cadence': 'year',
          'label': 'Per year',
          'months': 12,
          'fullMinor': 12000000,
          'savedMinor': 1200000,
          'priceMinor': 10800000,
          'rewardsMinor': rewardsMinor,
          'dueMinor': 10800000 - rewardsMinor,
          'coversFrom': '2027-01-01T00:00:00+00:00',
          'coversUntil': '2028-01-01T00:00:00+00:00',
        },
      ],
      'freeStart': {
        'endsAt': complimentary ? '2099-12-31T00:00:00+00:00' : '2027-01-09T10:00:00+00:00',
        'active': state == 'free_start' || complimentary,
        'daysLeft': daysLeft,
        'complimentary': complimentary,
        'note': '',
      },
      'paidUntil': state == 'paid' ? '2027-05-01T00:00:00+00:00' : null,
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
      'prices': [
        {'minStudents': 1, 'maxStudents': 50, 'termMinor': 2000000, 'yearMinor': 5400000},
        {'minStudents': 51, 'maxStudents': 100, 'termMinor': 4000000, 'yearMinor': 10800000},
        {'minStudents': 101, 'maxStudents': 200, 'termMinor': 6000000, 'yearMinor': 16200000},
      ],
      'terminalNote': 'Fingerprint gate terminals are not included: they are ordered and paid for separately.',
    };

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
