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
import '../domain/print_order.dart';
import '../domain/print_package.dart';

/// SkulGen Print orders on the school server (schoolOS_backend apps/printing, docs/contracts/print-orders.md). Online
/// only: the server counts, checks and prices every order, and says what the person may do with it.
class PrintOrdersApi {
  PrintOrdersApi({required ApiClient api, MediaApi? media, http.Client? storage})
      : _api = api,
        _media = media ?? MediaApi(api: api),
        _storage = storage;

  final ApiClient _api;
  final MediaApi _media;
  final http.Client? _storage;

  /// Where a transfer's proof of payment is kept (print.md 7), as the server names it.
  static const proofOwnerType = 'print_order_payment';
  static const proofCategory = 'print_payment_proof';
  static const proofMaxBytes = 10 * 1024 * 1024;

  /// A photo sent with a reported problem (a JPEG or PNG): only SkulGen staff open it.
  static const problemPhotoOwnerType = 'print_order_problem';
  static const problemPhotoCategory = 'print_problem_photo';
  static const problemPhotoMaxBytes = 8 * 1024 * 1024;

  String _base(SchoolMembership m) => 'schools/${m.schoolId}/printing/';
  Map<String, String> _who(SchoolMembership m) => {'membership': m.id};
  String _id(String id) => Uri.encodeComponent(id);

  Map<String, Object?> _map(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return Map<String, Object?>.from(data);
  }

  PrintOrder _order(Object? data) => PrintOrder.fromJson(_map(data));

  Future<List<PrintProduct>> products(SchoolMembership m) async {
    final list = _map(await _api.get('${_base(m)}products/', query: _who(m)))['products'];
    return [if (list is List) for (final item in list.whereType<Map>()) PrintProduct.fromJson(Map<String, Object?>.from(item))];
  }

  /// The school's SkulGen Print packages, the latest term first (SkulGen staff give them; the app only shows them).
  Future<List<PrintPackage>> packages(SchoolMembership m) async {
    final list = _map(await _api.get('${_base(m)}packages/', query: _who(m)))['packages'];
    return [if (list is List) for (final item in list.whereType<Map>()) PrintPackage.fromJson(Map<String, Object?>.from(item))];
  }

  /// The school's orders this person may see, newest first.
  Future<List<PrintOrder>> orders(SchoolMembership m) async {
    final list = _map(await _api.get('${_base(m)}orders/', query: _who(m)))['orders'];
    return [if (list is List) for (final item in list.whereType<Map>()) PrintOrder.fromJson(Map<String, Object?>.from(item))];
  }

  /// A new draft. The same [requestId] again returns the same order, so a second tap makes nothing new.
  Future<PrintOrder> create(
    SchoolMembership m, {
    required String requestId,
    required String product,
    required String termId,
    required List<String> classIds,
    Map<String, String> options = const {},
    bool rush = false,
    String note = '',
  }) async =>
      _order(await _api.post('${_base(m)}orders/', query: _who(m), body: {
        'requestId': requestId,
        'product': product,
        'termId': termId,
        'classIds': classIds,
        'options': options,
        'rush': rush,
        'note': note,
      }));

  /// A new exam sheet order (print.md 5): [sheetKind] `blank` or `extra` with a [quantity] (and the [section] whose
  /// design prints it), or `named` for the [classIds]' pupils that [termId], [copies] sets each, one for each of the
  /// class's subjects when [perSubject]. The server counts a named order and fills in a booklet's pages.
  Future<PrintOrder> createSheets(
    SchoolMembership m, {
    required String requestId,
    required String product,
    required String sheetKind,
    int? quantity,
    String section = '',
    String subject = '',
    String? termId,
    List<String>? classIds,
    bool perSubject = false,
    int copies = 1,
    Map<String, String> options = const {},
    bool rush = false,
    String note = '',
  }) async =>
      _order(await _api.post('${_base(m)}orders/', query: _who(m), body: {
        'requestId': requestId,
        'product': product,
        'sheetKind': sheetKind,
        if (sheetKind != 'named') ...{'quantity': quantity, 'section': section},
        if (sheetKind == 'named') ...{'termId': termId, 'classIds': classIds, 'perSubject': perSubject, 'copies': copies},
        if (subject.isNotEmpty && !perSubject) 'subject': subject,
        'options': options,
        'rush': rush,
        'note': note,
      }));

