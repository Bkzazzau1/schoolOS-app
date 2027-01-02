import 'billing_invoice.dart';

/// A school's own SkulGen plan (`GET schools/{id}/plan/`): the packages it can have and what
/// each costs for its number of students, every SkulGen feature with the ones the school has,
/// its 30-day free start, what is paid, and its bills. The server works all of it out; nothing
/// here is computed from guesses.
class SchoolPlan {
  const SchoolPlan({
    required this.schoolId,
    required this.schoolName,
    required this.state,
    required this.onAccount,
    required this.canPay,
    required this.students,
    required this.quote,
    required this.packages,
    required this.enterprise,
    required this.inForce,
    required this.catalog,
    required this.locksOn,
    required this.features,
    required this.alwaysIncluded,
    required this.paymentsAvailable,
    required this.bills,
    required this.terminalNote,
    this.freeStart,
    this.paidUntil,
    this.pending,
  });

  final String schoolId;
  final String schoolName;

  /// free_start, paid, unpaid, complimentary (never charged) or not_on_account.
  final String state;
  final bool onAccount;
  final bool canPay;
  final int students;

  /// No package is offered: SkulGen quotes instead.
  final bool quote;

  /// The packages on offer, smallest first, each priced for this school.
  final List<PlanPackage> packages;

  /// The school has its own agreement with SkulGen instead of a package.
  final bool enterprise;

  /// What the school may use right now, and why.
  final PlanInForce inForce;

  /// Every SkulGen feature, in the order it is shown, with the school's own marked [CatalogFeature.included].
  final List<CatalogFeature> catalog;
  final FreeStart? freeStart;
  final DateTime? paidUntil;

  /// Whether SkulGen has the locks switched on at all. While off, nothing is locked or hidden.
  final bool locksOn;

  /// The older list of the five locks, kept for the notice when a server has no [catalog].
  final List<PlanFeature> features;
  final List<String> alwaysIncluded;

  /// Whether SkulGen can take payment online yet.
  final bool paymentsAvailable;
  final PlanPending? pending;
  final List<PlanBill> bills;
  final String terminalNote;

  bool get isFreeStart => state == 'free_start';
  bool get isPaid => state == 'paid';
  bool get isUnpaid => state == 'unpaid';
  bool get isComplimentary => state == 'complimentary';
  bool get anyLocked => features.any((f) => f.locked);

  /// After the free start with nothing paid, only the features every school keeps are open.
  bool get basicsOnly => locksOn && inForce.mode == 'basics';

  /// Worth telling the owner about on their home screen: SkulGen has locks switched on, and the
  /// free start ends within a week, or it is over and features are locked.
  bool get needsAttention =>
      locksOn && ((isFreeStart && (freeStart?.daysLeft ?? 99) <= 7) || (isUnpaid && (anyLocked || basicsOnly)));

  PlanPackage? package(String code) {
    for (final p in packages) {
      if (p.code == code) return p;
    }
    return null;
  }

  /// The package the school has now, if it has one.
  PlanPackage? get currentPackage => inForce.packageCode.isEmpty ? null : package(inForce.packageCode);

  /// A package's name from its code, for "In Standard and Premium".
  String packageName(String code) => package(code)?.name ?? code;

  /// The feature list in its groups, in the order the server sends them.
  List<({String group, List<CatalogFeature> features})> get catalogGroups {
    final order = <String>[];
    final byGroup = <String, List<CatalogFeature>>{};
    for (final feature in catalog) {
      byGroup.putIfAbsent(feature.group, () {
        order.add(feature.group);
        return [];
      }).add(feature);
    }
    return [for (final group in order) (group: group, features: byGroup[group]!)];
  }

  factory SchoolPlan.fromJson(Map<String, dynamic> json) {
    final free = json['freeStart'];
    final pending = json['pending'];
    final force = json['inForce'];
    return SchoolPlan(
      schoolId: json['schoolId'] as String? ?? '',
      schoolName: json['schoolName'] as String? ?? '',
      state: json['state'] as String? ?? '',
      onAccount: json['onAccount'] as bool? ?? false,
      canPay: json['canPay'] as bool? ?? false,
      students: (json['students'] as num?)?.toInt() ?? 0,
      quote: json['quote'] as bool? ?? false,
      packages: _list(json['packages'], PlanPackage.fromJson)..sort((a, b) => a.position.compareTo(b.position)),
      enterprise: json['enterprise'] as bool? ?? false,
      inForce: force is Map ? PlanInForce.fromJson(Map<String, dynamic>.from(force)) : const PlanInForce(mode: 'everything'),
      catalog: _list(json['catalog'], CatalogFeature.fromJson),
      freeStart: free is Map ? FreeStart.fromJson(Map<String, dynamic>.from(free)) : null,
      paidUntil: _date(json['paidUntil']),
      locksOn: json['locksOn'] as bool? ?? false,
      features: _list(json['features'], PlanFeature.fromJson),
      alwaysIncluded: [
        for (final item in (json['alwaysIncluded'] as List? ?? const [])) '$item',
      ],
      paymentsAvailable: json['paymentsAvailable'] as bool? ?? false,
      pending: pending is Map ? PlanPending.fromJson(Map<String, dynamic>.from(pending)) : null,
      bills: _list(json['bills'], PlanBill.fromJson),
      terminalNote: json['terminalNote'] as String? ?? '',
    );
  }
}

