import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_pdf.dart';
import 'package:schoolos_app/features/administrator/domain/student_id_card_pdf.dart';

Uint8List passportJpeg() =>
    Uint8List.fromList(img.encodeJpg(img.Image(width: 120, height: 160)..clear(img.ColorRgb8(200, 160, 120))));

/// An embedded picture, however the PDF writer spaces it.
final hasImage = RegExp(r'/Subtype\s*/Image');

final notAPicture = Uint8List.fromList(utf8.encode('this is not a picture'));

StudentIdCard card(int n, {Uint8List? passport}) => StudentIdCard(
      name: 'Student Number $n',
      className: 'JSS 1A',
      admissionNumber: 'ADM-$n',
      studentCode: 'SEC-$n',
      passport: passport,
    );

/// How many pages the document says it has.
int pageCount(Uint8List pdf) {
  final text = latin1.decode(pdf);
  final match = RegExp(r'/Type\s*/Pages\b[^>]*?/Count\s+(\d+)').firstMatch(text) ??
      RegExp(r'/Count\s+(\d+)[^>]*?/Type\s*/Pages\b').firstMatch(text);
  expect(match, isNotNull, reason: 'no page tree found');
  return int.parse(match!.group(1)!);
}

void main() {
  // The PDFs load their font (assets/fonts) through the app's asset bundle.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('student ID cards', () {
    test('are bank-card sized, ten to an A4 page', () async {
      expect(idCardWidth / 72 * 25.4, closeTo(85.6, 0.01));
      expect(idCardHeight / 72 * 25.4, closeTo(53.98, 0.01));

      final one = await buildStudentIdCardsPdf(schoolName: 'BrightGate Academy', cards: [card(1)]);
      expect(String.fromCharCodes(one.take(5)), '%PDF-');
      expect(pageCount(one), 1);

      final ten = await buildStudentIdCardsPdf(schoolName: 'BrightGate Academy', cards: [for (var i = 0; i < 10; i++) card(i)]);
      expect(pageCount(ten), 1);

      final eleven = await buildStudentIdCardsPdf(schoolName: 'BrightGate Academy', cards: [for (var i = 0; i < 11; i++) card(i)]);
      expect(pageCount(eleven), 2);
    });

    test('carry the passport photograph, and print without one rather than fail', () async {
      final withPhoto = await buildStudentIdCardsPdf(schoolName: 'BrightGate', cards: [card(1, passport: passportJpeg())]);
      final without = await buildStudentIdCardsPdf(schoolName: 'BrightGate', cards: [card(1)]);
      expect(withPhoto.length, greaterThan(without.length), reason: 'the photograph is embedded');
      expect(latin1.decode(withPhoto), contains(hasImage));
      expect(latin1.decode(without), isNot(contains(hasImage)));

      final unreadable = await buildStudentIdCardsPdf(schoolName: 'BrightGate', cards: [card(1, passport: notAPicture)]);
      expect(pageCount(unreadable), 1);
    });

    test('long names and a long school name still fit on the card', () async {
      final pdf = await buildStudentIdCardsPdf(
        schoolName: 'Government Girls Secondary School Unity Road Kaduna South Local Government Area',
        cards: const [
          StudentIdCard(
            name: 'Fatima-Zahra Oluwaseun Abubakar-Okonkwo Mohammed',
            className: 'Senior Secondary School 3 Science A',
            admissionNumber: '',
            studentCode: '',
          ),
        ],
      );
      expect(pageCount(pdf), 1);
    });

    test('an empty list still makes a valid (blank) document', () async {
      final pdf = await buildStudentIdCardsPdf(schoolName: 'BrightGate', cards: const []);
      expect(pageCount(pdf), 1);
    });
  });

  group('report card passport', () {
    ReportCard reportCard() => const ReportCard(
          id: 'RC-1',
          studentId: 'S1',
          studentName: 'Musa Ibrahim',
          admissionNumber: 'ADM-001',
          termId: 'T1',
          term: '2026/2027 · Term 1',
          className: 'Primary 4',
          section: 'Primary',
          state: ReportCardState.released,
          subjects: [],
          overallAverage: 78,
          overallGrade: 'B',
          attendancePercent: 92,
          principalComment: '',
          classTeacherComment: '',
        );

    test('is printed beside the student\'s details', () async {
      final withPhoto = await buildReportCardPdf(card: reportCard(), schoolName: 'BrightGate', passport: passportJpeg());
      final without = await buildReportCardPdf(card: reportCard(), schoolName: 'BrightGate');
      expect(latin1.decode(withPhoto), contains(hasImage));
      expect(latin1.decode(without), isNot(contains(hasImage)));
    });

    test('that cannot be read is left out, and the card still prints', () async {
      final pdf = await buildReportCardPdf(card: reportCard(), schoolName: 'BrightGate', passport: notAPicture);
      expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
      expect(latin1.decode(pdf), isNot(contains(hasImage)));
    });
  });
}
