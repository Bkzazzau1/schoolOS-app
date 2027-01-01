import 'paper_document.dart';

/// One CBT question in the shape a question paper and the CBT Practice screen share: words, options, the right one,
/// and its explanation. Maths and bold stay as written: both screens draw them.
class CbtQuestionText {
  const CbtQuestionText({required this.prompt, required this.options, required this.correctIndex, this.explanation = ''});

  final String prompt;
  final List<String> options;
  final int correctIndex;
  final String explanation;
}

/// A CBT test the teacher can see, with its questions ready to copy into a paper.
class CbtTestQuestions {
  const CbtTestQuestions({required this.title, required this.label, required this.questions});

  final String title;

  /// Its class, subject and state, to tell tests apart.
  final String label;
  final List<CbtQuestionText> questions;
}

/// What a question paper needs of CBT Practice: copying a test's questions in, and sending objective questions out
/// to the teacher's CBT draft. The teacher's workspace supplies it; elsewhere there is none.
abstract class PaperCbtBridge {
  Future<List<CbtTestQuestions>> tests();

  /// Adds [questions] to this teacher's CBT draft for the class subject and term. Returns what to tell them.
  Future<String> send({
    required String classSubjectId,
    required String termId,
    required String title,
    required List<CbtQuestionText> questions,
  });
}

/// A CBT question as a multiple-choice question of the paper (1 mark, as CBT marks it).
PaperQuestion paperQuestionFromCbt(CbtQuestionText q) => PaperQuestion(
      type: QuestionType.choice,
      text: q.prompt,
      options: [...q.options.take(5)],
      choiceAnswer: q.correctIndex < 5 ? q.correctIndex : null,
      guide: q.explanation,
      marks: 1,
    );

/// Why this question cannot go to CBT, or null when it can. CBT takes words and options only: no tables or pictures.
String? cbtRefusal(PaperQuestion q) {
  if (q.type != QuestionType.choice && q.type != QuestionType.trueFalse) return 'only multiple choice and true or false go to CBT';
  if (q.table != null || q.picture != null) return 'CBT cannot show tables or pictures';
  if (q.text.trim().isEmpty) return 'it has no question written';
  if (q.type == QuestionType.trueFalse) return q.trueFalseAnswer == null ? 'its answer is not chosen' : null;
  if (q.options.length < 2 || q.options.any((o) => o.trim().isEmpty)) return 'an option is empty';
  final answer = q.choiceAnswer;
  if (answer == null || answer < 0 || answer >= q.options.length) return 'its answer is not chosen';
  return null;
}

/// The question as CBT asks it. Call only when [cbtRefusal] is null.
CbtQuestionText cbtQuestionFromPaper(PaperQuestion q) => q.type == QuestionType.trueFalse
    ? CbtQuestionText(
        prompt: q.text.trim(),
        options: const ['True', 'False'],
        correctIndex: q.trueFalseAnswer! ? 0 : 1,
        explanation: q.guide.trim(),
      )
    : CbtQuestionText(
        prompt: q.text.trim(),
        options: [for (final o in q.options) o.trim()],
        correctIndex: q.choiceAnswer!,
        explanation: q.guide.trim(),
      );
