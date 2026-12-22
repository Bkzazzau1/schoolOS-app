import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_exceptions.dart';
import '../domain/fingerprint_models.dart';
import 'fingerprint_api.dart';
import 'fingerprint_reader.dart';
import 'fingerprint_repository.dart';

/// The reader attached to this phone, tablet or computer, and the school's fingerprints loaded into it.
/// One for the Fingerprint Reader screen; the gate and the registering share it.
class FingerprintStation extends ChangeNotifier {
  FingerprintStation({required this.reader, required this.repository, this.api});

  final FingerprintReader reader;
  final FingerprintRepository repository;

  /// Absent without a school server.
  final FingerprintApi? api;

  ReaderCapabilities capabilities = ReaderCapabilities.none;
  ConnectedReader? connected;

  /// The fingerprints loaded into the reader's matcher, and whether they are this device's copy
  /// (the school could not be reached).
  TemplateSet? templates;
  bool templatesFromPhone = false;
  int loadedCount = 0;

  /// What the reader wants the person to do right now, in words.
  String? prompt;

  /// Said when the reader went away by itself (unplugged, out of Bluetooth range).
  String? lostMessage;

  StreamSubscription<ReaderEvent>? _events;
  bool _disposed = false;

  bool get available => reader.available;

  Future<void> start() async {
    if (!reader.available) return;
    _events ??= reader.events.listen(_heard, onError: (_) {});
    try {
      capabilities = await reader.capabilities();
      connected = await reader.status();
      // Still connected from an earlier screen, perhaps of another school: nothing loaded then
      // stays loaded until this school's fingerprints are brought in.
      if (connected != null) await reader.load(const []);
    } on ReaderException {
      capabilities = ReaderCapabilities.none;
    }
    _changed();
  }

  void _heard(ReaderEvent event) {
    if (event.disconnected) {
      connected = null;
      prompt = null;
      templates = null;
      loadedCount = 0;
      lostMessage = event.message.isEmpty ? 'The reader was disconnected.' : event.message;
    } else {
      prompt = event.prompt?.words;
    }
    _changed();
  }

  void clearPrompt() {
    if (prompt == null) return;
    prompt = null;
    _changed();
  }

  Future<ConnectedReader> connectUsb() => _connect(reader.connectUsb);

  Future<ConnectedReader> connectBluetooth(String address) => _connect(() => reader.connectBluetooth(address));

  Future<ConnectedReader> connectComputer() => _connect(reader.connectComputer);

  Future<ConnectedReader> _connect(Future<ConnectedReader> Function() how) async {
    lostMessage = null;
    final attached = await how();
    if (connected?.readerId != attached.readerId) {
      templates = null;
      loadedCount = 0;
    }
    connected = attached;
    _changed();
    return attached;
  }

  Future<void> disconnect() async {
    try {
      await reader.disconnect();
    } finally {
      connected = null;
      templates = null;
      loadedCount = 0;
      prompt = null;
      _changed();
    }
  }

  /// Brings the school's registered fingerprints into the reader: fresh from the school when it can
  /// be reached, otherwise this device's last copy. Returns words for the person when something is
  /// not right, or null when all is well.
  Future<String?> refreshTemplates() async {
    final attached = connected;
    if (attached == null) return 'Connect the reader first.';
    TemplateSet? set;
    String? problem;
    var fromPhone = false;
    final remote = api;
    if (remote != null) {
      try {
        set = await remote.templates(repository.membership, attached.readerId);
        await repository.keepTemplates(set);
      } on ApiOfflineException {
        problem = 'The school could not be reached, so the fingerprints kept on this device are used.';
      } on ApiException catch (error) {
        if (error.code == 'reader_not_active') {
          // SkulGen or the school stopped this reader: nothing of the school's stays on this device.
          await repository.forgetTemplates(attached.readerId);
          templates = null;
          loadedCount = 0;
          await reader.load(const []);
          _changed();
          return error.message;
        }
        problem = error.message;
      }
    } else {
      problem = 'Without your school server, only the fingerprints kept on this device can be used.';
    }
    if (set == null) {
      set = await repository.keptTemplates(attached.readerId);
      fromPhone = set != null;
    }
    if (set == null) {
      templates = null;
      loadedCount = 0;
      await reader.load(const []);
      _changed();
      return problem ?? 'No fingerprints are registered yet.';
    }
    loadedCount = await reader.load(set.templates);
    templates = set;
    templatesFromPhone = fromPhone;
    _changed();
    if (fromPhone && problem != null) return problem;
    return null;
  }

  KnownPerson? person(String key) => templates?.people[key];

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _events?.cancel();
    // Nothing keeps waiting for a finger once the screen is closed.
    if (reader.available) unawaited(reader.cancel().catchError((_) {}));
    super.dispose();
  }
}
