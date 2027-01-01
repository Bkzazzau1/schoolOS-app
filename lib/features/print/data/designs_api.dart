import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/design_format.dart' show maxIdCardsAtOnce;

/// SkulGen Print on the school server (schoolOS_backend apps/designs, docs/contracts/design-format.md): checking and
/// publishing a design, its versions, the server's own preview, and a report card's official PDF. Online only; the
/// drafts and the brand kit themselves travel as ordinary synced records.
class DesignsApi {
  DesignsApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/designs/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};
  String _id(String designId) => Uri.encodeComponent(designId);

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return Map<String, Object?>.from(data);
  }

  /// What still stops the draft [designId] from being published, as the server sees it now (the draft as last
  /// synced: send local changes first).
  Future<DesignCheck> check(SchoolMembership m, String designId) async =>
      DesignCheck.fromJson(_map(await _api.get('${_base(m)}${_id(designId)}/check/', query: _who(m))));

  /// Publishes the synced draft as a new version (the owner only). A draft that is not ready is refused with an
  /// [ApiException] whose [DesignCheck.fromRefusal] lists the problems.
  Future<DesignPublished> publish(SchoolMembership m, String designId) async {
    final data = _map(await _api.post('${_base(m)}${_id(designId)}/publish/', query: _who(m)));
    return DesignPublished(version: DesignVersion.fromJson(_map(data['version'])), created: data['created'] == true);
  }

  /// Every published version, newest first.
  Future<List<DesignVersion>> versions(SchoolMembership m, String designId) async {
    final data = _map(await _api.get('${_base(m)}${_id(designId)}/versions/', query: _who(m)));
    final list = data['versions'];
    return [if (list is List) for (final item in list.whereType<Map>()) DesignVersion.fromJson(Map<String, Object?>.from(item))];
  }

  /// The server's own PDF of [design] with a sample pupil and the school's look: exactly what it would print.
  Future<Uint8List> preview(SchoolMembership m, Map<String, Object?> design) async =>
      Uint8List.fromList(await _api.postBytes('${_base(m)}preview/', query: _who(m), body: {'design': design}));

  /// Exam sheets as one PDF, drawn by the server with the school's published design for [product] (an exam sheet
  /// product). [kind] is `blank` (one copy to photocopy; [sectionId] picks that section's design), `named` (a copy
  /// for every pupil on [classId]'s roster in [termId], [copies] each) or `extra` (the answer sheet's extra sheet).
  Future<Uint8List> sheetPdf(
    SchoolMembership m,
    String product, {
    String kind = 'blank',
    String? termId,
    String? classId,
    String? sectionId,
    String subject = '',
    int copies = 1,
  }) async =>
      Uint8List.fromList(await _api.getBytes(
        '${_base(m)}sheets/${Uri.encodeComponent(product)}/pdf/',
        query: {
          ..._who(m),
          'kind': kind,
          if (termId != null) 'termId': termId,
          if (classId != null) 'classId': classId,
          if (sectionId != null) 'section': sectionId,
          if (subject.trim().isNotEmpty) 'subject': subject.trim(),
          if (kind == 'named') 'copies': '$copies',
        },
        explainUnavailable: true,
      ));

  /// What printing these pupils' ID cards would do now (named by their registration ids): how many are their
  /// current cards already, how many change (their older cards stop being valid) and how many are new.
  Future<IdCardCheck> idCardCheck(SchoolMembership m, List<String> registrationIds) async => IdCardCheck.fromJson(
    _map(await _api.post('${_base(m)}id-cards/check/', query: _who(m), body: {'registrationIds': registrationIds})),
  );

  /// The pupils' ID cards, each with its own QR code, drawn by the server in each pupil's section's design: an A4
  /// [layout] `sheet` to cut out, or `single` (one side a page with bleed) for a card printer. [replace] gives lost
  /// cards' owners new ones and cancels the lost ones. At most [maxIdCardsAtOnce] a call.
  Future<IdCardsMade> idCardPdf(
    SchoolMembership m,
    List<String> registrationIds, {
    String layout = 'sheet',
    bool replace = false,
  }) async {
    final file = await _api.postFile(
      '${_base(m)}id-cards/pdf/',
      query: _who(m),
      body: {'registrationIds': registrationIds, 'layout': layout, if (replace) 'replace': true},
      timeout: const Duration(seconds: 90),
    );
    return IdCardsMade(
      pdf: Uint8List.fromList(file.bytes),
      cards: file.count('x-cards'),
      issued: file.count('x-cards-issued'),
      replaced: file.count('x-cards-replaced'),
      withoutPhoto: file.count('x-cards-without-photo'),
    );
  }

  /// A report card's official PDF: the school's issued copy, with its QR check, once the card is released.
  Future<Uint8List> reportCardPdf(SchoolMembership m, String cardId) async =>
      Uint8List.fromList(await _api.getBytes('${_base(m)}report-cards/${Uri.encodeComponent(cardId)}/pdf/', query: _who(m)));
}

