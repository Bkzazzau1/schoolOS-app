import '../../features/account/domain/organization_membership.dart';
import '../../shared/models/school_membership.dart';
import '../network/api_client.dart';
import '../network/api_exceptions.dart';
import '../notifications/push_token_provider.dart';
import '../tenancy/school_session_controller.dart';
import 'token_store.dart';

class OnboardingStep {
  const OnboardingStep({
    required this.key,
    required this.label,
    required this.completed,
  });

  final String key;
  final String label;
  final bool completed;

  factory OnboardingStep.fromJson(Map<String, dynamic> json) => OnboardingStep(
        key: json['key'] as String? ?? '',
        label: json['label'] as String? ?? '',
        completed: json['completed'] as bool? ?? false,
      );
}

class AccountOnboardingStatus {
  const AccountOnboardingStatus({
    required this.applicable,
    required this.ready,
    required this.completedCount,
    required this.totalCount,
    required this.steps,
  });

  const AccountOnboardingStatus.notApplicable()
      : applicable = false,
        ready = true,
        completedCount = 0,
        totalCount = 0,
        steps = const [];

  final bool applicable;
  final bool ready;
  final int completedCount;
  final int totalCount;
  final List<OnboardingStep> steps;

  factory AccountOnboardingStatus.fromJson(Map<String, dynamic> json) =>
      AccountOnboardingStatus(
        applicable: json['applicable'] as bool? ?? false,
        ready: json['ready'] as bool? ?? true,
        completedCount: json['completedCount'] as int? ?? 0,
        totalCount: json['totalCount'] as int? ?? 0,
        steps: [
          for (final item in (json['steps'] as List? ?? const []))
            if (item is Map)
              OnboardingStep.fromJson(Map<String, dynamic>.from(item)),
        ],
      );
}

class EmailVerificationDispatch {
  const EmailVerificationDispatch({
    required this.verified,
    required this.sent,
    this.expiresAt,
  });

  final bool verified;
  final bool sent;
  final DateTime? expiresAt;

  factory EmailVerificationDispatch.fromJson(Map<String, dynamic> json) {
    final rawExpiresAt = json['expiresAt'];
    return EmailVerificationDispatch(
      verified: json['verified'] as bool? ?? false,
      sent: json['sent'] as bool? ?? false,
      expiresAt: rawExpiresAt is String ? DateTime.tryParse(rawExpiresAt) : null,
    );
  }
}

class AuthProfile {
  const AuthProfile({
    required this.id,
    required this.email,
    required this.name,
    required this.memberships,
    this.organizations = const [],
    this.mustChangePassword = false,
    this.emailVerified = true,
    this.onboarding = const AccountOnboardingStatus.notApplicable(),
  });

  final String id;
  final String email;
  final String name;
  final List<SchoolMembership> memberships;
  final List<OrganizationMembership> organizations;
  final bool mustChangePassword;
  final bool emailVerified;
  final AccountOnboardingStatus onboarding;

  factory AuthProfile.fromJson(Map<String, dynamic> json) => AuthProfile(
        id: json['id'] as String,
        email: json['email'] as String? ?? '',
        name: (json['name'] as String?) ?? '',
        mustChangePassword: json['mustChangePassword'] as bool? ?? false,
        emailVerified: json['emailVerified'] as bool? ?? true,
        onboarding: json['onboarding'] is Map
            ? AccountOnboardingStatus.fromJson(
                Map<String, dynamic>.from(json['onboarding'] as Map),
              )
            : const AccountOnboardingStatus.notApplicable(),
        memberships: [
          for (final item in (json['memberships'] as List? ?? const []))
            ?_membership(Map<String, dynamic>.from(item as Map)),
        ],
        organizations: [
          for (final item in ((json['organizations'] ?? json['organizationMemberships']) as List? ?? const []))
            ?_organizationMembership(Map<String, dynamic>.from(item as Map)),
        ],
      );

  static SchoolMembership? _membership(Map<String, dynamic> json) {
    if (!SchoolRole.values.any((role) => role.name == json['role'])) return null;
    return SchoolMembership.fromJson(json);
  }

  static OrganizationMembership? _organizationMembership(Map<String, dynamic> json) {
    try {
      return OrganizationMembership.fromJson(json);
    } on FormatException {
      return null;
    }
  }
}

