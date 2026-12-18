import 'package:flutter/foundation.dart';

import '../../../shared/models/school_membership.dart';
import '../data/transfer_verify_network_api.dart';
import '../domain/network_models.dart';

/// The state of one admission's TransferVerify check, shared by the card that
/// shows it and the registration form that must not complete without it.
///
/// A check belongs to the phone number it was run for: change the guardian's
/// phone and the earlier answer no longer counts.
class TransferVerifyAdmissionCheck extends ChangeNotifier {
  bool checking = false;
  String? error;
  List<TransferVerifyCandidateMatch>? results;
  bool inNetwork = true;
  String? checkedPhone;
  final requested = <String>{};

  /// True once this exact phone number has a real answer from the server.
  bool isCurrentFor(String phone) => results != null && error == null && checkedPhone == phone.trim();

  Future<void> run(TransferVerifyNetworkApi api, SchoolMembership membership, String rawPhone) async {
    final phone = rawPhone.trim();
    if (phone.isEmpty) {
      error = 'Enter the guardian phone number above first.';
      notifyListeners();
      return;
    }
    checking = true;
    error = null;
    notifyListeners();
    try {
      final answer = await api.checkAdmission(membership, phone);
      results = answer.candidates;
      inNetwork = answer.inNetwork;
      checkedPhone = phone;
    } catch (failure) {
      results = null;
      checkedPhone = null;
      error = '$failure';
    }
    checking = false;
    notifyListeners();
  }

  Future<void> ask(TransferVerifyNetworkApi api, SchoolMembership membership, TransferVerifyCandidateMatch candidate) async {
    try {
      await api.sendRequest(
        membership,
        transferAlertId: candidate.transferAlertId,
        note: 'Identity check during admission.',
      );
      requested.add(candidate.transferAlertId);
    } catch (failure) {
      error = '$failure';
    }
    notifyListeners();
  }
}
