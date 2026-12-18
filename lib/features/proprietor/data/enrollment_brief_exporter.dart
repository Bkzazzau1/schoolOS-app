

import '../../../core/files/save_file.dart';
import 'owner_enrollment.dart';

/// Saves the enrollment brief (built from the real applicants and students) on the device.
class EnrollmentBriefExporter {
  const EnrollmentBriefExporter();

  Future<String> export({required String schoolName, required OwnerEnrollment enrollment}) async {
    final safeSchool = schoolName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '').toLowerCase();
    final now = DateTime.now();
    final date = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    return saveTextToDevice(
      '${safeSchool}_enrollment_brief_$date.txt',
      renderEnrollmentBrief(schoolName: schoolName, date: now, enrollment: enrollment),
    );
  }
}