class InvitationPreview {
  const InvitationPreview({
    required this.schoolName,
    required this.staffName,
    required this.maskedEmail,
    required this.expiresAt,
    required this.accountExists,
  });

  final String schoolName;
  final String staffName;
  final String maskedEmail;
  final DateTime expiresAt;
  final bool accountExists;

  factory InvitationPreview.fromJson(Map<String, dynamic> json) => InvitationPreview(
        schoolName: json['schoolName'] as String? ?? '',
        staffName: json['staffName'] as String? ?? '',
        maskedEmail: json['email'] as String? ?? '',
        expiresAt: DateTime.parse(json['expiresAt'] as String),
        accountExists: json['accountExists'] as bool? ?? false,
      );
}

class AcceptedInvitation {
  const AcceptedInvitation({
    required this.profile,
    required this.membership,
    required this.staffId,
  });

  final AuthProfile profile;
  final SchoolMembership membership;
  final String staffId;
}

class AuthRepository {
  AuthRepository({
    required ApiClient api,
    required TokenStore tokens,
    required SchoolSessionController schoolSession,
    PushTokenProvider? pushTokens,
  })  : _api = api,
        _tokens = tokens,
        _schoolSession = schoolSession,
        _pushTokens = pushTokens;

  final ApiClient _api;
  final TokenStore _tokens;
  final SchoolSessionController _schoolSession;
  final PushTokenProvider? _pushTokens;

  Future<AuthProfile> signIn(String identifier, String password) async {
    final data = await _api.post(
      'auth/token/',
      body: {'identifier': identifier.trim(), 'password': password},
      authenticated: false,
    );
    await _storeTokenPair(data);
    await syncPushToken();
    return refreshProfile();
  }

  /// Registers this device's current push token (if push is available at all
  /// here - see [PushTokenProvider]) against the signed-in account. Best
  /// effort: never throws, and never blocks sign-in or app startup on a
  /// failure here.
  Future<void> syncPushToken() async {
    final provider = _pushTokens;
    if (provider == null) return;
    try {
      final token = await provider.currentToken();
      final platform = provider.platform;
      if (token == null || platform == null) return;
      await _api.post(
        'auth/device-tokens/',
        body: {'token': token, 'platform': platform},
      );
    } catch (_) {
      // Best-effort: see method doc.
    }
  }

  Future<void> _unregisterPushToken() async {
    final provider = _pushTokens;
    if (provider == null) return;
    try {
      final token = await provider.currentToken();
      if (token == null) return;
      await _api.post('auth/device-tokens/unregister/', body: {'token': token});
    } catch (_) {
      // Best-effort, same as the logout call in signOut below.
    }
  }

