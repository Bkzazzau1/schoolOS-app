import '../../staff_clock/presentation/staff_clock_button.dart';
import '../../account/presentation/account_menu_button.dart';
import '../../../core/appearance/school_logo.dart';
import '../data/staff_server_api.dart';
import '../../notifications/presentation/notifications_bell.dart';
import '../data/owner_access_controller.dart';
import '../data/owner_access_scope.dart';
import '../../alumni/data/alumni_server_api.dart';
import '../../alumni/presentation/alumni_management_page.dart';
import '../../bankconnect/presentation/collections_hub_page.dart';
import '../../mandates/presentation/mandates_hub_page.dart';
import '../../billing/presentation/billing_scope.dart';
import '../../billing/presentation/school_plan_notice.dart';
import '../../transferverify/data/bad_debt_classification_repository.dart';
import '../../transferverify/presentation/bad_debt_classification_page.dart';
import 'owner_access_page.dart';
import '../../papers/data/papers_api.dart';
import '../../papers/presentation/question_papers_page.dart';
import '../../attendance/data/attendance_api.dart';
import '../../attendance/presentation/attendance_overview_page.dart';
import '../../plan_signing/data/plan_signing_api.dart';
import '../../plan_signing/presentation/plans_to_sign_page.dart';
import '../../print/data/print_repository.dart';
import '../../print/presentation/print_page.dart';
import 'proprietor_subscription_page.dart';
import '../../../core/sync/sync_scope.dart';
import 'package:flutter/material.dart';

import '../../../core/appearance/school_colors.dart';
import '../../../core/appearance/school_appearance_controller.dart';
import '../../../core/database/local_database.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../finance_office/presentation/finance_office_workspace_page.dart';
import '../../activities/data/activity_repository.dart';
import '../../activities/presentation/activities_page.dart';
import '../../assembly/data/assembly_repository.dart';
import '../../assembly/presentation/assembly_page.dart';
import '../../awards/data/award_repository.dart';
import '../../awards/presentation/awards_page.dart';
import '../../boarding/data/boarding_repository.dart';
import '../../boarding/presentation/boarding_page.dart';
import '../../community/data/community_repository.dart';
import '../../community/presentation/community_page.dart';
import '../../dashboard/presentation/dashboard_page.dart';
import '../../events/data/event_repository.dart';
import '../../events/presentation/events_page.dart';
import '../../excursions/data/excursion_repository.dart';
import '../../excursions/presentation/excursions_page.dart';
import '../../gallery/data/gallery_repository.dart';
import '../../gallery/presentation/gallery_page.dart';
import '../../houses/data/house_repository.dart';
import '../../houses/presentation/houses_page.dart';
import '../../lost_found/data/lost_found_repository.dart';
import '../../lost_found/presentation/lost_found_page.dart';
import '../../meals/data/meal_repository.dart';
import '../../meals/presentation/meals_page.dart';
import '../../noticeboard/data/noticeboard_repository.dart';
import '../../noticeboard/presentation/noticeboard_page.dart';
import '../../service/data/service_repository.dart';
import '../../service/presentation/service_page.dart';
import '../../sync_center/presentation/sync_center_page.dart';
import '../../teaching_models/data/teaching_model_repository.dart';
import '../../teaching_models/presentation/teaching_models_page.dart';
import '../../transport/data/transport_messages_repository.dart';
import '../../transport/data/transport_repository.dart';
import '../../transport/data/transport_route_management_repository.dart';
import '../../transport/presentation/transport_page.dart';
import '../../visitors/data/visitor_repository.dart';
import '../../visitors/presentation/visitors_page.dart';
import '../data/concession_repository.dart';
import '../data/proprietor_school_life_data.dart';
import '../data/proprietor_structure_repository.dart';
import '../../fingerprint/presentation/fingerprint_page.dart';
import 'proprietor_ai_page.dart';
import 'proprietor_appearance_page.dart';
import 'proprietor_campuses_page.dart';
import 'proprietor_concession_approvals_page.dart';
import 'proprietor_enrollment_page.dart';
import 'proprietor_finance_page.dart';
import 'proprietor_overview_page.dart';
import 'proprietor_reports_page.dart';
import 'proprietor_school_life_page.dart';
import 'proprietor_staff_page.dart';
import 'proprietor_staffing_page.dart';
import 'owner_jobs_page.dart';
import 'owner_settings_page.dart';
import 'owner_payroll_page.dart';
import 'owner_staff_profiles_page.dart';
import '../data/owner_attention_repository.dart';
import '../../administrator/data/administrator_admissions_repository.dart';
import '../../administrator/data/administrator_students_repository.dart';
import '../../finance_office/data/finance_ledger_repository.dart';
import '../data/owner_campuses.dart';
import '../data/owner_enrollment.dart';
import '../data/owner_finance_overview.dart';
import '../data/owner_reports.dart';
import '../data/owner_staff_overview.dart';
import '../data/owner_staff_profile_repository.dart';
import '../data/staff_proposal_repository.dart';
import '../data/owner_payroll_repository.dart';
import '../../administrator/presentation/administrator_staff_page.dart';
import '../../administrator/data/administrator_staff_repository.dart';
import '../data/job_assignment_repository.dart';
import '../data/proprietor_staffing_repository.dart';
import 'proprietor_structure_page.dart';

