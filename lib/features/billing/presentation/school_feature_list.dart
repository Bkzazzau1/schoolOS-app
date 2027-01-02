import 'package:flutter/material.dart';

import '../domain/school_plan.dart';

/// Every SkulGen feature in its groups, with the ones this school has ticked. A feature the
/// school does not have says which packages include it; the ones every school keeps, and the
/// ones ordered from SkulGen separately, say so. It shows no prices, so the Android app shows it too.
class SchoolFeatureList extends StatelessWidget {
  const SchoolFeatureList({super.key, required this.plan});

  final SchoolPlan plan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groups = plan.catalogGroups;
    if (groups.isEmpty) return const SizedBox.shrink();
    final force = plan.inForce;
    final title = switch (force.mode) {
      'everything' => 'Every feature is open',
      'package' => 'What your school has: the ${force.packageName} package',
      _ => 'What your school has',
    };
    final note = switch (force.reason) {
      'free_start' => 'During your free start every feature is open. Afterwards your school keeps the features of its package.',
      'paid_before_packages' => 'Your plan was paid before packages, so it includes every feature until it ends.',
      'unpaid' when plan.locksOn => 'Only the features every school keeps are open.',
      _ => '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
        if (note.isNotEmpty) Text(note),
        if (!plan.locksOn && force.mode != 'everything')
          Text(
            'Packages are not switched on yet, so for now every feature stays open.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        for (final group in groups) _Group(plan: plan, name: group.group, features: group.features),
      ],
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.plan, required this.name, required this.features});

  final SchoolPlan plan;
  final String name;
  final List<CatalogFeature> features;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final addOns = features.every((f) => f.addOn);
    final have = features.where((f) => f.included).length;
    final subtitle = addOns
        ? 'Ordered from SkulGen separately'
        : have == features.length
            ? (features.length == 1 ? 'In your school' : 'All ${features.length} in your school')
            : '$have of ${features.length} in your school';
    return Theme(
      data: theme.copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: Text(name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        subtitle: Text(subtitle, style: theme.textTheme.bodySmall),
        children: [for (final feature in features) _Row(plan: plan, feature: feature)],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.plan, required this.feature});

  final SchoolPlan plan;
  final CatalogFeature feature;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (IconData icon, Color color, String? note) = feature.addOn
        ? (Icons.add_circle_outline_rounded, scheme.onSurfaceVariant, 'Ordered separately')
        : feature.included
            ? (Icons.check_circle_rounded, scheme.primary, feature.core ? 'Every school' : null)
            : (Icons.remove_circle_outline_rounded, scheme.onSurfaceVariant, _inPackages());
    return Semantics(
      label: '${feature.name}: ${feature.addOn ? 'ordered separately' : feature.included ? 'in your school' : 'not in your school'}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    feature.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: feature.included || feature.addOn ? null : scheme.onSurfaceVariant,
                    ),
                  ),
                  if (feature.summary.isNotEmpty)
                    Text(feature.summary, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            if (note != null) ...[
              const SizedBox(width: 10),
              Text(note, style: theme.textTheme.labelMedium?.copyWith(color: color, fontWeight: FontWeight.w700)),
            ],
          ],
        ),
      ),
    );
  }

  String? _inPackages() {
    final names = [for (final code in feature.inPackages) plan.packageName(code)];
    if (names.isEmpty) return null;
    if (names.length == 1) return 'In ${names.single}';
    return 'In ${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  }
}