class DesignProblem {
  const DesignProblem(this.code, this.message);

  final String code;
  final String message;
}

class DesignCheck {
  const DesignCheck({required this.ready, required this.problems});

  factory DesignCheck.fromJson(Map<String, Object?> json) =>
      DesignCheck(ready: json['ready'] == true, problems: _problems(json['problems']));

  /// The problems in a refused publish (422 `design_not_ready`), or null for any other refusal.
  static DesignCheck? fromRefusal(ApiException error) {
    final details = error.details;
    if (error.code != 'design_not_ready' || details is! Map) return null;
    return DesignCheck(ready: false, problems: _problems(details['problems']));
  }

  final bool ready;
  final List<DesignProblem> problems;

  static List<DesignProblem> _problems(Object? value) => [
        if (value is List)
          for (final item in value.whereType<Map>()) DesignProblem('${item['code'] ?? ''}', '${item['message'] ?? ''}'),
      ];
}

class DesignVersion {
  const DesignVersion({
    required this.designId,
    required this.section,
    required this.number,
    required this.checksum,
    required this.publishedByMembershipId,
    required this.publishedAt,
    this.design,
  });

  factory DesignVersion.fromJson(Map<String, Object?> json) => DesignVersion(
        designId: '${json['designId'] ?? ''}',
        section: json['section'] as String?,
        number: (json['version'] as num?)?.toInt() ?? 0,
        checksum: '${json['checksum'] ?? ''}',
        publishedByMembershipId: '${json['publishedByMembershipId'] ?? ''}',
        publishedAt: DateTime.tryParse('${json['publishedAt'] ?? ''}'),
        design: json['design'] is Map ? Map<String, Object?>.from(json['design']! as Map) : null,
      );

  final String designId;
  final String? section;
  final int number;
  final String checksum;
  final String publishedByMembershipId;
  final DateTime? publishedAt;
  final Map<String, Object?>? design;
}

class DesignPublished {
  const DesignPublished({required this.version, required this.created});

  final DesignVersion version;

  /// False when the draft was the same as the newest version, so nothing new was published.
  final bool created;
}

/// Hands the API to screens that need it. Absent when the app has no school server.
class DesignsScope extends InheritedWidget {
  const DesignsScope({super.key, required this.api, required super.child});

  final DesignsApi api;

  static DesignsApi? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<DesignsScope>()?.api;

  @override
  bool updateShouldNotify(DesignsScope oldWidget) => api != oldWidget.api;
}

/// What printing some pupils' ID cards would do now (apps/designs id_cards.check).
class IdCardCheck {
  const IdCardCheck({
    required this.cards,
    required this.same,
    required this.changed,
    required this.added,
    required this.withoutPhoto,
    required this.expiresOn,
  });

  factory IdCardCheck.fromJson(Map<String, Object?> json) {
    int number(String key) => (json[key] as num?)?.toInt() ?? 0;
    final dates = json['expiresOn'];
    return IdCardCheck(
      cards: number('cards'),
      same: number('same'),
      changed: number('changed'),
      added: number('new'),
      withoutPhoto: number('withoutPhoto'),
      expiresOn: [if (dates is List) for (final day in dates) '$day'],
    );
  }

  final int cards;

  /// Already the pupils' current cards: printing them again changes nothing.
  final int same;

  /// Something on the card changed: the pupil gets a new card and the old one says "replaced" when scanned.
  final int changed;

  /// Pupils who have no card yet.
  final int added;
  final int withoutPhoto;

  /// The dates the cards stop being valid (one a design).
  final List<String> expiresOn;
}

/// The ID cards the server drew, and what it did.
class IdCardsMade {
  const IdCardsMade({
    required this.pdf,
    required this.cards,
    required this.issued,
    required this.replaced,
    required this.withoutPhoto,
  });

  final Uint8List pdf;
  final int cards;

  /// New cards given out now (the rest were the pupils' current cards already).
  final int issued;

  /// Older cards that stopped being valid because of them.
  final int replaced;
  final int withoutPhoto;
}
