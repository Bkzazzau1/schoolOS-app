import 'package:flutter/foundation.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../domain/billing_invoice.dart';
import '../domain/school_entitlement_summary.dart';
import '../domain/school_plan.dart';
import '../domain/school_rewards.dart';
import '../domain/subscription_summary.dart';

class BillingRepository extends ChangeNotifier {
  BillingRepository({required ApiClient api}) : _api = api;

  final ApiClient _api;

  /// Tells every listening [PremiumCapabilityNotice] (or anything else watching this shared
  /// repository) that an entitlement-affecting event just happened - a verified payment, for
  /// instance - so each refetches the latest authoritative state instead of relying on
  /// whatever it last read. Never fired on a fixed timer; only after a real, specific event.
  void notifyEntitlementsChanged() => notifyListeners();

  Future<OrganizationSubscriptionSummary> organizationSubscription(
    String organizationId,
  ) async {
    final data = await _api.get(
      'organizations/$organizationId/subscription/',
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return OrganizationSubscriptionSummary.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  /// This specific school's own subscription and premium-entitlement status - never the
  /// organization-wide [organizationSubscription], which must not be read as proof that any
  /// one particular school has paid. Always a live server read: the result is never cached,
  /// so it can never be mistaken for proof of a payment made since the last successful call.
  Future<SchoolEntitlementSummary> schoolEntitlements(String schoolId) async {
    final data = await _api.get('schools/$schoolId/billing/entitlements/');
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return SchoolEntitlementSummary.fromJson(Map<String, dynamic>.from(data));
  }

  Future<List<BillingPlan>> plans() async {
    final data = await _api.get('plans/');
    if (data is! Map || data['plans'] is! List) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return [
      for (final item in data['plans'] as List)
        if (item is Map)
          BillingPlan.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<List<BillingInvoice>> invoices(String organizationId) async {
    final data = await _api.get(
      'organizations/$organizationId/billing/invoices/',
    );
    if (data is! Map || data['invoices'] is! List) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return [
      for (final item in data['invoices'] as List)
        if (item is Map)
          BillingInvoice.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<BillingInvoice> issueInvoice(String organizationId) async {
    final data = await _api.post(
      'organizations/$organizationId/billing/invoices/',
      body: const {},
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return BillingInvoice.fromJson(Map<String, dynamic>.from(data));
  }

  Future<BillingCheckout> initializeCheckout({
    required String organizationId,
    required String invoiceId,
  }) async {
    final data = await _api.post(
      'organizations/$organizationId/billing/invoices/$invoiceId/checkout/',
      body: const {},
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    try {
      return BillingCheckout.fromJson(Map<String, dynamic>.from(data));
    } on FormatException {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
  }

  Future<BillingCheckout> verifyPayment({
    required String organizationId,
    required String reference,
  }) async {
    final data = await _api.post(
      'organizations/$organizationId/billing/payments/$reference/verify/',
      body: const {},
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    try {
      return BillingCheckout.fromJson(Map<String, dynamic>.from(data));
    } on FormatException {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
  }
  // -- the school's own plan (schools/<id>/plan/) -------------------------------------------

  /// This school's price for its number of students, its free start, what is paid and what
  /// locks. A live read every time, like [schoolEntitlements].
  Future<SchoolPlan> schoolPlan(String schoolId) async =>
      SchoolPlan.fromJson(_map(await _api.get('schools/$schoolId/plan/')));

  /// Makes the bill for [package] (its code) for one term, one year, or moving up now, and
  /// opens its Paystack checkout - or, when free months cover all of it, settles it at once
  /// ([PlanPaymentResult.paid]).
  Future<PlanPaymentResult> payForPlan(String schoolId, String cadence, {String? package}) async {
    final result = PlanPaymentResult.fromJson(
      _map(await _api.post('schools/$schoolId/plan/pay/', body: {
        'cadence': cadence,
        if (package != null && package.isNotEmpty) 'package': package,
      })),
    );
    if (result.paid) notifyEntitlementsChanged();
    return result;
  }

  /// After coming back from Paystack: asks the server (which asks Paystack) whether it was paid.
  Future<PlanPaymentResult> checkPlanPayment(String schoolId, String reference) async {
    final result = PlanPaymentResult.fromJson(
      _map(await _api.post('schools/$schoolId/plan/check/', body: {'reference': reference})),
    );
    if (result.paid) notifyEntitlementsChanged();
    return result;
  }

  // -- free months, discounts and invites (schools/<id>/rewards/) ----------------------------

  Future<SchoolRewards> rewards(String schoolId) async =>
      SchoolRewards.fromJson(_map(await _api.get('schools/$schoolId/rewards/')));

  /// Uses a promo code or another school's invite code. Throws [ApiException] with the reason
  /// when it cannot be used.
  Future<SchoolRewards> useCode(String schoolId, String code) async =>
      SchoolRewards.fromJson(_map(await _api.post('schools/$schoolId/rewards/', body: {'code': code})));

  static Map<String, dynamic> _map(Object? data) {
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return Map<String, dynamic>.from(data);
  }
}
