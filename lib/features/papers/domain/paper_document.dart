/// A paper's questions, as the editor changes them (docs/contracts/question-papers.md, "The paper's content"). The
/// server keeps, checks and adds up the same document; [PaperDocument.toJson] is what is sent.
library;

int _seed = 0;

/// A new id for a section, question or part, unique in the paper.
String newLocalId(String prefix) {
  _seed = (_seed + 1) % 1296;
  final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  return '$prefix$time${_seed.toRadixString(36)}';
}

enum QuestionType {
  choice('choice', 'Multiple choice'),
  trueFalse('true_false', 'True or false'),
  fill('fill', 'Fill in the blank'),
  short('short', 'Short answer'),
  matching('matching', 'Matching'),
  theory('theory', 'Theory');

  const QuestionType(this.wire, this.label);
  final String wire;
  final String label;

  static QuestionType of(String? value) =>
      QuestionType.values.firstWhere((t) => t.wire == value, orElse: () => QuestionType.short);

  bool get objective => this == choice || this == trueFalse || this == fill || this == matching;
}

String _s(Object? value) => value is String ? value : '';
double? _marks(Object? value) => value is num ? value.toDouble() : null;
List<String> _strings(Object? value) => [if (value is List) for (final item in value) item is String ? item : ''];

/// The room left to answer on the paper.
class AnswerSpace {
  const AnswerSpace.none() : kind = 'none', lines = 0, cm = 0;
  const AnswerSpace.lines(this.lines) : kind = 'lines', cm = 0;
  const AnswerSpace.graph(this.cm) : kind = 'graph', lines = 0;

  factory AnswerSpace.fromJson(Object? json) {
    if (json is! Map) return const AnswerSpace.none();
    return switch (json['kind']) {
      'lines' => AnswerSpace.lines((json['lines'] as num?)?.toInt() ?? 4),
      'graph' => AnswerSpace.graph((json['cm'] as num?)?.toInt() ?? 8),
      _ => const AnswerSpace.none(),
    };
  }

  final String kind;
  final int lines;
  final int cm;

  Map<String, Object?> toJson() => switch (kind) {
        'lines' => {'kind': 'lines', 'lines': lines},
        'graph' => {'kind': 'graph', 'cm': cm},
        _ => {'kind': 'none'},
      };

  String get label => switch (kind) {
        'lines' => '$lines line${lines == 1 ? '' : 's'}',
        'graph' => 'Graph box, $cm cm',
        _ => 'No space',
      };
}

class QuestionPicture {
  const QuestionPicture(this.asset, this.size);

  static QuestionPicture? fromJson(Object? json) {
    if (json is! Map || json['asset'] is! String) return null;
    return QuestionPicture(json['asset'] as String, _s(json['size']).isEmpty ? 'medium' : _s(json['size']));
  }

  final String asset;

  /// small, medium or large.
  final String size;

  Map<String, Object?> toJson() => {'asset': asset, 'size': size};
}

List<List<String>>? _table(Object? json) {
  if (json is! List || json.isEmpty) return null;
  return [for (final row in json) _strings(row)];
}

/// A part of a theory question: (a), (b), and their (i), (ii).
class PaperPart {
  PaperPart({
    String? id,
    this.text = '',
    this.table,
    this.picture,
    this.answer = '',
    this.guide = '',
    this.space = const AnswerSpace.none(),
    this.marks,
    List<PaperPart>? parts,
  })  : id = id ?? newLocalId('p'),
        parts = parts ?? [];

  factory PaperPart.fromJson(Map json) => PaperPart(
        id: _s(json['id']),
        text: _s(json['text']),
        table: _table(json['table']),
        picture: QuestionPicture.fromJson(json['picture']),
        answer: _s(json['answer']),
        guide: _s(json['guide']),
        space: AnswerSpace.fromJson(json['space']),
        marks: _marks(json['marks']),
        parts: [if (json['parts'] is List) for (final p in (json['parts'] as List).whereType<Map>()) PaperPart.fromJson(p)],
      );

  String id;
  String text;
  List<List<String>>? table;
  QuestionPicture? picture;
  String answer;
  String guide;
  AnswerSpace space;
  double? marks;
  List<PaperPart> parts;