  /// How many exam sheets to order for these classes: pupils × subjects × [sheetsEach], plus the spare.
  Future<SheetSuggestion> sheetSuggestion(SchoolMembership m,
          {required String termId, required List<String> classIds, int sheetsEach = 1}) async =>
      SheetSuggestion.fromJson(_map(await _api.get('${_base(m)}sheets/suggestion/', query: {
        ..._who(m),
        'termId': termId,
        'classIds': classIds.join(','),
        'sheetsEach': '$sheetsEach',
      })));

  Future<PrintOrder> order(SchoolMembership m, String orderId) async =>
      _order(await _api.get('${_base(m)}orders/${_id(orderId)}/', query: _who(m)));

  Future<PrintOrder> _act(SchoolMembership m, String orderId, String action, [Map<String, Object?> body = const {}]) async =>
      _order(await _api.post('${_base(m)}orders/${_id(orderId)}/$action/', query: _who(m), body: body));

  /// Changes a draft. An exam sheet order may also change its [quantity] and [section] (blank), or its
  /// [perSubject] and [copies] (named), and the [subject].
  Future<PrintOrder> change(SchoolMembership m, String orderId,
          {List<String>? classIds,
          Map<String, String>? options,
          bool? rush,
          String? note,
          int? quantity,
          String? section,
          String? subject,
          bool? perSubject,
          int? copies}) =>
      _act(m, orderId, 'change', {
        if (classIds != null) 'classIds': classIds,
        if (options != null) 'options': options,
        if (rush != null) 'rush': rush,
        if (note != null) 'note': note,
        if (quantity != null) 'quantity': quantity,
        if (section != null) 'section': section,
        if (subject != null) 'subject': subject,
        if (perSubject != null) 'perSubject': perSubject,
        if (copies != null) 'copies': copies,
      });

  Future<PrintOrder> check(SchoolMembership m, String orderId) => _act(m, orderId, 'check');

  Future<PrintOrder> leaveOut(SchoolMembership m, String orderId, String studentId, String reason) =>
      _act(m, orderId, 'leave-out', {'studentId': studentId, 'reason': reason});

  Future<PrintOrder> include(SchoolMembership m, String orderId, String studentId) =>
      _act(m, orderId, 'include', {'studentId': studentId});

  Future<PrintOrder> submit(SchoolMembership m, String orderId) => _act(m, orderId, 'submit');

  Future<PrintOrder> returnToDraft(SchoolMembership m, String orderId, {String reason = ''}) =>
      _act(m, orderId, 'return', {'reason': reason});

  /// Approves the files and the price the person saw. A different price now is refused (`price_changed`).
  Future<PrintOrder> approve(SchoolMembership m, String orderId, int expectedTotalMinor) =>
      _act(m, orderId, 'approve', {'expectedTotalMinor': expectedTotalMinor});

  Future<PrintOrder> withdrawApproval(SchoolMembership m, String orderId, {String reason = ''}) =>
      _act(m, orderId, 'withdraw-approval', {'reason': reason});

  Future<PrintOrder> cancel(SchoolMembership m, String orderId, String reason) =>
      _act(m, orderId, 'cancel', {'reason': reason});

  Future<PrintOrder> confirmDelivery(SchoolMembership m, String orderId, {String note = ''}) =>
      _act(m, orderId, 'confirm-delivery', {'note': note});

  Future<PrintOrder> reportProblem(SchoolMembership m, String orderId,
          {required String kind, required String description, String? photoAssetId}) =>
      _act(m, orderId, 'report-problem', {
        'kind': kind,
        'description': description,
        if (photoAssetId != null) 'photoAssetId': photoAssetId,
      });

