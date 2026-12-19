import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:schoolos_app/app/update_required_page.dart';
import 'package:schoolos_app/core/app_update/app_build.dart';
import 'package:schoolos_app/core/app_update/update_gate.dart';
import 'package:schoolos_app/core/auth/token_store.dart';
import 'package:schoolos_app/core/network/api_client.dart';
import 'package:schoolos_app/core/network/api_exceptions.dart';

import 'core/backend_test_support.dart';

const apk27 = AppBuild(channel: 'apk', build: 27, version: '1.0.0');

http.Response refused({int latest = 28, String url = 'https://skulgen.com/download/'}) => jsonResponse({
      'code': 'update_required',
      'message': 'A new version of SkulGen is out. Update the app to keep using it.',
      'latestBuild': latest,
      'yourBuild': 27,
      'downloadUrl': url,
    }, 426);

ApiClient clientFor(FakeServer server, UpdateGate gate) => ApiClient(
      config: testConfig,
      tokens: MemoryTokenStore()..tokens = const AuthTokens(access: 'access-1', refresh: 'refresh-1'),
      httpClient: server.client,
      clientHeaders: gate.build.headers,
      onUpdateRequired: gate.require,
    );

void main() {
  group('which build this is', () {
    test('the channel follows where the app runs, unless the build says otherwise', () {
      expect(AppBuild.channelFor(isWeb: true, platform: TargetPlatform.android, override: ''), 'web');
      expect(AppBuild.channelFor(isWeb: false, platform: TargetPlatform.android, override: ''), 'apk');
      expect(AppBuild.channelFor(isWeb: false, platform: TargetPlatform.windows, override: ''), 'windows');
      expect(AppBuild.channelFor(isWeb: false, platform: TargetPlatform.iOS, override: ''), 'ios');
      expect(AppBuild.channelFor(isWeb: false, platform: TargetPlatform.android, override: 'play'), 'play');
    });

    test('an unknown build says nothing, so it is never wrongly refused', () {
      expect(apk27.headers, {'X-SkulGen-Channel': 'apk', 'X-SkulGen-Build': '27'});
      expect(const AppBuild(channel: 'apk', build: 0).headers, isEmpty);
    });
  });

  group('the server refusing an old build', () {
    test('every call carries the build, and a refusal closes the gate', () async {
      final gate = UpdateGate(build: apk27, store: MemoryUpdateGateStore());
      final server = FakeServer((r) async => refused());
      final api = clientFor(server, gate);
      await expectLater(api.get('sync/pull/'), throwsA(isA<UpdateRequiredException>()));
      expect(server.requests.single.headers['X-SkulGen-Build'], '27');
      expect(server.requests.single.headers['X-SkulGen-Channel'], 'apk');
      expect(gate.isBlocked, isTrue);
      expect(gate.required!.latestBuild, 28);
      expect(gate.required!.downloadUrl, 'https://skulgen.com/download/');
    });

    test('the refusal is still an ApiException with the server\'s words, for screens that show errors', () async {
      final gate = UpdateGate(build: apk27, store: MemoryUpdateGateStore());
      final api = clientFor(FakeServer((r) async => refused()), gate);
      try {
        await api.post('auth/token/', body: const {}, authenticated: false);
        fail('expected a refusal');
      } on ApiException catch (error) {
        expect(error.statusCode, 426);
        expect(error.code, 'update_required');
        expect(error.message, contains('Update the app'));
      }
    });

    test('an old build is told to update, not to sign in again, when its sign-in is renewed', () async {
      final gate = UpdateGate(build: apk27, store: MemoryUpdateGateStore());
      final tokens = MemoryTokenStore()..tokens = const AuthTokens(access: 'old', refresh: 'refresh-1');
      final server = FakeServer((r) async {
        if (r.url.path.endsWith('auth/token/refresh/')) return refused();
        return jsonResponse({'detail': 'expired'}, 401);
      });
      final api = ApiClient(
        config: testConfig, tokens: tokens, httpClient: server.client,
        clientHeaders: apk27.headers, onUpdateRequired: gate.require,
      );
      await expectLater(api.get('sync/pull/'), throwsA(isA<UpdateRequiredException>()));
      expect(gate.isBlocked, isTrue);
      expect(tokens.tokens, isNotNull);                     // still signed in
    });

    test('the gate stays closed after a restart until the app is updated', () async {
      final store = MemoryUpdateGateStore();
      final gate = UpdateGate(build: apk27, store: store);
      gate.require(const UpdateRequiredException('Update', latestBuild: 28, downloadUrl: 'https://skulgen.com/download/'));
      await Future<void>.delayed(Duration.zero);

      final restarted = UpdateGate(build: apk27, store: store);
      await restarted.restore();
      expect(restarted.isBlocked, isTrue);

      final updated = UpdateGate(build: const AppBuild(channel: 'apk', build: 28), store: store);
      await updated.restore();
      expect(updated.isBlocked, isFalse);
      expect(store.value, isNull);
    });

    test('checking on start: refused closes it, accepted opens it again, offline changes nothing', () async {
      final store = MemoryUpdateGateStore();
      final gate = UpdateGate(build: apk27, store: store);
      var answer = refused(latest: 99);
      var offline = false;
      final server = FakeServer((r) async {
        if (offline) throw http.ClientException('no network');
        return answer;
      });
      final api = clientFor(server, gate);
      await gate.check(api);
      expect(gate.isBlocked, isTrue);
      expect(server.requests.single.url.queryParameters['channel'], 'apk');
      expect(server.requests.single.headers.containsKey('Authorization'), isFalse);

      offline = true;
      await gate.check(api);
      expect(gate.isBlocked, isTrue);

      // The mistaken release was withdrawn: the server accepts build 27 again.
      offline = false;
      answer = jsonResponse({'channel': 'apk', 'latestBuild': 27, 'downloadUrl': 'https://skulgen.com/download/'});
      await gate.check(api);
      expect(gate.isBlocked, isFalse);
      expect(store.value, isNull);
    });
  });

  group('the update page', () {
    Future<void> show(WidgetTester tester, UpdateGate gate, {List<Uri>? opened, List<bool>? reloaded}) async {
      tester.view.physicalSize = const Size(500, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: UpdateGateHost(
          gate: gate,
          openLink: (url) async {
            opened?.add(url);
            return true;
          },
          reload: () {
            reloaded?.add(true);
            return true;
          },
          child: const Scaffold(body: Text('The school workspace')),
        ),
      ));
      await tester.pump();
    }

    testWidgets('nothing changes while the build is current', (tester) async {
      await show(tester, UpdateGate(build: apk27, store: MemoryUpdateGateStore()));
      expect(find.text('The school workspace'), findsOneWidget);
      expect(find.text('Update SkulGen'), findsNothing);
    });

    testWidgets('once refused, only the update page is shown, and it downloads the update', (tester) async {
      final gate = UpdateGate(build: apk27, store: MemoryUpdateGateStore());
      final opened = <Uri>[];
      await show(tester, gate, opened: opened);
      gate.require(const UpdateRequiredException('A new version of SkulGen is out. Update the app to keep using it.',
          latestBuild: 28, downloadUrl: 'https://skulgen.com/download/'));
      await tester.pump();
      expect(find.text('The school workspace'), findsNothing);
      expect(find.text('Update SkulGen'), findsOneWidget);
      expect(find.text('You have build 27. The newest is build 28.'), findsOneWidget);
      expect(find.textContaining('install it over this one'), findsOneWidget);
      await tester.tap(find.text('Download the update'));
      await tester.pump();
      expect(opened, [Uri.parse('https://skulgen.com/download/')]);
    });

    testWidgets('the web app reloads itself, and a Play install opens Google Play', (tester) async {
      final reloaded = <bool>[];
      final web = UpdateGate(build: const AppBuild(channel: 'web', build: 27), store: MemoryUpdateGateStore())
        ..require(const UpdateRequiredException('Update', latestBuild: 28, downloadUrl: 'https://app.skulgen.com'));
      await show(tester, web, reloaded: reloaded);
      await tester.tap(find.text('Reload SkulGen'));
      await tester.pump();
      expect(reloaded, [true]);

      final opened = <Uri>[];
      final play = UpdateGate(build: const AppBuild(channel: 'play', build: 27), store: MemoryUpdateGateStore())
        ..require(const UpdateRequiredException('Update', latestBuild: 28,
            downloadUrl: 'https://play.google.com/store/apps/details?id=com.skulgen.app'));
      await show(tester, play, opened: opened);
      await tester.tap(find.text('Open Google Play'));
      await tester.pump();
      expect(opened.single.host, 'play.google.com');
    });
  });
}