  double? get totalMarks {
    if (parts.isEmpty) return marks;
    var sum = 0.0;
    for (final part in parts) {
      final value = part.totalMarks;
      if (value == null) return null;
      sum += value;
    }
    return sum;
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'text': text,
        if (table != null) 'table': table,
        if (picture != null) 'picture': picture!.toJson(),
        'answer': answer,
        'guide': guide,
        'space': space.toJson(),
        if (parts.isEmpty && marks != null) 'marks': marks,
        'parts': [for (final part in parts) part.toJson()],
      };
}

class PaperQuestion {
  PaperQuestion({
    String? id,
    required this.type,
    this.text = '',
    this.table,
    this.picture,
    this.topicId,
    this.guide = '',
    this.marks,
    List<String>? options,
    this.choiceAnswer,
    this.trueFalseAnswer,
    List<String>? fillAnswers,
    List<String>? left,
    List<String>? right,
    List<int?>? matches,
    this.modelAnswer = '',
    this.space = const AnswerSpace.none(),
    List<PaperPart>? parts,
  })  : id = id ?? newLocalId('q'),
        options = options ?? [],
        fillAnswers = fillAnswers ?? [],
        left = left ?? [],
        right = right ?? [],
        matches = matches ?? [],
        parts = parts ?? [];

  /// A new question of this type, ready to write.
  factory PaperQuestion.blank(QuestionType type) => switch (type) {
        QuestionType.choice => PaperQuestion(type: type, options: ['', '', '', ''], marks: 1),
        QuestionType.trueFalse => PaperQuestion(type: type, marks: 1),
        QuestionType.fill => PaperQuestion(type: type, text: 'The answer is ___.', marks: 1),
        QuestionType.matching => PaperQuestion(type: type, left: ['', ''], right: ['', ''], matches: [null, null], marks: 2),
        QuestionType.short => PaperQuestion(type: type, marks: 2, space: const AnswerSpace.lines(3)),
        QuestionType.theory => PaperQuestion(type: type, parts: [PaperPart(marks: 2, space: const AnswerSpace.lines(4))]),
      };

  factory PaperQuestion.fromJson(Map json) {
    final type = QuestionType.of(json['type'] as String?);
    final answer = json['answer'];
    return PaperQuestion(
      id: _s(json['id']),
      type: type,
      text: _s(json['text']),
      table: _table(json['table']),
      picture: QuestionPicture.fromJson(json['picture']),
      topicId: json['topicId'] is String ? json['topicId'] as String : null,
      guide: _s(json['guide']),
      marks: _marks(json['marks']),
      options: _strings(json['options']),
      choiceAnswer: type == QuestionType.choice && answer is int ? answer : null,
      trueFalseAnswer: type == QuestionType.trueFalse && answer is bool ? answer : null,
      fillAnswers: type == QuestionType.fill ? _strings(answer) : null,
      left: _strings(json['left']),
      right: _strings(json['right']),
      matches: type == QuestionType.matching && answer is List ? [for (final m in answer) m is int ? m : null] : null,
      modelAnswer: (type == QuestionType.short || type == QuestionType.theory) ? _s(answer) : '',
      space: AnswerSpace.fromJson(json['space']),
      parts: [if (json['parts'] is List) for (final p in (json['parts'] as List).whereType<Map>()) PaperPart.fromJson(p)],
    );
  }

  String id;
  QuestionType type;
  String text;
  List<List<String>>? table;
  QuestionPicture? picture;
  String? topicId;
  String guide;
  double? marks;
  List<String> options;
  int? choiceAnswer;
  bool? trueFalseAnswer;
  List<String> fillAnswers;
  List<String> left;
  List<String> right;
  List<int?> matches;
  String modelAnswer;
  AnswerSpace space;
  List<PaperPart> parts;

  bool get hasParts => type == QuestionType.theory && parts.isNotEmpty;

  double? get totalMarks {
    if (!hasParts) return marks;
    var sum = 0.0;
    for (final part in parts) {
      final value = part.totalMarks;
      if (value == null) return null;
      sum += value;
    }
    return sum;
  }

  /// Every picture in the question and its parts.
  Iterable<QuestionPicture> get pictures sync* {
    if (picture != null) yield picture!;
    Iterable<QuestionPicture> walk(List<PaperPart> parts) sync* {
      for (final part in parts) {
        if (part.picture != null) yield part.picture!;
        yield* walk(part.parts);
      }
    }

    yield* walk(parts);
  }

