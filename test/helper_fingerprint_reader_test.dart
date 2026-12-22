import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/fingerprint/data/fingerprint_reader.dart';
import 'package:schoolos_app/features/fingerprint/data/helper_fingerprint_reader.dart';

import 'core/local_database_queue_test.dart' show MemorySecureStorage;

/// The reader maker's helper program as SkulGen sees it: commands in, numbered messages out.
class FakeHelper implements HelperLink {
  FakeHelper({this.answer});

  /// Answers each command by itself, in order; a test can also speak with [say].
  final List<Map<String, Object?>> Function(Map<String, Object?> command)? answer;
  final _out = StreamController<Object?>();
  final sent = <Map<String, Object?>>[];
  bool closed = false;

  List<String> get commands => [for (final command in sent) command['cmd'] as String];

  void say(Map<String, Object?> message) => _out.add(jsonEncode(message));

  void sayRaw(String text) => _out.add(text);

  void stop() => _out.close();

  @override
  Stream<Object?> get messages => _out.stream;

  @override
  void send(String text) {
    final command = (jsonDecode(text) as Map).cast<String, Object?>();
    sent.add(command);
    final replies = answer?.call(command) ?? const [];
    if (replies.isNotEmpty) scheduleMicrotask(() => replies.forEach(say));
  }

  @override
  Future<void> close() async {
    closed = true;
    if (!_out.isClosed) await _out.close();
  }
}

/// A helper with a reader whose serial number is [serial].
List<Map<String, Object?>> Function(Map<String, Object?>) withReader({String serial = 'SN:2109-7638-A41', int Function(String enrolled, String probe)? score}) =>
    (command) => switch (command['cmd']) {
          'opendevice' => [
              {'workmsg': 15, 'retmsg': 1},
            ],
          'getsn' => [
              {'workmsg': 19, 'image': serial},
            ],
          'match' => [
              {'workmsg': 9, 'retmsg': score?.call(command['data1'] as String, command['data2'] as String) ?? 0},
            ],
          _ => const [],
        };