  /// Creates a school-office recovery request without revealing whether the
  /// identifier exists. The backend deliberately returns the same answer for a
  /// known and unknown login ID.
  Future<String> requestPasswordRecovery(String identifier) async {
    final data = await _api.post(
      'credentials/recovery/request/',
      authenticated: false,
      body: {'identifier': identifier.trim()},
    );
    if (data is! Map || data['accepted'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return data['message'] as String? ??
        'If that login ID belongs to a Student or Parent account, the school office can review the recovery request.';
  }

  /// Emails a 6-digit reset code to a real Proprietor/staff (email-login)
  /// account. Like [requestPasswordRecovery], the backend deliberately
  /// returns the same accepted answer whether or not the email belongs to an
  /// account, so this never reveals that either.
  Future<String> requestEmailPasswordReset(String email) async {
    final data = await _api.post(
      'credentials/password-reset/request/',
      authenticated: false,
      body: {'email': email.trim()},
    );
    if (data is! Map || data['accepted'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return data['message'] as String? ??
        'If that email belongs to a SkulGen staff or proprietor account, a reset code has been sent to it.';
  }

  /// Confirms the code from [requestEmailPasswordReset] and sets the new
  /// password. A wrong or expired code, or a password the server's own
  /// policy refuses, surfaces as an [ApiException] with the server's own
  /// message.
  Future<void> confirmEmailPasswordReset({
    required String email,
    required String code,
    required String newPassword,
  }) async {
    final data = await _api.post(
      'credentials/password-reset/confirm/',
      authenticated: false,
      body: {
        'email': email.trim(),
        'code': code.trim(),
        'newPassword': newPassword,
      },
    );
    if (data is! Map || data['reset'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
  }

  Future<AuthProfile> registerProprietor({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String organizationName,
    String phone = '',
  }) async {
    final data = await _api.post(
      'auth/register/',
      authenticated: false,
      body: {
        'firstName': firstName.trim(),
        'lastName': lastName.trim(),
        'email': email.trim().toLowerCase(),
        'password': password,
        'organizationName': organizationName.trim(),
        if (phone.trim().isNotEmpty) 'phone': phone.trim(),
      },
    );
    await _storeTokenPair(data);
    return refreshProfile();
  }

  Future<void> _storeTokenPair(Object? data) async {
    if (data is! Map || data['access'] is! String || data['refresh'] is! String) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    await _tokens.write(
      AuthTokens(
        access: data['access'] as String,
        refresh: data['refresh'] as String,
      ),
    );
  }

  Future<AuthProfile> refreshProfile() async {
    final data = await _api.get('me/');
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    final profile = AuthProfile.fromJson(Map<String, dynamic>.from(data));
    await _schoolSession.setMemberships(profile.memberships);
    return profile;
  }

  Future<AuthProfile> completeInitialPassword(String newPassword) async {
    final data = await _api.post(
      'auth/password/initial-change/',
      body: {'newPassword': newPassword},
    );
    if (data is! Map || data['changed'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return refreshProfile();
  }

  Future<EmailVerificationDispatch> sendEmailVerification() async {
    final data = await _api.post(
      'auth/email-verification/send/',
      body: const {},
    );
    if (data is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return EmailVerificationDispatch.fromJson(
      Map<String, dynamic>.from(data),
    );
  }

  Future<AuthProfile> confirmEmailVerification(String code) async {
    final data = await _api.post(
      'auth/email-verification/confirm/',
      body: {'code': code.trim()},
    );
    if (data is! Map || data['verified'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    return refreshProfile();
  }

  Future<InvitationPreview> previewInvitation(String token) async {
    final data = await _api.get('invitations/$token/', authenticated: false);
    return InvitationPreview.fromJson(
      Map<String, dynamic>.from(data as Map),
    );
  }

  Future<AcceptedInvitation> acceptInvitation(
    String token, {
    required String firstName,
    required String lastName,
    required String password,
  }) async {
    final data = await _api.post(
      'invitations/$token/accept/',
      authenticated: false,
      body: {
        'firstName': firstName.trim(),
        'lastName': lastName.trim(),
        'password': password,
      },
    );
    return _finishAccepting(data);
  }

  Future<AcceptedInvitation> acceptInvitationWithAccount(
    String token, {
    required String email,
    required String password,
  }) async {
    await signIn(email, password);
    final data = await _api.post(
      'invitations/$token/accept/',
      body: const {},
    );
    return _finishAccepting(data);
  }

  Future<AcceptedInvitation> _finishAccepting(Object? data) async {
    if (data is! Map ||
        data['access'] is! String ||
        data['refresh'] is! String ||
        data['membership'] is! Map) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    await _storeTokenPair(data);
    await syncPushToken();
    final membership = SchoolMembership.fromJson(
      Map<String, dynamic>.from(data['membership'] as Map),
    );
    final profile = await refreshProfile();
    return AcceptedInvitation(
      profile: profile,
      membership: membership,
      staffId: data['staffId'] as String? ?? '',
    );
  }

  /// Deletes the signed-in person's own account on the server (the password
  /// is asked for again there), then forgets the session on this device.
  /// Throws the server's own answer when it refuses - a wrong password, or an
  /// owner who must first hand over the schools they alone own - and in that
  /// case nothing here changes.
  Future<void> deleteAccount(String password) async {
    final data = await _api.post('auth/account/delete/', body: {'password': password});
    if (data is! Map || data['deleted'] != true) {
      throw const ApiException(500, 'The server sent an unexpected answer.');
    }
    await _tokens.clear();
    await _schoolSession.clear();
  }

  Future<bool> hasSession() async => await _tokens.read() != null;

  /// Signs out of this device. Revoking the refresh token server-side is
  /// best-effort: a network failure, or the token already being invalid,
  /// never stops the device from signing out locally.
  Future<void> signOut() async {
    final tokens = await _tokens.read();
    if (tokens != null) {
      await _unregisterPushToken();
      try {
        await _api.post('auth/logout/', body: {'refresh': tokens.refresh});
      } catch (_) {
        // Swallowed on purpose: see the method doc.
      }
    }
    await _tokens.clear();
    await _schoolSession.clear();
  }
}
