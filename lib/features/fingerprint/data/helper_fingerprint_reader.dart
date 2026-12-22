import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'fingerprint_reader.dart';

/// The open line to the reader maker's helper program on this computer.
abstract class HelperLink {
  Stream<Object?> get messages;
  void send(String text);
  Future<void> close();
}

typedef HelperConnector = Future<HelperLink> Function(Uri address);

/// What one message from the helper says. The helper numbers its messages ("workmsg"): the
/// reader maker's own web page for it is the only description there is.
@visibleForTesting
class HelperMessage {
  const HelperMessage({required this.code, this.result, this.data = '', this.text = ''});

  /// 1 open the reader first, 2 press, 3 lift, 5 finger read, 6 finger registered, 8 too slow,
  /// 9 match score, 15 reader reopened, 19 text (the serial number), 255 busy.
  final int code;

  /// `retmsg`: 1 or 0 for success, or the match score.
  final int? result;

  /// `data1`: a template, base64.
  final String data;

  /// `image`: a picture, or text such as the serial number.
  final String text;

  bool get succeeded => result == 1;

  static HelperMessage? parse(Object? raw) {
    if (raw is List<int>) raw = utf8.decode(raw, allowMalformed: true);
    if (raw is! String) return null;
    Map<String, Object?>? map;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) map = decoded.cast<String, Object?>();
    } on FormatException {
      map = _loose(raw);
    }
    if (map == null) return null;
    final code = _number(map['workmsg']);
    if (code == null) return null;
    return HelperMessage(
      code: code,
      result: _number(map['retmsg']),
      data: _text(map['data1']),
      text: _text(map['image']),
    );
  }

  static int? _number(Object? value) => switch (value) {
        final int number => number,
        final num number => number.toInt(),
        final String text => int.tryParse(text.trim()),
        _ => null,
      };

  static String _text(Object? value) {
    if (value is! String) return '';
    final trimmed = value.trim();
    return trimmed == 'null' ? '' : trimmed;
  }

  /// The maker's page reads the helper's messages with JavaScript's eval, so they may not be strict
  /// JSON (bare names, single quotes). Pick out the four fields that matter.
  static Map<String, Object?>? _loose(String raw) {
    final found = <String, Object?>{};
    for (final name in const ['workmsg', 'retmsg', 'data1', 'image']) {
      final match = RegExp('["\']?$name["\']?\\s*:\\s*(?:"([^"]*)"|\'([^\']*)\'|(-?\\d+))').firstMatch(raw);
      if (match == null) continue;
      found[name] = match.group(1) ?? match.group(2) ?? match.group(3);
    }
    return found.containsKey('workmsg') ? found : null;
  }
}

/// A reader plugged into this Windows computer, reached through the reader maker's helper program
/// (it listens on this computer only, at ws://127.0.0.1:21187/fps). Works in the Windows app and
/// in a browser on Windows. The helper has no way to stop a reading, so a stopped reading is left
/// to finish on its own and its answer thrown away.
class HelperFingerprintReader implements FingerprintReader {
  HelperFingerprintReader({
    HelperConnector? connect,
    FlutterSecureStorage? storage,
    bool? available,
    Uri? address,
    this.connectWait = const Duration(seconds: 4),
    this.answerWait = const Duration(seconds: 6),
  })  : _connector = connect ?? _webSocket,
        _storage = storage ?? const FlutterSecureStorage(),
        _available = available ?? defaultTargetPlatform == TargetPlatform.windows,
        _address = address ?? helperAddress;

  /// One for the whole app, so the reader stays connected while people move between screens.
  static final HelperFingerprintReader shared = HelperFingerprintReader();

  static final helperAddress = Uri.parse('ws://127.0.0.1:21187/fps');

  /// Where this computer keeps its own name for a reader that reports no serial number.
  static const computerIdKey = 'skulgen.fingerprint.computer_reader_id';

  static const noHelperMessage =
      'SkulGen could not reach the fingerprint reader program on this computer. Make sure the reader is '
      'plugged in and the reader program SkulGen supplied is installed and running, then try again. If the '
      'browser asks whether app.skulgen.com may use devices on this computer, choose Allow.';
  static const notPluggedInMessage =
      'The reader is not plugged into this computer. Plug it in, wait a moment, then connect it again.';
  static const lostMessage = 'The reader program on this computer stopped. Connect the reader again.';
  static const busyMessage =
      'The reader is still finishing the last reading. Press a finger on it once, or wait a moment, then try again.';

  final HelperConnector _connector;
  final FlutterSecureStorage _storage;
  final bool _available;
  final Uri _address;
  final Duration connectWait;
  final Duration answerWait;

  final _events = StreamController<ReaderEvent>.broadcast();
  HelperLink? _link;
  StreamSubscription<Object?>? _listening;
  ConnectedReader? _connected;

