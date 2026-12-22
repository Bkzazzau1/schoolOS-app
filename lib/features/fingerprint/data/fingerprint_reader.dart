import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How a reader is attached: to an Android phone or tablet (USB or Bluetooth), or to a Windows
/// computer through the reader maker's helper program.
enum ReaderKind {
  usb('usb', 'USB'),
  bluetooth('bluetooth', 'Bluetooth'),
  computer('pc', 'Computer');

  const ReaderKind(this.wire, this.label);

  final String wire;
  final String label;

  static ReaderKind? fromWire(Object? value) => values.where((kind) => kind.wire == value).firstOrNull;
}

/// The reader connected right now.
class ConnectedReader {
  const ConnectedReader({required this.readerId, required this.kind, required this.name});

  /// The reader's own id as SkulGen keeps it: letters and digits.
  final String readerId;
  final ReaderKind kind;
  final String name;

  static ConnectedReader? maybeFromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['readerId'];
    final kind = ReaderKind.fromWire(raw['kind']);
    if (id is! String || id.isEmpty || kind == null) return null;
    return ConnectedReader(readerId: id, kind: kind, name: raw['name'] as String? ?? kind.label);
  }
}

/// A Bluetooth device already paired with this phone or tablet in its settings.
class PairedDevice {
  const PairedDevice({required this.name, required this.address});

  final String name;
  final String address;
}

/// What this device can attach.
class ReaderCapabilities {
  const ReaderCapabilities({required this.usb, required this.bluetooth, this.computer = false});

  static const none = ReaderCapabilities(usb: false, bluetooth: false);

  final bool usb;
  final bool bluetooth;

  /// A reader plugged into this Windows computer, through the reader maker's helper program.
  final bool computer;

  bool get any => usb || bluetooth || computer;
}

/// What the reader wants the person to do now.
enum ReaderPrompt {
  place('Place the finger flat on the reader.'),
  lift('Lift the finger off the reader.'),
  again('Place the same finger on the reader again.'),
  pressUntilDone('Press the finger on the reader each time it asks, until it beeps to say it is done.');

  const ReaderPrompt(this.words);

  final String words;

  static ReaderPrompt? fromWire(Object? value) => switch (value) {
        'place' => ReaderPrompt.place,
        'lift' => ReaderPrompt.lift,
        'again' => ReaderPrompt.again,
        'press_until_done' => ReaderPrompt.pressUntilDone,
        _ => null,
      };
}

/// Something the reader said by itself: a prompt, or that it went away.
class ReaderEvent {
  const ReaderEvent.prompt(ReaderPrompt this.prompt)
      : disconnected = false,
        message = '';
  const ReaderEvent.disconnected(this.message)
      : prompt = null,
        disconnected = true;

  final ReaderPrompt? prompt;
  final bool disconnected;
  final String message;
}

/// The best match among the fingerprints loaded into the reader's matcher.
class ReaderMatch {
  const ReaderMatch({
    required this.key,
    required this.score,
    required this.runnerUp,
    this.needed = matchScoreNeeded,
    this.margin = matchScoreMargin,
  });

  /// The person's key: `student:<code>` or `staff:<membership id>`.
  final String key;
  final int score;

  /// The best score of anybody else: a close second means the reader is not sure.
  final int runnerUp;

  /// The score this reader's matcher needs to call it the same finger, and the lead over anybody
  /// else it needs to be sure. Each matcher scores on its own scale.
  final int needed;
  final int margin;

  /// Somebody scored high enough, but not clearly ahead of the next person.
  bool get isUnsure => score >= needed && !isConfident;
}

/// The Android matcher's scores: above this it is the same finger (the reader maker's guide).
const int matchScoreNeeded = 100;

/// A second person scoring within this of the best leaves the reader unsure.
const int matchScoreMargin = 20;

/// The Windows helper's scores run lower: the maker's own page for it calls 60 a match.
const int computerScoreNeeded = 60;
const int computerScoreMargin = 15;

extension ReaderMatchVerdict on ReaderMatch {
  bool get isConfident => score >= needed && score - runnerUp >= margin;
}

/// The reader said no, in words to show the person, with a code to act on.
class ReaderException implements Exception {
  const ReaderException(this.code, this.message);

  final String code;
  final String message;

  bool get wasCancelled => code == 'cancelled';
  bool get isDisconnected => code == 'not_connected';

  @override
  String toString() => message;
}

/// The school's fingerprint reader, as the app uses it.
abstract class FingerprintReader {
  /// Whether this build of the app can use a reader at all (the Android app can).
  bool get available;

  Stream<ReaderEvent> get events;

  Future<ReaderCapabilities> capabilities();

  /// The reader connected now, if any.
  Future<ConnectedReader?> status();

  Future<ConnectedReader> connectUsb();

  Future<List<PairedDevice>> pairedBluetooth();

  Future<ConnectedReader> connectBluetooth(String address);

  /// A reader plugged into this Windows computer, through the reader maker's helper program.
  Future<ConnectedReader> connectComputer();

  Future<void> disconnect();

