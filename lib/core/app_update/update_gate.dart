import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../network/api_client.dart';
import '../network/api_exceptions.dart';
import 'app_build.dart';

/// What the server said when it refused this build.
class UpdateRequirement {
  const UpdateRequirement({required this.latestBuild, required this.downloadUrl, required this.message});

  final int latestBuild;
  final String downloadUrl;
  final String message;

  Map<String, Object?> toJson() => {'latestBuild': latestBuild, 'downloadUrl': downloadUrl, 'message': message};

  static UpdateRequirement? fromJson(Object? json) {
    if (json is! Map || json['latestBuild'] is! int) return null;
    return UpdateRequirement(
      latestBuild: json['latestBuild'] as int,
      downloadUrl: json['downloadUrl'] as String? ?? '',
      message: json['message'] as String? ?? '',
    );
  }
}

/// Where the gate remembers a refusal between launches.
abstract interface class UpdateGateStore {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> delete();
}

class SecureUpdateGateStore implements UpdateGateStore {
  SecureUpdateGateStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'skulgen.update_required';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> delete() => _storage.delete(key: _key);
}

class MemoryUpdateGateStore implements UpdateGateStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

/// Once the server refuses this build because a newer one is released, the app
/// shows "Update SkulGen" and nothing else - also after a restart while offline,
/// until the app is updated. If the server later accepts this build again (a
/// release recorded by mistake was withdrawn), the gate opens again.
class UpdateGate extends ChangeNotifier {
  UpdateGate({required this.build, UpdateGateStore? store}) : _store = store ?? SecureUpdateGateStore();

  final AppBuild build;
  final UpdateGateStore _store;
  UpdateRequirement? _required;

  UpdateRequirement? get required => _required;
  bool get isBlocked => _required != null;

  Future<void> restore() async {
    try {
      final saved = UpdateRequirement.fromJson(jsonDecode(await _store.read() ?? 'null'));
      if (saved != null && build.isKnown && build.build < saved.latestBuild) {
        _set(saved);
      } else if (saved != null) {
        await _store.delete(); // this is the newer build now
      }
    } catch (_) {
      // Unreadable: nothing to restore. The server says so again on the next call.
    }
  }

  /// Called by ApiClient whenever the server refuses this build.
  void require(UpdateRequiredException error) {
    final requirement = UpdateRequirement(
      latestBuild: error.latestBuild,
      downloadUrl: error.downloadUrl,
      message: error.message,
    );
    if (_required?.latestBuild == requirement.latestBuild && _required?.downloadUrl == requirement.downloadUrl) return;
    _set(requirement);
    _store.write(jsonEncode(requirement.toJson())).catchError((_) {});
  }

  /// Asks the server for the newest build on this channel. Refused: the gate closes
  /// (through ApiClient's callback). Accepted while closed: it opens again. Offline:
  /// nothing changes.
  Future<void> check(ApiClient api) async {
    if (!build.isKnown) return;
    try {
      final data = await api.get('app/release/', query: {'channel': build.channel}, authenticated: false);
      final latest = data is Map ? data['latestBuild'] : null;
      if (_required != null && (latest is! int || latest <= build.build)) {
        _required = null;
        await _store.delete();
        notifyListeners();
      }
    } on UpdateRequiredException {
      // Already handled by require().
    } catch (_) {
      // Offline or the server had a problem: keep things as they are.
    }
  }

  void _set(UpdateRequirement requirement) {
    _required = requirement;
    notifyListeners();
  }
}
