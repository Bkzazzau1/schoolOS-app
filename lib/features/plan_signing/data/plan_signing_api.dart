import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/plan_signing_models.dart';

/// Signing and printing lesson plans on the school server (schoolOS_backend apps/lesson_delivery,
/// docs/contracts/lesson-plan-signing.md). Online only: writing and submitting plans stays in sync.
class PlanSigningApi {
  PlanSigningApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  /// The most a signature picture may weigh.
  static const signatureMaxBytes = 2 * 1024 * 1024;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/lesson-plans/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};
  String _id(String id) => Uri.encodeComponent(id);

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return Map<String, Object?>.from(data);
  }

  Future<MySignature> signature(SchoolMembership m) async =>
      MySignature.fromJson(
        _map(await _api.get('${_base(m)}signature/', query: _who(m))),
      );

  /// Keep a new signature: a PNG or JPEG. The server cleans it and sends back what it kept.
  Future<MySignature> saveSignature(
    SchoolMembership m,
    Uint8List picture,
  ) async => MySignature.fromJson(
    _map(
      await _api.post(
        '${_base(m)}signature/',
        query: _who(m),
        body: {'picture': base64Encode(picture)},
      ),
    ),
  );

  /// `waiting`, `signed` or `returned`.
  Future<SigningList> plans(SchoolMembership m, String view) async =>
      SigningList.fromJson(
        _map(
          await _api.get(
            '${_base(m)}signing/',
            query: {..._who(m), 'view': view},
          ),
        ),
      );

  Future<SigningPlanDetail> plan(SchoolMembership m, String planId) async =>
      SigningPlanDetail.fromJson(
        _map(await _api.get('${_base(m)}${_id(planId)}/', query: _who(m))),
      );

  /// Approve it with this person's signature. The same [requestId] again signs once.
  Future<SigningPlanDetail> sign(
    SchoolMembership m,
    String planId, {
    required int version,
    required String requestId,
  }) async => SigningPlanDetail.fromJson(
    _map(
      await _api.post(
        '${_base(m)}${_id(planId)}/sign/',
        query: _who(m),
        body: {'version': version, 'requestId': requestId},
      ),
    ),
  );

  /// Send it back to its teacher with what to change.
  Future<SigningPlanDetail> returnPlan(
    SchoolMembership m,
    String planId, {
    required int version,
    required String requestId,
    required String comment,
  }) async => SigningPlanDetail.fromJson(
    _map(
      await _api.post(
        '${_base(m)}${_id(planId)}/return/',
        query: _who(m),
        body: {'version': version, 'requestId': requestId, 'comment': comment},
      ),
    ),
  );

  /// One plan as a PDF.
  Future<Uint8List> planPdf(SchoolMembership m, String planId) async =>
      Uint8List.fromList(
        await _api.getBytes(
          '${_base(m)}${_id(planId)}/pdf/',
          query: _who(m),
          explainUnavailable: true,
        ),
      );

  /// This teacher's plans as a PDF: the week holding [week], or every week of [termId] (the current term when
  /// neither is given).
  Future<Uint8List> teacherPdf(
    SchoolMembership m, {
    DateTime? week,
    String? termId,
  }) async {
    final day = week == null
        ? null
        : '${week.year.toString().padLeft(4, '0')}-${week.month.toString().padLeft(2, '0')}-'
              '${week.day.toString().padLeft(2, '0')}';
    return Uint8List.fromList(
      await _api.getBytes(
        '${_base(m)}pdf/',
        query: {
          ..._who(m),
          if (day != null) 'week': day,
          if (day == null && termId != null && termId.isNotEmpty)
            'termId': termId,
        },
        explainUnavailable: true,
      ),
    );
  }
}

class PlanSigningScope extends InheritedWidget {
  const PlanSigningScope({super.key, required this.api, required super.child});

  final PlanSigningApi api;

  static PlanSigningApi? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PlanSigningScope>()?.api;

  @override
  bool updateShouldNotify(PlanSigningScope oldWidget) => api != oldWidget.api;
}