class ProprietorWorkspacePage extends StatefulWidget {
  const ProprietorWorkspacePage({
    super.key,
    required this.membership,
    required this.localDatabase,
    required this.schoolSession,
    required this.schoolAppearance,
  });

  final SchoolMembership membership;
  final LocalDatabase localDatabase;
  final SchoolSessionController schoolSession;
  final SchoolAppearanceController schoolAppearance;

  @override
  State<ProprietorWorkspacePage> createState() => _ProprietorWorkspacePageState();
}

class _ProprietorWorkspacePageState extends State<ProprietorWorkspacePage> with SyncRefresh<ProprietorWorkspacePage>, AccessAware<ProprietorWorkspacePage> {
  int _pendingSyncCount = 0;
  String _activeModule = 'overview';

  /// Where Jobs & Delegation's back button returns to: Settings, or Staff & HR when opened from there.
  String _jobsBackTo = 'settings';
  late final ConcessionRepository _concessionRepository;
  late final ProprietorStructureRepository _structureRepository;

  static const _allNavigation = <_OwnerNavItem>[
    _OwnerNavItem('overview', 'Executive Overview', Icons.dashboard_rounded),
    _OwnerNavItem('finance', 'Owner Finance', Icons.account_balance_wallet_rounded),
    _OwnerNavItem('collections', 'Smart Money Collection', Icons.account_balance_outlined),
    _OwnerNavItem('mandates', 'Mandates & Direct Debit', Icons.autorenew_rounded),
    _OwnerNavItem('enrollment', 'Enrollment & Admissions', Icons.person_add_alt_1_rounded),
    _OwnerNavItem('staff', 'Staff & HR', Icons.groups_2_rounded),
    _OwnerNavItem('staff-profiles', 'Staff Profiles', Icons.badge_outlined),
    _OwnerNavItem('staffing', 'Staffing', Icons.school_outlined),
    _OwnerNavItem('payroll', 'Payroll & Salaries', Icons.payments_outlined),
    _OwnerNavItem('reports', 'Executive Reports', Icons.analytics_rounded),
    _OwnerNavItem('campuses', 'Campus Comparison', Icons.apartment_rounded),
    _OwnerNavItem('ai', 'Proprietor AI', Icons.auto_awesome_rounded),
    _OwnerNavItem('structure', 'Structure & Leadership', Icons.account_tree_rounded),
    _OwnerNavItem('appearance', 'School Appearance', Icons.palette_outlined),
    _OwnerNavItem('printing', 'SkulGen Print', Icons.print_outlined),
    _OwnerNavItem('question-papers', 'Question Papers', Icons.article_outlined),
    _OwnerNavItem('lesson-plans', 'Lesson Plans', Icons.draw_outlined),
    _OwnerNavItem('attendance', 'Attendance', Icons.fact_check_outlined),
    _OwnerNavItem('school-life', 'School Life', Icons.celebration_outlined),
    _OwnerNavItem('fingerprint', 'Fingerprint Reader', Icons.fingerprint_rounded),
    _OwnerNavItem('access', 'Access & Activities', Icons.admin_panel_settings_outlined),
    _OwnerNavItem('alumni', 'Alumni', Icons.diversity_3_outlined),
    _OwnerNavItem('transferverify', 'TransferVerify', Icons.shield_outlined),
    _OwnerNavItem('subscriptions', 'Subscriptions', Icons.workspace_premium_outlined),
    _OwnerNavItem('settings', 'Settings', Icons.settings_outlined),
  ];

