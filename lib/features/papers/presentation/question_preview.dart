import 'package:flutter/material.dart';

import '../domain/paper_document.dart';
import 'paper_text.dart';
import 'question_editor_page.dart';

/// A question as it will print, with its answers marked when [answers] is on (what the reviewer checks and the
/// marking scheme shows). Pictures come through [load].
class QuestionPreview extends StatelessWidget {
  const QuestionPreview({super.key, required this.question, this.answers = true, this.load});

  final PaperQuestion question;
  final bool answers;
  final PictureLoader? load;

  @override
  Widget build(BuildContext context) {
    final q = question;
    final theme = Theme.of(context);
    final answerStyle = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.primary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (q.text.trim().isNotEmpty)
          PaperText(q.text, answers: answers && q.type == QuestionType.fill ? q.fillAnswers : null)
        else if (q.type != QuestionType.matching)
          Text('No question written yet.', style: TextStyle(color: theme.colorScheme.error)),
        if (q.table != null) _PreviewTable(rows: q.table!),
        if (q.picture != null) _PreviewPicture(picture: q.picture!, load: load),
        ...switch (q.type) {
          QuestionType.choice => [
              for (var i = 0; i < q.options.length; i++)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: 28,
                      child: answers && q.choiceAnswer == i
                          ? Icon(Icons.check_circle, size: 18, color: theme.colorScheme.primary, semanticLabel: 'The right answer')
                          : Text('${optionLetters[i]}.'),
                    ),
                    Expanded(child: PaperText(q.options[i].isEmpty ? '…' : q.options[i])),
                  ]),
                ),
            ],
          QuestionType.trueFalse => [
              const Padding(padding: EdgeInsets.only(top: 4), child: Text('True / False')),
              if (answers)
                Text('Answer: ${q.trueFalseAnswer == null ? 'not chosen' : q.trueFalseAnswer! ? 'True' : 'False'}', style: answerStyle),
            ],
          QuestionType.matching => [_PreviewMatching(question: q, answers: answers)],
          QuestionType.fill => const <Widget>[],
          QuestionType.short || QuestionType.theory => [
              if (q.parts.isEmpty) ...[
                if (answers && q.modelAnswer.trim().isNotEmpty) _ModelAnswer(text: q.modelAnswer),
                _SpaceNote(space: q.space),
              ],
              for (var i = 0; i < q.parts.length; i++) _PreviewPart(part: q.parts[i], label: '(${partLabel(i, 1)})', answers: answers, load: load),
            ],
        },
        if (answers && q.guide.trim().isNotEmpty) _Guide(text: q.guide),
      ],
    );
  }
}

class _PreviewPart extends StatelessWidget {
  const _PreviewPart({required this.part, required this.label, required this.answers, this.load, this.depth = 1});

  final PaperPart part;
  final String label;
  final bool answers;
  final PictureLoader? load;
  final int depth;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 36, child: Text(label)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: part.text.trim().isEmpty ? const SizedBox.shrink() : PaperText(part.text)),
                if (part.parts.isEmpty) Text('[${part.marks == null ? '?' : marksText(part.marks)}]'),
              ]),
              if (part.table != null) _PreviewTable(rows: part.table!),
              if (part.picture != null) _PreviewPicture(picture: part.picture!, load: load),
              if (part.parts.isEmpty) ...[
                if (answers && part.answer.trim().isNotEmpty) _ModelAnswer(text: part.answer),
                _SpaceNote(space: part.space),
                if (answers && part.guide.trim().isNotEmpty) _Guide(text: part.guide),
              ],
              for (var i = 0; i < part.parts.length; i++)
                _PreviewPart(part: part.parts[i], label: '(${partLabel(i, depth + 1)})', answers: answers, load: load, depth: depth + 1),
            ]),
          ),
        ]),
      );
}

class _PreviewMatching extends StatelessWidget {
  const _PreviewMatching({required this.question, required this.answers});

  final PaperQuestion question;
  final bool answers;

  @override
  Widget build(BuildContext context) {
    final q = question;
    final theme = Theme.of(context);
    String matched(int i) {
      final m = i < q.matches.length ? q.matches[i] : null;
      return m == null || m >= q.right.length ? '?' : optionLetters[m];
    }

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Column A', style: theme.textTheme.labelLarge),
            for (var i = 0; i < q.left.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 24, child: Text('${i + 1}.')),
                  Expanded(child: PaperText(q.left[i].isEmpty ? '…' : q.left[i])),
                  if (answers) Text(' → ${matched(i)}', style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w700)),
                ]),
              ),
          ]),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Column B', style: theme.textTheme.labelLarge),
            for (var i = 0; i < q.right.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 24, child: Text('${optionLetters[i]}.')),
                  Expanded(child: PaperText(q.right[i].isEmpty ? '…' : q.right[i])),
                ]),
              ),
          ]),
        ),
      ]),
    );
  }
}

class _PreviewTable extends StatelessWidget {
  const _PreviewTable({required this.rows});

  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final border = BorderSide(color: Theme.of(context).colorScheme.outline);
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder(top: border, bottom: border, left: border, right: border, horizontalInside: border, verticalInside: border),
          children: [
            for (var r = 0; r < rows.length; r++)
              TableRow(children: [
                for (final cell in rows[r])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: PaperText(cell, style: r == 0 ? const TextStyle(fontWeight: FontWeight.w700) : null),
                  ),
              ]),
          ],
        ),
      ),
    );
  }
}

class _PreviewPicture extends StatelessWidget {
  const _PreviewPicture({required this.picture, this.load});

  final QuestionPicture picture;
  final PictureLoader? load;

  @override
  Widget build(BuildContext context) {
    final width = switch (picture.size) { 'small' => 110.0, 'large' => 320.0, _ => 200.0 };
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: width),
        child: PaperPicture(assetId: picture.asset, load: load),
      ),
    );
  }
}

class _ModelAnswer extends StatelessWidget {
  const _ModelAnswer({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Answer: ', style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        Expanded(child: PaperText(text, style: TextStyle(color: color))),
      ]),
    );
  }
}

class _Guide extends StatelessWidget {
  const _Guide({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Marking guide: ', style: TextStyle(fontStyle: FontStyle.italic)),
          Expanded(child: PaperText(text, style: const TextStyle(fontStyle: FontStyle.italic))),
        ]),
      );
}

class _SpaceNote extends StatelessWidget {
  const _SpaceNote({required this.space});

  final AnswerSpace space;

  @override
  Widget build(BuildContext context) => space.kind == 'none'
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text('Space to answer: ${space.label.toLowerCase()}', style: Theme.of(context).textTheme.bodySmall),
        );
}
