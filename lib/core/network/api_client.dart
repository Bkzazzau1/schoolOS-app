import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/token_store.dart';
import 'api_config.dart';
import 'api_exceptions.dart';

/// Talks to the SkulGen backend: JSON in, JSON out, the signed-in person's
/// token attached, and an expired token renewed once, quietly.
///
/// It only throws three things, so callers can react to what matters:
/// [ApiOfflineException] (try again later), [SessionExpiredException] (sign in
/// again) and [ApiException] (the server said no, with words to show). An
/// [UpdateRequiredException] is an [ApiException] too, and is also handed to
/// [onUpdateRequired] so the whole app can show "Update SkulGen".
class ApiClient {
  ApiClient({
    required ApiConfig config,
    required TokenStore tokens,
    http.Client? httpClient,
    this.timeout = const Duration(seconds: 20),
    this.clientHeaders = const {},
    this.onUpdateRequired,
  })  : _config = config,
        _tokens = tokens,
        _http = httpClient ?? http.Client();

  final ApiConfig _config;
  final TokenStore _tokens;
  final http.Client _http;
  final Duration timeout;

  /// Sent with every call: which build of the app this is (AppBuild.headers).
  final Map<String, String> clientHeaders;

  /// Told whenever the server refuses this build because a newer one is released.
  final void Function(UpdateRequiredException error)? onUpdateRequired;

  Future<bool>? _refreshing;

  Future<Object?> get(String path, {Map<String, String>? query, bool authenticated = true}) =>
      _send('GET', path, query: query, authenticated: authenticated);