  /// Replies come back in the order commands were sent, with nothing to say which is which: each
  /// command waits its turn here.
  final _waiting = Queue<_Waiter>();
  _HelperReading? _reading;
  List<({String key, String template})> _loaded = const [];

  @override
  bool get available => _available;

  @override
  Stream<ReaderEvent> get events => _events.stream;

  @override
  Future<ReaderCapabilities> capabilities() async =>
      ReaderCapabilities(usb: false, bluetooth: false, computer: _available);

  @override
  Future<ConnectedReader?> status() async => _link == null ? null : _connected;

  @override
  Future<ConnectedReader> connectUsb() =>
      throw const ReaderException('unsupported', 'On a computer, connect the reader plugged into it.');

  @override
  Future<List<PairedDevice>> pairedBluetooth() async => const [];

  @override
  Future<ConnectedReader> connectBluetooth(String address) =>
      throw const ReaderException('unsupported', 'On a computer, connect the reader plugged into it.');

  // -- connecting ------------------------------------------------------------------------------

  @override
  Future<ConnectedReader> connectComputer() async {
    if (!_available) throw const ReaderException('unsupported', unavailableMessage);
    await _open();
    final opened = await _ask('{"cmd":"opendevice","data1":"","data2":""}', const {15, 1}, wait: answerWait);
    if (opened?.code == 1) {
      await _drop();
      throw const ReaderException('not_connected', notPluggedInMessage);
    }
    final serial = await _ask('{"cmd":"getsn","data1":"","data2":""}', const {19}, wait: answerWait);
    final fromSerial = readerIdFromSerial(serial?.text);
    if (opened != null && !opened.succeeded && fromSerial == null) {
      // The helper could not open a reader and none answered with its serial number.
      await _drop();
      throw const ReaderException('not_connected', notPluggedInMessage);
    }
    final id = fromSerial ?? await _computerId();
    final reader = ConnectedReader(readerId: id, kind: ReaderKind.computer, name: 'Reader on this computer');
    _connected = reader;
    return reader;
  }

  /// The reader's serial number in capitals, letters and digits, as the Android app names readers.
  /// Text that is not a serial (a message saying it failed) gives null.
  @visibleForTesting
  static String? readerIdFromSerial(String? text) {
    final tidy = (text ?? '').toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    if (tidy.length < 4 || !tidy.contains(RegExp('[0-9]'))) return null;
    if (tidy.contains('FAIL') || tidy.contains('ERR') || tidy.contains('NULL')) return null;
    return tidy.length > 29 ? tidy.substring(0, 29) : tidy;
  }

  /// A name this computer made up for its reader, kept so it is the same reader next time.
  Future<String> _computerId() async {
    String? kept;
    try {
      kept = await _storage.read(key: computerIdKey);
    } catch (_) {
      kept = null;
    }
    if (kept != null && RegExp(r'^PC[0-9A-F]{12}$').hasMatch(kept)) return kept;
    final random = Random.secure();
    final made = 'PC${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join().toUpperCase()}';
    try {
      await _storage.write(key: computerIdKey, value: made);
    } catch (_) {
      // Not kept: the reader gets a new name next time and takes a new place.
    }
    return made;
  }

  Future<void> _open() async {
    if (_link != null) return;
    final HelperLink link;
    try {
      link = await _connector(_address).timeout(connectWait);
    } catch (_) {
      throw const ReaderException('no_helper', noHelperMessage);
    }
    _link = link;
    _listening = link.messages.listen(
      _heard,
      onError: (_) => _lost(link),
      onDone: () => _lost(link),
      cancelOnError: true,
    );
  }

  /// Closes the line, and with it any answers still owed for readings nobody waits for.
  Future<void> _drop() async {
    final link = _link;
    _link = null;
    _reading = null;
    await _listening?.cancel();
    _listening = null;
    _failAll(const ReaderException('not_connected', lostMessage));
    if (link != null) {
      try {
        await link.close();
      } catch (_) {}
    }
  }

  void _lost(HelperLink link) {
    if (!identical(_link, link)) return;
    _link = null;
    _reading = null;
    _listening = null;
    _failAll(const ReaderException('not_connected', lostMessage));
    if (_connected != null) {
      _connected = null;
      _events.add(const ReaderEvent.disconnected(lostMessage));
    }
  }

  void _failAll(ReaderException error) {
    while (_waiting.isNotEmpty) {
      _waiting.removeFirst().fail(error);
    }
  }

  @override
  Future<void> disconnect() async {
    _connected = null;
    _loaded = const [];
    await _drop();
  }

  // -- messages --------------------------------------------------------------------------------

