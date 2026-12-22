/// A school's free months and discounts, the codes it has used, and its invites
/// (`GET schools/{id}/rewards/`). They come off the school's SkulGen bills.
class SchoolRewards {
  const SchoolRewards({
    required this.rewards,
    required this.monthsLeft,
    required this.codesUsed,
    required this.invites,
    this.message = '',
  });

  final List<RewardItem> rewards;
  final int monthsLeft;
  final List<UsedCode> codesUsed;
  final InviteSummary invites;

  /// Set after using a code: what it gave.
  final String message;

  factory SchoolRewards.fromJson(Map<String, dynamic> json) => SchoolRewards(
        rewards: [
          for (final item in (json['rewards'] as List? ?? const []))
            if (item is Map) RewardItem.fromJson(Map<String, dynamic>.from(item)),
        ],
        monthsLeft: (json['monthsLeft'] as num?)?.toInt() ?? 0,
        codesUsed: [
          for (final item in (json['codesUsed'] as List? ?? const []))
            if (item is Map) UsedCode.fromJson(Map<String, dynamic>.from(item)),
        ],
        invites: InviteSummary.fromJson(Map<String, dynamic>.from(json['invites'] as Map? ?? const {})),
        message: json['message'] as String? ?? '',
      );
}

class RewardItem {
  const RewardItem({
    required this.id,
    required this.label,
    required this.from,
    required this.months,
    required this.monthsLeft,
    required this.status,
  });

  final String id;

  /// For example "1 free month" or "20% off for 3 months".
  final String label;

  /// Where it came from, for example "Invite from Kings College".
  final String from;
  final int months;
  final int monthsLeft;

  /// active, used or cancelled.
  final String status;

  bool get active => status == 'active';

  factory RewardItem.fromJson(Map<String, dynamic> json) => RewardItem(
        id: json['id'] as String? ?? '',
        label: json['label'] as String? ?? '',
        from: json['from'] as String? ?? '',
        months: (json['months'] as num?)?.toInt() ?? 0,
        monthsLeft: (json['monthsLeft'] as num?)?.toInt() ?? 0,
        status: json['status'] as String? ?? '',
      );
}

class UsedCode {
  const UsedCode({required this.code, required this.label});

  final String code;
  final String label;

  factory UsedCode.fromJson(Map<String, dynamic> json) =>
      UsedCode(code: json['code'] as String? ?? '', label: json['label'] as String? ?? '');
}

class InviteSummary {
  const InviteSummary({
    required this.active,
    required this.code,
    required this.link,
    required this.shareText,
    required this.referrerReward,
    required this.welcomeReward,
    required this.invited,
    this.invitedBy,
  });

  /// Whether invites are on at all.
  final bool active;
  final String code;
  final String link;
  final String shareText;

  /// What this school gets when a school it invited pays its first bill.
  final String referrerReward;

  /// What the invited school gets when it joins.
  final String welcomeReward;
  final List<InvitedSchool> invited;
  final String? invitedBy;

  factory InviteSummary.fromJson(Map<String, dynamic> json) => InviteSummary(
        active: json['active'] as bool? ?? false,
        code: json['code'] as String? ?? '',
        link: json['link'] as String? ?? '',
        shareText: json['shareText'] as String? ?? '',
        referrerReward: json['referrerReward'] as String? ?? '',
        welcomeReward: json['welcomeReward'] as String? ?? '',
        invited: [
          for (final item in (json['invited'] as List? ?? const []))
            if (item is Map) InvitedSchool.fromJson(Map<String, dynamic>.from(item)),
        ],
        invitedBy: json['invitedBy'] as String?,
      );
}

class InvitedSchool {
  const InvitedSchool({required this.school, required this.status, required this.statusLabel});

  final String school;

  /// waiting, rewarded or cancelled.
  final String status;
  final String statusLabel;

  factory InvitedSchool.fromJson(Map<String, dynamic> json) => InvitedSchool(
        school: json['school'] as String? ?? '',
        status: json['status'] as String? ?? '',
        statusLabel: json['statusLabel'] as String? ?? '',
      );
}