void main() {
  late List<FakeHelper> helpers;
  late MemorySecureStorage storage;

  HelperFingerprintReader readerWith(FakeHelper Function() make) => HelperFingerprintReader(
        available: true,
        storage: storage,
        connect: (address) async {
          expect(address.toString(), 'ws://127.0.0.1:21187/fps');
          final helper = make();
          helpers.add(helper);
          return helper;
        },
        answerWait: const Duration(milliseconds: 200),
      );

  setUp(() {
    helpers = [];
    storage = MemorySecureStorage();
  });

  group('the helper\'s messages', () {
    test('strict JSON and the loose kind its maker\'s page reads with eval', () {
      final strict = HelperMessage.parse('{"workmsg":5,"retmsg":1,"data1":"QUJD"}')!;
      expect([strict.code, strict.result, strict.data], [5, 1, 'QUJD']);
      final loose = HelperMessage.parse("{workmsg:'6',retmsg:1,data1:'REVG'}")!;
      expect([loose.code, loose.result, loose.data], [6, 1, 'REVG']);
      expect(HelperMessage.parse('{"workmsg":5,"retmsg":0,"data1":"null"}')!.data, '');
      expect(HelperMessage.parse('hello'), isNull);
      expect(HelperMessage.parse(utf8.encode('{"workmsg":19,"image":"SN1234"}'))!.text, 'SN1234');
    });

    test('a serial number becomes the reader\'s id; a failure message does not', () {
      expect(HelperFingerprintReader.readerIdFromSerial('SN: 2109-7638-a41'), 'SN21097638A41');
      expect(HelperFingerprintReader.readerIdFromSerial('Get SN Fail 0'), isNull);
      expect(HelperFingerprintReader.readerIdFromSerial('null'), isNull);
      expect(HelperFingerprintReader.readerIdFromSerial('ABCDEF'), isNull); // no digit: not a serial
      expect(HelperFingerprintReader.readerIdFromSerial('获取序列号失败'), isNull);
      expect(HelperFingerprintReader.readerIdFromSerial('1' * 40)!.length, 29);
    });
  });

  group('connecting', () {
    test('the reader on this computer is named by its serial number', () async {
      final reader = readerWith(() => FakeHelper(answer: withReader()));
      expect((await reader.capabilities()).computer, isTrue);
      expect(await reader.status(), isNull);
      final connected = await reader.connectComputer();
      expect(connected.readerId, 'SN21097638A41');
      expect(connected.kind, ReaderKind.computer);
      expect(helpers.single.commands, ['opendevice', 'getsn']);
      expect((await reader.status())?.readerId, 'SN21097638A41');
    });

    test('a reader with no serial number is named once by this computer and keeps that name', () async {
      final reader = readerWith(() => FakeHelper(answer: withReader(serial: 'null')));
      final first = await reader.connectComputer();
      expect(first.readerId, matches(RegExp(r'^PC[0-9A-F]{12}$')));
      expect(storage.data[HelperFingerprintReader.computerIdKey], first.readerId);
      final again = readerWith(() => FakeHelper(answer: withReader(serial: '')));
      expect((await again.connectComputer()).readerId, first.readerId);
    });

    test('without the helper program running the person is told what to do', () async {
      final reader = HelperFingerprintReader(
        available: true,
        storage: storage,
        connect: (_) async => throw Exception('connection refused'),
      );
      await expectLater(
        reader.connectComputer(),
        throwsA(isA<ReaderException>()
            .having((e) => e.code, 'code', 'no_helper')
            .having((e) => e.message, 'message', contains('reader program SkulGen supplied'))),
      );
    });

    test('the helper saying no reader is open means none is plugged in', () async {
      final reader = readerWith(() => FakeHelper(
            answer: (command) => command['cmd'] == 'opendevice'
                ? [
                    {'workmsg': 1},
                  ]
                : const [],
          ));
      await expectLater(
        reader.connectComputer(),
        throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'not_connected')),
      );
      expect(helpers.single.closed, isTrue);
    });

    test('a helper that cannot reopen a reader, and gives no serial number, has none plugged in', () async {
      final reader = readerWith(() => FakeHelper(
            answer: (command) => switch (command['cmd']) {
              'opendevice' => [
                  {'workmsg': 15, 'retmsg': 0},
                ],
              _ => const [],
            },
          ));
      await expectLater(
        reader.connectComputer(),
        throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'not_connected')),
      );
    });

    test('elsewhere than Windows it is not offered', () async {
      final reader = HelperFingerprintReader(available: false, storage: storage);
      expect((await reader.capabilities()).any, isFalse);
      await expectLater(reader.connectComputer(), throwsA(isA<ReaderException>()));
    });
  });

  group('reading fingers', () {
    late HelperFingerprintReader reader;
    late List<ReaderPrompt?> prompts;
    late List<String> lost;

    setUp(() async {
      reader = readerWith(() => FakeHelper(answer: withReader()));
      prompts = [];
      lost = [];
      reader.events.listen((event) => event.disconnected ? lost.add(event.message) : prompts.add(event.prompt));
      await reader.connectComputer();
    });

    FakeHelper helper() => helpers.last;

    test('a finger read: press, lift, and its template', () async {
      final reading = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      expect(helper().sent.last, {'cmd': 'capture', 'data1': '1', 'data2': '0'});
      helper()
        ..say({'workmsg': 2})
        ..say({'workmsg': 7, 'image': 'iVBORw0KGgo='}) // a picture of the finger: not kept
        ..say({'workmsg': 3})
        ..say({'workmsg': 5, 'retmsg': 1, 'data1': 'UFJPQkU='});
      expect(await reading, 'UFJPQkU=');
      expect(prompts, [ReaderPrompt.place, ReaderPrompt.lift]);
    });

    test('a finger registered: the same finger again until the helper is done', () async {
      final registering = reader.enrol();
      await pumpEventQueue();
      expect(helper().sent.last, {'cmd': 'enrol', 'data1': '0', 'data2': '0'});
      for (var press = 0; press < 3; press++) {
        helper()
          ..say({'workmsg': 2})
          ..say({'workmsg': 3});
      }
      helper().say({'workmsg': 6, 'retmsg': 1, 'data1': 'RU5ST0w='});
      expect(await registering, 'RU5ST0w=');
      expect(prompts, [
        ReaderPrompt.place,
        ReaderPrompt.lift,
        ReaderPrompt.again,
        ReaderPrompt.lift,
        ReaderPrompt.again,
        ReaderPrompt.lift,
      ]);
    });

    test('too slow, busy, failed and unplugged each say so', () async {
      Future<String> next(Map<String, Object?> message) async {
        final reading = reader.capture(timeoutSeconds: 0);
        await pumpEventQueue();
        helper().say(message);
        return reading;
      }

      await expectLater(next({'workmsg': 8}), throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'timeout')));
      await expectLater(next({'workmsg': 255}), throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'busy')));
      await expectLater(
        next({'workmsg': 5, 'retmsg': 0, 'data1': 'null'}),
        throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'failed')),
      );
      final unplugged = reader.capture(timeoutSeconds: 0);
      final told = expectLater(
        unplugged,
        throwsA(isA<ReaderException>().having((e) => e.isDisconnected, 'disconnected', isTrue)),
      );
      await pumpEventQueue();
      helper().say({'workmsg': 1});
      await pumpEventQueue();
      helper().say({'workmsg': 1}); // still none after opening it again
      await told;
      await pumpEventQueue();
      expect(lost, [HelperFingerprintReader.notPluggedInMessage]);
      expect(await reader.status(), isNull);
    });

    test('a stopped reading is taken over by the next one, so one finger answers it', () async {
      final first = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      final stopped = expectLater(first, throwsA(isA<ReaderException>().having((e) => e.wasCancelled, 'cancelled', isTrue)));
      await reader.cancel();
      await stopped;
      final second = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      expect(helper().commands.where((command) => command == 'capture'), hasLength(1));
      helper().say({'workmsg': 5, 'retmsg': 1, 'data1': 'U0VDT05E'});
      expect(await second, 'U0VDT05E');
    });

    test('registering after a stopped reading starts afresh, and the late answer is not taken for it', () async {
      final reading = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      final old = helper();
      final stopped = expectLater(reading, throwsA(isA<ReaderException>()));
      await reader.cancel();
      await stopped;
      final registering = reader.enrol();
      await pumpEventQueue();
      expect(old.closed, isTrue);
      expect(helpers, hasLength(2));
      expect(helper().commands, ['enrol']);
      helper().say({'workmsg': 6, 'retmsg': 1, 'data1': 'RlJFU0g='});
      expect(await registering, 'RlJFU0g=');
      expect((await reader.status())?.readerId, 'SN21097638A41');
    });

    test('a reader plugged back in is opened again once, and the reading carries on', () async {
      final reading = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      helper().say({'workmsg': 1}); // the helper wants the reader opened again
      await pumpEventQueue();
      expect(helper().commands, ['opendevice', 'getsn', 'capture', 'opendevice', 'capture']);
      helper().say({'workmsg': 5, 'retmsg': 1, 'data1': 'QUdBSU4='});
      expect(await reading, 'QUdBSU4=');
      expect(lost, isEmpty);
    });

    test('a reader still missing after opening it again is unplugged', () async {
      final reading = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      final unplugged = expectLater(reading, throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'not_connected')));
      helper().say({'workmsg': 1});
      await pumpEventQueue();
      helper().say({'workmsg': 1}); // capture again: still no reader
      await unplugged;
    });

    test('a second reading while one waits is refused as busy', () async {
      final first = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      await expectLater(reader.capture(), throwsA(isA<ReaderException>().having((e) => e.code, 'code', 'busy')));
      helper().say({'workmsg': 5, 'retmsg': 1, 'data1': 'Rk9P'});
      expect(await first, 'Rk9P');
    });

    test('the helper program stopping disconnects the reader', () async {
      final reading = reader.capture(timeoutSeconds: 0);
      await pumpEventQueue();
      helper().stop();
      await expectLater(reading, throwsA(isA<ReaderException>().having((e) => e.isDisconnected, 'disconnected', isTrue)));
      await pumpEventQueue();
      expect(lost, [HelperFingerprintReader.lostMessage]);
      expect(await reader.status(), isNull);
    });

    test('disconnecting closes the line and forgets the fingerprints', () async {
      await reader.load(const [(key: 'student:A', template: 'QQ==')]);
      await reader.disconnect();
      expect(helper().closed, isTrue);
      expect(await reader.status(), isNull);
      expect(lost, isEmpty);
    });
  });

  group('matching', () {
    late HelperFingerprintReader reader;
    var busyOnce = <String>{};

    setUp(() async {
      busyOnce = {};
      reader = readerWith(() => FakeHelper(answer: (command) {
            if (command['cmd'] == 'match') {
              final enrolled = command['data1'] as String;
              if (busyOnce.remove(enrolled)) {
                return [
                  {'workmsg': 255},
                ];
              }
              final scores = {'AMINA-1': 140, 'AMINA-2': 90, 'TUNDE-1': 45, 'BISI-1': 20};
              return [
                {'workmsg': 9, 'retmsg': '${scores[enrolled] ?? 0}'},
              ];
            }
            return withReader()(command);
          }));
      await reader.connectComputer();
    });

    test('nothing loaded, nothing to match', () async {
      expect(await reader.identify('UFJPQkU='), isNull);
    });

    test('every finger is compared; the best person wins, with the next best beside it', () async {
      expect(
        await reader.load(const [
          (key: 'student:AMINA', template: 'AMINA-1'),
          (key: 'student:AMINA', template: 'AMINA-2'),
          (key: 'staff:TUNDE', template: 'TUNDE-1'),
          (key: 'student:BISI', template: 'BISI-1'),
          (key: 'student:EMPTY', template: ''),
        ]),
        4,
      );
      final match = (await reader.identify('UFJPQkU='))!;
      expect(match.key, 'student:AMINA');
      expect(match.score, 140);
      expect(match.runnerUp, 45);
      expect(match.needed, computerScoreNeeded);
      expect(match.isConfident, isTrue);
      final sent = helpers.single.sent.where((command) => command['cmd'] == 'match').toList();
      expect(sent, hasLength(4));
      expect(sent.every((command) => command['data2'] == 'UFJPQkU='), isTrue);
    });

    test('a busy helper is asked again, one at a time', () async {
      busyOnce = {'AMINA-1', 'TUNDE-1'};
      await reader.load(const [
        (key: 'student:AMINA', template: 'AMINA-1'),
        (key: 'staff:TUNDE', template: 'TUNDE-1'),
      ]);
      final match = (await reader.identify('UFJPQkU='))!;
      expect([match.key, match.score, match.runnerUp], ['student:AMINA', 140, 45]);
      expect(helpers.single.sent.where((command) => command['cmd'] == 'match'), hasLength(4));
    });

    test('the computer\'s scores are judged on its own scale', () {
      const sure = ReaderMatch(key: 'k', score: 75, runnerUp: 50, needed: computerScoreNeeded, margin: computerScoreMargin);
      const close = ReaderMatch(key: 'k', score: 75, runnerUp: 65, needed: computerScoreNeeded, margin: computerScoreMargin);
      const phone = ReaderMatch(key: 'k', score: 75, runnerUp: 0);
      expect(sure.isConfident, isTrue);
      expect(close.isConfident, isFalse);
      expect(close.isUnsure, isTrue);
      expect(phone.isConfident, isFalse); // the Android matcher needs 100
      expect(phone.isUnsure, isFalse);
    });
  });
}
