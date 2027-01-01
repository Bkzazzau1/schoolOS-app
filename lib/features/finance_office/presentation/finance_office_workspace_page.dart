import '../../staff_clock/presentation/staff_clock_button.dart';
import '../../print/presentation/print_duty_tile.dart';
import '../../../core/appearance/school_colors.dart';
import '../../account/presentation/account_menu_button.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../proprietor/data/concession_repository.dart';
import '../data/finance_ledger_repository.dart';
import '../../../core/appearance/school_logo.dart';
import '../../notifications/presentation/notifications_bell.dart';
import '../../../core/sync/sync_scope.dart';
import 'package:flutter/material.dart';

import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/presentation/administrator_workspace_page.dart';
import '../../bankconnect/presentation/collections_hub_page.dart';
import '../../community/data/community_repository.dart';
import '../../community/presentation/community_page.dart';
import '../../dashboard/presentation/dashboard_page.dart';
import '../../principal/presentation/principal_workspace_page.dart';
import '../../proprietor/presentation/proprietor_workspace_page.dart';
import '../../sync_center/presentation/sync_center_page.dart';
import '../data/finance_cashflow_repository.dart';
import '../data/finance_concessions_repository.dart';
import '../data/finance_office_dashboard_demo_data.dart';
import '../data/finance_store_repository.dart';
import '../domain/finance_office_dashboard_models.dart';
import 'finance_ai_page.dart';
import 'finance_cashflow_page.dart';
import 'finance_concessions_page.dart';
import 'finance_store_page.dart';
import 'finance_debt_aging_page.dart';
import 'finance_family_accounts_page.dart';
import 'finance_fee_structure_page.dart';
import '../../mandates/data/mandates_api.dart';
import '../../mandates/presentation/mandate_widgets.dart';
import '../../mandates/presentation/mandates_hub_page.dart';
import 'finance_office_dashboard_page.dart';
import 'finance_payroll_page.dart';
import 'finance_receipts_page.dart';
import 'finance_reconciliation_page.dart';
import 'finance_reminders_page.dart';
import 'finance_reports_page.dart';

