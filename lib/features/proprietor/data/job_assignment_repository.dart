import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../../core/database/local_database.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/campus_scope.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../../administrator/data/administrator_staff_repository.dart';
import '../../administrator/domain/administrator_staff_models.dart';
import '../../administrator/domain/support_staff_roles.dart';
import '../domain/proprietor_structure_models.dart';
import 'proprietor_structure_repository.dart';

const jobRolePresets = <String, String>{
  'custom': 'Custom role',
  // Its job title comes from the section: Headmaster or Headmistress for Primary, Head of Nursery for a nursery.
  'sectionHead': 'Section head (Headmaster, Head of Nursery...)',
  'finance': 'Finance Officer',
  'administrator': 'Administrator',
  'teacher': 'Teacher',
  ...supportStaffRoles,
};

/// Duties that only the owner's own, deliberate choice can give: a role preset or an "all duties" shortcut
/// never includes them. The four Smart Money Collection duties (connecting the school's own collection providers, setting the collection
/// policy, preparing a collection batch, approving one) and deciding what families owe (fees, discounts, scholarships) are these:
/// being in the Finance Office is not enough on its own. Deciding what families owe never opens a provider's credentials, and
/// preparing a batch is a different duty from approving it, so one person can never do both for the same batch.
const explicitOnlyDuties = <String>{
  'finance.collection_provider_manage',
  'finance.collection_policy_manage',
  'finance.collection_prepare',
  'finance.collection_approve',
  // Mandates & Direct Debit is a payment path of its own with its own four duties, never implied by a collection duty.
  'finance.mandate_provider_manage',
  'finance.mandate_manage',
  'finance.mandate_prepare',
  'finance.mandate_approve',
  'finance.billing_authority',
  // SkulGen Print orders spend the school's money with SkulGen: preparing one, approving one and paying for one are
  // each the owner's own choice to give (apps/printing/access.py).
  'printing.order',
  'printing.approve',
  'printing.pay',
  // Approving question papers lets someone read a paper before its exam (apps/papers/access.py).
  'papers.approve',
  // Signing lesson plans puts the person's own signature on them (apps/lesson_delivery/access.py).
  'lessonplans.sign',
};

Set<String> dutiesInGroup(String prefix) => assignableDuties.keys
    .where((key) => key.startsWith(prefix) && !explicitOnlyDuties.contains(key))
    .toSet();

Set<String> dutiesForJobRole(String role) => switch (role) {
  'finance' => dutiesInGroup('finance.'),
  'administrator' => dutiesInGroup('administration.'),
  'sectionHead' => {
    'administration.students',
    'administration.attendance',
    'administration.communications',
    'academics.teaching',
  },
  'teacher' => {'academics.teaching'},
  'driver' || 'cleaner' || 'security' || 'cook' || 'maintenance' || 'gardener' || 'support' => supportDutiesForRole(role),
  _ => <String>{},
};

/// Duties requested by an owner. These are not authenticated access grants.
const assignableDuties = <String, String>{
  ...supportStaffDuties,
  'finance.fees': 'Fee structure',
  'finance.collections': 'Collections and receipts',
  'finance.concessions': 'Scholarships and discounts',
  'finance.approvals': 'Financial approvals',
  'finance.accounts': 'Student accounts and payment mandates',
  'finance.reconciliation': 'Bank reconciliation',
  'finance.expenses': 'Expenses and income',
  'finance.payroll': 'Payroll',
  'finance.store': 'School store',
  'finance.reports': 'Finance reports',
  'finance.bad_debt_classification': 'Bad debt classification',
  'finance.collection_provider_manage': 'Connect and manage the school\'s collection providers',
  'finance.collection_policy_manage': 'Set the collection policy',
  'finance.collection_prepare': 'Prepare collection batches',
  'finance.collection_approve': 'Approve collection batches',
  'finance.mandate_provider_manage': 'Connect and manage the school\'s Remita and Lendsqr accounts',
  'finance.mandate_manage': 'Start and manage payers\' direct-debit mandates',
  'finance.mandate_prepare': 'Prepare direct-debit batches',
  'finance.mandate_approve': 'Approve direct-debit batches',
  'finance.billing_authority': 'Decide what families owe (fees, discounts, scholarships)',
  'administration.admissions': 'Admissions and enrollment',
  'administration.students': 'Student records',
  'administration.staff': 'Staff administration',
  'administration.attendance': 'Attendance administration',
  'administration.communications': 'School communications',
  'academics.teaching': 'Teaching and learning',
  'operations.school_life': 'School life and operations',
  'printing.order': 'Prepare SkulGen Print orders',
  'printing.approve': 'Approve SkulGen Print orders',
  'printing.pay': 'Pay for SkulGen Print orders',
  'papers.approve': 'Approve question papers',
  'lessonplans.sign': 'Sign lesson plans',
};

class JobAssignmentRepository {
  JobAssignmentRepository({required this.database, required this.session});

  final LocalDatabase database;
  final SchoolSessionController session;
  static const entityType = 'owner_job_assignment';

  Future<List<AdministratorStaffRecord>> people() async {
    _owner();
    return (await AdministratorStaffRepository(
      localDatabase: database,
      schoolSession: session,
    ).load()).staff;
  }

  Future<List<AcademicSection>> sections() async {
    _owner();
    return (await ProprietorStructureRepository(
      localDatabase: database,
      schoolSession: session,
    ).load()).sections;
  }

