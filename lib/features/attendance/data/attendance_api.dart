import 'package:flutter/widgets.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../../teacher/domain/class_register_models.dart';
import '../domain/attendance_overview_models.dart';

/// The school's attendance for its heads, read-only (schoolOS_backend apps/class_register,
/// docs/contracts/attendance-register.md). Class teachers call registers through sync; this only reads
/// them, and lets the head of each stage decide how many a day it calls.
class AttendanceApi {
  AttendanceApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/attendance/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return Map<String, Object?>.from(data);
  }

  /// Every class this person sees on [day], with each register of the day.
  Future<AttendanceSummary> summary(SchoolMembership m, DateTime day) async =>
      AttendanceSummary.fromJson(_map(await _api.get('${_base(m)}summary/', query: {..._who(m), 'date': isoDay(day)})));

  /// One class's register, pupil by pupil.
  Future<RegisterDetail> register(
    SchoolMembership m, {
    required String classId,
    required DateTime day,
    required RegisterTime session,
  }) async => RegisterDetail.fromJson(
    _map(
      await _api.get(
        '${_base(m)}register/',
        query: {..._who(m), 'classId': classId, 'date': isoDay(day), 'session': session.wire},
      ),
    ),
  );

  Future<List<StageTimes>> times(SchoolMembership m) async =>
      StageTimes.listFrom(_map(await _api.get('${_base(m)}times/', query: _who(m)))['stages']);

  /// For the head of [stage]: call [times] registers a day (1, 2 or 3). Answers every stage again.
  Future<List<StageTimes>> setTimes(SchoolMembership m, {required String stage, required int times}) async =>
      StageTimes.listFrom(
        _map(await _api.post('${_base(m)}times/', query: _who(m), body: {'stage': stage, 'times': times}))['stages'],
      );
}

/// What to tell a head when the attendance could not be read or changed.
String attendanceError(Object error) {
  if (error is ApiException) {
    if (error.statusCode == 403) return 'The school\'s attendance is not shown to you.';
    if (error.message.trim().isNotEmpty && error.statusCode < 500) return error.message;
  }
  return 'Could not reach the school. Check the connection and try again.';
}

class AttendanceScope extends InheritedWidget {
  const AttendanceScope({super.key, required this.api, required super.child});

  final AttendanceApi api;

  static AttendanceApi? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<AttendanceScope>()?.api;

  @override
  bool updateShouldNotify(AttendanceScope oldWidget) => api != oldWidget.api;
}
