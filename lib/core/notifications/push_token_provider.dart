/// Where a device's push-notification token would come from.
///
/// SkulGen runs entirely on its own server and uses no third-party push
/// service (no Firebase, by decision), so there is no token to hand out:
/// [enabled] stays false and [currentToken] is null on every platform. People
/// read their notifications in the app's own inbox, which fills whenever the
/// app syncs with the server.
///
/// The class stays as the one place a self-hosted push channel would plug in
/// later: `AuthRepository` already registers whatever token this returns on
/// sign-in and removes it on sign-out, so nothing else would need to change.
class PushTokenProvider {
  bool get enabled => false;

  /// "android" or "ios" once this device can receive push; null until then.
  String? get platform => null;

  Future<void> ensureReady() async {}

  Future<String?> currentToken() async => null;

  /// Fires with each new token while this device stays enabled; empty when
  /// push is not available here.
  Stream<String> get onRefresh => const Stream.empty();
}