  Map<String, Object?> toJson() {
    final json = <String, Object?>{
      'id': id,
      'type': type.wire,
      'text': text,
      if (table != null) 'table': table,
      if (picture != null) 'picture': picture!.toJson(),
      if (topicId != null) 'topicId': topicId,
      'guide': guide,
    };
    switch (type) {
      case QuestionType.choice:
        json['options'] = options;
        json['answer'] = choiceAnswer;
      case QuestionType.trueFalse:
        json['answer'] = trueFalseAnswer;
      case QuestionType.fill:
        json['answer'] = fillAnswers;
      case QuestionType.matching:
        json['left'] = left;
        json['right'] = right;
        json['answer'] = [for (var i = 0; i < left.length; i++) i < matches.length ? matches[i] : null];
      case QuestionType.short:
        json['answer'] = modelAnswer;
        json['space'] = space.toJson();
      case QuestionType.theory:
        if (parts.isEmpty) {
          json['answer'] = modelAnswer;
          json['space'] = space.toJson();
        }
        json['parts'] = [for (final part in parts) part.toJson()];
    }
    if (!hasParts && marks != null) json['marks'] = marks;
    return json;
  }

  /// A copy with new ids, for reusing a question from the bank or another paper.
  PaperQuestion copyWithNewIds() {
    final copy = PaperQuestion.fromJson(toJson())..id = newLocalId('q');
    void renew(List<PaperPart> parts) {
      for (final part in parts) {
        part.id = newLocalId('p');
        renew(part.parts);
      }
    }

    renew(copy.parts);
    return copy;
  }
}

class PaperSection {
  PaperSection({String? id, this.title = '', this.instructions = '', this.anyCount, List<PaperQuestion>? questions})
      : id = id ?? newLocalId('s'),
        questions = questions ?? [];

  factory PaperSection.fromJson(Map json) {
    final answer = json['answer'];
    return PaperSection(
      id: _s(json['id']),
      title: _s(json['title']),
      instructions: _s(json['instructions']),
      anyCount: answer is Map && answer['mode'] == 'any' ? (answer['count'] as num?)?.toInt() : null,
      questions: [
        if (json['questions'] is List)
          for (final q in (json['questions'] as List).whereType<Map>()) PaperQuestion.fromJson(q),
      ],
    );
  }

  String id;
  String title;
  String instructions;

  /// "Answer any N" when set; otherwise pupils answer all of it.
  int? anyCount;
  List<PaperQuestion> questions;

  double? get totalMarks {
    final values = <double>[];
    for (final question in questions) {
      final value = question.totalMarks;
      if (value == null) return null;
      values.add(value);
    }
    if (anyCount != null) {
      values.sort((a, b) => b.compareTo(a));
      return values.take(anyCount!).fold<double>(0, (a, b) => a + b);
    }
    return values.fold<double>(0, (a, b) => a + b);
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'instructions': instructions,
        'answer': anyCount == null ? {'mode': 'all'} : {'mode': 'any', 'count': anyCount},
        'questions': [for (final q in questions) q.toJson()],
      };
}

class PaperDocument {
  PaperDocument([List<PaperSection>? sections]) : sections = sections ?? [];

  factory PaperDocument.fromJson(Object? json) => PaperDocument([
        if (json is Map && json['sections'] is List)
          for (final s in (json['sections'] as List).whereType<Map>()) PaperSection.fromJson(s),
      ]);

  List<PaperSection> sections;

  double? get totalMarks {
    var sum = 0.0;
    for (final section in sections) {
      final value = section.totalMarks;
      if (value == null) return null;
      sum += value;
    }
    return sum;
  }

  int get questionCount => sections.fold(0, (n, s) => n + s.questions.length);

  Map<String, Object?> toJson() => {'sections': [for (final s in sections) s.toJson()]};

  PaperDocument copy() => PaperDocument.fromJson(toJson());
}

/// Marks as printed: 2, 2½, ½.
String marksText(double? value) {
  if (value == null) return '';
  final whole = value.truncate();
  if (value == whole) return '$whole';
  return whole == 0 ? '½' : '$whole½';
}

String marksLabel(double? value) => value == null ? 'marks missing' : '${marksText(value)} mark${value == 1 ? '' : 's'}';

/// (a), (b) for a question's parts; (i), (ii) for a part's parts.
String partLabel(int index, int depth) {
  const roman = ['i', 'ii', 'iii', 'iv', 'v', 'vi', 'vii', 'viii', 'ix', 'x'];
  return depth == 1 ? String.fromCharCode(97 + index) : roman[index];
}

const optionLetters = 'ABCDEFGHIJKLMNO';