  void _heard(Object? raw) {
    final message = HelperMessage.parse(raw);
    if (message == null) return;
    switch (message.code) {
      case 2:
        final reading = _reading;
        final again = reading != null && reading.enrolling && reading.presses > 0;
        reading?.presses++;
        _events.add(ReaderEvent.prompt(again ? ReaderPrompt.again : ReaderPrompt.place));
        return;
      case 3:
        _events.add(const ReaderEvent.prompt(ReaderPrompt.lift));
        return;
      case 4 || 7 || 10 || 18:
        return; // Pictures of the finger: SkulGen keeps none.
    }
    for (final waiter in _waiting) {
      if (!waiter.codes.contains(message.code)) continue;
      _waiting.remove(waiter);
      if (identical(_reading, waiter)) _reading = null;
      waiter.answer(message);
      return;
    }
    if (message.code == 1 && _connected != null) {
      // Unplugged with nothing waiting.
      _connected = null;
      _events.add(const ReaderEvent.disconnected(notPluggedInMessage));
    }
  }

  /// Sends a command and waits for the answer it gets; null when none came in time.
  Future<HelperMessage?> _ask(String command, Set<int> codes, {Duration? wait}) async {
    final link = _link;
    if (link == null) throw const ReaderException('not_connected', lostMessage);
    final waiter = _Waiter(codes);
    _waiting.add(waiter);
    link.send(command);
    if (wait == null) return waiter.future;
    try {
      return await waiter.future.timeout(wait);
    } on TimeoutException {
      _waiting.remove(waiter);
      return null;
    }
  }

  // -- reading fingers -------------------------------------------------------------------------

  @override
  Future<String> enrol() => _read(enrolling: true, timeoutSeconds: 0);

  @override
  Future<String> capture({int timeoutSeconds = 30}) => _read(enrolling: false, timeoutSeconds: timeoutSeconds);

  Future<String> _read({required bool enrolling, required int timeoutSeconds}) async {
    if (_connected == null || _link == null) {
      throw const ReaderException('not_connected', 'Connect the reader first.');
    }
    final earlier = _reading;
    if (earlier != null && !earlier.abandoned) {
      throw const ReaderException('busy', busyMessage);
    }
    var reopened = false;
    while (true) {
      final reading = await _startReading(enrolling);
      final Future<HelperMessage> answer = reading.future;
      final HelperMessage message;
      try {
        message = timeoutSeconds > 0 ? await answer.timeout(Duration(seconds: timeoutSeconds + 5)) : await answer;
      } on TimeoutException {
        reading.abandon();
        throw const ReaderException('timeout', 'No finger was pressed in time.');
      }
      if (message.code == 1 && !reopened) {
        // The helper wants the reader opened again (plugged back in, or a fresh line): once.
        reopened = true;
        final again = await _ask('{"cmd":"opendevice","data1":"","data2":""}', const {15, 1}, wait: answerWait);
        if (again != null && again.code == 15 && again.succeeded) continue;
      }
      return _readResult(message, enrolling: enrolling);
    }
  }

  /// Sends the command for a reading, or takes over a stopped one still waiting for a finger.
  Future<_HelperReading> _startReading(bool enrolling) async {
    final earlier = _reading;
    if (earlier != null && earlier.abandoned && !enrolling && !earlier.enrolling) {
      return earlier..adopt();
    }
    if (earlier != null) {
      // Its answer must not be taken for this one's: start a fresh line to the helper.
      await _reconnect();
    }
    final link = _link;
    if (link == null) throw const ReaderException('not_connected', lostMessage);
    final reading = _HelperReading(enrolling: enrolling);
    _waiting.add(reading);
    _reading = reading;
    link.send(enrolling ? '{"cmd":"enrol","data1":"0","data2":"0"}' : '{"cmd":"capture","data1":"1","data2":"0"}');
    return reading;
  }

  String _readResult(HelperMessage message, {required bool enrolling}) {
    return switch (message.code) {
      5 || 6 when message.succeeded && message.data.isNotEmpty => message.data,
      8 => throw const ReaderException('timeout', 'No finger was pressed in time.'),
      255 => throw const ReaderException('busy', busyMessage),
      1 => throw _unplugged(),
      _ => throw ReaderException(
          'failed',
          enrolling
              ? 'The finger could not be registered. Press the same finger flat on the reader each time it asks.'
              : 'The finger could not be read. Try again.',
        ),
    };
  }

  ReaderException _unplugged() {
    if (_connected != null) {
      _connected = null;
      _events.add(const ReaderEvent.disconnected(notPluggedInMessage));
    }
    return const ReaderException('not_connected', notPluggedInMessage);
  }

  Future<void> _reconnect() async {
    final reader = _connected;
    await _drop();
    try {
      await _open();
    } on ReaderException {
      _connected = null;
      if (reader != null) _events.add(const ReaderEvent.disconnected(lostMessage));
      rethrow;
    }
    _connected = reader;
  }

