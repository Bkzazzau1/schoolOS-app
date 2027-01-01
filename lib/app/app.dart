import '../core/appearance/school_appearance_controller.dart';
import '../core/appearance/school_colors.dart';
import 'package:flutter/material.dart';

import '../core/network/api_exceptions.dart';
import '../features/account/presentation/account_actions_scope.dart';
import '../features/account/presentation/account_home_page.dart';
import '../features/account/presentation/proprietor_account_shell.dart';
import '../features/administrator/presentation/administrator_workspace_page.dart';
import '../features/alumni/data/alumni_server_api.dart';
import '../features/bankconnect/data/bank_connect_api.dart';
import '../features/familyfees/data/family_fees_api.dart';
import '../features/fingerprint/data/fingerprint_api.dart';
import '../features/print/data/designs_api.dart';
import '../features/print/data/print_orders_api.dart';
import '../features/papers/data/papers_api.dart';
import '../features/plan_signing/data/plan_signing_api.dart';
import '../features/attendance/data/attendance_api.dart';
import '../features/print/data/print_repository.dart';
import '../core/media/media_api.dart';
import '../features/mandates/data/mandates_api.dart';
import '../features/smartcollect/data/smart_collect_api.dart';
import '../features/transferverify/data/transfer_verify_associations_api.dart';
import '../features/transferverify/data/transfer_verify_network_api.dart';
import '../features/alumni/presentation/alumni_workspace_page.dart';
import '../features/authentication/presentation/login_page.dart';
import '../features/dashboard/presentation/dashboard_page.dart';
import '../features/driver/presentation/driver_workspace_page.dart';
import '../features/finance_office/presentation/finance_office_workspace_page.dart';
import '../features/parent/presentation/parent_workspace_page.dart';
import '../features/principal/presentation/principal_workspace_page.dart';
import '../features/proprietor/presentation/proprietor_workspace_page.dart';
import '../features/staff/presentation/staff_workspace_page.dart';
import '../features/teacher/presentation/teacher_workspace_page.dart';
import '../shared/models/school_membership.dart';
import '../core/sync/sync_scope.dart';
import '../features/billing/presentation/billing_scope.dart';
import '../features/proprietor/data/owner_access_scope.dart';
import '../features/proprietor/data/staff_server_api.dart';
import '../features/invitations/presentation/invitation_accept_page.dart';
import 'announcement_popup_host.dart';
import 'app_services.dart';
import 'sync_status_banner.dart';
import 'theme.dart';
import 'update_required_page.dart';
import '../shared/brand/skulgen_brand.dart';
import '../features/student/presentation/student_workspace_page.dart';

final _navigatorKey = GlobalKey<NavigatorState>();

Future<void> _signInAgain(AppServices services) async {
  await services.endSession();
  _navigatorKey.currentState?.pushAndRemoveUntil(
    MaterialPageRoute<void>(
      builder: (context) => LoginPage(services: services),
    ),
    (route) => false,
  );
}

Future<void> _deleteAccount(AppServices services, String password) async {
  await services.deleteAccount(password);
  _navigatorKey.currentState?.pushAndRemoveUntil(
    MaterialPageRoute<void>(
      builder: (context) => LoginPage(services: services),
    ),
    (route) => false,
  );
  final context = _navigatorKey.currentContext;
  if (context != null && context.mounted) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('Your SkulGen account has been deleted.')),
    );
  }
}

Future<void> _signOutFromAccount(
  BuildContext context,
  AppServices services,
) async {
  await services.endSession();
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute<void>(
      builder: (_) => LoginPage(services: services),
    ),
    (route) => false,
  );
}

