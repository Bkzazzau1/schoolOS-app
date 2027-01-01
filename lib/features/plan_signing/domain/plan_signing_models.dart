// Signing and printing lesson plans (schoolOS_backend docs/contracts/lesson-plan-signing.md).

String _s(Object? value) => value is String ? value : '';
String? _o(Object? value) => value is String && value.isNotEmpty ? value : null;
int _i(Object? value) =>
    value is int ? value : (value is num ? value.toInt() : 0);

/// The person's own signature, as their "My signature" screen shows it.
class MySignature {
  const MySignature({
    required this.maySign,
    required this.hasSignature,
    required this.title,
    this.savedAt,
    this.picture,
  });

  final bool maySign;
  final bool hasSignature;
  final String title;
  final String? savedAt;

  /// A `data:image/png;base64,...` address, or null.
  final String? picture;

  factory MySignature.fromJson(Map<String, Object?> json) => MySignature(
    maySign: json['maySign'] == true,
    hasSignature: json['hasSignature'] == true,
    title: _s(json['title']),
    savedAt: _o(json['savedAt']),
    picture: _o(json['picture']),
  );
}

/// One plan in the signing lists.
class SigningPlanSummary {
  const SigningPlanSummary({
    required this.id,
    required this.planId,
    required this.className,
    required this.section,
    required this.subject,
    required this.lessonDate,
    required this.periodNumber,
    required this.time,
    required this.topic,
    required this.teacher,
    required this.state,
    required this.version,
    required this.signed,
    this.submittedAt,
    this.reviewedAt,
    this.signedBy,
    this.signedTitle,
    this.signedAt,
    this.reviewerName,
    this.reviewerTitle,
  });

  /// The plan's canonical id: what the signing calls name.
  final String id;

  /// The synced id (`teacher_lesson_plan`).
  final String planId;
  final String className;
  final String section;
  final String subject;
  final String lessonDate;
  final int periodNumber;
  final String time;
  final String topic;
  final String teacher;

  /// `draft`, `submitted`, `approved` or `needsChanges`.
  final String state;
  final int version;
  final bool signed;
  final String? submittedAt;
  final String? reviewedAt;
  final String? signedBy;
  final String? signedTitle;
  final String? signedAt;
  final String? reviewerName;
  final String? reviewerTitle;

  bool get waiting => state == 'submitted';
  bool get returned => state == 'needsChanges';

  factory SigningPlanSummary.fromJson(Map<String, Object?> json) =>
      SigningPlanSummary(
        id: _s(json['id']),
        planId: _s(json['planId']),
        className: _s(json['className']),
        section: _s(json['section']),
        subject: _s(json['subject']),
        lessonDate: _s(json['lessonDate']),
        periodNumber: _i(json['periodNumber']),
        time: _s(json['time']),
        topic: _s(json['topic']),
        teacher: _s(json['teacher']),
        state: _s(json['state']),
        version: _i(json['version']),
        signed: json['signed'] == true,
        submittedAt: _o(json['submittedAt']),
        reviewedAt: _o(json['reviewedAt']),
        signedBy: _o(json['signedBy']),
        signedTitle: _o(json['signedTitle']),
        signedAt: _o(json['signedAt']),
        reviewerName: _o(json['reviewerName']),
        reviewerTitle: _o(json['reviewerTitle']),
      );
}

/// One decision on a plan: signed, or returned with a comment.
class PlanDecision {
  const PlanDecision({
    required this.signed,
    required this.by,
    required this.title,
    required this.at,
    required this.version,
    required this.comment,
  });

  final bool signed;
  final String by;
  final String title;
  final String at;
  final int version;
  final String comment;

  factory PlanDecision.fromJson(Map<String, Object?> json) => PlanDecision(
    signed: json['decision'] == 'signed',
    by: _s(json['by']),
    title: _s(json['title']),
    at: _s(json['at']),
    version: _i(json['version']),
    comment: _s(json['comment']),
  );
}

/// A whole plan, as a signer (or its teacher) opens it.
class SigningPlanDetail {
  const SigningPlanDetail({
    required this.summary,
    required this.term,
    required this.session,
    required this.room,
    required this.objectives,
    required this.starter,
    required this.activities,
    required this.assessment,
    required this.resources,
    required this.reviewComment,
    required this.history,
    required this.maySign,
    required this.mayReturn,
    this.hasSignature,
  });

