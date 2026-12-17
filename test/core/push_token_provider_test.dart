import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/notifications/push_token_provider.dart';

void main() {
  // SkulGen uses no third-party push service, so there is never a token: each
  // of these proves the honest, disabled outcome rather than a made-up token.

  test('the provider is disabled and hands out no token', () async {
    final provider = PushTokenProvider();
    expect(await provider.currentToken(), isNull);
    expect(provider.enabled, isFalse);
  });

  test('ensureReady never throws and leaves no platform set', () async {
    final provider = PushTokenProvider();
    await provider.ensureReady();
    expect(provider.enabled, isFalse);
    expect(provider.platform, isNull);
  });

  test('onRefresh is an empty stream, not an error', () async {
    final provider = PushTokenProvider();
    await provider.currentToken();
    await expectLater(provider.onRefresh, emitsDone);
  });
}
