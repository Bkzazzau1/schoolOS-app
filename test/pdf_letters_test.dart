import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_pdf.dart';
import 'package:schoolos_app/features/administrator/domain/student_id_card_pdf.dart';
import 'package:schoolos_app/features/familyfees/domain/family_fees_models.dart';
import 'package:schoolos_app/features/parent/domain/verified_payment_receipt_pdf.dart';

import 'family_fees_fixtures.dart';

/// Nigerian names with the letters the PDF library's built-in font does not have: Hausa ɓ ɗ ƙ and
/// Yoruba ẹ ọ ṣ with their tone marks.
const hausa = 'Ƙasimu Ɓello Ɗanjuma';
const yoruba = 'Adéṣọlá Ọbáfẹ́mi';

/// What the PDF library complains about while building: it prints "Unable to find a font to draw
/// ..." for every letter its font lacks, and then leaves the letter out of the page.
Future<List<String>> fontComplaints(Future<void> Function() build) async {
  final said = <String>[];
  await runZoned(build, zoneSpecification: ZoneSpecification(print: (self, parent, zone, line) => said.add(line)));
  return said.where((line) => line.toLowerCase().contains('font')).toList();
}

void main() {
  // The PDFs load their font (assets/fonts) through the app's asset bundle.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the check works: the built-in font cannot draw these names', () async {
    final complaints = await fontComplaints(() async {
      final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Text('$hausa $yoruba ₦')));
      await doc.save();
    });
    expect(complaints, isNotEmpty);
  });

  test('a report card prints Hausa and Yoruba names, subjects and comments in full', () async {
    final complaints = await fontComplaints(() async {
      await buildReportCardPdf(
        schoolName: 'Makarantar Ɗan Fodio',
        card: const ReportCard(
          id: 'RC-1',
          studentId: 'S1',
          studentName: hausa,
          admissionNumber: 'ADM-001',
          termId: 'T1',
          term: '2026/2027 · Term 1',
          className: 'JSS 1',
          section: 'Secondary',
          state: ReportCardState.released,
          subjects: [
            ReportCardSubjectLine(
              classSubjectId: 'cs-1',
              subject: 'Èdè Yorùbá',
              percent: 77,
              grade: 'B',
              assessmentsIncluded: 2,
              caScore: 32,
              caMaximum: 40,
              examScore: 45,
              examMaximum: 60,
            ),
          ],
          overallAverage: 77,
          overallGrade: 'B',
          classPosition: 3,
          classSize: 30,
          attendancePercent: 95,
          principalComment: 'Ọmọ dáradára ni $yoruba.',
          classTeacherComment: 'Ƙwarai da gaske.',
          releasedAt: '2026-12-15T10:00:00Z',
        ),
      );
    });
    expect(complaints, isEmpty);
  });

  test('an ID card prints Hausa and Yoruba names in full', () async {
    final complaints = await fontComplaints(() async {
      await buildStudentIdCardsPdf(schoolName: 'Makarantar Ɗan Fodio', cards: const [
        StudentIdCard(name: hausa, className: 'JSS 1A', admissionNumber: 'ADM-1', studentCode: 'SEC-1'),
        StudentIdCard(name: yoruba, className: 'JSS 1A', admissionNumber: 'ADM-2', studentCode: 'SEC-2'),
      ]);
    });
    expect(complaints, isEmpty);
  });

  test('a payment receipt prints the names and the naira sign in full', () async {
    final complaints = await fontComplaints(() async {
      await buildVerifiedPaymentReceiptPdf(
        payment: FamilyVerifiedPayment.fromJson(verifiedPaymentJson(allocations: [
          verifiedAllocationJson(studentId: 's1', studentName: hausa, item: 'Tuition', amountMinor: 12000000),
        ], amountMinor: 12000000, allocatedMinor: 12000000)),
        schoolName: 'Makarantar Ɗan Fodio',
        familyName: 'Iyálé $yoruba',
      );
    });
    expect(complaints, isEmpty);
  });
}
