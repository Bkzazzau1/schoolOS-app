import 'package:flutter/material.dart';

import '../../billing/data/billing_repository.dart';
import '../../billing/presentation/rewards_card.dart';
import '../../billing/presentation/school_plan_card.dart';

/// The owner's Subscription page: this school's own SkulGen plan (its free start, its price
/// for its number of students, paying, what locks after the free start, its bills) and its
/// free months and invites. Only ever built when BillingScope is present (a connected server);
/// the calling nav hides this destination otherwise.
class ProprietorSubscriptionPage extends StatefulWidget {
  const ProprietorSubscriptionPage({
    super.key,
    required this.organizationId,
    required this.schoolId,
    required this.schoolName,
    required this.repository,
  });

  /// Empty when this school has not been linked to an organization account yet.
  final String organizationId;
  final String schoolId;
  final String schoolName;
  final BillingRepository repository;

  @override
  State<ProprietorSubscriptionPage> createState() => _ProprietorSubscriptionPageState();
}

class _ProprietorSubscriptionPageState extends State<ProprietorSubscriptionPage> {
  /// Bumped when a code is used, so the plan card reloads and shows the new price.
  int _planVersion = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.all(constraints.maxWidth < 700 ? 16 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'PROPRIETOR · SUBSCRIPTION',
              style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 1.1),
            ),
            const SizedBox(height: 5),
            Text('Subscription', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 5),
            Text("${widget.schoolName}'s SkulGen plan, free months and invites."),
            const SizedBox(height: 18),
            if (widget.organizationId.isEmpty || widget.schoolId.isEmpty)
              const Card(
                elevation: 0,
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('This school has not been linked to a SkulGen account yet.'),
                ),
              )
            else ...[
              SchoolPlanCard(
                key: ValueKey('plan-${widget.schoolId}-$_planVersion'),
                schoolId: widget.schoolId,
                repository: widget.repository,
              ),
              const SizedBox(height: 14),
              RewardsCard(
                key: ValueKey('rewards-${widget.schoolId}'),
                schoolId: widget.schoolId,
                repository: widget.repository,
                onChanged: () => setState(() => _planVersion++),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
