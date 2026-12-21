import 'package:flutter/widgets.dart';

import '../../../core/network/api_client.dart';
import '../../../shared/models/school_membership.dart';
import '../../bankconnect/domain/json_read.dart';
import '../domain/family_fees_models.dart';
import '../domain/store_order_models.dart';

/// Talks to the school's server about families and where each one pays.
///
/// Online-only on purpose: an account number is the school's own record, so nothing here is kept on the phone or made
/// up when there is no server. School fees are the school's money - they go straight to the school through its own
/// collection provider, and SkulGen neither receives nor holds them. (A family's account is made by a collection batch:
/// see the Smart Money Collection API.)
class FamilyFeesApi {
  FamilyFeesApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/receivables/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};

  // -- a parent ------------------------------------------------------------------------------------------------

  /// The families this parent's children belong to, each with the accounts it pays into and its real,
  /// verified financial position.
  Future<List<MyFamily>> myFamilies(SchoolMembership m) async {
    final data = readMap(await _api.get('${_base(m)}me/families/', query: _who(m)));
    return [for (final f in readMaps(data['families'])) MyFamily.fromJson(f)];
  }

  /// This family's real Smart Money Collection history: every payment that is, or ever was, part of its
  /// ledger, with what it went towards. Never another family's.
  Future<List<FamilyVerifiedPayment>> payments(SchoolMembership m, String familyId) async {
    final data = readMap(await _api.get('${_base(m)}me/families/$familyId/payments/', query: _who(m)));
    return [for (final p in readMaps(data['payments'])) FamilyVerifiedPayment.fromJson(p)];
  }

  // -- the school's finance side --------------------------------------------------------------------------------

  Future<FamilyPage> families(
    SchoolMembership m, {
    String query = '',
    String? accounts,
    int limit = 30,
    int offset = 0,
  }) async =>
      FamilyPage.fromJson(
        readMap(
          await _api.get(
            '${_base(m)}families/',
            query: {
              ..._who(m),
              'withAccounts': '1',
              if (query.trim().isNotEmpty) 'q': query.trim(),
              if (accounts != null) 'accounts': accounts,
              'limit': '$limit',
              'offset': '$offset',
            },
          ),
        ),
      );

  /// suspend and close need a [reason]; reinstate does not.
  Future<FamilyPayAccount> accountAction(SchoolMembership m, String accountId, String action, {String? reason}) async {
    final data = readMap(
      await _api.post('${_base(m)}collection-accounts/$accountId/$action/', query: _who(m), body: {if (reason != null) 'reason': reason}),
    );
    return FamilyPayAccount.fromJson(readMap(data['account']));
  }

  Future<MergePreview> mergePreview(SchoolMembership m, String familyId, String intoId) async => MergePreview.fromJson(
        readMap(readMap(await _api.get('${_base(m)}families/$familyId/merge-preview/', query: {..._who(m), 'into': intoId}))['preview']),
      );

  /// Fold a family into another. Not reversible; needs billing authority, which the server checks.
  Future<void> merge(SchoolMembership m, String familyId, String intoId, String reason) async {
    await _api.post('${_base(m)}families/$familyId/merge/', query: _who(m), body: {'intoFamilyId': intoId, 'reason': reason.trim()});
  }

  // -- the school store: what families owe it on account (never school fees) -----------------------------------

  String _store(SchoolMembership m) => 'schools/${m.schoolId}/store/';

  /// Families that bought from the store on account: what each owes, its store credit and its store account.
  Future<StoreFamiliesPage> storeFamilies(SchoolMembership m, {bool owingOnly = false}) async => StoreFamiliesPage.fromJson(
        readMap(await _api.get('${_store(m)}families/', query: {..._who(m), if (owingOnly) 'owing': '1'})),
      );

  /// A payment taken at the counter for something bought on account. [amountNaira] is whole naira.
  Future<void> storeCounterPayment(SchoolMembership m, String chargeId, {required int amountNaira, required String method, String reference = ''}) async {
    await _api.post(
      '${_store(m)}charges/$chargeId/payments/',
      query: _who(m),
      body: {'amount': amountNaira, 'method': method, 'reference': reference.trim()},
    );
  }

  /// Give a family back store credit it will not use.
  Future<void> storeRefund(
    SchoolMembership m,
    String familyId, {
    required int amountNaira,
    required String method,
    required String reason,
    String reference = '',
  }) async {
    await _api.post(
      '${_store(m)}families/$familyId/refunds/',
      query: _who(m),
      body: {'amount': amountNaira, 'method': method, 'reference': reference.trim(), 'reason': reason.trim()},
    );
  }

  /// Ask the school's provider again for a family's store account number.
  Future<void> storeAccountRetry(SchoolMembership m, String familyId) async {
    await _api.post('${_store(m)}families/$familyId/account/', query: _who(m), body: const {});
  }

  // -- parents ordering from the school store (pay first, then collect) -------------------------------------------

  /// A parent's store: whether they can order, what is free to order, their children, their family's orders and the
  /// store account(s) to pay into.
  Future<ParentShop> shop(SchoolMembership m) async => ParentShop.fromJson(readMap(await _api.get('${_store(m)}shop/', query: _who(m))));

  /// Place an order for one of the parent's own children. The family's store account is charged now and the items are
  /// held. [requestId] is the same for every try of the same order, so a retry never makes a second order. Answers
  /// with the parent's refreshed store.
  Future<ParentShop> placeStoreOrder(
    SchoolMembership m, {
    required String studentId,
    required Map<String, int> quantities,
    required String requestId,
    String note = '',
  }) async =>
      ParentShop.fromJson(
        readMap(
          await _api.post(
            '${_store(m)}shop/orders/',
            query: _who(m),
            body: {
              'studentId': studentId,
              'items': [for (final e in quantities.entries) if (e.value > 0) {'itemId': e.key, 'quantity': e.value}],
              'note': note.trim(),
              'requestId': requestId,
            },
          ),
        ),
      );

  /// Cancel the family's order while nothing has been paid towards it.
  Future<ParentShop> cancelMyStoreOrder(SchoolMembership m, String orderId) async =>
      ParentShop.fromJson(readMap(await _api.post('${_store(m)}shop/orders/$orderId/cancel/', query: _who(m), body: const {})));

  /// The Finance Office's list of parents' orders. [state]: open, ready, awaiting_payment, collected, cancelled or all.
  Future<StaffStoreOrders> storeOrders(SchoolMembership m, {String state = 'open'}) async =>
      StaffStoreOrders.fromJson(readMap(await _api.get('${_store(m)}orders/', query: {..._who(m), 'state': state})));

  /// The family collects a paid order. The server refuses until it is fully paid.
  Future<void> handOverStoreOrder(SchoolMembership m, String orderId) async {
    await _api.post('${_store(m)}orders/$orderId/hand-over/', query: _who(m), body: const {});
  }

  /// Cancel an order not yet collected. Its items go back on the shelf; anything paid becomes store credit.
  Future<void> cancelStoreOrder(SchoolMembership m, String orderId, String reason) async {
    await _api.post('${_store(m)}orders/$orderId/cancel/', query: _who(m), body: {'reason': reason.trim()});
  }

  /// Turn ordering in the app on or off for parents.
  Future<bool> setParentsCanOrder(SchoolMembership m, bool value) async {
    final data = readMap(await _api.put('${_store(m)}settings/', query: _who(m), body: {'parentsCanOrder': value}));
    return data['parentsCanOrder'] == true;
  }
}

/// Hands the API to screens that need it. Absent when the app has no school server: those screens then say so.
class FamilyFeesScope extends InheritedWidget {
  const FamilyFeesScope({super.key, required this.api, required super.child});

  final FamilyFeesApi api;

  static FamilyFeesApi? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<FamilyFeesScope>()?.api;

  @override
  bool updateShouldNotify(FamilyFeesScope oldWidget) => api != oldWidget.api;
}
