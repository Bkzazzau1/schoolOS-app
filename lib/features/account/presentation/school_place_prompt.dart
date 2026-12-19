import 'package:flutter/material.dart';

import '../../../core/network/api_exceptions.dart';
import '../data/organization_repository.dart';
import '../domain/organization_membership.dart';
import '../domain/organization_school_summary.dart';
import 'school_place_fields.dart';

/// Asks the owner for the state and LGA of any of their schools created before
/// the app asked for them. Shows nothing once every school has both, when the
/// list cannot be loaded, or for someone who cannot change the schools.
class SchoolPlacePrompt extends StatefulWidget {
  const SchoolPlacePrompt({super.key, required this.organization, required this.repository});

  final OrganizationMembership organization;
  final OrganizationRepository repository;

  @override
  State<SchoolPlacePrompt> createState() => _SchoolPlacePromptState();
}

class _SchoolPlacePromptState extends State<SchoolPlacePrompt> {
  List<OrganizationSchoolSummary> _missing = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!widget.organization.canCreateSchools) return;
    try {
      final schools = await widget.repository.schools(widget.organization.organizationId);
      if (!mounted) return;
      setState(() => _missing = [for (final s in schools) if (s.placeMissing) s]);
    } catch (_) {
      // Only a reminder: if the list cannot be loaded now, it is asked next time.
    }
  }

  Future<void> _add(OrganizationSchoolSummary school) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _PlaceDialog(
        school: school,
        save: (state, lga) => widget.repository.setSchoolPlace(
          widget.organization.organizationId,
          school.id,
          state: state,
          lga: lga,
        ),
      ),
    );
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_missing.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Card(
      key: const ValueKey('school-place-prompt'),
      elevation: 0,
      color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.45),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.map_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Where are your schools?',
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Add the state and local government area of each school, so SkulGen can tell you about what is happening near you.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 6),
            for (final school in _missing)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(school.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(school.location.isEmpty ? 'State and LGA not given' : school.location),
                trailing: FilledButton.tonal(
                  onPressed: () => _add(school),
                  child: const Text('Add'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaceDialog extends StatefulWidget {
  const _PlaceDialog({required this.school, required this.save});

  final OrganizationSchoolSummary school;
  final Future<Object?> Function(String state, String lga) save;

  @override
  State<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends State<_PlaceDialog> {
  final _form = GlobalKey<FormState>();
  late final _lga = TextEditingController(text: widget.school.lga);
  late String? _state = widget.school.state.isEmpty ? null : widget.school.state;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _lga.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false) || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.save(_state!, _lga.text);
      if (mounted) Navigator.of(context).pop(true);
    } on ApiException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'It could not be saved. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.school.name),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SchoolPlaceFields(
                state: _state,
                onStateChanged: (value) => setState(() => _state = value),
                lgaController: _lga,
                enabled: !_busy,
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: _busy ? null : _submit, child: const Text('Save')),
      ],
    );
  }
}
