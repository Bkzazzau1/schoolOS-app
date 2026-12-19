import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/announcements/announcements_controller.dart';
import '../core/tenancy/school_session_controller.dart';

/// Opens a campaign's link outside the app. Returns whether it opened.
typedef OpenCampaignLink = Future<bool> Function(Uri url);

Future<bool> _openExternally(Uri url) => launchUrl(url, mode: LaunchMode.externalApplication);

/// Shows each still-unseen campaign pop-up, one at a time, as soon as it becomes
/// known (restored from cache, or fetched after a sync round): its picture, message
/// and button. Closing it is remembered on this device (AnnouncementsController),
/// so the same pop-up is never shown again here. SkulGen is told it was seen, and
/// whether its button was pressed.
///
/// Uses [navigatorKey] rather than the ambient BuildContext: this widget sits above
/// the app's Navigator in the widget tree (in MaterialApp.builder), so its own
/// context has no Navigator ancestor to find. The Navigator's overlay context does.
class AnnouncementPopupHost extends StatefulWidget {
  const AnnouncementPopupHost({
    super.key,
    required this.controller,
    required this.schoolSession,
    required this.navigatorKey,
    required this.child,
    this.openLink = _openExternally,
  });

  final AnnouncementsController controller;
  final SchoolSessionController schoolSession;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final OpenCampaignLink openLink;

  @override
  State<AnnouncementPopupHost> createState() => _AnnouncementPopupHostState();
}

class _AnnouncementPopupHostState extends State<AnnouncementPopupHost> {
  bool _showingDialog = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_maybeShow);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeShow());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_maybeShow);
    super.dispose();
  }

  void _maybeShow() {
    if (_showingDialog) return;
    final toShow = widget.controller.toShow;
    if (toShow.isEmpty) return;
    final membership = widget.schoolSession.activeMembership;
    if (membership == null) return;
    final dialogContext = widget.navigatorKey.currentState?.overlay?.context;
    if (dialogContext == null) return;

    final announcement = toShow.first;
    _showingDialog = true;
    widget.controller.reportSeen(membership, announcement.id);
    showDialog<void>(
      context: dialogContext,
      builder: (context) => CampaignPopup(
        announcement: announcement,
        onPressed: () async {
          widget.controller.reportClicked(membership, announcement.id);
          Navigator.of(context).pop();
          await widget.openLink(Uri.parse(announcement.buttonUrl));
        },
      ),
    ).then((_) async {
      await widget.controller.dismiss(membership, announcement.id);
      _showingDialog = false;
      if (mounted) _maybeShow();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// One campaign pop-up: the picture (if any) across the top, the title and message,
/// and Close beside the campaign's own button (if any).
class CampaignPopup extends StatelessWidget {
  const CampaignPopup({super.key, required this.announcement, required this.onPressed});

  final PlatformAnnouncement announcement;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (announcement.pictureUrl.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: Image.network(
                    announcement.pictureUrl,
                    key: const ValueKey('campaign-picture'),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      announcement.title,
                      style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 10),
                    Text(announcement.body, style: theme.textTheme.bodyLarge),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(announcement.hasButton ? 'Close' : 'Dismiss'),
                    ),
                    if (announcement.hasButton)
                      FilledButton(onPressed: onPressed, child: Text(announcement.buttonLabel)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