  /// The screens the owner allows this person (all of them until their access is known).
  List<_OwnerNavItem> get _navigation {
    final items = visibleScreens('owner', _allNavigation, (item) => item.key);
    // Deciding access needs the server, so that screen exists only when
    // there is one. Subscriptions always stays in the nav, directly below
    // Access & Activities - a school with no server connection still needs
    // somewhere to be told plainly that it is not billed here in demo mode
    // (see _buildContent), the same way other server-only screens explain
    // themselves rather than vanish without a trace.
    final hasAccess = OwnerAccessScope.maybeOf(context) != null;
    return [
      for (final item in items)
        if (item.key != 'access' || hasAccess) item,
    ];
  }

  OwnerAccessController? _accessController;

  OwnerAccessController? _ownerAccess() {
    final repository = OwnerAccessScope.maybeOf(context);
    if (repository == null) return null;
    return _accessController ??= OwnerAccessController(repository: repository, owner: widget.membership);
  }

  @override
  void initState() {
    super.initState();
    _concessionRepository = ConcessionRepository(confirm: ServerConfirmScope.maybeOf(context),
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
    );
    _structureRepository = ProprietorStructureRepository(
      confirm: ServerConfirmScope.maybeOf(context),
      localDatabase: widget.localDatabase,
      schoolSession: widget.schoolSession,
    );
    _refreshPendingCount();
  }

  @override
  void onSynced() => _refreshPendingCount();

  void _refreshPendingCount() {
    final count = widget.localDatabase.pendingCount(
      tenantId: widget.membership.schoolId,
    );
    if (!mounted) return;
    setState(() => _pendingSyncCount = count);
  }

