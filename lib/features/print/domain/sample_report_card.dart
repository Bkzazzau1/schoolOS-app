import '../../administrator/domain/report_card_models.dart';

/// The made-up pupil a design is previewed with: the same as the server's (apps/designs/sample.py), with a long name
/// in Hausa and Yoruba letters, twenty subjects with CA and exam, and long comments, so a design that would cut
/// anything off shows it before it is published. Never a real pupil.
const sampleSession = '2026/2027';

const _subjects = [
  ('English Language', 24, 52), ('Mathematics', 27, 61), ('Basic Science and Technology', 22, 48),
  ('Social Studies', 25, 50), ('Civic Education', 28, 57), ('Hausa Language', 29, 62),
  ('Yorùbá Language', 21, 44), ('Christian Religious Studies', 26, 55), ('Islamic Studies', 27, 58),
  ('Agricultural Science', 19, 41), ('Home Economics', 23, 49), ('Computer Studies', 30, 66),
  ('Physical and Health Education', 25, 53), ('Cultural and Creative Arts', 24, 51), ('French', 14, 33),
  ('Business Studies', 22, 47), ('Basic Technology', 20, 45), ('Security Education', 26, 54),
  ('History', 23, 50), ('Quantitative Reasoning and Verbal Reasoning', 28, 59),
];

String _grade(num percent) {
  for (final (lowest, grade) in const [(70, 'A'), (60, 'B'), (50, 'C'), (45, 'D'), (40, 'E')]) {
    if (percent >= lowest) return grade;
  }
  return 'F';
}

ReportCard sampleReportCard({String section = 'Secondary'}) {
  final subjects = [
    for (final (index, (name, ca, exam)) in _subjects.indexed)
      ReportCardSubjectLine(
        classSubjectId: 'sample-$index',
        subject: name,
        percent: (ca + exam).toDouble(),
        grade: _grade(ca + exam),
        assessmentsIncluded: 2,
        caScore: ca.toDouble(),
        caMaximum: 30,
        examScore: exam.toDouble(),
        examMaximum: 70,
      ),
  ];
  final average = subjects.fold<double>(0, (sum, line) => sum + line.percent!) / subjects.length;
  return ReportCard(
    id: 'SAMPLE',
    studentId: 'SAMPLE',
    studentName: 'Ƙasimu Ọlásùnkànmí Ɓello-Ɗanjuma Adébáyọ̀',
    admissionNumber: 'SKG/2026/0001',
    termId: 'SAMPLE',
    term: 'First Term',
    className: 'JSS 2 Gold',
    section: section,
    state: ReportCardState.released,
    subjects: subjects,
    overallAverage: double.parse(average.toStringAsFixed(2)),
    overallGrade: _grade(average),
    classPosition: 3,
    classSize: 42,
    attendancePercent: 96,
    classTeacherComment: 'Ƙasimu is a hardworking and respectful pupil who takes part in every lesson. He has improved in '
        'Mathematics and Computer Studies this term and helps his classmates with their work. He should read more '
        'at home, keep practising his French, and hand in his homework on time so his good results continue.',
    principalComment: 'A very good result. Keep it up, and aim for an even better performance in English Language and '
        'Agricultural Science next term.',
    releasedAt: '2026-12-18T10:00:00+01:00',
    events: const [],
    version: 1,
    session: sampleSession,
    gradingKey: const [('A', 70), ('B', 60), ('C', 50), ('D', 45), ('E', 40), ('F', 0)],
  );
}
