import 'package:flutter/material.dart';

import '../../../shared/models/school_membership.dart';
import '../../attendance/data/attendance_api.dart';
import '../../attendance/presentation/attendance_overview_page.dart';
import '../../bankconnect/presentation/collections_hub_page.dart';
import '../../mandates/presentation/mandates_hub_page.dart';
import '../../papers/presentation/paper_review_tile.dart';
import '../../plan_signing/presentation/plan_signing_tile.dart';
import '../../print/presentation/print_duty_tile.dart';
import '../data/my_duties_repository.dart';

/// Where a holder of a Mandates or Smart Money Collection duty reaches the hub that duty unlocks,
/// when they log in under a role whose workspace has no menu path to it (Finance Office and the
/// Proprietor already have their own direct menu entries and never need this screen). Shows nothing
/// made up: a person who holds no such duty sees a plain honest message, never a fabricated hub.
class MyDutiesPage extends StatefulWidget {
  const MyDutiesPage({super.key, required this.membership, required this.repository});

  final SchoolMembership membership;
  final MyDutiesRepository repository;

  @override
  State<MyDutiesPage> createState() => _MyDutiesPageState();
}

class _MyDutiesPageState extends State<MyDutiesPage> {
  late Future<(Set<String>, Set<String>)> _duties = _read();

  Future<(Set<String>, Set<String>)> _read() async =>
      (await widget.repository.activeDuties(), await widget.repository.activeJobRoles());

  void _refresh() => setState(() {
    _duties = _read();
  });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(Set<String>, Set<String>)>(
      future: _duties,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final (duties, jobRoles) = snapshot.data!;
        final hasMandates = duties.any(myDutiesMandateDuties.contains);
        final hasCollections = duties.any(myDutiesCollectionDuties.contains);
        final hasPrint = holdsPrintDuty(duties, role: widget.membership.role);
        final hasPapers = reviewsPapers(widget.membership, duties: duties, jobRoles: jobRoles);
        final hasPlans = signsLessonPlans(widget.membership, duties: duties, jobRoles: jobRoles);
        // A section head (Head Teacher of a stage) sees their stage's registers and decides how many a day.
        final headsStage = jobRoles.contains('sectionHead');
        if (!hasMandates && !hasCollections && !hasPrint && !hasPapers && !hasPlans && !headsStage) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.badge_outlined, size: 42, color: Theme.of(context).colorScheme.outline),
                    const SizedBox(height: 12),
                    Text(
                      'The school owner has not given you a duty that opens a screen here yet.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (hasMandates)
              _DutyHubTile(
                icon: Icons.account_balance_outlined,
                title: 'Mandates & Direct Debit',
                subtitle: 'The duty you were given to manage providers, mandates or debit batches.',
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Mandates & Direct Debit')),
                    body: MandatesHubPage(membership: widget.membership, onChanged: _refresh),
                  ),
                )),
              ),
            if (hasCollections)
              _DutyHubTile(
                icon: Icons.payments_outlined,
                title: 'Smart Money Collection',
                subtitle: 'The duty you were given to manage collection providers, policy or batches.',
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Smart Money Collection')),
                    body: CollectionsHubPage(membership: widget.membership, onChanged: _refresh),
                  ),
                )),
              ),
            if (hasPrint)
              _DutyHubTile(
                icon: Icons.print_outlined,
                title: 'SkulGen Print orders',
                subtitle: duties.contains(printOrderDuty)
                    ? 'The duty you were given to prepare printed report card orders.'
                    : 'The duty you were given to pay for approved print orders.',
                onTap: () => openPrintOrders(
                  context,
                  membership: widget.membership,
                  database: widget.repository.database,
                  canPrepare: widget.membership.role == SchoolRole.principal && duties.contains(printOrderDuty),
                ),
              ),
            if (hasPapers)
              _DutyHubTile(
                key: const Key('papers-review-tile'),
                icon: Icons.fact_check_outlined,
                title: 'Question papers to review',
                subtitle: 'Check the tests and examinations teachers set, then approve them or send them back.',
                onTap: () => openPapersForReview(context, widget.membership),
              ),
            if (hasPlans)
              _DutyHubTile(
                key: const Key('plans-sign-tile'),
                icon: Icons.draw_outlined,
                title: 'Lesson plans to sign',
                subtitle: 'Read the lesson plans teachers send, then sign them or return them with what to change.',
                onTap: () => openPlansToSign(context, widget.membership),
              ),
            if (headsStage)
              _DutyHubTile(
                key: const Key('attendance-tile'),
                icon: Icons.fact_check_outlined,
                title: 'Attendance',
                subtitle: 'How many pupils came to school, class by class, and how many registers a day your stage calls.',
                onTap: () {
                  final api = AttendanceScope.maybeOf(context);
                  Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Attendance')),
                      body: AttendanceOverviewPage(membership: widget.membership, api: api),
                    ),
                  ));
                },
              ),
          ],
        );
      },
    );
  }
}

class _DutyHubTile extends StatelessWidget {
  const _DutyHubTile({super.key, required this.icon, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
        elevation: 0,
        child: ListTile(
          leading: Icon(icon),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: onTap,
        ),
      );
}