  /// Reprints what the school got wrong itself, at the normal price: a new draft linked to this order, which this
  /// answers with. [studentIds] for cards and named sheets, or [quantity] for blank and extra sheets. The same
  /// [requestId] again makes no second reprint. The printer's mistakes are reported as a problem: SkulGen reprints
  /// those free.
  Future<PrintOrder> reprint(SchoolMembership m, String orderId,
          {required String requestId, List<String> studentIds = const [], int? quantity, String note = ''}) =>
      _act(m, orderId, 'reprint', {
        'requestId': requestId,
        if (quantity != null) 'quantity': quantity else 'studentIds': studentIds,
        if (note.isNotEmpty) 'note': note,
      });

  /// One of the order's files, as a PDF.
  Future<Uint8List> file(SchoolMembership m, String orderId, String fileId) async =>
      Uint8List.fromList(await _api.getBytes('${_base(m)}orders/${_id(orderId)}/files/${_id(fileId)}/', query: _who(m)));

  /// Starts paying: online (`paystack`, the answer's [PrintOrder.startedPayment] has the checkout to open) or by
  /// `transfer` with a proof already uploaded ([uploadProof]). The server sets the amount; [part] is `deposit` or
  /// `full`, or left out for what is due.
  Future<PrintOrder> pay(SchoolMembership m, String orderId,
          {required String method, String? part, String? proofAssetId, String note = ''}) async =>
      _order(await _api.post('${_base(m)}orders/${_id(orderId)}/pay/', query: _who(m), body: {
        'method': method,
        if (part != null) 'part': part,
        if (proofAssetId != null) 'proofAssetId': proofAssetId,
        if (note.isNotEmpty) 'note': note,
      }));

  /// After the payer comes back from Paystack: the server asks Paystack whether it was paid.
  Future<PrintOrder> checkPayment(SchoolMembership m, String orderId, String paymentId) async =>
      _order(await _api.post('${_base(m)}orders/${_id(orderId)}/payments/${_id(paymentId)}/check/', query: _who(m)));

  /// Sends a transfer's proof (a PDF, JPEG or PNG) to the server now and returns its asset id, for [pay].
  Future<String> uploadProof(SchoolMembership m, String orderId,
          {required Uint8List bytes, required String fileName, required String mimeType}) =>
      _upload(m, orderId, proofOwnerType, proofCategory, bytes: bytes, fileName: fileName, mimeType: mimeType);

  /// Sends a problem's photo (a JPEG or PNG) to the server now and returns its asset id, for [reportProblem].
  Future<String> uploadProblemPhoto(SchoolMembership m, String orderId,
          {required Uint8List bytes, required String fileName, required String mimeType}) =>
      _upload(m, orderId, problemPhotoOwnerType, problemPhotoCategory,
          bytes: bytes, fileName: fileName, mimeType: mimeType);

  Future<String> _upload(SchoolMembership m, String orderId, String ownerType, String category,
      {required Uint8List bytes, required String fileName, required String mimeType}) async {
    final (asset, instructions) = await _media.initiate(
      m,
      ownerType: ownerType,
      ownerId: orderId,
      category: category,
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

  /// An object-storage address needs no SkulGen token, so it is never sent through [ApiClient].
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

/// The proof's type from its first bytes, or null when it is not a PDF, JPEG or PNG.
String? proofMimeType(Uint8List bytes) {
  if (bytes.length >= 4 && bytes[0] == 0x25 && bytes[1] == 0x50 && bytes[2] == 0x44 && bytes[3] == 0x46) return 'application/pdf';
  if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'image/jpeg';
  if (bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47) return 'image/png';
  return null;
}

/// Hands the API to the print order screens. Absent when the app has no school server.
class PrintOrdersScope extends InheritedWidget {
  const PrintOrdersScope({super.key, required this.api, required super.child});

  final PrintOrdersApi api;

  static PrintOrdersApi? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PrintOrdersScope>()?.api;

  @override
  bool updateShouldNotify(PrintOrdersScope oldWidget) => api != oldWidget.api;
}