  /// The school's campuses. Limiting someone to one campus keeps them to that campus's classes,
  /// pupils and attendance (the server's apps.owner.jobs.campus).
  /// Read straight from the school's own campus records, which exist even before any section does.
  Future<List<Campus>> campuses() async {
    final owner = _owner();
    final records = await database.getLocalRecords(
      tenantId: owner.schoolId,
      entityType: campusScopeCampusEntityType,
    );
    return [
      for (final record in records)
        if ('${record.payload['id'] ?? ''}'.isNotEmpty && '${record.payload['name'] ?? ''}'.isNotEmpty)
          Campus.fromJson(record.payload),
    ]..sort((a, b) => a.name.compareTo(b.name));
  }

  SchoolMembership _owner() {
    final member = session.requireActiveMembership();
    if (member.role != SchoolRole.proprietor) {
      throw StateError('Only the school owner can manage job assignments.');
    }
    return member;
  }

  Future<List<LocalRecord>> load() {
    final owner = _owner();
    return database.getLocalRecords(
      tenantId: owner.schoolId,
      entityType: entityType,
    );
  }

  Future<void> assign({
    required String name,
    required String email,
    required String title,
    required Set<String> duties,
    String? registeredStaffId,
    String role = 'custom',
    String? sectionId,
    String? campusId,
    String? assignmentId,
  }) async {
    final owner = _owner();
    if (!jobRolePresets.containsKey(role)) {
      throw ArgumentError('Choose a valid role.');
    }
    if (role == 'sectionHead' && sectionId == null) {
      throw ArgumentError('Choose a section for its head.');
    }
    if (sectionId != null && campusId != null) {
      throw ArgumentError('Choose a campus or a section, not both.');
    }
    if (campusId != null && (await campuses()).every((c) => c.id != campusId)) {
      throw ArgumentError('Choose a campus in this school.');
    }
    String? sectionName;
    if (sectionId != null) {
      final matches = (await sections()).where((s) => s.id == sectionId);
      if (matches.isEmpty) {
        throw ArgumentError('Choose a section in this school.');
      }
      sectionName = matches.first.name;
    }
    if (registeredStaffId != null) {
      final matches = (await people()).where((p) => p.id == registeredStaffId);
      if (matches.isEmpty) {
        throw ArgumentError('Choose a person in this school directory.');
      }
      name = matches.first.name;
    }
    if (role == 'sectionHead' && title.trim() == 'Headmaster / Headmistress') {
      throw ArgumentError('Say whether they are the Headmaster or the Headmistress.');
    }
    final contact = email.trim().toLowerCase();
    if (name.trim().isEmpty ||
        title.trim().isEmpty ||
        ((registeredStaffId == null || contact.isNotEmpty) &&
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(contact)) ||
        duties.isEmpty ||
        duties.any((duty) => !assignableDuties.containsKey(duty))) {
      throw ArgumentError(
        'Enter a name, valid email, job title and at least one duty.',
      );
    }
    // Re-saving the same person's job updates it instead of making duplicates.
    final id =
        assignmentId ??
        sha256
            .convert(
              utf8.encode(
                '${registeredStaffId ?? contact}|${title.trim().toLowerCase()}|${sectionId ?? (campusId == null ? 'school' : 'campus:$campusId')}',
              ),
            )
            .toString();
    final existing = await database.getLocalRecord(
      tenantId: owner.schoolId,
      entityType: entityType,
      entityId: id,
    );
    if (assignmentId != null && existing == null) {
      throw StateError('Assignment not found in this school.');
    }
    if (_owner().id != owner.id) {
      throw StateError('School changed. Please try again.');
    }
    await _save(owner, id, {
      'name': name.trim(),
      'email': contact,
      'title': title.trim(),
      'recipientType': registeredStaffId == null
          ? 'unregistered'
          : 'registered',
      'registeredStaffId': registeredStaffId,
      'role': role,
      'sectionId': sectionId,
      'sectionName': sectionName,
      'campusId': campusId,
      'scope': sectionId != null ? 'section' : (campusId != null ? 'campus' : 'school'),
      'duties': duties.toList()..sort(),
      'status': 'pendingActivation',
      'createdAt':
          existing?.payload['createdAt'] ??
          DateTime.now().toUtc().toIso8601String(),
      'assignedByMembershipId': owner.id,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    }, existing);
  }

  Future<void> revoke(String id) async {
    final owner = _owner();
    final existing = await database.getLocalRecord(
      tenantId: owner.schoolId,
      entityType: entityType,
      entityId: id,
    );
    if (existing == null) {
      throw StateError('Assignment not found in this school.');
    }
    await _save(owner, id, {
      ...existing.payload,
      'status': 'revoked',
      'revokedByMembershipId': owner.id,
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    }, existing);
  }

  Future<void> _save(
    SchoolMembership owner,
    String id,
    Map<String, Object?> payload,
    LocalRecord? existing,
  ) async {
    await database.upsertLocalRecord(
      tenantId: owner.schoolId,
      entityType: entityType,
      entityId: id,
      payload: payload,
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await database.queueMutation(
      tenantId: owner.schoolId,
      membershipId: owner.id,
      entityType: entityType,
      entityId: id,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: payload,
      baseVersion: existing?.serverVersion,
    );
  }
}