  final SigningPlanSummary summary;
  final String term;
  final String session;
  final String room;
  final String objectives;
  final String starter;
  final String activities;
  final String assessment;
  final String resources;
  final String reviewComment;
  final List<PlanDecision> history;
  final bool maySign;
  final bool mayReturn;

  /// Whether this signer has a signature on file (only sent while they may sign this plan).
  final bool? hasSignature;

  factory SigningPlanDetail.fromJson(Map<String, Object?> json) {
    final may = json['may'] is Map
        ? Map<String, Object?>.from(json['may'] as Map)
        : const <String, Object?>{};
    final history = json['history'];
    return SigningPlanDetail(
      summary: SigningPlanSummary.fromJson(json),
      term: _s(json['term']),
      session: _s(json['session']),
      room: _s(json['room']),
      objectives: _s(json['objectives']),
      starter: _s(json['starter']),
      activities: _s(json['activities']),
      assessment: _s(json['assessment']),
      resources: _s(json['resources']),
      reviewComment: _s(json['reviewComment']),
      history: [
        if (history is List)
          for (final item in history.whereType<Map>())
            PlanDecision.fromJson(Map<String, Object?>.from(item)),
      ],
      maySign: may['sign'] == true,
      mayReturn: may['return'] == true,
      hasSignature: json['hasSignature'] is bool
          ? json['hasSignature'] as bool
          : null,
    );
  }
}

/// The signing lists: `waiting`, `signed` or `returned`.
class SigningList {
  const SigningList({
    required this.view,
    required this.plans,
    required this.hasSignature,
  });

  final String view;
  final List<SigningPlanSummary> plans;
  final bool hasSignature;

  factory SigningList.fromJson(Map<String, Object?> json) {
    final plans = json['plans'];
    return SigningList(
      view: _s(json['view']),
      plans: [
        if (plans is List)
          for (final item in plans.whereType<Map>())
            SigningPlanSummary.fromJson(Map<String, Object?>.from(item)),
      ],
      hasSignature: json['hasSignature'] == true,
    );
  }
}

/// A class with plans in a signer's week.
class SigningWeekClass {
  const SigningWeekClass({required this.id, required this.name, required this.section, required this.plans});

  final String id;
  final String name;
  final String section;
  final int plans;

  factory SigningWeekClass.fromJson(Map<String, Object?> json) => SigningWeekClass(
    id: _s(json['id']),
    name: _s(json['name']),
    section: _s(json['section']),
    plans: (json['plans'] as num?)?.toInt() ?? 0,
  );
}

/// A week holding plans this person signs, from every teacher: how many, how many signed, and the classes.
class SigningWeek {
  const SigningWeek({required this.monday, required this.plans, required this.signed, required this.classes});

  final DateTime monday;
  final int plans;
  final int signed;
  final List<SigningWeekClass> classes;

  /// Null when the server's week is not a date.
  static SigningWeek? fromJson(Map<String, Object?> json) {
    final monday = mondayOf(_s(json['week']));
    if (monday == null) return null;
    final classes = json['classes'];
    return SigningWeek(
      monday: monday,
      plans: (json['plans'] as num?)?.toInt() ?? 0,
      signed: (json['signed'] as num?)?.toInt() ?? 0,
      classes: [
        if (classes is List)
          for (final item in classes.whereType<Map>()) SigningWeekClass.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

const _shortMonths = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// The Monday of the week holding [isoDate], or null when it is not a date.
DateTime? mondayOf(String isoDate) {
  final date = DateTime.tryParse(isoDate);
  if (date == null) return null;
  final day = DateTime(date.year, date.month, date.day);
  return day.subtract(Duration(days: day.weekday - 1));
}

/// "Week of 4 Jan 2027".
String weekLabel(DateTime monday) => 'Week of ${monday.day} ${_shortMonths[monday.month - 1]} ${monday.year}';

/// "2027-01-04".
String isoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

/// "Monday 4 January 2027" style, from an ISO date, or the text itself when it is not a date.
String longLessonDate(String iso) {
  final date = DateTime.tryParse(iso);
  if (date == null) return iso;
  const days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${days[date.weekday - 1]} ${date.day} ${months[date.month - 1]} ${date.year}';
}

/// "4 Jan 2027", from an ISO date or time, or '' when it is not one.
String shortDate(String? iso) {
  final date = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
  if (date == null) return '';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${date.day} ${months[date.month - 1]} ${date.year}';
}
