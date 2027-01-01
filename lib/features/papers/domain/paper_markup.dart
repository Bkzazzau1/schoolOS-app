/// How a question's words are written (schoolOS_backend docs/contracts/question-papers.md, "Writing a question").
///
/// The server reads the same text with apps/papers/markup.py; this must split it exactly as that does:
/// - `\( ... \)` is maths, in TeX, using only [mathsCommands];
/// - `**bold**`, `*italic*` and `__underlined__`;
/// - three or more underscores are a blank to fill in, numbered in order;
/// - a backslash before `*`, `_` or another backslash keeps that character as it is;
/// - a new line is a new line.
///
/// A marker opens only before a character that is not a space and closes only after one, so "2 * 3" stays as it is.
/// A marker with no partner on the same line is printed as it is.
library;

/// The TeX commands a question may use. The server's list (apps/papers/markup.py MATHS_COMMANDS) is the same.
const mathsCommands = <String>{
  'frac', 'dfrac', 'tfrac', 'sqrt', 'binom',
  'text', 'mathrm', 'mathbf', 'mathit',
  'vec', 'overline', 'underline', 'hat', 'bar', 'dot', 'ddot', 'overrightarrow', 'tilde',
  'left', 'right', 'langle', 'rangle', 'lfloor', 'rfloor', 'lceil', 'rceil', 'vert', 'Vert',
  'times', 'div', 'pm', 'mp', 'cdot', 'ast', 'circ', 'bullet',
  'le', 'leq', 'ge', 'geq', 'ne', 'neq', 'approx', 'equiv', 'cong', 'sim', 'simeq', 'propto', 'parallel', 'perp',
  'mid', 'in', 'notin', 'ni', 'subset', 'subseteq', 'supset', 'supseteq',
  'to', 'rightarrow', 'leftarrow', 'leftrightarrow', 'Rightarrow', 'Leftarrow', 'Leftrightarrow', 'longrightarrow',
  'rightleftharpoons', 'uparrow', 'downarrow', 'mapsto',
  'cup', 'cap', 'emptyset', 'varnothing', 'setminus', 'forall', 'exists', 'neg',
  'sum', 'prod', 'int', 'lim', 'infty', 'partial', 'nabla',
  'sin', 'cos', 'tan', 'sec', 'csc', 'cot', 'log', 'ln', 'exp', 'min', 'max',
  'angle', 'triangle',
  'ldots', 'cdots', 'vdots', 'ddots', 'dots',
  'therefore', 'because', 'prime',
  'alpha', 'beta', 'gamma', 'delta', 'epsilon', 'varepsilon', 'zeta', 'eta', 'theta', 'vartheta', 'iota', 'kappa',
  'lambda', 'mu', 'nu', 'xi', 'pi', 'rho', 'sigma', 'tau', 'upsilon', 'phi', 'varphi', 'chi', 'psi', 'omega',
  'Gamma', 'Delta', 'Theta', 'Lambda', 'Xi', 'Pi', 'Sigma', 'Upsilon', 'Phi', 'Psi', 'Omega',
  'quad', 'qquad',
  'begin', 'end',
};

/// A backslash followed by one of these is a symbol, not a command.
const _mathsSymbols = '{}%,;:!|\\& \$#_';
const _mathsEnvironments = {'pmatrix', 'bmatrix', 'vmatrix', 'matrix', 'cases'};
const maxMathsLength = 600;

/// Why this TeX cannot be used, or '' if it can.
String checkMaths(String tex) {
  if (tex.trim().isEmpty) return 'The maths is empty.';
  if (tex.length > maxMathsLength) return 'A piece of maths may be at most $maxMathsLength characters.';
  for (final match in RegExp(r'\\([A-Za-z]+)|\\(.)', dotAll: true).allMatches(tex)) {
    final name = match.group(1);
    final symbol = match.group(2);
    if (name != null && !mathsCommands.contains(name)) return '\\$name is not one of the maths SkulGen can print.';
    if (symbol != null && !_mathsSymbols.contains(symbol)) return '\\$symbol is not one of the maths SkulGen can print.';
  }
  var depth = 0;
  for (final character in tex.replaceAll(RegExp(r'\\[{}]'), '').split('')) {
    if (character == '{') depth++;
    if (character == '}') depth--;
    if (depth < 0) return 'A } in the maths has no { before it.';
  }
  if (depth != 0) return 'A { in the maths is not closed.';
  final open = <String>[];
  for (final match in RegExp(r'\\(begin|end)\s*\{([^{}]*)\}').allMatches(tex)) {
    final kind = match.group(1)!;
    final name = match.group(2)!;
    if (!_mathsEnvironments.contains(name)) return 'The ${name.isEmpty ? 'unnamed' : name} layout is not one SkulGen can print.';
    if (kind == 'begin') {
      open.add(name);
    } else if (open.isEmpty || open.removeLast() != name) {
      return '\\end{$name} does not match its \\begin.';
    }
  }
  if (open.isNotEmpty) return '\\begin{${open.last}} has no \\end.';
  if (RegExp(r'\\(begin|end)(?!\s*\{)').hasMatch(tex)) return '\\begin and \\end need a layout name in braces.';
  return '';
}

enum PieceKind { text, maths, blank, lineBreak }

/// One piece of a question's words, ready to draw.
class TextPiece {
  const TextPiece(this.kind, {this.value = '', this.bold = false, this.italic = false, this.underline = false, this.blank = 0});

  final PieceKind kind;
  final String value;
  final bool bold;
  final bool italic;
  final bool underline;

  /// For a blank: its number, from 1.
  final int blank;

