import 'paper_document.dart';

String _s(Object? value) => value is String ? value : '';
Map<String, Object?> _m(Object? value) => value is Map ? Map<String, Object?>.from(value) : const {};
double? _d(Object? value) => value is num ? value.toDouble() : null;
DateTime? _t(Object? value) => value is String ? DateTime.tryParse(value)?.toLocal() : null;

enum PaperState {
  draft('draft', 'Draft'),
  review('review', 'Waiting for review'),
  approved('approved', 'Approved');

  const PaperState(this.wire, this.label);
  final String wire;
  final String label;

  static PaperState of(Object? value) => PaperState.values.firstWhere((s) => s.wire == value, orElse: () => PaperState.draft);
}

class NamedRef {
  const NamedRef(this.id, this.name, {this.extra = ''});
  factory NamedRef.fromJson(Object? json, {String nameKey = 'name', String extraKey = ''}) {
    final map = _m(json);
    return NamedRef(_s(map['id']), _s(map[nameKey]), extra: extraKey.isEmpty ? '' : _s(map[extraKey]));
  }
  final String id;
  final String name;
  final String extra;
}

/// A paper in a list: no questions.
class PaperSummary {
  const PaperSummary({
    required this.id,
    required this.state,
    required this.kind,
    required this.kindLabel,
    required this.title,
    required this.shownTitle,
    required this.classSubjectId,
    required this.classId,
    required this.className,
    required this.section,
    required this.subject,
    required this.subjectId,
    required this.termId,
    required this.term,
    required this.session,
    required this.mine,
    required this.author,
    required this.totalMarks,
    required this.questionCount,
    required this.examDate,
    required this.version,
    required this.returnReason,
    required this.updatedAt,
  });

  factory PaperSummary.fromJson(Map<String, Object?> json) {
    final klass = _m(json['class']);
    final term = _m(json['term']);
    return PaperSummary(
      id: _s(json['id']),
      state: PaperState.of(json['state']),
      kind: _s(json['kind']),
      kindLabel: _s(json['kindLabel']),
      title: _s(json['title']),
      shownTitle: _s(json['shownTitle']),
      classSubjectId: _s(json['classSubjectId']),
      classId: _s(klass['id']),
      className: _s(klass['name']),
      section: _s(klass['section']),
      subject: _s(_m(json['subject'])['name']),
      subjectId: _s(_m(json['subject'])['id']),
      termId: _s(term['id']),
      term: _s(term['name']),
      session: _s(term['session']),
      mine: json['mine'] == true,
      author: _s(json['author']),
      totalMarks: _d(json['totalMarks']),
      questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
      examDate: _s(json['examDate']),
      version: (json['version'] as num?)?.toInt() ?? 1,
      returnReason: _s(json['returnReason']),
      updatedAt: _t(json['updatedAt']),
    );
  }

  final String id;
  final PaperState state;
  final String kind;
  final String kindLabel;
  final String title;
  final String shownTitle;
  final String classSubjectId;
  final String classId;
  final String className;
  final String section;
  final String subject;
  final String subjectId;
  final String termId;
  final String term;
  final String session;
  final bool mine;
  final String author;
  final double? totalMarks;
  final int questionCount;
  final String examDate;
  final int version;
  final String returnReason;
  final DateTime? updatedAt;
}

class PaperMay {
  const PaperMay({
    this.edit = false,
    this.submit = false,
    this.withdraw = false,
    this.approve = false,
    this.returnPaper = false,
    this.reopen = false,
    this.discard = false,
    this.pdf = false,
  });

  factory PaperMay.fromJson(Object? json) {
    final map = _m(json);
    bool b(String key) => map[key] == true;
    return PaperMay(
      edit: b('edit'),
      submit: b('submit'),
      withdraw: b('withdraw'),
      approve: b('approve'),
      returnPaper: b('return'),
      reopen: b('reopen'),
      discard: b('discard'),
      pdf: b('pdf'),
    );
  }

  final bool edit;
  final bool submit;
  final bool withdraw;
  final bool approve;
  final bool returnPaper;
  final bool reopen;
  final bool discard;
  final bool pdf;
}

class PaperEvent {
  const PaperEvent({required this.action, required this.at, required this.by, required this.reason, required this.detail});

  factory PaperEvent.fromJson(Map<String, Object?> json) => PaperEvent(
        action: _s(json['action']),
        at: _t(json['at']),
        by: _s(json['by']),
        reason: _s(json['reason']),
        detail: _m(json['detail']),
      );

  final String action;
  final DateTime? at;
  final String by;
  final String reason;
  final Map<String, Object?> detail;

  String get label {
    if (action == 'pdf') {
      final part = switch (detail['part']) {
        'scheme' => 'marking scheme',
        'answer_sheet' => 'objective answer sheet',
        _ => 'paper',
      };
      return 'Downloaded the $part${detail['draft'] == true ? ' (draft)' : ''}';
    }
    return const {
          'created': 'Started',
          'submitted': 'Sent for review',
          'withdrawn': 'Taken back from review',
          'approved': 'Approved',
          'returned': 'Sent back',
          'reopened': 'Opened again',
          'discarded': 'Discarded',
        }[action] ??
        action;
  }
}