/// One package, priced for this school: so much per student each term, charged for at least
/// [minStudents]. A price that is not [approved] yet is a placeholder nobody can pay.
class PlanPackage {
  const PlanPackage({
    required this.code,
    required this.name,
    required this.summary,
    required this.position,
    required this.features,
    required this.approved,
    required this.chargedStudents,
    required this.current,
    required this.options,
    this.perStudentMinor,
    this.minStudents,
  });

  final String code;
  final String name;
  final String summary;
  final int position;

  /// The codes of the features it adds to the ones every school keeps.
  final List<String> features;
  final int? perStudentMinor;
  final int? minStudents;
  final bool approved;

  /// The students it is charged for: the school's own number, or the minimum if that is more.
  final int chargedStudents;

  /// The package the school has now.
  final bool current;

  /// The ways to pay for it now: moving up at once (when it is bigger than the paid one), a term, a year.
  final List<PlanOption> options;

  /// Its price is final, so it can be shown and paid.
  bool get priced => approved && perStudentMinor != null;

  PlanOption? option(String cadence) {
    for (final o in options) {
      if (o.cadence == cadence) return o;
    }
    return null;
  }

  factory PlanPackage.fromJson(Map<String, dynamic> json) => PlanPackage(
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        position: (json['position'] as num?)?.toInt() ?? 0,
        features: [for (final code in (json['features'] as List? ?? const [])) '$code'],
        perStudentMinor: (json['perStudentMinor'] as num?)?.toInt(),
        minStudents: (json['minStudents'] as num?)?.toInt(),
        approved: json['approved'] as bool? ?? false,
        chargedStudents: (json['chargedStudents'] as num?)?.toInt() ?? 0,
        current: json['current'] as bool? ?? false,
        options: _list(json['options'], PlanOption.fromJson),
      );
}

/// What the school may use now. [mode] is everything, package (the features of [packageCode]
/// plus the ones every school keeps) or basics (only the ones every school keeps).
class PlanInForce {
  const PlanInForce({required this.mode, this.reason = '', this.packageCode = '', this.packageName = ''});

  final String mode;

  /// For example free_start, paid, enterprise, unpaid.
  final String reason;
  final String packageCode;
  final String packageName;

  factory PlanInForce.fromJson(Map<String, dynamic> json) => PlanInForce(
        mode: json['mode'] as String? ?? 'everything',
        reason: json['reason'] as String? ?? '',
        packageCode: json['packageCode'] as String? ?? '',
        packageName: json['packageName'] as String? ?? '',
      );
}

/// One SkulGen feature. [core] ones every school keeps, paid or not; [addOn] ones are ordered
/// from SkulGen separately; the rest come with a package.
class CatalogFeature {
  const CatalogFeature({
    required this.code,
    required this.name,
    required this.summary,
    required this.group,
    required this.core,
    required this.addOn,
    required this.inPackages,
    required this.included,
  });

  final String code;
  final String name;
  final String summary;
  final String group;
  final bool core;
  final bool addOn;

  /// The codes of the packages that include it.
  final List<String> inPackages;

  /// The school has it now.
  final bool included;

  factory CatalogFeature.fromJson(Map<String, dynamic> json) => CatalogFeature(
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        group: json['group'] as String? ?? '',
        core: json['core'] as bool? ?? false,
        addOn: json['addOn'] as bool? ?? false,
        inPackages: [for (final code in (json['inPackages'] as List? ?? const [])) '$code'],
        included: json['included'] as bool? ?? false,
      );
}

class PlanOption {
  const PlanOption({
    required this.cadence,
    required this.label,
    required this.months,
    required this.fullMinor,
    required this.savedMinor,
    required this.priceMinor,
    required this.rewardsMinor,
    required this.dueMinor,
    this.coversFrom,
    this.coversUntil,
  });

  /// term, year, or upgrade (moving up to a bigger package now, for the time already paid).
  final String cadence;
  final String label;
  final int months;

  /// Before the yearly 10% off.
  final int fullMinor;
  final int savedMinor;
  final int priceMinor;

