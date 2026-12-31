/// The canonical, server-syncable entity type every role (Administrator,
/// Proprietor, Principal, Student, Parent) reads and writes a compiled term
/// report through. Born server-side when an Administrator compiles a class
/// (see [reportCardBatchEntityType]), never created directly by a device.
const reportCardEntityType = 'academic_report_card';

/// entity_id is `"{classId}:{termId}"`. A compile mutation on this entity
/// regenerates every roster student's report card for that class and term
/// and ranks them - class position is inherently class-wide, so it is never
/// computed for one student alone.
const reportCardBatchEntityType = 'academic_report_card_batch';

enum ReportCardState { draft, submitted, reviewed, released }

class ReportCardSubjectLine {
  const ReportCardSubjectLine({
    required this.classSubjectId,
    required this.subject,
    required this.percent,
    required this.grade,
    required this.assessmentsIncluded,
    this.caScore,
    this.caMaximum,
    this.examScore,
    this.examMaximum,
  });

  final String classSubjectId;
  final String subject;
  final double? percent;
  final String grade;
  final int assessmentsIncluded;

  /// The two parts of [percent], worked out by the server from released scores: what continuous assessment and the exam
  /// each added, and the most each could. Null when there is no released score of that kind, and on cards compiled before
  /// the server kept the parts.
  final double? caScore;
  final double? caMaximum;
  final double? examScore;
  final double? examMaximum;

  bool get hasParts => caScore != null || examScore != null;
  String get caLabel => _partLabel(caScore, caMaximum);
  String get examLabel => _partLabel(examScore, examMaximum);

  /// The total beside its parts, with the same decimal place, so that they visibly add up.
  String get totalLabel => percent == null ? '-' : formatMark(percent!);

  static String _partLabel(double? score, double? maximum) =>
      score == null || maximum == null ? '-' : '${formatMark(score)}/${formatMark(maximum)}';

  factory ReportCardSubjectLine.fromJson(Map<String, dynamic> json) => ReportCardSubjectLine(
        classSubjectId: json['classSubjectId'] as String? ?? '',
        subject: json['subject'] as String? ?? '',
        percent: (json['percent'] as num?)?.toDouble(),
        grade: json['grade'] as String? ?? '',
        assessmentsIncluded: (json['assessmentsIncluded'] as num?)?.toInt() ?? 0,
        caScore: (json['caScore'] as num?)?.toDouble(),
        caMaximum: (json['caMaximum'] as num?)?.toDouble(),
        examScore: (json['examScore'] as num?)?.toDouble(),
        examMaximum: (json['examMaximum'] as num?)?.toDouble(),
      );
}

/// 32 for 32.0 and 32.5 for 32.5: a mark never shows a decimal place it does not need.
String formatMark(double value) {
  final text = value.toStringAsFixed(1);
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}

/// One append-only entry from the report card's own review history
/// (generated/submitted/reviewed/returned/released/class-teacher comment),
/// most recent first. Never editable from the client - this is a read-only
/// audit trail the server maintains.
class ReportCardEvent {
  const ReportCardEvent({
    required this.revision,
    required this.action,
    required this.actorMembershipId,
    required this.actor,
    required this.comment,
    required this.occurredAt,
  });

  final int revision;
  final String action;
  final String actorMembershipId;
  final String actor;
  final String comment;
  final String occurredAt;

  factory ReportCardEvent.fromJson(Map<String, dynamic> json) => ReportCardEvent(
        revision: (json['revision'] as num?)?.toInt() ?? 0,
        action: json['action'] as String? ?? '',
        actorMembershipId: json['actorMembershipId'] as String? ?? '',
        actor: json['actor'] as String? ?? '',
        comment: json['comment'] as String? ?? '',
        occurredAt: json['occurredAt'] as String? ?? '',
      );
}

String reportCardEventLabel(String action) => switch (action) {
      'generated' => 'Compiled',
      'submitted' => 'Submitted for review',
      'reviewed' => 'Reviewed by Principal',
      'returned' => 'Returned by Principal',
      'released' => 'Released',
      'class_teacher_commented' => 'Class-teacher comment added',
      'reopened' => 'Reopened for correction',
      _ => action,
    };

class ReportCard {
  const ReportCard({
    required this.id,
    required this.studentId,
    required this.studentName,
    required this.admissionNumber,
    required this.termId,
    required this.term,
    required this.className,
    required this.section,
    required this.state,
    required this.subjects,
    this.overallAverage,
    this.overallGrade = '',
    this.classPosition,
    this.classSize,
    this.attendancePercent,
    this.principalComment = '',
    this.classTeacherComment = '',
    this.events = const [],
    this.generatedAt,
    this.submittedAt,
    this.reviewedAt,
    this.releasedAt,
    this.version = 1,
    this.pendingSync = false,
    this.serverVersion,
    this.session = '',
    this.gradingKey,
  });

  final String id;
  final String studentId;
  final String studentName;
  final String admissionNumber;
  final String termId;
  final String term;
  final String className;
  final String section;
  final ReportCardState state;
  final List<ReportCardSubjectLine> subjects;
  final double? overallAverage;
  final String overallGrade;
  final int? classPosition;
  final int? classSize;
  final int? attendancePercent;
  final String principalComment;

