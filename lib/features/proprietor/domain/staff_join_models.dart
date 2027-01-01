/// Staff who register themselves from a link (the server's docs/contracts/staff-join.md).
///
/// The school shares a link, or emails one to a person; they fill in their own details and choose their password;
/// the owner approves them (a staff proposal) and chooses their role.
library;

/// The school's shared link: to copy into a WhatsApp group or anywhere.
class SharedJoinLink {
  const SharedJoinLink({required this.url, required this.expiresAt});

  final String url;
  final DateTime expiresAt;

  factory SharedJoinLink.fromJson(Map<String, dynamic> json) => SharedJoinLink(
        url: json['url'] as String,
        expiresAt: DateTime.parse(json['expiresAt'] as String).toLocal(),
      );
}

enum JoinInvitationStatus { sent, notSent, registered, expired, cancelled }

/// A link emailed to one person.
class JoinInvitation {
  const JoinInvitation({
    required this.id,
    required this.email,
    required this.status,
    required this.expiresAt,
    this.sentAt,
    this.url,
  });

  final String id;
  final String email;
  final JoinInvitationStatus status;
  final DateTime expiresAt;
  final DateTime? sentAt;

  /// The link itself, only while it can still be used.
  final String? url;

  bool get canResend => status == JoinInvitationStatus.sent || status == JoinInvitationStatus.notSent;

  factory JoinInvitation.fromJson(Map<String, dynamic> json) => JoinInvitation(
        id: json['id'] as String,
        email: json['email'] as String? ?? '',
        status: JoinInvitationStatus.values.firstWhere(
          (s) => s.name == json['status'],
          orElse: () => JoinInvitationStatus.expired,
        ),
        expiresAt: DateTime.parse(json['expiresAt'] as String).toLocal(),
        sentAt: json['sentAt'] is String ? DateTime.parse(json['sentAt'] as String).toLocal() : null,
        url: json['url'] as String?,
      );
}

class StaffJoinOverview {
  const StaffJoinOverview({this.sharedLink, this.invitations = const [], this.waitingForCode = 0});

  final SharedJoinLink? sharedLink;
  final List<JoinInvitation> invitations;

  /// People who registered from the shared link but have not entered the code emailed to them yet.
  final int waitingForCode;

  factory StaffJoinOverview.fromJson(Map<String, dynamic> json) => StaffJoinOverview(
        sharedLink: json['sharedLink'] is Map
            ? SharedJoinLink.fromJson(Map<String, dynamic>.from(json['sharedLink'] as Map))
            : null,
        invitations: [
          for (final item in (json['invitations'] as List? ?? const []))
            JoinInvitation.fromJson(Map<String, dynamic>.from(item as Map)),
        ],
        waitingForCode: json['waitingForCode'] as int? ?? 0,
      );
}
