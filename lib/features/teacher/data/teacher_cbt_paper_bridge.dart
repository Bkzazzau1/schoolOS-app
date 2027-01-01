import '../../papers/domain/paper_cbt.dart';
import '../domain/teacher_cbt_models.dart';
import 'teacher_cbt_repository.dart';

/// Joins question papers to CBT Practice for a teacher: a paper takes questions from their CBT tests, and sends its
/// objective questions to their CBT draft, which they then check and publish in CBT Practice as before.
class TeacherCbtPaperBridge implements PaperCbtBridge {
  TeacherCbtPaperBridge(this._cbt);

  final TeacherCbtRepository _cbt;

  static CbtQuestionText _text(TeacherCbtQuestion q) => CbtQuestionText(
        prompt: q.prompt,
        options: q.options,
        correctIndex: q.correctIndex ?? -1,
        explanation: q.explanation,
      );

  @override
  Future<List<CbtTestQuestions>> tests() async {
    final snapshot = await _cbt.load();
    return [
      for (final test in [snapshot.draft, ...snapshot.tests])
        if (test.questions.isNotEmpty)
          CbtTestQuestions(
            title: test.title.trim().isEmpty ? 'Untitled CBT test' : test.title.trim(),
            label: [test.className, test.subject, teacherCbtTestStateLabel(test.state)].where((s) => s.isNotEmpty).join(' · '),
            questions: [for (final q in test.questions) _text(q)],
          ),
    ];
  }

  @override
  Future<String> send({
    required String classSubjectId,
    required String termId,
    required String title,
    required List<CbtQuestionText> questions,
  }) async {
    if (questions.isEmpty) return 'There are no questions to send.';
    final snapshot = await _cbt.load();
    var draft = snapshot.draft;
    if (draft.classSubjectId != classSubjectId) {
      if (draft.questions.isNotEmpty) {
        return 'Your CBT draft is for ${draft.className} · ${draft.subject}. Publish it or empty it in CBT Practice '
            'first: there is one CBT draft at a time.';
      }
      final option = snapshot.options.where((o) => o.classSubjectId == classSubjectId && o.termId == termId).firstOrNull ??
          snapshot.options.where((o) => o.classSubjectId == classSubjectId).firstOrNull;
      if (option == null) return 'This class subject is not one of your CBT classes just now.';
      draft = draft.copyWith(
        classSubjectId: option.classSubjectId,
        termId: option.termId,
        term: option.term,
        className: option.className,
        subject: option.subject,
      );
    }
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final added = [
      for (var i = 0; i < questions.length; i++)
        TeacherCbtQuestion(
          id: 'Q-$stamp-$i',
          prompt: questions[i].prompt,
          options: questions[i].options,
          correctIndex: questions[i].correctIndex,
          explanation: questions[i].explanation,
        ),
    ];
    final named = draft.title.trim().isEmpty ? title.trim() : draft.title;
    final result = await _cbt.saveDraft(draft.copyWith(title: named, questions: [...draft.questions, ...added]));
    if (!result.success) return result.message;
    return '${added.length} question${added.length == 1 ? '' : 's'} added to your CBT draft "$named". Open CBT '
        'Practice to check it and publish it to the class.';
  }
}