  Future<Object?> post(
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authenticated = true,
  }) => _send('POST', path, query: query, body: body, authenticated: authenticated);

  Future<Object?> put(String path, {Object? body, Map<String, String>? query}) =>
      _send('PUT', path, query: query, body: body);

  Future<Object?> patch(String path, {Object? body, Map<String, String>? query}) =>
      _send('PATCH', path, query: query, body: body);

  /// A file (a PDF, a spreadsheet) rather than JSON. Signed in and refused exactly like every other call.
  ///
  /// With [explainUnavailable], a 503 that says why (`{"code", "message"}`, such as a server that cannot draw maths
  /// yet) is an [ApiException] with the server's words, not the usual "try again shortly": for a file that will not
  /// come however often it is asked for.
  Future<List<int>> getBytes(String path, {Map<String, String>? query, bool explainUnavailable = false}) async {
    final response = await _exchange('GET', path, query: query, accept: '*/*');
    if (response.statusCode >= 200 && response.statusCode < 300) return response.bodyBytes;
    if (explainUnavailable) _explainUnavailable(response);
    _decode(response); // throws the server's own words
    throw const ApiOfflineException('The file could not be downloaded.');
  }

  /// A 503 that says why (`{"code", "message"}`) as an [ApiException] with the server's words.
  void _explainUnavailable(http.Response response) {
    if (response.statusCode != 503) return;
    Object? data;
    try {
      data = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      data = null;
    }
    final code = _codeFrom(data);
    if (code != null) throw ApiException(503, _messageFrom(data, 503), code: code, details: data);
  }

  /// A file the server makes from what is sent (a design's PDF preview): JSON in, the file's bytes out. Signed in
  /// and refused exactly like every other call.
  Future<List<int>> postBytes(String path, {Object? body, Map<String, String>? query}) async {
    final response = await _exchange('POST', path, query: query, body: body ?? const {}, accept: '*/*');
    if (response.statusCode >= 200 && response.statusCode < 300) return response.bodyBytes;
    _decode(response); // throws the server's own words
    throw const ApiOfflineException('The file could not be made.');
  }

  /// [postBytes], with the response's headers too (what the server says it made), and waiting up to [timeout] for a
  /// file that takes the server a while to draw. A 503 that says why is explained as in [getBytes].
  Future<ApiFile> postFile(String path, {Object? body, Map<String, String>? query, Duration? timeout}) async {
    final response = await _exchange(
      'POST',
      path,
      query: query,
      body: body ?? const {},
      accept: '*/*',
      timeout: timeout,
    );
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return ApiFile(response.bodyBytes, response.headers);
    }
    _explainUnavailable(response);
    _decode(response); // throws the server's own words
    throw const ApiOfflineException('The file could not be made.');
  }

  /// PUTs raw bytes rather than JSON - local/dev media storage's own direct-upload address only. Object storage
  /// is written to straight from the device with its own address and no bearer token at all; this client is
  /// never involved in that call - see MediaUploadQueue.
  Future<void> putBytes(String path, List<int> bytes, {required String mimeType}) async {
    _decode(await _exchange('PUT', path, body: bytes, contentType: mimeType));
  }

  Future<Object?> delete(String path, {Map<String, String>? query}) =>
      _send('DELETE', path, query: query);

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authenticated = true,
  }) async => _decode(await _exchange(method, path, query: query, body: body, authenticated: authenticated));

  Future<http.Response> _exchange(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool authenticated = true,
    String accept = 'application/json',
    String? contentType,
    Duration? timeout,
  }) async {
    var response = await _request(method, path, query, body, authenticated, accept, contentType, timeout);
    if (response.statusCode == 401 && authenticated) {
      if (await _refreshOnce()) {
        response = await _request(method, path, query, body, authenticated, accept, contentType, timeout);
      }
      if (response.statusCode == 401) {
        await _tokens.clear();
        throw const SessionExpiredException();
      }
    }
    return response;
  }

  Future<http.Response> _request(
    String method,
    String path,
    Map<String, String>? query,
    Object? body,
    bool authenticated, [
    String accept = 'application/json',
    String? contentType,
    Duration? wait,
  ]) async {
    final rawBytes = body is List<int>;
    final headers = <String, String>{
      ...clientHeaders,
      'Accept': accept,
      if (body != null) 'Content-Type': contentType ?? (rawBytes ? 'application/octet-stream' : 'application/json'),
    };
    if (authenticated) {
      final tokens = await _tokens.read();
      if (tokens == null) throw const SessionExpiredException();
      headers['Authorization'] = 'Bearer ${tokens.access}';
    }
    final uri = _config.uri(path, query);
    try {
      final Object encoded = rawBytes ? body : jsonEncode(body ?? const {});
      final future = switch (method) {
        'GET' => _http.get(uri, headers: headers),
        'DELETE' => _http.delete(uri, headers: headers),
        'PUT' => _http.put(uri, headers: headers, body: encoded),
        'PATCH' => _http.patch(uri, headers: headers, body: encoded),
        _ => _http.post(uri, headers: headers, body: encoded),
      };
      return await future.timeout(wait ?? timeout);
    } on TimeoutException {
      throw const ApiOfflineException('The server took too long to answer.');
    } on SocketException {
      throw const ApiOfflineException();
    } on http.ClientException {
      throw const ApiOfflineException();
    }
  }

  /// One refresh at a time, however many requests found the token expired.
  Future<bool> _refreshOnce() => _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<bool> _refresh() async {
    final tokens = await _tokens.read();
    if (tokens == null) return false;
    try {
      final response = await _request('POST', 'auth/token/refresh/', null, {'refresh': tokens.refresh}, false);
      // An out-of-date build must not end in "sign in again": say "update" instead.
      if (response.statusCode == 426) _decode(response);
      if (response.statusCode != 200) return false;
      final data = jsonDecode(response.body);
      if (data is! Map || data['access'] is! String) return false;
      // The server may rotate the refresh token; keep whichever is newest.
      await _tokens.write(tokens.withAccess(data['access'] as String, newRefresh: data['refresh'] as String?));
      return true;
    } on ApiOfflineException {
      rethrow;
    } on FormatException {
      return false;
    }
  }

  Object? _decode(http.Response response) {
    Object? data;
    if (response.body.isNotEmpty) {
      try {
        data = jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        data = null;
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return data;
    if (response.statusCode == 426 && data is Map && data['code'] == 'update_required') {
      final error = UpdateRequiredException(
        _messageFrom(data, 426),
        latestBuild: data['latestBuild'] is int ? data['latestBuild'] as int : 0,
        downloadUrl: data['downloadUrl'] is String ? data['downloadUrl'] as String : '',
      );
      onUpdateRequired?.call(error);
      throw error;
    }
    if (response.statusCode >= 500) {
      throw const ApiOfflineException('The server had a problem. Please try again shortly.');
    }
    throw ApiException(response.statusCode, _messageFrom(data, response.statusCode), code: _codeFrom(data), details: data);
  }

  static String? _codeFrom(Object? data) => data is Map && data['code'] is String ? data['code'] as String : null;

  /// The server's own words where it gave them (they are written for people).
  static String _messageFrom(Object? data, int status) {
    if (data is Map) {
      for (final key in ['message', 'detail']) {
        if (data[key] is String && (data[key] as String).isNotEmpty) return data[key] as String;
      }
      // Validation errors: {"field": ["problem", ...]}
      final problems = <String>[];
      for (final value in data.values) {
        if (value is List) problems.addAll(value.whereType<String>());
        if (value is String) problems.add(value);
      }
      if (problems.isNotEmpty) return problems.join(' ');
    }
    return switch (status) {
      401 => 'Please sign in again.',
      403 => 'You do not have access to this.',
      404 => 'That was not found.',
      429 => 'Too many attempts. Please wait a moment and try again.',
      _ => 'Something went wrong (error $status).',
    };
  }
}

/// A file from the server, with what its headers say about it.
class ApiFile {
  const ApiFile(this.bytes, this.headers);

  final List<int> bytes;

  /// Header names in lower case, as package:http gives them.
  final Map<String, String> headers;

  int count(String header) => int.tryParse(headers[header.toLowerCase()] ?? '') ?? 0;
}