class FinanceOfficeWorkspacePage extends StatefulWidget {
  const FinanceOfficeWorkspacePage({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
    required this.schoolAppearance,
    this.initialPage = 'dashboard',
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final SchoolAppearanceController schoolAppearance;
  final String initialPage;

  @override
  State<FinanceOfficeWorkspacePage> createState() =>
      _FinanceOfficeWorkspacePageState();
}

class _FinanceOfficeWorkspacePageState extends State<FinanceOfficeWorkspacePage> with SyncRefresh<FinanceOfficeWorkspacePage>, AccessAware<FinanceOfficeWorkspacePage> {
  /// The screens the owner allows this person (all of them until their access is known).
  List<FinanceOfficeNavItem> get _navigation =>
      visibleScreens('finance', financeOfficeNavigation, (item) => item.key);

  String _activeKey = 'dashboard';
  int _pendingSyncCount = 0;
  late final FinanceConcessionsRepository _concessions;
  late final FinanceLedgerRepository _ledger;
  late final FinanceStoreRepository _store;
  late final FinanceCashflowRepository _cashbook;

  FinanceOfficeNavItem get _activeItem => _navigation.firstWhere(
        (item) => item.key == _activeKey,
        orElse: () => _navigation.first,
      );

  @override
  void initState() {
    super.initState();
    if (_navigation.any((item) => item.key == widget.initialPage)) {
      _activeKey = widget.initialPage;
    }
    _concessions = FinanceConcessionsRepository(confirm: ServerConfirmScope.maybeOf(context),
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
    );
    _ledger = FinanceLedgerRepository(
      database: widget.localDatabase,
      session: widget.schoolSession,
      students: AdministratorStudentsRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
      concessions: ConcessionRepository(
        confirm: ServerConfirmScope.maybeOf(context),
        localDatabase: widget.localDatabase,
        schoolSession: widget.schoolSession,
      ),
    );
    _store = FinanceStoreRepository(
      database: widget.localDatabase,
      session: widget.schoolSession,
      students: AdministratorStudentsRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
    );
    _cashbook = FinanceCashflowRepository(database: widget.localDatabase, session: widget.schoolSession);
    _refreshPendingCount();
  }

  void _select(String key) {
    if (!_navigation.any((item) => item.key == key)) return;
    setState(() => _activeKey = key);
  }

  @override
  void onSynced() => _refreshPendingCount();

  void _refreshPendingCount() {
    final count = widget.localDatabase.pendingCount(
      tenantId: widget.membership.schoolId,
    );
    if (mounted) setState(() => _pendingSyncCount = count);
  }

  Future<void> _openSyncCenter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SyncCenterPage(
          localDatabase: widget.localDatabase,
          membership: widget.membership,
        ),
      ),
    );
    _refreshPendingCount();
  }

  Future<void> _switchSchool(SchoolMembership membership) async {
    if (membership.id == widget.membership.id) return;
    await widget.schoolSession.selectSchool(membership);
    if (!mounted) return;

    final Widget page = switch (membership.role) {
      SchoolRole.proprietor => ProprietorWorkspacePage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          schoolAppearance: widget.schoolAppearance,
        ),
      SchoolRole.administrator => AdministratorWorkspacePage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          schoolAppearance: widget.schoolAppearance,
        ),
      SchoolRole.principal => PrincipalWorkspacePage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          schoolAppearance: widget.schoolAppearance,
        ),
      SchoolRole.accountant => FinanceOfficeWorkspacePage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          schoolAppearance: widget.schoolAppearance,
        ),
      _ => DashboardPage(
          membership: membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          schoolAppearance: widget.schoolAppearance,
        ),
    };

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }

  Widget _content() => switch (_activeKey) {
        'dashboard' => FinanceOfficeDashboardPage(
            schoolName: widget.membership.schoolName,
            onNavigate: _select,
            ledger: _ledger,
            membership: widget.membership,
            extra: PrintDutyTile(membership: widget.membership, database: widget.localDatabase),
          ),
        'fee-structure' => FinanceFeeStructurePage(ledger: _ledger, onChanged: _refreshPendingCount),
        'scholarships' => FinanceConcessionsPage(
            repository: _concessions,
            onMutationQueued: _refreshPendingCount,
          ),
        'collections' => CollectionsHubPage(membership: widget.membership),
        'store' => FinanceStorePage(repository: _store, onChanged: _refreshPendingCount),
        'reminders' => FinanceRemindersPage(ledger: _ledger, schoolName: widget.membership.schoolName, onChanged: _refreshPendingCount),
        'mandates' => MandatesScope.maybeOf(context) != null ? MandatesHubPage(membership: widget.membership) : const MandatesNoServerNotice(),
        'debt-aging' => FinanceDebtAgingPage(ledger: _ledger, onChanged: _refreshPendingCount, onOpenReminders: () => _select('reminders')),
        'receipts' => FinanceReceiptsPage(ledger: _ledger, schoolName: widget.membership.schoolName, onChanged: _refreshPendingCount),
        'accounts' => FinanceFamilyAccountsPage(ledger: _ledger, onChanged: _refreshPendingCount),
        'reconciliation' => FinanceReconciliationPage(ledger: _ledger, onChanged: _refreshPendingCount),
        'expenses' => FinanceCashflowPage(repository: _cashbook, onChanged: _refreshPendingCount),
        'payroll' => FinancePayrollPage(
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          onChanged: _refreshPendingCount,
        ),
        'reports' => FinanceReportsPage(ledger: _ledger, schoolName: widget.membership.schoolName),
        'ai' => FinanceAiPage(ledger: _ledger),
        'community' => CommunityPage(
          schoolName: widget.membership.schoolName,
          repository: CommunityRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
          onBack: () => _select('dashboard'),
          onCommunityChanged: _refreshPendingCount,
        ),
        _ => _UpcomingFinanceFeature(
            item: _activeItem,
            onDashboard: () => _select('dashboard'),
          ),
      };

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth < 700
          ? _phone(context)
          : _wide(context, constraints),
    );
  }

  Widget _phone(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.primary,
        foregroundColor: Theme.of(context).colorScheme.onPrimary,
        titleTextStyle: schoolBarTitleStyle(context),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.membership.schoolName,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const Text('Finance Office', style: TextStyle(fontSize: 12)),
          ],
        ),
        actions: [
          const AccountMenuButton(),
          if (widget.schoolSession.canSwitchSchool)
            _SchoolSwitcherButton(
              activeMembership: widget.membership,
              memberships: widget.schoolSession.memberships,
              onSelected: _switchSchool,
            ),
          StaffClockButton(
            membership: widget.membership,
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          NotificationsBell(membership: widget.membership),
          IconButton(
            tooltip: _pendingSyncCount == 0
                ? 'Sync Center'
                : 'Sync Center · $_pendingSyncCount pending',
            onPressed: _openSyncCenter,
            icon: Badge(
              isLabelVisible: _pendingSyncCount > 0,
              label: Text('$_pendingSyncCount'),
              child: const Icon(Icons.cloud_sync_outlined),
            ),
          ),
          Builder(
            builder: (context) => IconButton(
              onPressed: () => Scaffold.of(context).openEndDrawer(),
              icon: const Icon(Icons.menu_rounded),
              tooltip: 'Finance menu',
            ),
          ),
        ],
      ),
      endDrawer: SchoolDrawer(
        child: SafeArea(
          child: ListView(
            children: [
              const ListTile(
                title: Text('Finance Office', style: TextStyle(fontWeight: FontWeight.w900)),
                subtitle: Text('Finance operations'),
              ),
              const Divider(),
              for (final item in _navigation)
                ListTile(
                  selected: item.key == _activeKey,
                  leading: Icon(_iconFor(item.key)),
                  title: Text(item.label),
                  onTap: () {
                    Navigator.of(context).pop();
                    _select(item.key);
                  },
                ),
              const Divider(),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(financeOfficeScopeBoundary, style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Text(_activeItem.label, style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
          Expanded(child: _content()),
        ],
      ),
    );
  }

  Widget _wide(BuildContext context, BoxConstraints constraints) {
    final extended = constraints.maxWidth >= 1180;
    return Scaffold(
      body: Row(
        children: [
          SafeArea(
            child: SchoolSideMenu(
              width: extended ? 290 : 88,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: extended
                        ? ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: SchoolLogo(schoolName: widget.membership.schoolName),
                            title: Text(
                              widget.membership.schoolName,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w900),
                            ),
                            subtitle: const Text('Finance Office'),
                          )
                        : SchoolLogo(schoolName: widget.membership.schoolName),
                  ),
                  if (extended)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('ACTIVE SCHOOL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
                              const SizedBox(height: 4),
                              Text(widget.membership.schoolName, style: const TextStyle(fontWeight: FontWeight.w900)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final item in _navigation)
                          ListTile(
                            selected: item.key == _activeKey,
                            leading: Icon(_iconFor(item.key)),
                            title: extended ? Text(item.label) : null,
                            trailing: extended && item.key == 'ai' ? const Chip(label: Text('AI')) : null,
                            onTap: () => _select(item.key),
                          ),
                      ],
                    ),
                  ),
                  if (extended)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('FINANCE ACCESS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
                          SizedBox(height: 5),
                          Text('Fee, transaction, approved financing and payroll-processing data only.', style: TextStyle(fontSize: 12)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Finance Operations', style: TextStyle(fontWeight: FontWeight.w900)),
                              Text(_activeItem.label),
                            ],
                          ),
                        ),
                        const AccountMenuButton(),
                        if (widget.schoolSession.canSwitchSchool)
                          _SchoolSwitcherButton(
                            activeMembership: widget.membership,
                            memberships: widget.schoolSession.memberships,
                            onSelected: _switchSchool,
                          ),
                        const SizedBox(width: 8),
                        StaffClockButton(
                          membership: widget.membership,
                          localDatabase: widget.localDatabase,
                          schoolSession: widget.schoolSession,
                        ),
                        NotificationsBell(membership: widget.membership),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: _openSyncCenter,
                          icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                          label: Text(_pendingSyncCount == 0 ? 'Synced' : '$_pendingSyncCount pending'),
                        ),
                        const SizedBox(width: 12),
                        const CircleAvatar(child: Icon(Icons.person_outline, size: 18)),
                        if (constraints.maxWidth >= 1080) ...[
                          const SizedBox(width: 8),
                          const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(financeOfficeLeaderTitle, style: TextStyle(fontWeight: FontWeight.w800)),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: _content()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static IconData _iconFor(String key) => switch (key) {
        'dashboard' => Icons.dashboard_rounded,
        'fee-structure' => Icons.view_list_outlined,
        'scholarships' => Icons.workspace_premium_outlined,
        'collections' => Icons.payments_outlined,
        'reminders' => Icons.notifications_active_outlined,
        'store' => Icons.storefront_outlined,
        'mandates' => Icons.autorenew_rounded,
        'debt-aging' => Icons.schedule_outlined,
        'receipts' => Icons.receipt_long_outlined,
        'accounts' => Icons.account_balance_wallet_outlined,
        'reconciliation' => Icons.compare_arrows_rounded,
        'expenses' => Icons.request_quote_outlined,
        'payroll' => Icons.badge_outlined,
        'reports' => Icons.assessment_outlined,
        'ai' => Icons.auto_awesome_rounded,
        'community' => Icons.forum_outlined,
        _ => Icons.circle_outlined,
      };
}

class _UpcomingFinanceFeature extends StatelessWidget {
  const _UpcomingFinanceFeature({required this.item, required this.onDashboard});

  final FinanceOfficeNavItem item;
  final VoidCallback onDashboard;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Card(
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_FinanceOfficeWorkspacePageState._iconFor(item.key), size: 42),
                  const SizedBox(height: 12),
                  Text(item.label, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w900), textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const Text('This feature is not available yet.', textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  FilledButton.icon(onPressed: onDashboard, icon: const Icon(Icons.dashboard_rounded), label: const Text('Back to dashboard')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SchoolSwitcherButton extends StatelessWidget {
  const _SchoolSwitcherButton({
    required this.activeMembership,
    required this.memberships,
    required this.onSelected,
  });

  final SchoolMembership activeMembership;
  final List<SchoolMembership> memberships;
  final ValueChanged<SchoolMembership> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<SchoolMembership>(
      tooltip: 'Switch school',
      onSelected: onSelected,
      icon: const Icon(Icons.swap_horiz_rounded),
      itemBuilder: (_) => [
        for (final membership in memberships)
          PopupMenuItem(value: membership, child: Text('${membership.schoolName} · ${membership.roleLabel}')),
      ],
    );
  }
}