  /// What the school's free months and discounts take off.
  final int rewardsMinor;
  final int dueMinor;
  final DateTime? coversFrom;
  final DateTime? coversUntil;

  factory PlanOption.fromJson(Map<String, dynamic> json) => PlanOption(
        cadence: json['cadence'] as String? ?? '',
        label: json['label'] as String? ?? '',
        months: (json['months'] as num?)?.toInt() ?? 0,
        fullMinor: (json['fullMinor'] as num?)?.toInt() ?? 0,
        savedMinor: (json['savedMinor'] as num?)?.toInt() ?? 0,
        priceMinor: (json['priceMinor'] as num?)?.toInt() ?? 0,
        rewardsMinor: (json['rewardsMinor'] as num?)?.toInt() ?? 0,
        dueMinor: (json['dueMinor'] as num?)?.toInt() ?? 0,
        coversFrom: _date(json['coversFrom']),
        coversUntil: _date(json['coversUntil']),
      );
}

class FreeStart {
  const FreeStart({
    required this.endsAt,
    required this.active,
    required this.daysLeft,
    required this.complimentary,
  });

  final DateTime endsAt;
  final bool active;
  final int daysLeft;
  final bool complimentary;

  factory FreeStart.fromJson(Map<String, dynamic> json) => FreeStart(
        endsAt: _date(json['endsAt']) ?? DateTime.fromMillisecondsSinceEpoch(0),
        active: json['active'] as bool? ?? false,
        daysLeft: (json['daysLeft'] as num?)?.toInt() ?? 0,
        complimentary: json['complimentary'] as bool? ?? false,
      );
}

class PlanFeature {
  const PlanFeature({required this.code, required this.label, required this.locked});

  final String code;
  final String label;
  final bool locked;

  factory PlanFeature.fromJson(Map<String, dynamic> json) => PlanFeature(
        code: json['code'] as String? ?? '',
        label: json['label'] as String? ?? '',
        locked: json['locked'] as bool? ?? false,
      );
}

class PlanBill {
  const PlanBill({
    required this.id,
    required this.number,
    required this.status,
    required this.cadence,
    required this.amountMinor,
    this.packageCode = '',
    this.packageName = '',
    this.periodStart,
    this.periodEnd,
    this.paidAt,
  });

  final String id;
  final String number;
  final String status;
  final String cadence;
  final int amountMinor;
  final String packageCode;
  final String packageName;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final DateTime? paidAt;

  bool get paid => status == 'paid';

  factory PlanBill.fromJson(Map<String, dynamic> json) => PlanBill(
        id: json['id'] as String? ?? '',
        number: json['number'] as String? ?? '',
        status: json['status'] as String? ?? '',
        cadence: json['cadence'] as String? ?? '',
        amountMinor: (json['amountMinor'] as num?)?.toInt() ?? 0,
        packageCode: json['packageCode'] as String? ?? '',
        packageName: json['packageName'] as String? ?? '',
        periodStart: _date(json['periodStart']),
        periodEnd: _date(json['periodEnd']),
        paidAt: _date(json['paidAt']),
      );
}

/// A bill made from the plan page and not paid yet, with its checkout if one is still open.
class PlanPending {
  const PlanPending({required this.bill, this.reference, this.checkoutUrl});

  final PlanBill bill;
  final String? reference;
  final String? checkoutUrl;

  factory PlanPending.fromJson(Map<String, dynamic> json) => PlanPending(
        bill: PlanBill.fromJson(Map<String, dynamic>.from(json['invoice'] as Map? ?? const {})),
        reference: json['reference'] as String?,
        checkoutUrl: json['checkoutUrl'] as String?,
      );
}

/// The answer to paying (POST plan/pay/) or checking a payment (POST plan/check/).
class PlanPaymentResult {
  const PlanPaymentResult({required this.paid, required this.bill, this.payment});

  final bool paid;
  final PlanBill bill;
  final BillingPaymentAttempt? payment;

  factory PlanPaymentResult.fromJson(Map<String, dynamic> json) {
    final payment = json['payment'];
    return PlanPaymentResult(
      paid: json['paid'] as bool? ?? false,
      bill: PlanBill.fromJson(Map<String, dynamic>.from(json['invoice'] as Map? ?? const {})),
      payment: payment is Map ? BillingPaymentAttempt.fromJson(Map<String, dynamic>.from(payment)) : null,
    );
  }
}

List<T> _list<T>(Object? raw, T Function(Map<String, dynamic>) parse) => [
      for (final item in (raw as List? ?? const []))
        if (item is Map) parse(Map<String, dynamic>.from(item)),
    ];

DateTime? _date(Object? raw) => raw is String ? DateTime.tryParse(raw)?.toLocal() : null;
