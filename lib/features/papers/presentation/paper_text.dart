import 'package:flutter/material.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../domain/paper_markup.dart';

/// A question's words as they will print: bold, italic, underlined, maths drawn (in display style, as the server's
/// PDF draws it), blanks as lines. With [answers], each blank shows its answer (the marking scheme).
class PaperText extends StatelessWidget {
  const PaperText(this.text, {super.key, this.style, this.answers, this.maxLines});

  final String text;
  final TextStyle? style;
  final List<String>? answers;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    if (isPlainText(text)) return Text(text, style: base, maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis);
    final spans = <InlineSpan>[];
    for (final piece in textPieces(text)) {
      final styled = base.copyWith(
        fontWeight: piece.bold ? FontWeight.bold : null,
        fontStyle: piece.italic ? FontStyle.italic : null,
        decoration: piece.underline ? TextDecoration.underline : null,
      );
      switch (piece.kind) {
        case PieceKind.text:
          spans.add(TextSpan(text: piece.value, style: styled));
        case PieceKind.lineBreak:
          spans.add(const TextSpan(text: '\n'));
        case PieceKind.blank:
          final list = answers;
          if (list != null) {
            final answer = piece.blank - 1 < list.length ? list[piece.blank - 1] : '';
            spans.add(TextSpan(
              text: ' ${answer.isEmpty ? '…' : plainText(answer)} ',
              style: styled.copyWith(fontWeight: FontWeight.bold, decoration: TextDecoration.underline),
            ));
          } else {
            spans.add(TextSpan(text: '\u00A0' * 14, style: styled.copyWith(decoration: TextDecoration.underline)));
          }
        case PieceKind.maths:
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: MathsView(piece.value, style: styled),
          ));
      }
    }
    return Text.rich(TextSpan(children: spans), maxLines: maxLines, overflow: maxLines == null ? null : TextOverflow.ellipsis);
  }
}

/// One piece of maths, drawn. TeX it cannot draw shows as its words, in the error colour.
class MathsView extends StatelessWidget {
  const MathsView(this.tex, {super.key, this.style});

  final String tex;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final problem = checkMaths(tex);
    final error = Text(tex, style: base.copyWith(color: Theme.of(context).colorScheme.error));
    if (problem.isNotEmpty) return Tooltip(message: problem, child: error);
    return Math.tex(
      tex,
      mathStyle: MathStyle.display,
      textStyle: base.copyWith(fontWeight: FontWeight.normal, fontStyle: FontStyle.normal),
      onErrorFallback: (e) => Tooltip(message: e.message, child: error),
    );
  }
}
