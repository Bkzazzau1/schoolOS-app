import 'package:flutter/material.dart';

import '../../../core/identity/identity_normalizer.dart';
import '../../../core/network/api_exceptions.dart';
import '../data/message_preferences_api.dart';

/// "SkulGen messages": the phone number SkulGen may text, and whether the person
/// wants SkulGen's own news and offers by email and by SMS.
class MessagePreferencesPage extends StatefulWidget {
  const MessagePreferencesPage({super.key, required this.api});

  final MessagePreferencesApi api;

  @override
  State<MessagePreferencesPage> createState() => _MessagePreferencesPageState();
}

class _MessagePreferencesPageState extends State<MessagePreferencesPage> {
  final _form = GlobalKey<FormState>();
  final _phone = TextEditingController();
  MessagePreferences? _loaded;
  bool _emails = true;
  bool _sms = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      _show(await widget.api.load());
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Your settings could not be loaded. Check your connection and try again.');
    }
  }

  void _show(MessagePreferences prefs) {
    if (!mounted) return;
    setState(() {
      _loaded = prefs;
      _phone.text = prefs.phone;
      _emails = prefs.marketingEmails;
      _sms = prefs.marketingSms;
    });
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false) || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _show(await widget.api.save(phone: _phone.text, marketingEmails: _emails, marketingSms: _sms));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved.')));
      }
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'It could not be saved. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loaded = _loaded;
    return Scaffold(
      appBar: AppBar(title: const Text('SkulGen messages')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: loaded == null
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: _error == null
                      ? const Center(child: CircularProgressIndicator())
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton(onPressed: _load, child: const Text('Try again')),
                          ],
                        ),
                )
              : Form(
                  key: _form,
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
                    children: [
                      Text(
                        'How SkulGen reaches you',
                        style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'These are for SkulGen\'s own news and offers. Messages from your school, and notices about your account, always reach you.',
                        style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        key: const ValueKey('messages-phone'),
                        controller: _phone,
                        enabled: !_busy,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Phone number for SkulGen texts',
                          hintText: '080...',
                          prefixIcon: Icon(Icons.phone_outlined),
                          helperText: 'Leave empty to use the number your school has for you.',
                        ),
                        validator: (value) {
                          final text = value?.trim() ?? '';
                          if (text.isNotEmpty && normalizeNigerianPhone(text) == null) {
                            return 'Enter an 11-digit number, e.g. 08031234567';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 16),
                      SwitchListTile(
                        key: const ValueKey('messages-email'),
                        contentPadding: EdgeInsets.zero,
                        value: _emails,
                        onChanged: _busy || !loaded.emailUsable ? null : (value) => setState(() => _emails = value),
                        title: const Text('SkulGen news by email'),
                        subtitle: Text(
                          loaded.emailUsable ? 'To ${loaded.email}' : 'You sign in without an email address, so SkulGen does not email you.',
                        ),
                      ),
                      SwitchListTile(
                        key: const ValueKey('messages-sms'),
                        contentPadding: EdgeInsets.zero,
                        value: _sms,
                        onChanged: _busy ? null : (value) => setState(() => _sms = value),
                        title: const Text('SkulGen news by SMS'),
                        subtitle: const Text('Offers and news from SkulGen, now and then.'),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
                      ],
                      const SizedBox(height: 20),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _save,
                          icon: _busy
                              ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.check_rounded),
                          label: const Text('Save'),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