Future<void> _openRestoredAccountHome(
  BuildContext context,
  AppServices services,
) async {
  final auth = services.auth;
  if (auth == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Connect SkulGen to the server to manage your school account.'),
      ),
    );
    return;
  }

  try {
    final profile = await auth.refreshProfile();
    if (!context.mounted) return;
    if (profile.organizations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This school is not connected to a SkulGen account you manage.'),
        ),
      );
      return;
    }

    services.pauseSchoolWorkspace();
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(
        builder: (_) => AccountHomePage(
          profile: profile,
          services: services,
          onSignOut: (accountContext) =>
              _signOutFromAccount(accountContext, services),
        ),
      ),
      (route) => false,
    );
  } on ApiOfflineException {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not refresh your SkulGen account. Check your connection and try again.'),
      ),
    );
  } on SessionExpiredException {
    await _signInAgain(services);
  } on ApiException catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(error.message)),
    );
  }
}

class SchoolOsApp extends StatelessWidget {
  const SchoolOsApp({super.key, required this.services, this.initialInvitationLink});

  final AppServices services;
  final String? initialInvitationLink;

  @override
  Widget build(BuildContext context) {
    DashboardPage.appSchoolAppearance = services.schoolAppearance;
    SchoolAppearanceController.shared = services.schoolAppearance;

    return AnimatedBuilder(
      animation: services.schoolAppearance,
      builder: (context, _) {
        final restoredMembership = services.schoolSession.activeMembership;
        final schoolTheme = services.schoolAppearance.theme;
        // With no school open (welcome, registration, invitations, the
        // SkulGen account home) the app wears SkulGen's own brand; once a
        // school is open, that school's colours take over: the main colour on
        // the bars and buttons, the accent on whatever is picked.
        final colorScheme = !services.schoolAppearance.hasSchool
            ? skulgenColorScheme()
            : schoolColorScheme(mainArgb: schoolTheme.darkArgb, accentArgb: schoolTheme.accentArgb);

        final Widget home;
        if (restoredMembership == null && initialInvitationLink != null && services.usesBackend) {
          home = InvitationAcceptPage(services: services, initialLink: initialInvitationLink);
        } else if (restoredMembership == null) {
          home = LoginPage(services: services);
        } else if (restoredMembership.role == SchoolRole.student) {
          home = StudentWorkspacePage(membership: restoredMembership, localDatabase: services.localDatabase, schoolSession: services.schoolSession);
        } else if (restoredMembership.role == SchoolRole.proprietor) {
          final canOpenAccount =
              restoredMembership.organizationId != null && services.auth != null;
          home = canOpenAccount
              ? ProprietorAccountShell(
                  membership: restoredMembership,
                  localDatabase: services.localDatabase,
                  schoolSession: services.schoolSession,
                  schoolAppearance: services.schoolAppearance,
                  onOpenAccountHome: (schoolContext) =>
                      _openRestoredAccountHome(schoolContext, services),
                )
              : ProprietorWorkspacePage(
                  membership: restoredMembership,
                  localDatabase: services.localDatabase,
                  schoolSession: services.schoolSession,
                  schoolAppearance: services.schoolAppearance,
                );
        } else if (restoredMembership.role == SchoolRole.administrator) {
          home = AdministratorWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.principal) {
          home = PrincipalWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.accountant) {
          home = FinanceOfficeWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.teacher) {
          home = TeacherWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.parent) {
          home = ParentWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.driver) {
          home = DriverWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.alumni) {
          home = AlumniWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else if (restoredMembership.role == SchoolRole.staff) {
          home = StaffWorkspacePage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        } else {
          home = DashboardPage(
            membership: restoredMembership,
            localDatabase: services.localDatabase,
            schoolSession: services.schoolSession,
            schoolAppearance: services.schoolAppearance,
          );
        }

        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'SkulGen',
          debugShowCheckedModeBanner: false,
          theme: buildSkulGenTheme(colorScheme),
          builder: (context, child) {
            if (child == null) return const SizedBox.shrink();
            final coordinator = services.syncCoordinator;
            final Widget scoped = coordinator == null
                ? child
                : SyncScope(
                    coordinator: coordinator,
                    child: SyncStatusBanner(
                      coordinator: coordinator,
                      onSignInAgain: () => _signInAgain(services),
                      child: child,
                    ),
                  );
            final access = services.accessView;
            final notifications = services.notifications;
            Widget tree = scoped;
            final announcements = services.announcements;
            if (announcements != null) {
              tree = AnnouncementPopupHost(
                controller: announcements,
                schoolSession: services.schoolSession,
                navigatorKey: _navigatorKey,
                child: tree,
              );
            }
            if (access != null) tree = AccessScope(access: access, child: tree);
            final printing = services.printing;
            if (printing != null) tree = PrintScope(repository: printing, child: tree);
            final serverConfirm = services.serverConfirm;
            if (serverConfirm != null) tree = ServerConfirmScope(confirm: serverConfirm, child: tree);
            final staffServer = services.staffServer;
            if (staffServer != null) tree = StaffServerScope(api: staffServer, child: tree);
            final alumniServer = services.alumniServer;
            if (alumniServer != null) tree = AlumniServerScope(api: alumniServer, child: tree);
            final bankConnect = services.bankConnect;
            if (bankConnect != null) tree = BankConnectScope(api: bankConnect, child: tree);
            final smartCollect = services.smartCollect;
            if (smartCollect != null) tree = SmartCollectScope(api: smartCollect, child: tree);
            final mandates = services.mandates;
            if (mandates != null) tree = MandatesScope(api: mandates, child: tree);
            final mediaApi = services.mediaApi;
            if (mediaApi != null) tree = MediaScope(api: mediaApi, queue: services.mediaQueue, child: tree);
            final familyFees = services.familyFees;
            if (familyFees != null) tree = FamilyFeesScope(api: familyFees, child: tree);
            final fingerprints = services.fingerprints;
            if (fingerprints != null) tree = FingerprintScope(api: fingerprints, child: tree);
            final designs = services.designs;
            if (designs != null) tree = DesignsScope(api: designs, child: tree);
            final printOrders = services.printOrders;
            if (printOrders != null) tree = PrintOrdersScope(api: printOrders, child: tree);
            final papers = services.papers;
            if (papers != null) tree = PapersScope(api: papers, child: tree);
            final planSigning = services.planSigning;
            if (planSigning != null) tree = PlanSigningScope(api: planSigning, child: tree);
            final attendance = services.attendance;
            if (attendance != null) tree = AttendanceScope(api: attendance, child: tree);
            final transferVerifyAssociations = services.transferVerifyAssociations;
            if (transferVerifyAssociations != null) {
              tree = TransferVerifyAssociationsScope(api: transferVerifyAssociations, child: tree);
            }
            final transferVerifyNetwork = services.transferVerifyNetwork;
            if (transferVerifyNetwork != null) {
              tree = TransferVerifyNetworkScope(api: transferVerifyNetwork, child: tree);
            }
            final ownerAccess = services.ownerAccess;
            if (ownerAccess != null) {
              tree = OwnerAccessScope(repository: ownerAccess, child: tree);
            }
            final billing = services.billing;
            if (billing != null) {
              tree = BillingScope(repository: billing, child: tree);
            }
            if (notifications != null) {
              tree = NotificationsScope(notifications: notifications, child: tree);
            }
            final scopedTree = AccountActionsScope(
              actions: AccountActions(
                signOut: () => _signInAgain(services),
                deleteAccount: services.usesBackend
                    ? (password) => _deleteAccount(services, password)
                    : null,
                messagePreferences: services.messagePreferences,
              ),
              child: tree,
            );
            final updateGate = services.updateGate;
            // An out-of-date build shows "Update SkulGen" instead of everything else.
            return updateGate == null ? scopedTree : UpdateGateHost(gate: updateGate, child: scopedTree);
          },
          home: home,
        );
      },
    );
  }
}