  /// Written by whoever holds the active class-teacher assignment (see
  /// PrincipalClassTeachersRepository) for this class and session. Empty
  /// when no class teacher has commented yet - never fabricated.
  final String classTeacherComment;

  /// Most recent first. Empty until the first sync pull after a lifecycle
  /// action - never fabricated when nothing has happened yet.
  final List<ReportCardEvent> events;
  final String? generatedAt;
  final String? submittedAt;
  final String? reviewedAt;
  final String? releasedAt;
  final int version;
  final bool pendingSync;
  final int? serverVersion;

  /// The session's name ("2026/2027"). Empty on a card synced before the server sent it.
  final String session;

  /// The grades and the lowest mark of each the card was graded with, highest first; null on a card synced before
  /// the server sent it.
  final List<(String, int)>? gradingKey;

  bool get hasEvidence => overallAverage != null;
  bool get isSecondary => section.trim().toLowerCase() == 'secondary';
  bool get canSubmit => state == ReportCardState.draft && !pendingSync;
  bool get canPrincipalReview =>
      state == ReportCardState.submitted && isSecondary && !pendingSync;
  /// A released card the Proprietor or Administrator may take back for correction (the server says when it may not).
  bool get canReopen => state == ReportCardState.released && !pendingSync;

  bool get canRelease =>
      !pendingSync &&
      (state == ReportCardState.reviewed ||
          (state == ReportCardState.submitted && !isSecondary));

  ReportCard copyWith({
    ReportCardState? state,
    int? version,
    bool? pendingSync,
    int? serverVersion,
  }) =>
      ReportCard(
        id: id,
        studentId: studentId,
        studentName: studentName,
        admissionNumber: admissionNumber,
        termId: termId,
        term: term,
        className: className,
        section: section,
        state: state ?? this.state,
        subjects: subjects,
        overallAverage: overallAverage,
        overallGrade: overallGrade,
        classPosition: classPosition,
        classSize: classSize,
        attendancePercent: attendancePercent,
        principalComment: principalComment,
        classTeacherComment: classTeacherComment,
        events: events,
        generatedAt: generatedAt,
        submittedAt: submittedAt,
        reviewedAt: reviewedAt,
        releasedAt: releasedAt,
        version: version ?? this.version,
        pendingSync: pendingSync ?? this.pendingSync,
        serverVersion: serverVersion ?? this.serverVersion,
        session: session,
        gradingKey: gradingKey,
      );

  factory ReportCard.fromJson(Map<String, dynamic> json) {
    final state = ReportCardState.values.firstWhere(
      (item) => item.name == (json['state'] as String? ?? 'draft'),
      orElse: () => ReportCardState.draft,
    );
    return ReportCard(
      id: json['id'] as String? ?? '',
      studentId: json['studentId'] as String? ?? '',
      studentName: json['studentName'] as String? ?? '',
      admissionNumber: json['admissionNumber'] as String? ?? '',
      termId: json['termId'] as String? ?? '',
      term: json['term'] as String? ?? '',
      className: json['className'] as String? ?? '',
      section: json['section'] as String? ?? '',
      state: state,
      subjects: (json['subjects'] as List<dynamic>? ?? const [])
          .map((item) => ReportCardSubjectLine.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      overallAverage: (json['overallAverage'] as num?)?.toDouble(),
      overallGrade: json['overallGrade'] as String? ?? '',
      classPosition: (json['classPosition'] as num?)?.toInt(),
      classSize: (json['classSize'] as num?)?.toInt(),
      attendancePercent: (json['attendancePercent'] as num?)?.toInt(),
      principalComment: json['principalComment'] as String? ?? '',
      classTeacherComment: json['classTeacherComment'] as String? ?? '',
      events: (json['events'] as List<dynamic>? ?? const [])
          .map((item) => ReportCardEvent.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList(growable: false),
      generatedAt: json['generatedAt'] as String?,
      submittedAt: json['submittedAt'] as String?,
      reviewedAt: json['reviewedAt'] as String?,
      releasedAt: json['releasedAt'] as String?,
      version: (json['version'] as num?)?.toInt() ?? 1,
      session: json['session'] as String? ?? '',
      gradingKey: _gradingKey(json['gradingKey']),
    );
  }

  static List<(String, int)>? _gradingKey(Object? value) {
    if (value is! List) return null;
    final key = [
      for (final item in value.whereType<Map>())
        if (item['grade'] is String && item['from'] is num) (item['grade'] as String, (item['from'] as num).toInt()),
    ];
    return key.isEmpty ? null : key;
  }
}

String reportCardStateLabel(ReportCardState state) => switch (state) {
      ReportCardState.draft => 'Draft',
      ReportCardState.submitted => 'Submitted for review',
      ReportCardState.reviewed => 'Reviewed · awaiting release',
      ReportCardState.released => 'Released',
    };

const reportCardReleaseBoundary =
    'Compiling and submitting are an Administrator/Proprietor action. Release to Students and their linked Parents is a separate, explicit step with its own audit trail - compiling or submitting never makes a report card visible to a family.';

const reportCardPrincipalReviewBoundary =
    'Principal review is a Secondary-only, advisory decision. It never releases a report card by itself and never rewrites a subject score.';
