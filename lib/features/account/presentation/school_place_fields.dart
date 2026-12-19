import 'package:flutter/material.dart';

import '../domain/nigerian_states.dart';

/// The school's state (from the list) and its LGA (typed), used when a school is
/// created and when an owner adds them to a school made before they were asked.
class SchoolPlaceFields extends StatelessWidget {
  const SchoolPlaceFields({
    super.key,
    required this.state,
    required this.onStateChanged,
    required this.lgaController,
    this.enabled = true,
  });

  final String? state;
  final ValueChanged<String?> onStateChanged;
  final TextEditingController lgaController;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        DropdownButtonFormField<String>(
          key: const ValueKey('school-state'),
          initialValue: state == null || state!.isEmpty ? null : state,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'State',
            prefixIcon: Icon(Icons.map_outlined),
          ),
          items: [
            for (final (value, label) in nigerianStates)
              DropdownMenuItem(value: value, child: Text(label)),
          ],
          onChanged: enabled ? onStateChanged : null,
          validator: (value) => value == null || value.isEmpty ? 'Choose the state' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const ValueKey('school-lga'),
          controller: lgaController,
          enabled: enabled,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Local government area (LGA)',
            hintText: 'e.g. Chikun',
            prefixIcon: Icon(Icons.location_city_outlined),
          ),
          validator: (value) => (value?.trim().length ?? 0) < 2 ? 'Enter the LGA' : null,
        ),
      ],
    );
  }
}