  Future<void> _openSyncCenter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => SyncCenterPage(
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

    final page = membership.role == SchoolRole.proprietor
        ? ProprietorWorkspacePage(
            membership: membership,
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
            schoolAppearance: widget.schoolAppearance,
          )
        : DashboardPage(
            membership: membership,
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
            schoolAppearance: widget.schoolAppearance,
          );

    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(builder: (context) => page),
    );
  }

  Future<void> _openSchoolLifeCapability(
    ProprietorSchoolLifeCapability capability,
  ) async {
    if (capability.key == 'community') {
      await _pushSharedModule(
        title: 'Community',
        body: CommunityPage(
          schoolName: widget.membership.schoolName,
          repository: CommunityRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onCommunityChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'noticeboard') {
      await _pushSharedModule(
        title: 'Noticeboard',
        body: NoticeboardPage(
          schoolName: widget.membership.schoolName,
          repository: NoticeboardRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onNoticeboardChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'activities') {
      await _pushSharedModule(
        title: 'Activities & Clubs',
        body: ActivitiesPage(
          schoolName: widget.membership.schoolName,
          repository: ActivityRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onActivitiesChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'events') {
      await _pushSharedModule(
        title: 'Events & Calendar',
        body: EventsPage(
          schoolName: widget.membership.schoolName,
          repository: EventRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onEventsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'houses') {
      await _pushSharedModule(
        title: 'Houses & Teams',
        body: HousesPage(
          schoolName: widget.membership.schoolName,
          repository: HouseRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
        ),
      );
      return;
    }

    if (capability.key == 'gallery') {
      await _pushSharedModule(
        title: 'Media Gallery',
        body: GalleryPage(
          schoolName: widget.membership.schoolName,
          repository: GalleryRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
        ),
      );
      return;
    }

    if (capability.key == 'excursions') {
      await _pushSharedModule(
        title: 'Excursions & Consent',
        body: ExcursionsPage(
          schoolName: widget.membership.schoolName,
          repository: ExcursionRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onExcursionsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'transport') {
      final transportRepository = TransportRepository(
        localDatabase: widget.localDatabase,
        schoolSession: widget.schoolSession,
      );
      await _pushSharedModule(
        title: 'School Transport',
        body: TransportPage(
          schoolName: widget.membership.schoolName,
          repository: transportRepository,
          routeManagementRepository: TransportRouteManagementRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          messagesRepository: TransportMessagesRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
            transport: transportRepository,
          ),
          onBack: () => Navigator.of(context).pop(),
          onTransportChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'meals') {
      await _pushSharedModule(
        title: 'Meals & Cafeteria',
        body: MealsPage(
          schoolName: widget.membership.schoolName,
          repository: MealRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onMealsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'boarding') {
      await _pushSharedModule(
        title: 'Boarding & Hostel',
        body: BoardingPage(
          schoolName: widget.membership.schoolName,
          repository: BoardingRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onBoardingChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'assembly') {
      await _pushSharedModule(
        title: 'Assembly & Faith Activities',
        body: AssemblyPage(
          schoolName: widget.membership.schoolName,
          repository: AssemblyRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
        ),
      );
      return;
    }

    if (capability.key == 'visitors') {
      await _pushSharedModule(
        title: 'Visitor Management',
        body: VisitorsPage(
          schoolName: widget.membership.schoolName,
          repository: VisitorRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onVisitorsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'lost-found') {
      await _pushSharedModule(
        title: 'Lost & Found',
        body: LostFoundPage(
          schoolName: widget.membership.schoolName,
          repository: LostFoundRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onLostFoundChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'service') {
      await _pushSharedModule(
        title: 'Service & Volunteering',
        body: ServicePage(
          schoolName: widget.membership.schoolName,
          repository: ServiceRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onServiceChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'awards') {
      await _pushSharedModule(
        title: 'Awards & Recognition',
        body: AwardsPage(
          schoolName: widget.membership.schoolName,
          repository: AwardRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onAwardsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (capability.key == 'teaching-models') {
      await _pushSharedModule(
        title: 'Teaching Models',
        body: TeachingModelsPage(
          schoolName: widget.membership.schoolName,
          repository: TeachingModelRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
          ),
          onBack: () => Navigator.of(context).pop(),
          onTeachingModelsChanged: _refreshPendingCount,
        ),
      );
      return;
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(capability.module),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                capability.level,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w900,
                    ),
              ),
              const SizedBox(height: 10),
              Text(capability.detail),
              const SizedBox(height: 12),
              Text(
                capability.description,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      height: 1.5,
                    ),
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Text(
                  'This feature is not available yet.',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _pushSharedModule({
    required String title,
    required Widget body,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text('${widget.membership.schoolName} · $title'),
            actions: [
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
                icon: const Icon(Icons.cloud_sync_outlined),
              ),
            ],
          ),
          body: body,
        ),
      ),
    );
    _refreshPendingCount();
  }

  _OwnerNavItem? _navItem(String key) {
    for (final item in _navigation) {
      if (item.key == key) return item;
    }
    return null;
  }

  /// From the overview's queue: some targets are pages that have no menu item of their own.
  void _openFromOverview(String key) {
    if (key == 'finance-approvals') {
      setState(() => _activeModule = key);
      return;
    }
    _selectModule(key);
  }

  OwnerFinanceOverviewRepository _financeOverviewRepository() => OwnerFinanceOverviewRepository(
        concessions: _concessionRepository,
        payroll: OwnerPayrollRepository(database: widget.localDatabase, session: widget.schoolSession),
        database: widget.localDatabase,
        session: widget.schoolSession,
        ledger: FinanceLedgerRepository(
          database: widget.localDatabase,
          session: widget.schoolSession,
          students: AdministratorStudentsRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
          concessions: _concessionRepository,
        ),
      );

  OwnerEnrollmentRepository _enrollmentRepository() => OwnerEnrollmentRepository(
        students: AdministratorStudentsRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
        admissions: AdministratorAdmissionsRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
      );

  OwnerReportsRepository _reportsRepository() {
    final profiles = OwnerStaffProfileRepository(database: widget.localDatabase, session: widget.schoolSession);
    return OwnerReportsRepository(
      staff: OwnerStaffOverviewRepository(profiles: profiles, structure: _structureRepository),
      finance: _financeOverviewRepository(),
      attention: _attentionRepository(),
      enrollment: _enrollmentRepository(),
    );
  }

  OwnerAttentionRepository _attentionRepository() {
    final profiles = OwnerStaffProfileRepository(database: widget.localDatabase, session: widget.schoolSession);
    return OwnerAttentionRepository(
      database: widget.localDatabase,
      session: widget.schoolSession,
      proposals: StaffProposalRepository(
          remote: StaffServerScope.maybeOf(context), database: widget.localDatabase, session: widget.schoolSession),
      concessions: _concessionRepository,
      staff: OwnerStaffOverviewRepository(profiles: profiles, structure: _structureRepository),
      structure: _structureRepository,
    );
  }

  void _selectModule(String key) {
    if (_navItem(key) == null) return;
    setState(() => _activeModule = key);
  }

  void _handleFinanceAction(String key) {
    if (key == 'overview') {
      setState(() => _activeModule = 'overview');
      return;
    }
    if (key == 'approvals' || key == 'concessions') {
      setState(() => _activeModule = 'finance-approvals');
      return;
    }

    final label = switch (key) {
      'collections' => 'Smart Collections',
      'mandates' => 'Mandates & Direct Debit',
      'finance-office' => 'Finance Office',
      'fee-structure' => 'Fee Structure',
      'store' => 'School Store',
      'aging' => 'Outstanding & Aging',
      _ => 'Finance workflow',
    };
    _pushSharedModule(
      title: label,
      body: FinanceOfficeWorkspacePage(
        membership: widget.membership,
        localDatabase: widget.localDatabase,
        schoolSession: widget.schoolSession,
        schoolAppearance: widget.schoolAppearance,
        initialPage: switch (key) {
          'finance-office' => 'dashboard',
          'aging' => 'debt-aging',
          _ => key,
        },
      ),
    );
  }

  void _handleStaffAction(String key) {
    if (key == 'staff-records') {
      _pushSharedModule(title: 'Staff Records', body: AdministratorStaffPage(
        schoolName: widget.membership.schoolName,
        repository: AdministratorStaffRepository(localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
        proposals: StaffProposalRepository(remote: StaffServerScope.maybeOf(context), database: widget.localDatabase, session: widget.schoolSession),
      ));
      return;
    }
    if (key == 'overview') {
      setState(() => _activeModule = 'overview');
      return;
    }
    if (key == 'jobs') {
      // Jobs & Delegation has no menu item of its own (Settings opens it too).
      setState(() {
        _jobsBackTo = 'staff';
        _activeModule = 'jobs';
      });
      return;
    }
    _selectModule(key);
  }

  Widget _buildContent() {
    return switch (_activeModule) {
      'staff-profiles' => OwnerStaffProfilesPage(
          proposals: StaffProposalRepository(remote: StaffServerScope.maybeOf(context),
            database: widget.localDatabase, session: widget.schoolSession),
          repository: OwnerStaffProfileRepository(
            database: widget.localDatabase, session: widget.schoolSession),
          onChanged: _refreshPendingCount,
        ),
      'payroll' => OwnerPayrollPage(
          repository: OwnerPayrollRepository(
            database: widget.localDatabase, session: widget.schoolSession),
          onChanged: _refreshPendingCount,
        ),
      'staffing' => ProprietorStaffingPage(
          repository: ProprietorStaffingRepository(
            localDatabase: widget.localDatabase,
            schoolSession: widget.schoolSession,
            staff: OwnerStaffProfileRepository(database: widget.localDatabase, session: widget.schoolSession),
          ),
          onMutationQueued: _refreshPendingCount,
        ),
      'jobs' => OwnerJobsPage(
          repository: JobAssignmentRepository(
            database: widget.localDatabase, session: widget.schoolSession),
          onChanged: _refreshPendingCount,
          onBack: () => setState(() => _activeModule = _jobsBackTo),
          backLabel: _jobsBackTo == 'staff' ? 'Back to Staff & HR' : 'Back to Settings',
          onManageStructure: () => setState(() => _activeModule = 'structure'),
        ),
      'settings' => OwnerSettingsPage(
          onOpenJobs: () => setState(() {
            _jobsBackTo = 'settings';
            _activeModule = 'jobs';
          }),
        ),
      'finance' => ProprietorFinancePage(
          repository: _financeOverviewRepository(),
          schoolName: widget.membership.schoolName,
          onActionRequested: _handleFinanceAction,
        ),
      'finance-approvals' => ProprietorConcessionApprovalsPage(
          repository: _concessionRepository,
          onBack: () => setState(() => _activeModule = 'finance'),
          onDecisionSaved: _refreshPendingCount,
        ),
      'enrollment' => ProprietorEnrollmentPage(
          repository: _enrollmentRepository(),
          schoolName: widget.membership.schoolName,
          onActionRequested: _selectModule,
        ),
      'staff' => ProprietorStaffPage(
          repository: OwnerStaffOverviewRepository(
            profiles: OwnerStaffProfileRepository(database: widget.localDatabase, session: widget.schoolSession),
            structure: _structureRepository,
          ),
          schoolName: widget.membership.schoolName,
          onActionRequested: _handleStaffAction,
        ),
      'reports' => ProprietorReportsPage(
          repository: _reportsRepository(),
          schoolName: widget.membership.schoolName,
          onActionRequested: _selectModule,
        ),
      'campuses' => ProprietorCampusesPage(
          repository: OwnerCampusesRepository(
            structure: _structureRepository,
            profiles: OwnerStaffProfileRepository(database: widget.localDatabase, session: widget.schoolSession),
          ),
          schoolName: widget.membership.schoolName,
          onActionRequested: _selectModule,
        ),
      'ai' => ProprietorAiPage(
          repository: _reportsRepository(),
          schoolName: widget.membership.schoolName,
          onActionRequested: _selectModule,
        ),
      'structure' => ProprietorStructurePage(
          schoolName: widget.membership.schoolName,
          repository: _structureRepository,
          onActionRequested: _selectModule,
          onStructureChanged: _refreshPendingCount,
        ),
      'appearance' => ProprietorAppearancePage(
          schoolName: widget.membership.schoolName,
          controller: widget.schoolAppearance,
          onDashboard: () => setState(() => _activeModule = 'overview'),
          onAppearanceChanged: _refreshPendingCount,
        ),
      'printing' => PrintPage.of(
          context,
          membership: widget.membership,
          repository: PrintScope.maybeOf(context) ??
              PrintRepository(database: widget.localDatabase, confirm: ServerConfirmScope.maybeOf(context)),
        ),
      'access' => _ownerAccess() == null
          ? const SizedBox.shrink()
          : OwnerAccessPage(controller: _ownerAccess()!),
      'question-papers' => QuestionPapersPage(membership: widget.membership, api: PapersScope.maybeOf(context)),
      'lesson-plans' => PlansToSignPage(membership: widget.membership, api: PlanSigningScope.maybeOf(context)),
      // Every stage's class registers, read-only, and how many a day each stage calls.
      'attendance' => AttendanceOverviewPage(membership: widget.membership, api: AttendanceScope.maybeOf(context)),
      'fingerprint' => FingerprintPage(
          membership: widget.membership,
          localDatabase: widget.localDatabase,
          schoolSession: widget.schoolSession,
          onMutationQueued: _refreshPendingCount,
        ),
      'collections' => CollectionsHubPage(membership: widget.membership),
      'mandates' => MandatesHubPage(membership: widget.membership),
      'alumni' => AlumniManagementPage(
          manager: widget.membership,
          api: AlumniServerScope.maybeOf(context),
        ),
      'transferverify' => BadDebtClassificationPage(
          repository: BadDebtClassificationRepository(
            localDatabase: widget.localDatabase, schoolSession: widget.schoolSession),
          membership: widget.membership,
        ),
      'subscriptions' => BillingScope.maybeOf(context) == null
          ? const _SubscriptionsUnavailable()
          : ProprietorSubscriptionPage(
              organizationId: widget.membership.organizationId ?? '',
              schoolId: widget.membership.schoolId,
              schoolName: widget.membership.schoolName,
              repository: BillingScope.maybeOf(context)!,
            ),
      'school-life' => ProprietorSchoolLifePage(
          schoolName: widget.membership.schoolName,
          onDashboard: () => setState(() => _activeModule = 'overview'),
          onCapabilityRequested: _openSchoolLifeCapability,
        ),
      _ => ProprietorOverviewPage(
          schoolName: widget.membership.schoolName,
          onModuleRequested: _openFromOverview,
          reports: _reportsRepository(),
          notice: BillingScope.maybeOf(context) == null || (widget.membership.organizationId ?? '').isEmpty
              ? null
              : SchoolPlanNotice(
                  repository: BillingScope.maybeOf(context)!,
                  schoolId: widget.membership.schoolId,
                  onOpen: () => _selectModule('subscriptions'),
                ),
        ),
    };
  }

  String get _activeLabel {
    if (_activeModule == 'finance-approvals') return 'Concession Approvals';
    if (_activeModule == 'jobs') return 'Jobs & Delegation';
    return _navItem(_activeModule)?.label ?? 'Executive Overview';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final phone = constraints.maxWidth < 700;
        return phone ? _buildPhone(context) : _buildWide(context);
      },
    );
  }

  Widget _buildPhone(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        titleTextStyle: schoolBarTitleStyle(context),
        title: _SchoolTitle(membership: widget.membership),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Owner workspace',
            onSelected: _selectModule,
            itemBuilder: (context) => [
              for (final item in _navigation)
                PopupMenuItem<String>(
                  value: item.key,
                  child: Row(
                    children: [
                      // Its own colour: the menu opens from the coloured bar, whose white icons it would otherwise take.
                      Icon(item.icon, size: 19, color: Theme.of(context).colorScheme.onSurfaceVariant),
                      const SizedBox(width: 10),
                      Expanded(child: Text(item.label)),
                    ],
                  ),
                ),
            ],
          ),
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
              child: Icon(
                _pendingSyncCount == 0
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_upload_outlined,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            child: Text(
              _activeLabel,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
          ),
          Expanded(child: _buildContent()),
        ],
      ),
    );
  }

  Widget _buildWide(BuildContext context) {
    final extended = MediaQuery.sizeOf(context).width >= 1180;
    return Scaffold(
      body: Row(
        children: [
          SchoolBand(
            child: SafeArea(
            child: SizedBox(
              width: extended ? 268 : 88,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: _OwnerBrand(extended: extended, schoolName: widget.membership.schoolName),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.only(bottom: 12),
                      children: [
                        for (final item in _navigation)
                          _OwnerNavigationTile(
                            extended: extended,
                            item: item,
                            selected: _activeModule == item.key ||
                                (_activeModule == 'finance-approvals' &&
                                    item.key == 'finance') ||
                                (_activeModule == 'jobs' && item.key == 'settings'),
                            onTap: () => _selectModule(item.key),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          ),
          Expanded(
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SchoolTitle(membership: widget.membership),
                        ),
                        Text(
                          _activeLabel,
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(width: 14),
                        const AccountMenuButton(),
                        if (widget.schoolSession.canSwitchSchool) ...[
                          _SchoolSwitcherButton(
                            activeMembership: widget.membership,
                            memberships: widget.schoolSession.memberships,
                            onSelected: _switchSchool,
                          ),
                          const SizedBox(width: 8),
                        ],
                        StaffClockButton(
                          membership: widget.membership,
                          localDatabase: widget.localDatabase,
                          schoolSession: widget.schoolSession,
                        ),
                        NotificationsBell(membership: widget.membership),
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: _openSyncCenter,
                          icon: Icon(
                            _pendingSyncCount == 0
                                ? Icons.cloud_done_outlined
                                : Icons.cloud_upload_outlined,
                            size: 18,
                          ),
                          label: Text(
                            _pendingSyncCount == 0
                                ? 'Synced'
                                : '$_pendingSyncCount pending',
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(child: _buildContent()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OwnerBrand extends StatelessWidget {
  const _OwnerBrand({required this.extended, required this.schoolName});
  final bool extended;
  final String schoolName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final plainMark = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: theme.colorScheme.primary,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Icon(Icons.school_rounded, color: theme.colorScheme.onPrimary),
    );
    // The school's own logo replaces the plain mark once the owner has chosen one.
    final appearance = SchoolAppearanceController.shared;
    final Widget mark = appearance == null
        ? plainMark
        : ListenableBuilder(
            listenable: appearance,
            builder: (context, _) =>
                appearance.logo == null ? plainMark : SchoolLogo(schoolName: schoolName, size: 44, appearance: appearance),
          );
    if (!extended) return mark;
    return Row(
      children: [
        mark,
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                schoolName,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text('Owner Command Center', style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ],
    );
  }
}

class _OwnerNavigationTile extends StatelessWidget {
  const _OwnerNavigationTile({
    required this.extended,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final bool extended;
  final _OwnerNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foreground = selected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Material(
        color: selected ? theme.colorScheme.primaryContainer : Colors.transparent,
        textStyle: theme.textTheme.bodyMedium?.copyWith(color: foreground),
        borderRadius: BorderRadius.circular(14),
        child: IconTheme.merge(
          data: IconThemeData(color: foreground),
          child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: extended ? 13 : 10,
              vertical: 11,
            ),
            child: Row(
              mainAxisAlignment: extended
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              children: [
                Icon(item.icon),
                if (extended) ...[
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(
                      item.label,
                      style: TextStyle(
                        fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}

class _SchoolTitle extends StatelessWidget {
  const _SchoolTitle({required this.membership});
  final SchoolMembership membership;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SchoolLogo(schoolName: membership.schoolName),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                membership.schoolName,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const Text('Proprietor', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
      ],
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
      itemBuilder: (context) => [
        for (final membership in memberships)
          PopupMenuItem<SchoolMembership>(
            value: membership,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: membership.id == activeMembership.id
                      ? const Icon(Icons.check_rounded, size: 18)
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(membership.schoolName),
                      Text(
                        membership.roleLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _OwnerNavItem {
  const _OwnerNavItem(this.key, this.label, this.icon);
  final String key;
  final String label;
  final IconData icon;
}

/// Honest placeholder for standalone demo mode, where there is no server and
/// so no real account to be billed - shown instead of a fake plan, and
/// instead of silently hiding the destination the way an unattached screen
/// would.
class _SubscriptionsUnavailable extends StatelessWidget {
  const _SubscriptionsUnavailable();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: EdgeInsets.all(constraints.maxWidth < 700 ? 16 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'PROPRIETOR · SUBSCRIPTION',
              style: theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 1.1),
            ),
            const SizedBox(height: 5),
            Text('Subscription', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 18),
            const Card(
              elevation: 0,
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'This is a standalone demo school with no connected SkulGen server, so there is no account subscription to show here. '
                  'Subscription, plan and invoice details become available once this school is connected to a real server.',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