class PaperTopic {
  const PaperTopic(this.id, this.termId, this.title);
  factory PaperTopic.fromJson(Object? json) {
    final map = _m(json);
    return PaperTopic(_s(map['id']), _s(map['termId']), _s(map['title']));
  }
  final String id;
  final String termId;
  final String title;
}

/// One paper, with its questions, marks, what is missing and history.
class PaperDetail {
  PaperDetail({
    required this.summary,
    required this.minutes,
    required this.instructions,
    required this.largeType,
    required this.document,
    required this.problems,
    required this.reviewedBy,
    required this.may,
    required this.topics,
    required this.history,
  });

  factory PaperDetail.fromJson(Map<String, Object?> json) => PaperDetail(
        summary: PaperSummary.fromJson(json),
        minutes: (json['minutes'] as num?)?.toInt() ?? 0,
        instructions: _s(json['instructions']),
        largeType: json['largeType'] == true,
        document: PaperDocument.fromJson(json['content']),
        problems: [if (json['problems'] is List) for (final p in json['problems'] as List) _s(p)],
        reviewedBy: _s(json['reviewedBy']),
        may: PaperMay.fromJson(json['may']),
        topics: [if (json['topics'] is List) for (final t in json['topics'] as List) PaperTopic.fromJson(t)],
        history: [
          if (json['history'] is List)
            for (final e in (json['history'] as List).whereType<Map>()) PaperEvent.fromJson(Map<String, Object?>.from(e)),
        ],
      );

  final PaperSummary summary;
  final int minutes;
  final String instructions;
  final bool largeType;
  final PaperDocument document;
  final List<String> problems;
  final String reviewedBy;
  final PaperMay may;
  final List<PaperTopic> topics;
  final List<PaperEvent> history;

  String get id => summary.id;
  int get version => summary.version;
  PaperState get state => summary.state;
}

/// A class subject this teacher may set papers for.
class PaperClassSubject {
  const PaperClassSubject({
    required this.id,
    required this.classId,
    required this.className,
    required this.section,
    required this.subjectId,
    required this.subject,
    required this.terms,
    required this.topics,
  });

  factory PaperClassSubject.fromJson(Map<String, Object?> json) {
    final klass = _m(json['class']);
    final subject = _m(json['subject']);
    return PaperClassSubject(
      id: _s(json['id']),
      classId: _s(klass['id']),
      className: _s(klass['name']),
      section: _s(klass['section']),
      subjectId: _s(subject['id']),
      subject: _s(subject['name']),
      terms: [
        if (json['terms'] is List)
          for (final t in (json['terms'] as List).whereType<Map>()) NamedRef.fromJson(t, extraKey: 'status'),
      ],
      topics: [if (json['topics'] is List) for (final t in json['topics'] as List) PaperTopic.fromJson(t)],
    );
  }

  final String id;
  final String classId;
  final String className;
  final String section;
  final String subjectId;
  final String subject;
  final List<NamedRef> terms;
  final List<PaperTopic> topics;

  String get label => '$className · $subject';
}

class PaperChoices {
  const PaperChoices({required this.classSubjects, required this.kinds, required this.canSet, required this.canReview});

  factory PaperChoices.fromJson(Map<String, Object?> json) => PaperChoices(
        classSubjects: [
          if (json['classSubjects'] is List)
            for (final c in (json['classSubjects'] as List).whereType<Map>()) PaperClassSubject.fromJson(Map<String, Object?>.from(c)),
        ],
        kinds: [
          if (json['kinds'] is List)
            for (final k in (json['kinds'] as List).whereType<Map>()) NamedRef(_s(k['value']), _s(k['label'])),
        ],
        canSet: json['canSet'] == true,
        canReview: json['canReview'] == true,
      );

  final List<PaperClassSubject> classSubjects;
  final List<NamedRef> kinds;
  final bool canSet;
  final bool canReview;
}

/// A question kept in the question bank.
class BankQuestion {
  const BankQuestion({
    required this.id,
    required this.type,
    required this.marks,
    required this.subject,
    required this.className,
    required this.classId,
    required this.topic,
    required this.mine,
    required this.question,
  });

  factory BankQuestion.fromJson(Map<String, Object?> json) => BankQuestion(
        id: _s(json['id']),
        type: QuestionType.of(json['type'] as String?),
        marks: _d(json['marks']),
        subject: _s(_m(json['subject'])['name']),
        className: _s(_m(json['class'])['name']),
        classId: _s(_m(json['class'])['id']),
        topic: _s(_m(json['topic'])['title']),
        mine: json['mine'] == true,
        question: PaperQuestion.fromJson(_m(json['question'])),
      );

  final String id;
  final QuestionType type;
  final double? marks;
  final String subject;
  final String className;
  final String classId;
  final String topic;
  final bool mine;
  final PaperQuestion question;
}
