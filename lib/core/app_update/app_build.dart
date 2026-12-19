import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Which build of the app this is, and where it was installed from. Sent to the
/// server on every call (X-SkulGen-Channel, X-SkulGen-Build) so it can refuse a
/// build older than the newest release on the same channel.
class AppBuild {
  const AppBuild({required this.channel, required this.build, this.version = ''});

  /// Set when building for Google Play: --dart-define=APP_CHANNEL=play. Without it
  /// an Android build is the one downloaded from skulgen.com ("apk").
  static const _channelOverride = String.fromEnvironment('APP_CHANNEL');

  /// web, apk, play, windows or ios.
  final String channel;

  /// The build number (the 27 in 1.0.0+27); 0 when it could not be read.
  final int build;
  final String version;

  bool get isKnown => build > 0;

  /// Nothing is sent when the build is unknown, so a build that cannot read its
  /// own number is never wrongly refused.
  Map<String, String> get headers =>
      isKnown ? {'X-SkulGen-Channel': channel, 'X-SkulGen-Build': '$build'} : const {};

  static String channelFor({required bool isWeb, required TargetPlatform platform, String override = _channelOverride}) {
    if (override.isNotEmpty) return override;
    if (isWeb) return 'web';
    return switch (platform) {
      TargetPlatform.android => 'apk',
      TargetPlatform.windows => 'windows',
      TargetPlatform.iOS => 'ios',
      _ => platform.name,
    };
  }

  static Future<AppBuild> current() async {
    final channel = channelFor(isWeb: kIsWeb, platform: defaultTargetPlatform);
    try {
      final info = await PackageInfo.fromPlatform();
      return AppBuild(channel: channel, build: int.tryParse(info.buildNumber) ?? 0, version: info.version);
    } catch (_) {
      return AppBuild(channel: channel, build: 0);
    }
  }
}