  @override
  Future<void> cancel() async {
    final reading = _reading;
    if (reading != null && !reading.abandoned) reading.abandon();
  }

  // -- matching --------------------------------------------------------------------------------

  @override
  Future<int> load(List<({String key, String template})> templates) async {
    _loaded = [
      for (final item in templates)
        if (item.template.isNotEmpty) item,
    ];
    return _loaded.length;
  }

  /// How many match commands may wait for their answers at once.
  static const _window = 16;

  @override
  Future<ReaderMatch?> identify(String template) async {
    if (_loaded.isEmpty) return null;
    if (_link == null) throw const ReaderException('not_connected', lostMessage);
    final scores = List<int?>.filled(_loaded.length, null);
    final tries = List<int>.filled(_loaded.length, 0);
    final queue = Queue<int>.of(List.generate(_loaded.length, (index) => index));
    final inFlight = <Future<void>>{};
    var window = _window;
    final deadline = DateTime.now().add(Duration(milliseconds: 4000 + 40 * _loaded.length));

    Future<void> one(int index) async {
      final link = _link;
      if (link == null) throw const ReaderException('not_connected', lostMessage);
      final waiter = _Waiter(const {9, 255});
      _waiting.add(waiter);
      link.send(jsonEncode({'cmd': 'match', 'data1': _loaded[index].template, 'data2': template}));
      final remaining = deadline.difference(DateTime.now());
      final HelperMessage answer;
      try {
        answer = await waiter.future.timeout(remaining.isNegative ? Duration.zero : remaining);
      } on TimeoutException {
        _waiting.remove(waiter);
        throw const ReaderException('failed', 'The reader program took too long to compare the finger. Try again.');
      }
      if (answer.code == 255 && ++tries[index] < 5) {
        window = 1; // The helper wants one at a time.
        queue.add(index);
        return;
      }
      scores[index] = answer.code == 9 ? (answer.result ?? 0) : 0;
    }

    while (queue.isNotEmpty || inFlight.isNotEmpty) {
      while (queue.isNotEmpty && inFlight.length < window) {
        late final Future<void> running;
        running = one(queue.removeFirst()).whenComplete(() => inFlight.remove(running));
        inFlight.add(running);
      }
      if (inFlight.isEmpty) break;
      await Future.any(inFlight);
    }

    final best = <String, int>{};
    for (var index = 0; index < _loaded.length; index++) {
      final key = _loaded[index].key;
      final score = scores[index] ?? 0;
      if (score > (best[key] ?? -1)) best[key] = score;
    }
    final ranked = best.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return ReaderMatch(
      key: ranked.first.key,
      score: ranked.first.value,
      runnerUp: ranked.length > 1 ? ranked[1].value : 0,
      needed: computerScoreNeeded,
      margin: computerScoreMargin,
    );
  }
}

/// A command waiting for its answer.
class _Waiter {
  _Waiter(this.codes);

  final Set<int> codes;
  Completer<HelperMessage> _completer = Completer<HelperMessage>();

  Future<HelperMessage> get future => _completer.future;

  void answer(HelperMessage message) {
    if (!_completer.isCompleted) _completer.complete(message);
  }

  void fail(ReaderException error) {
    if (!_completer.isCompleted) _completer.completeError(error);
  }
}

/// A finger being read or registered. Stopped, it stays in line to swallow its own late answer.
class _HelperReading extends _Waiter {
  _HelperReading({required this.enrolling}) : super(enrolling ? const {6, 8, 255, 1} : const {5, 8, 255, 1});

  final bool enrolling;
  int presses = 0;
  bool abandoned = false;

  void abandon() {
    abandoned = true;
    fail(const ReaderException('cancelled', 'Stopped.'));
    // Nobody is listening for that error any more.
    future.ignore();
  }

  void adopt() {
    abandoned = false;
    presses = 0;
    _completer = Completer<HelperMessage>();
  }
}

Future<HelperLink> _webSocket(Uri address) async {
  final channel = WebSocketChannel.connect(address);
  await channel.ready;
  return _ChannelLink(channel);
}

class _ChannelLink implements HelperLink {
  _ChannelLink(this._channel);

  final WebSocketChannel _channel;

  @override
  Stream<Object?> get messages => _channel.stream;

  @override
  void send(String text) => _channel.sink.add(text);

  @override
  Future<void> close() => _channel.sink.close();
}

/// The reader this device uses: the Android app's own, or on Windows (app or browser) the reader
/// maker's helper program.
FingerprintReader defaultFingerprintReader() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return PlatformFingerprintReader();
  if (defaultTargetPlatform == TargetPlatform.windows) return HelperFingerprintReader.shared;
  return PlatformFingerprintReader();
}
