import 'billing_invoice.dart';

/// A school's own SkulGen plan (`GET schools/{id}/plan/`): its price for its number of
/// students, its 30-day free start, what is paid, what locks once the free start is over,
/// and its bills. The server works all of it out; nothing here is computed from guesses.
class SchoolPlan {
  const SchoolPlan({
    required this.schoolId,
    required this.schoolName,
    required this.state,
    required this.onAccount,
    required this.canPay,
    required this.students,
    required this.quote,
    required this.options,
    required this.locksOn,
    required this.features,
    required this.alwaysIncluded,
    required this.paymentsAvailable,
    required this.bills,
    required this.prices,
    required this.terminalNote,
    this.bracketMin,
    this.bracketMax,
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
  final int? bracketMin;
  final int? bracketMax;

  /// Larger than every standard price: SkulGen quotes instead.
  final bool quote;
  final List<PlanOption> options;
  final FreeStart? freeStart;
  final DateTime? paidUntil;

  /// Whether SkulGen has the locks switched on at all. While off, nothing is locked.
  final bool locksOn;
  final List<PlanFeature> features;
  final List<String> alwaysIncluded;

  /// Whether SkulGen can take payment online yet.
  final bool paymentsAvailable;
  final PlanPending? pending;
  final List<PlanBill> bills;
  final List<PlanPriceStep> prices;
  final String terminalNote;

  bool get isFreeStart => state == 'free_start';
  bool get isPaid => state == 'paid';
  bool get isUnpaid => state == 'unpaid';
  bool get isComplimentary => state == 'complimentary';
  bool get anyLocked => features.any((f) => f.locked);

  /// Worth telling the owner about on their home screen: SkulGen has locks switched on, and the
  /// free start ends within a week, or it is over and features are locked.
  bool get needsAttention =>
      locksOn && ((isFreeStart && (freeStart?.daysLeft ?? 99) <= 7) || (isUnpaid && anyLocked));

  PlanOption? option(String cadence) {
    for (final o in options) {
      if (o.cadence == cadence) return o;
    }
    return null;
  }

  factory SchoolPlan.fromJson(Map<String, dynamic> json) {
    final bracket = json['bracket'];
    final free = json['freeStart'];
    final pending = json['pending'];
    return SchoolPlan(
      schoolId: json['schoolId'] as String? ?? '',
      schoolName: json['schoolName'] as String? ?? '',
      state: json['state'] as String? ?? '',
      onAccount: json['onAccount'] as bool? ?? false,
      canPay: json['canPay'] as bool? ?? false,
      students: (json['students'] as num?)?.toInt() ?? 0,
      bracketMin: bracket is Map ? (bracket['minStudents'] as num?)?.toInt() : null,
      bracketMax: bracket is Map ? (bracket['maxStudents'] as num?)?.toInt() : null,
      quote: json['quote'] as bool? ?? false,
      options: _list(json['options'], PlanOption.fromJson),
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
      prices: _list(json['prices'], PlanPriceStep.fromJson),
      terminalNote: json['terminalNote'] as String? ?? '',
    );
  }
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

  /// term or year.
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
    this.periodStart,
    this.periodEnd,
    this.paidAt,
  });

  final String id;
  final String number;
  final String status;
  final String cadence;
  final int amountMinor;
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
        periodStart: _date(json['periodStart']),
        periodEnd: _date(json['periodEnd']),
        paidAt: _date(json['paidAt']),
      );
}

class PlanPriceStep {
  const PlanPriceStep({required this.minStudents, required this.termMinor, required this.yearMinor, this.maxStudents});

  final int minStudents;
  final int? maxStudents;
  final int termMinor;
  final int yearMinor;

  factory PlanPriceStep.fromJson(Map<String, dynamic> json) => PlanPriceStep(
        minStudents: (json['minStudents'] as num?)?.toInt() ?? 0,
        maxStudents: (json['maxStudents'] as num?)?.toInt(),
        termMinor: (json['termMinor'] as num?)?.toInt() ?? 0,
        yearMinor: (json['yearMinor'] as num?)?.toInt() ?? 0,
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