  @override
  String toString() => '$kind($value${bold ? ',b' : ''}${italic ? ',i' : ''}${underline ? ',u' : ''}${blank > 0 ? ',#$blank' : ''})';
}

enum _T { text, maths, blank, mark, br }

class _Token {
  const _Token(this.type, [this.value = '']);
  final _T type;
  final String value;
}

const _markText = {'b': '**', 'i': '*', 'u': '__'};

List<_Token> _tokens(String text) {
  final tokens = <_Token>[];
  var i = 0;
  final n = text.length;
  while (i < n) {
    final character = text[i];
    if (character == '\\' && i + 1 < n) {
      final following = text[i + 1];
      if (following == '(') {
        final end = text.indexOf('\\)', i + 2);
        if (end != -1) {
          tokens.add(_Token(_T.maths, text.substring(i + 2, end)));
          i = end + 2;
          continue;
        }
        tokens.add(const _Token(_T.text, '\\('));
        i += 2;
        continue;
      }
      if (following == '*' || following == '_' || following == '\\') {
        tokens.add(_Token(_T.text, following));
        i += 2;
        continue;
      }
      tokens.add(const _Token(_T.text, '\\'));
      i += 1;
      continue;
    }
    if (character == '_') {
      var run = 1;
      while (i + run < n && text[i + run] == '_') {
        run++;
      }
      if (run >= 3) {
        tokens.add(const _Token(_T.blank));
      } else if (run == 2) {
        tokens.add(const _Token(_T.mark, 'u'));
      } else {
        tokens.add(const _Token(_T.text, '_'));
      }
      i += run;
      continue;
    }
    if (character == '*') {
      if (i + 1 < n && text[i + 1] == '*') {
        tokens.add(const _Token(_T.mark, 'b'));
        i += 2;
      } else {
        tokens.add(const _Token(_T.mark, 'i'));
        i += 1;
      }
      continue;
    }
    if (character == '\n') {
      tokens.add(const _Token(_T.br));
      i += 1;
      continue;
    }
    if (character == '\r') {
      i += 1;
      continue;
    }
    tokens.add(_Token(_T.text, character));
    i += 1;
  }
  return tokens;
}

bool _touches(_Token? token, {required bool last}) {
  if (token == null || token.type == _T.br) return false;
  if (token.type != _T.text) return true;
  final character = last ? token.value[token.value.length - 1] : token.value[0];
  return character.trim().isNotEmpty;
}

Set<int> _paired(List<_Token> tokens) {
  final used = <int>{};
  var opened = <String, int>{};
  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    if (token.type == _T.br) {
      opened = {};
      continue;
    }
    if (token.type != _T.mark) continue;
    final before = index > 0 ? tokens[index - 1] : null;
    final after = index + 1 < tokens.length ? tokens[index + 1] : null;
    final canClose = _touches(before, last: true);
    final canOpen = _touches(after, last: false);
    if (opened.containsKey(token.value) && canClose) {
      used
        ..add(opened.remove(token.value)!)
        ..add(index);
    } else if (canOpen) {
      opened[token.value] = index;
    }
  }
  return used;
}

/// The text as pieces to draw, in order.
List<TextPiece> textPieces(String text) {
  final tokens = _tokens(text);
  final used = _paired(tokens);
  var bold = false, italic = false, underline = false;
  final out = <TextPiece>[];
  var blanks = 0;
  final buffer = StringBuffer();
  void flush() {
    if (buffer.isEmpty) return;
    out.add(TextPiece(PieceKind.text, value: buffer.toString(), bold: bold, italic: italic, underline: underline));
    buffer.clear();
  }

  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    if (token.type == _T.mark && used.contains(index)) {
      flush();
      switch (token.value) {
        case 'b':
          bold = !bold;
        case 'i':
          italic = !italic;
        default:
          underline = !underline;
      }
      continue;
    }
    switch (token.type) {
      case _T.text:
        buffer.write(token.value);
      case _T.mark:
        buffer.write(_markText[token.value]);
      case _T.maths:
        flush();
        out.add(TextPiece(PieceKind.maths, value: token.value, bold: bold, italic: italic, underline: underline));
      case _T.blank:
        flush();
        blanks++;
        out.add(TextPiece(PieceKind.blank, blank: blanks));
      case _T.br:
        flush();
        out.add(const TextPiece(PieceKind.lineBreak));
    }
  }
  flush();
  return out;
}

int blankCount(String text) => textPieces(text).where((p) => p.kind == PieceKind.blank).length;

/// Whether the text is plain words, with nothing to draw specially.
bool isPlainText(String text) => textPieces(text).every((p) => p.kind == PieceKind.text && !p.bold && !p.italic && !p.underline);

/// Why this text cannot be printed, or '' if it can.
String checkText(String text) {
  for (final piece in textPieces(text)) {
    if (piece.kind == PieceKind.maths) {
      final problem = checkMaths(piece.value);
      if (problem.isNotEmpty) return problem;
    } else if (piece.kind == PieceKind.text && piece.value.contains('\\(')) {
      return 'A piece of maths has no \\) at its end.';
    }
  }
  return '';
}

/// The words without markers, maths as its TeX.
String plainText(String text) {
  final out = StringBuffer();
  for (final piece in textPieces(text)) {
    switch (piece.kind) {
      case PieceKind.text:
      case PieceKind.maths:
        out.write(piece.value);
      case PieceKind.blank:
        out.write('____');
      case PieceKind.lineBreak:
        out.write(' ');
    }
  }
  return out.toString().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).join(' ');
}
