import 'package:flutter/material.dart';

import '../../../core/legal/legal_links.dart';
import '../../../core/legal/privacy_policy_link.dart';
import '../../../core/network/api_exceptions.dart';

/// Deleting your own SkulGen account. Says plainly what goes and what a school
/// keeps, then asks for the password again before anything happens.
class DeleteAccountPage extends StatefulWidget {
  const DeleteAccountPage({super.key, required this.onDelete});

  /// Deletes the account and leaves the signed-in area. Throws the server's
  /// answer when it refuses.
  final Future<void> Function(String password) onDelete;

  @override
  State<DeleteAccountPage> createState() => _DeleteAccountPageState();
}

class _DeleteAccountPageState extends State<DeleteAccountPage> {
  final _password = TextEditingController();
  bool _understood = false;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  bool get _canSubmit => _understood && _password.text.isNotEmpty && !_busy;

  Future<void> _submit() async {
    if (!_canSubmit) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onDelete(_password.text);
      // The session is over and the app has already moved to the sign-in page.
    } on ApiOfflineException {
      _fail('SkulGen could not reach the server. Connect to the internet and try again.');
    } on SessionExpiredException catch (error) {
      _fail(error.message);
    } on ApiException catch (error) {
      _fail(error.message);
    }
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Delete account')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
              children: [
                Text(
                  'Delete your SkulGen account',
                  style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  'This is permanent and cannot be undone.',
                  style: theme.textTheme.bodyLarge?.copyWith(color: scheme.error),
                ),
                const SizedBox(height: 20),
                const _Section(
                  icon: Icons.delete_outline_rounded,
                  title: 'What is deleted',
                  lines: [
                    'Your login: your email or other login ID, your name on the account and your password.',
                    'Your access to every school and organization on SkulGen.',
                    'Your signed-in devices, and everything SkulGen saved on this device.',
                  ],
                ),
                const SizedBox(height: 14),
                const _Section(
                  icon: Icons.school_outlined,
                  title: 'What a school keeps',
                  lines: [
                    'Records a school holds about you as its staff member, student or parent - a staff file, results, attendance or fee history - belong to that school and stay with it. Ask the school to correct or remove those.',
                    'An organization only you own that runs no school is closed with your account.',
                  ],
                ),
                const SizedBox(height: 22),
                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(_error!, style: TextStyle(color: scheme.onErrorContainer)),
                  ),
                  const SizedBox(height: 14),
                ],
                TextField(
                  controller: _password,
                  obscureText: !_showPassword,
                  enabled: !_busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submit(),
                  decoration: InputDecoration(
                    labelText: 'Your password',
                    helperText: 'Enter your password to confirm it is you.',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _showPassword ? 'Hide password' : 'Show password',
                      onPressed: () => setState(() => _showPassword = !_showPassword),
                      icon: Icon(_showPassword ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  value: _understood,
                  onChanged: _busy ? null : (value) => setState(() => _understood = value ?? false),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('I understand that my account will be permanently deleted.'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _canSubmit ? _submit : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.error,
                    foregroundColor: scheme.onError,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  icon: _busy
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.delete_forever_outlined),
                  label: Text(_busy ? 'Deleting...' : 'Delete my account'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                  child: const Text('Keep my account'),
                ),
                const SizedBox(height: 16),
                Text(
                  'Need help, or cannot delete here? Email $supportEmail, or delete your account on the web.',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => openLegalPage(context, accountDeletionUrl),
                    child: const Text('Delete on the web'),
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

class _Section extends StatelessWidget {
  const _Section({required this.icon, required this.title, required this.lines});

  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: 8),
              Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          for (final line in lines) ...[
            const SizedBox(height: 8),
            Text(line, style: theme.textTheme.bodyMedium?.copyWith(height: 1.4)),
          ],
        ],
      ),
    );
  }
}
