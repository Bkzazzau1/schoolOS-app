import 'package:flutter/widgets.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/fingerprint_models.dart';

/// The fingerprints themselves, on the school server: they never travel with the ordinary
/// synced records. Online only.
class FingerprintApi {
  FingerprintApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/fingerprints/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return Map<String, Object?>.from(data);
  }

  /// Every registered fingerprint at the school, for the phone or tablet [readerId] is attached to.
  Future<TemplateSet> templates(SchoolMembership m, String readerId) async => TemplateSet.fromJson(
        _map(await _api.get('${_base(m)}templates/', query: {..._who(m), 'reader': readerId})),
      );

  /// The pupils and staff whose fingers can be registered (the owner and administrator only).
  Future<EnrolCandidates> people(SchoolMembership m) async =>
      EnrolCandidates.fromJson(_map(await _api.get('${_base(m)}people/', query: _who(m))));

  Future<FingerprintPerson> enrol(
    SchoolMembership m, {
    required String readerId,
    required FingerprintPersonKind kind,
    required String personId,
    required int finger,
    required String template,
    required String consentFrom,
  }) async {
    final data = _map(await _api.post('${_base(m)}enrol/', query: _who(m), body: {
      'reader': readerId,
      'kind': kind.wire,
      'personId': personId,
      'finger': finger,
      'template': template,
      'consentFrom': consentFrom.trim(),
    }));
    return FingerprintPerson.maybeFromJson(data) ?? (throw const ApiException(500, 'The server sent an unexpected answer.'));
  }

  /// Removes one finger, or all of them. Returns what is left, or null when nothing is.
  Future<FingerprintPerson?> remove(
    SchoolMembership m, {
    required FingerprintPersonKind kind,
    required String personId,
    int? finger,
  }) async {
    final data = _map(await _api.post('${_base(m)}remove/', query: _who(m), body: {
      'kind': kind.wire,
      'personId': personId,
      if (finger != null) 'finger': finger,
    }));
    return FingerprintPerson.maybeFromJson(data['person']);
  }
}

/// Hands the API to screens that need it. Absent when the app has no school server.
class FingerprintScope extends InheritedWidget {
  const FingerprintScope({super.key, required this.api, required super.child});

  final FingerprintApi api;

  static FingerprintApi? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<FingerprintScope>()?.api;

  @override
  bool updateShouldNotify(FingerprintScope oldWidget) => api != oldWidget.api;
}
