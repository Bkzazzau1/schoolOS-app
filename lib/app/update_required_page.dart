import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/app_update/app_build.dart';
import '../core/app_update/reload_page.dart';
import '../core/app_update/update_gate.dart';
import '../shared/brand/skulgen_brand.dart';

/// Shows the app as usual, or - once the server has refused this build because a
/// newer one is released - "Update SkulGen" and nothing else.
class UpdateGateHost extends StatelessWidget {
  const UpdateGateHost({super.key, required this.gate, required this.child, this.openLink, this.reload});

  final UpdateGate gate;
  final Widget child;
  final Future<bool> Function(Uri url)? openLink;
  final bool Function()? reload;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: gate,
        builder: (context, _) {
          final requirement = gate.required;
          if (requirement == null) return child;
          return UpdateRequiredPage(requirement: requirement, appBuild: gate.build, openLink: openLink, reload: reload);
        },
      );
}

class UpdateRequiredPage extends StatelessWidget {
  const UpdateRequiredPage({
    super.key,
    required this.requirement,
    required this.appBuild,
    this.openLink,
    this.reload,
  });

  final UpdateRequirement requirement;
  final AppBuild appBuild;
  final Future<bool> Function(Uri url)? openLink;
  final bool Function()? reload;

  static const _fallbackUrl = 'https://skulgen.com/download/';

  String get _action => switch (appBuild.channel) {
        'web' => 'Reload SkulGen',
        'play' => 'Open Google Play',
        'apk' => 'Download the update',
        _ => 'Get the new version',
      };

  String get _howTo => switch (appBuild.channel) {
        'web' => 'Reloading the page brings in the new version.',
        'play' => 'Tap Update on SkulGen\'s page in Google Play.',
        'apk' => 'Open the downloaded file and install it over this one. You stay signed in.',
        _ => 'Install the new version over this one.',
      };

  Future<void> _go() async {
    if (appBuild.channel == 'web' && (reload ?? reloadPage)()) return;
    final address = requirement.downloadUrl.isEmpty ? _fallbackUrl : requirement.downloadUrl;
    final open = openLink ?? (Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);
    await open(Uri.parse(address));
  }

  @override
  Widget build(BuildContext context) {
    final message = requirement.message.isEmpty
        ? 'A new version of SkulGen is out. Update the app to keep using it.'
        : requirement.message;
    return Scaffold(
      key: const ValueKey('update-required'),
      body: SkulgenBackdrop(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SkulgenEmblem(size: 72),
                    const SizedBox(height: 24),
                    const Text(
                      'Update SkulGen',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: SkulgenColors.white),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, height: 1.4, color: SkulgenColors.white),
                    ),
                    const SizedBox(height: 28),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _go,
                        style: FilledButton.styleFrom(
                          backgroundColor: SkulgenColors.emerald,
                          foregroundColor: SkulgenColors.ink,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        icon: Icon(appBuild.channel == 'web' ? Icons.refresh_rounded : Icons.system_update_rounded),
                        label: Text(_action),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _howTo,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, height: 1.4, color: SkulgenColors.white.withValues(alpha: 0.78)),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'You have build ${appBuild.build}. The newest is build ${requirement.latestBuild}.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: SkulgenColors.white.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
