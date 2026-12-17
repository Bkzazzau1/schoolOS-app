import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'legal_links.dart';

/// Opens one of the public pages in the browser, saying so when it cannot.
Future<void> openLegalPage(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  }
  if (!opened) {
    messenger?.showSnackBar(SnackBar(content: Text('Could not open $url on this device.')));
  }
}

/// A line of small print with a link to the privacy policy. [lead] is what
/// comes before the link - "By creating an account you agree to the", say.
/// With no lead it is just the link, for the foot of the sign-in page.
class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({super.key, this.lead});

  final String? lead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (lead != null) Text('$lead ', style: small, textAlign: TextAlign.center),
        InkWell(
          onTap: () => openLegalPage(context, privacyPolicyUrl),
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
            child: Text(
              lead == null ? 'Privacy policy' : 'SkulGen privacy policy',
              style: small?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.underline,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
