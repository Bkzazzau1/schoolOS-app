import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';

/// How SkulGen itself may reach the signed-in person (`me/messages/` on the
/// server): the phone number for its texts, and whether they want SkulGen's
/// news and offers by email and by SMS. Messages from their school, and notices
/// about their account, are not affected by these.
class MessagePreferences {
  const MessagePreferences({
    required this.phone,
    required this.marketingEmails,
    required this.marketingSms,
    required this.email,
    required this.emailUsable,
  });

  /// 11 digits (080...), or empty for "the number my school has for me".
  final String phone;
  final bool marketingEmails;
  final bool marketingSms;

  /// The address SkulGen's emails go to; empty for someone who signs in with a
  /// phone number or admission number, who gets no email.
  final String email;
  final bool emailUsable;

  factory MessagePreferences.fromJson(Map<String, dynamic> json) => MessagePreferences(
        phone: json['phone'] as String? ?? '',
        marketingEmails: json['marketingEmails'] as bool? ?? true,
        marketingSms: json['marketingSms'] as bool? ?? true,
        email: json['email'] as String? ?? '',
        emailUsable: json['emailUsable'] as bool? ?? false,
      );
}

class MessagePreferencesApi {
  MessagePreferencesApi({required ApiClient api}) : _api = api;

  final ApiClient _api;

  Future<MessagePreferences> load() async => _read(await _api.get('me/messages/'));

  Future<MessagePreferences> save({
    required String phone,
    required bool marketingEmails,
    required bool marketingSms,
  }) async =>
      _read(await _api.put('me/messages/', body: {
        'phone': phone.trim(),
        'marketingEmails': marketingEmails,
        'marketingSms': marketingSms,
      }));

  MessagePreferences _read(Object? data) {
    if (data is! Map) throw const ApiException(500, 'The server sent an unexpected answer.');
    return MessagePreferences.fromJson(Map<String, dynamic>.from(data));
  }
}
