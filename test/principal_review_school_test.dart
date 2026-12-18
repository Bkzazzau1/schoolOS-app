import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/parent/domain/parent_dashboard_models.dart';
import 'package:schoolos_app/features/parent/presentation/parent_dashboard_page.dart';
import 'package:schoolos_app/features/principal/domain/principal_students_models.dart';
import 'package:schoolos_app/features/principal/domain/principal_teachers_models.dart';
import 'package:schoolos_app/features/principal/presentation/principal_approvals_page.dart';

void main() {
  test('the greeting follows the time of day', () {
    expect(greetingFor(DateTime(2026, 12, 18, 8, 12)), 'Good morning');
    expect(greetingFor(DateTime(2026, 12, 18, 13)), 'Good afternoon');
    expect(greetingFor(DateTime(2026, 12, 18, 19)), 'Good evening');
  });

  test('a child nobody has scored yet is not shown a made-up 0%', () {
    const child = ParentChildSummary(
      id: 'S1', name: 'Tobi', className: 'Primary 3', section: 'Primary', attendancePercent: 100,
      academicPercent: 0, feeBalance: 0, initials: 'T', presentToday: true, hasScores: false,
    );
    expect(child.academicValue, 'No scores yet');
  });

  test('a student or teacher without evidence reads as not recorded, never 0%', () {
    const student = PrincipalStudentSummary(
      id: 'S1', name: 'A', className: 'JSS 1', average: 0, attendance: 0, trend: 0,
      behaviour: PrincipalStudentBehaviour.good, risk: PrincipalStudentRisk.stable, incidents: 0,
      interventions: 0, guardian: '', concern: '', hasAverage: false, hasAttendance: false,
    );
    expect(student.averageLabel, 'No scores yet');
    expect(student.attendanceLabel, 'Not marked yet');
    expect(PrincipalTeacher.percentLabel(false, 0), 'Not recorded');
    expect(PrincipalTeacher.percentLabel(true, 100), '100%');
  });

  test('a server timestamp is shown the way a person reads it', () {
    expect(approvalWhen(DateTime(2026, 12, 18, 8, 57).toIso8601String()), '18 Dec 2026, 08:57');
    expect(approvalWhen('Today'), 'Today');
  });
}
