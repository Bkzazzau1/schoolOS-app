import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../../../core/media/media_api.dart';
import '../../../core/media/media_models.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/paper_document.dart';
import '../domain/paper_models.dart';

/// Question papers on the school server (schoolOS_backend apps/papers, docs/contracts/question-papers.md). Online only:
/// papers are kept on the server, sealed, and reach this device only while someone has one open.
class PapersApi {
  PapersApi({required ApiClient api, MediaApi? media, http.Client? storage})
      : _api = api,
        _media = media ?? MediaApi(api: api),
        _storage = storage;

  final ApiClient _api;
  final MediaApi _media;
  final http.Client? _storage;

  static const pictureOwnerType = 'question_paper';
  static const pictureCategory = 'question_picture';
  static const pictureMaxBytes = 8 * 1024 * 1024;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/papers/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};
  String _id(String id) => Uri.encodeComponent(id);

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return Map<String, Object?>.from(data);
  }

  PaperDetail _paper(Object? data) => PaperDetail.fromJson(_map(data));

  Future<PaperChoices> choices(SchoolMembership m) async =>
      PaperChoices.fromJson(_map(await _api.get('${_base(m)}choices/', query: _who(m))));

  /// `mine`, `review` or `approved`.
  Future<List<PaperSummary>> papers(SchoolMembership m, String view) async {
    final list = _map(await _api.get(_base(m), query: {..._who(m), 'view': view}))['papers'];
    return [
      if (list is List)
        for (final item in list.whereType<Map>()) PaperSummary.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  /// A new draft. The same [requestId] again returns the same paper.
  Future<PaperDetail> create(
    SchoolMembership m, {
    required String requestId,
    required String classSubjectId,
    required String termId,
    required String kind,
    String title = '',
    int minutes = 60,
    PaperDocument? document,
  }) async =>
      _paper(await _api.post(_base(m), query: _who(m), body: {
        'requestId': requestId,
        'classSubjectId': classSubjectId,
        'termId': termId,
        'kind': kind,
        'title': title,
        'minutes': minutes,
        if (document != null) 'content': document.toJson(),
      }));

  Future<PaperDetail> paper(SchoolMembership m, String paperId) async =>
      _paper(await _api.get('${_base(m)}${_id(paperId)}/', query: _who(m)));

  Future<Object?> _act(SchoolMembership m, String paperId, String action, [Map<String, Object?> body = const {}]) =>
      _api.post('${_base(m)}${_id(paperId)}/$action/', query: _who(m), body: body);

  Future<PaperDetail> save(
    SchoolMembership m,
    String paperId, {
    required int version,
    PaperDocument? document,
    String? kind,
    String? title,
    int? minutes,
    String? instructions,
    String? examDate,
    bool clearExamDate = false,
    bool? largeType,
  }) async =>
      _paper(await _act(m, paperId, 'save', {
        'version': version,
        if (document != null) 'content': document.toJson(),
        if (kind != null) 'kind': kind,
        if (title != null) 'title': title,
        if (minutes != null) 'minutes': minutes,
        if (instructions != null) 'instructions': instructions,
        if (examDate != null || clearExamDate) 'examDate': clearExamDate ? null : examDate,
        if (largeType != null) 'largeType': largeType,
      }));

  Future<PaperDetail> submit(SchoolMembership m, String paperId, int version) async =>
      _paper(await _act(m, paperId, 'submit', {'version': version}));

  Future<PaperDetail> withdraw(SchoolMembership m, String paperId) async => _paper(await _act(m, paperId, 'withdraw'));

  Future<PaperDetail> approve(SchoolMembership m, String paperId, int version) async =>
      _paper(await _act(m, paperId, 'approve', {'version': version}));

  /// Send it back to its teacher. The reviewer no longer sees a draft, so nothing comes back but where it went.
  Future<void> returnPaper(SchoolMembership m, String paperId, int version, String reason) async =>
      _act(m, paperId, 'return', {'version': version, 'reason': reason});

  /// Back to a draft. Null when this person (a reviewer) no longer sees it.
  Future<PaperDetail?> reopen(SchoolMembership m, String paperId, {String reason = ''}) async {
    final data = _map(await _act(m, paperId, 'reopen', {'reason': reason}));
    return data.containsKey('content') ? PaperDetail.fromJson(data) : null;
  }

  Future<void> discard(SchoolMembership m, String paperId) async => _act(m, paperId, 'discard');

  /// `paper` or `scheme`.
  /// An approved paper's objective answer sheet (the school's objective sheet design with the section's questions
  /// and options): `blank` to photocopy, or `named` for every pupil of the class (the owner, the administrator and
  /// the principal). [section] is the section's place in the paper.
  Future<Uint8List> answerSheet(SchoolMembership m, String paperId, {String kind = 'blank', int? section}) async =>
      Uint8List.fromList(await _api.getBytes(
        '${_base(m)}${_id(paperId)}/answer-sheet/',
        query: {..._who(m), 'kind': kind, if (section != null) 'section': '$section'},
        explainUnavailable: true,
      ));

  Future<Uint8List> pdf(SchoolMembership m, String paperId, String part) async => Uint8List.fromList(
        await _api.getBytes('${_base(m)}${_id(paperId)}/pdf/', query: {..._who(m), 'part': part}, explainUnavailable: true),
      );

  Future<List<BankQuestion>> bank(
    SchoolMembership m, {
    String? subjectId,
    String? classId,
    String? topicId,
    String? type,
    String words = '',
  }) async {
    final list = _map(await _api.get('${_base(m)}bank/', query: {
      ..._who(m),
      if (subjectId != null && subjectId.isNotEmpty) 'subjectId': subjectId,
      if (classId != null && classId.isNotEmpty) 'classId': classId,
      if (topicId != null && topicId.isNotEmpty) 'topicId': topicId,
      if (type != null && type.isNotEmpty) 'type': type,
      if (words.trim().isNotEmpty) 'q': words.trim(),
    }))['questions'];
    return [
      if (list is List)
        for (final item in list.whereType<Map>()) BankQuestion.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  Future<Uint8List> bankPicture(SchoolMembership m, String bankId, String assetId) async => Uint8List.fromList(
        await _api.getBytes('${_base(m)}bank/${_id(bankId)}/pictures/${_id(assetId)}/', query: _who(m)),
      );

  /// A picture of a paper, to show in the editor and preview.
  Future<Uint8List> picture(SchoolMembership m, String assetId) async {
    final info = await _media.downloadInfo(m, assetId);
    if (info.mode == 'stream') return Uint8List.fromList(await _media.streamBytes(m, info.url));
    final client = _storage ?? http.Client();
    try {
      final response = await client.get(Uri.parse(info.url)).timeout(const Duration(seconds: 60));
      if (response.statusCode != 200) throw ApiOfflineException('The picture could not be fetched (${response.statusCode}).');
      return response.bodyBytes;
    } on TimeoutException {
      throw const ApiOfflineException('The picture took too long to arrive.');
    } finally {
      if (_storage == null) client.close();
    }
  }

  /// Sends a picture (JPEG or PNG) for this paper and returns its file id, for a question's `picture.asset`.
  Future<String> uploadPicture(SchoolMembership m, String paperId,
      {required Uint8List bytes, required String fileName, required String mimeType}) async {
    final (asset, instructions) = await _media.initiate(
      m,
      ownerType: pictureOwnerType,
      ownerId: paperId,
      category: pictureCategory,
      fileName: fileName,
      mimeType: mimeType,
      byteSize: bytes.length,
      sha256: sha256.convert(bytes).toString(),
    );
    switch (instructions.mode) {
      case 'direct':
        await _media.uploadDirect(instructions, bytes, mimeType: mimeType);
      case 'presigned_put':
        await _putPresigned(instructions, bytes, mimeType);
      default:
        throw ApiException(500, 'The server asked for an upload this app does not know (${instructions.mode}).');
    }
    return (await _media.complete(m, asset.id)).id;
  }

  Future<void> _putPresigned(MediaUploadInstructions instructions, List<int> bytes, String mimeType) async {
    final headers = instructions.headers.isNotEmpty ? instructions.headers : {'Content-Type': mimeType};
    final client = _storage ?? http.Client();
    try {
      final response = await client
          .put(Uri.parse(instructions.uploadUrl), headers: headers, body: bytes)
          .timeout(const Duration(seconds: 90));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiOfflineException('The storage provider did not accept the file (${response.statusCode}).');
      }
    } on TimeoutException {
      throw const ApiOfflineException('The storage provider took too long to answer.');
    } finally {
      if (_storage == null) client.close();
    }
  }
}

/// The picture's type from its first bytes, or null when it is not a JPEG or PNG.
String? pictureMimeType(Uint8List bytes) {
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  if (bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return 'image/png';
  return null;
}

/// Something that went wrong with a paper, in words to show; [problems] when the server listed what is missing.
({String message, List<String> problems}) paperError(Object error) {
  if (error is ApiException) {
    final details = error.details;
    final problems = details is Map && details['problems'] is List
        ? [for (final p in details['problems'] as List) if (p is String) p]
        : const <String>[];
    return (message: error.message, problems: problems);
  }
  if (error is ApiOfflineException) {
    return (
      message: error.message == const ApiOfflineException().message
          ? 'No connection. Papers need the internet: try again when online.'
          : error.message,
      problems: const <String>[],
    );
  }
  return (message: error.toString(), problems: const []);
}

/// Hands the API to the question paper screens. Absent when the app has no school server.
class PapersScope extends InheritedWidget {
  const PapersScope({super.key, required this.api, required super.child});

  final PapersApi api;

  static PapersApi? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<PapersScope>()?.api;

  @override
  bool updateShouldNotify(PapersScope oldWidget) => api != oldWidget.api;
}