  /// Registers a finger: the person presses it more than once. Returns the reader's
  /// reference template, base64.
  Future<String> enrol();

  /// Reads one finger. Returns its template, base64. [timeoutSeconds] 0 waits until cancelled.
  Future<String> capture({int timeoutSeconds = 30});

  /// Stops whatever the reader is waiting for.
  Future<void> cancel();

  /// Gives the matcher the school's registered fingers. Returns how many it took.
  Future<int> load(List<({String key, String template})> templates);

  /// The best match for a finger just read, or null when nothing is loaded.
  Future<ReaderMatch?> identify(String template);
}

/// The reader through the Android app's own code (MainActivity's FingerprintReaderPlugin).
class PlatformFingerprintReader implements FingerprintReader {
  PlatformFingerprintReader({MethodChannel? channel, EventChannel? eventChannel})
      : _channel = channel ?? const MethodChannel('skulgen/fingerprint_reader'),
        _eventChannel = eventChannel ?? const EventChannel('skulgen/fingerprint_reader/events');

  final MethodChannel _channel;
  final EventChannel _eventChannel;
  Stream<ReaderEvent>? _events;

  @override
  bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<ReaderEvent> get events => _events ??= _eventChannel
      .receiveBroadcastStream()
      .map<ReaderEvent?>((raw) {
        if (raw is! Map) return null;
        if (raw['type'] == 'disconnected') return ReaderEvent.disconnected(raw['message'] as String? ?? '');
        final prompt = ReaderPrompt.fromWire(raw['prompt']);
        return prompt == null ? null : ReaderEvent.prompt(prompt);
      })
      .where((event) => event != null)
      .cast<ReaderEvent>()
      .asBroadcastStream();

  Future<T?> _call<T>(String method, [Map<String, Object?>? arguments]) async {
    if (!available) throw const ReaderException('unsupported', unavailableMessage);
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw ReaderException(error.code, error.message ?? 'The reader did not work. Try again.');
    } on MissingPluginException {
      throw const ReaderException('unsupported', unavailableMessage);
    }
  }

  ConnectedReader _reader(Object? raw) =>
      ConnectedReader.maybeFromMap(raw) ?? (throw const ReaderException('failed', 'The reader did not say who it is.'));

  String _template(Object? raw) {
    final template = raw is Map ? raw['template'] : null;
    if (template is String && template.isNotEmpty) return template;
    throw const ReaderException('failed', 'The finger could not be read. Try again.');
  }

  @override
  Future<ReaderCapabilities> capabilities() async {
    if (!available) return ReaderCapabilities.none;
    final raw = await _call<Map<Object?, Object?>>('capabilities');
    return ReaderCapabilities(usb: raw?['usb'] == true, bluetooth: raw?['bluetooth'] == true);
  }

  @override
  Future<ConnectedReader?> status() async =>
      available ? ConnectedReader.maybeFromMap(await _call<Map<Object?, Object?>>('status')) : null;

  @override
  Future<ConnectedReader> connectUsb() async => _reader(await _call<Map<Object?, Object?>>('connectUsb'));

  @override
  Future<List<PairedDevice>> pairedBluetooth() async {
    final raw = await _call<List<Object?>>('pairedBluetoothReaders') ?? const [];
    return [
      for (final item in raw)
        if (item is Map && item['address'] is String)
          PairedDevice(name: item['name'] as String? ?? item['address'] as String, address: item['address'] as String),
    ];
  }

  @override
  Future<ConnectedReader> connectBluetooth(String address) async =>
      _reader(await _call<Map<Object?, Object?>>('connectBluetooth', {'address': address}));

  @override
  Future<ConnectedReader> connectComputer() async =>
      throw const ReaderException('unsupported', 'A phone or tablet connects its reader by USB or Bluetooth.');

  @override
  Future<void> disconnect() async {
    if (available) await _call<void>('disconnect');
  }

  @override
  Future<String> enrol() async => _template(await _call<Map<Object?, Object?>>('enrol'));

  @override
  Future<String> capture({int timeoutSeconds = 30}) async =>
      _template(await _call<Map<Object?, Object?>>('capture', {'timeoutSeconds': timeoutSeconds}));

  @override
  Future<void> cancel() async {
    if (available) await _call<void>('cancel');
  }

  @override
  Future<int> load(List<({String key, String template})> templates) async =>
      await _call<int>('load', {
        'templates': [
          for (final item in templates) {'key': item.key, 'template': item.template},
        ],
      }) ??
      0;

  @override
  Future<ReaderMatch?> identify(String template) async {
    final raw = await _call<Map<Object?, Object?>>('identify', {'template': template});
    if (raw == null || raw['key'] is! String) return null;
    return ReaderMatch(
      key: raw['key'] as String,
      score: (raw['score'] as num?)?.toInt() ?? 0,
      runnerUp: (raw['runnerUp'] as num?)?.toInt() ?? 0,
    );
  }
}

const unavailableMessage =
    'The fingerprint reader works in the SkulGen app on an Android phone or tablet, or on a Windows computer '
    '(in the SkulGen app or in the browser). Open SkulGen there to use it.';
