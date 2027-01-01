import '../../../core/database/local_database.dart';
import '../../../core/sync/server_confirm.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/school_session_controller.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/proprietor_structure_models.dart';
import 'owner_staff_profile_repository.dart';
import 'proprietor_structure_demo_data.dart';

class ProprietorStructureSnapshot {
  const ProprietorStructureSnapshot({
    required this.sections,
    required this.leaders,
    this.campuses = const [],
    this.needsSetup = false,
  });

  /// With a school server and nothing on it yet: the owner has to set the structure up first.
  final bool needsSetup;

  final List<AcademicSection> sections;
  final List<LeadershipAppointment> leaders;
  final List<Campus> campuses;
}

class StructureChangeResult {
  const StructureChangeResult({required this.success, required this.message});

  final bool success;
  final String message;
}

class ProprietorStructureRepository {
  ProprietorStructureRepository({
    required LocalDatabase localDatabase,
    required SchoolSessionController schoolSession,
    this.confirm,
    OwnerStaffProfileRepository? staffProfiles,
  })  : _localDatabase = localDatabase,
        _schoolSession = schoolSession,
        _staffProfiles = staffProfiles ?? OwnerStaffProfileRepository(database: localDatabase, session: schoolSession);

  /// Set when there is a server: each change is then sent at once and a refusal is shown.
  final ServerConfirm? confirm;

  final LocalDatabase _localDatabase;
  final SchoolSessionController _schoolSession;
  final OwnerStaffProfileRepository _staffProfiles;

  /// Who can be appointed: this school's own real staff once there is a server
  /// (never the fixed demo names - see [proprietorStructurePeople]'s own doc),
  /// the illustrative demo roster only in the fully offline demo.
  Future<List<String>> people() async {
    if (!LocalDatabase.blockDemoSeeds) return proprietorStructurePeople;
    final staff = await _staffProfiles.people();
    return [for (final person in staff) person.name]..sort();
  }

  /// Whether a stage is the school's nursery: Nursery, Early Years, Creche, Kindergarten or Pre-school.
  static bool isNurseryStage(String stage) {
    final s = stage.toLowerCase();
    return const ['nursery', 'early', 'creche', 'crèche', 'kindergarten', 'pre-school', 'preschool']
        .any(s.contains);
  }

  /// The title a section's head holds: the section's own (Principal, Headmistress...) or the usual one for its stage.
  /// Primary's head is a Headmaster or a Headmistress, and until one is appointed the post says both. The head of
  /// a nursery is the Head of Nursery ("Head Teacher" was the old default there, so it reads as Head of Nursery too).
  static String headTitleFor(AcademicSection section) {
    final own = section.leaderTitle.trim();
    final nursery = isNurseryStage(section.stage);
    final unappointedPrimary = section.stage == 'Primary' && section.leaderName.trim().isEmpty;
    if (own.isNotEmpty && !(nursery && own == 'Head Teacher') && !unappointedPrimary) return own;
    if (nursery) return 'Head of Nursery';
    return switch (section.stage) {
      'Primary' => 'Headmaster / Headmistress',
      'Secondary' => 'Principal',
      _ => own.isNotEmpty ? own : 'Head Teacher',
    };
  }

  /// The titles the owner chooses from when naming a section's head: Headmaster or Headmistress for Primary, Head
  /// of Nursery for a nursery, otherwise the section's own title (Principal for Secondary).
  static List<String> headTitleChoices(AcademicSection section) {
    if (isNurseryStage(section.stage)) return const ['Head of Nursery'];
    if (section.stage == 'Primary') return const ['Headmaster', 'Headmistress'];
    return [headTitleFor(section)];
  }

  /// The title to give a new head of [section] when the owner has not said which: the only choice when there is
  /// one, or the current head's title when it is one of the choices. Null when the owner must choose (Primary).
  static String? defaultHeadTitle(AcademicSection section) {
    final choices = headTitleChoices(section);
    if (choices.length == 1) return choices.single;
    final current = headTitleFor(section);
    return choices.contains(current) ? current : null;
  }

  /// An official title to start from for a new post, so the owner does not have to make one up.
  static String suggestedTitle(AcademicSection section, LeadershipLevel level) => switch (level) {
        LeadershipLevel.sectionHead => headTitleFor(section),
        LeadershipLevel.deputy => section.stage == 'Secondary' ? 'Vice Principal' : 'Assistant Head Teacher',
        LeadershipLevel.hod => 'Head of Department',
        LeadershipLevel.coordinator => 'Coordinator',
      };

  static const _sectionEntity = 'academic_section';
  static const _leaderEntity = 'leadership_appointment';
  static const _campusEntity = 'campus';

  Future<ProprietorStructureSnapshot> load() async {
    final membership = _schoolSession.requireActiveMembership();
    final sectionRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _sectionEntity,
    );
    final leaderRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _leaderEntity,
    );
    final campusRecords = await _localDatabase.getLocalRecords(
      tenantId: membership.schoolId,
      entityType: _campusEntity,
    );

    if (sectionRecords.isEmpty && leaderRecords.isEmpty) {
      // With a server the sample sections would not be the school's and could not be edited: the
      // owner sets the structure up explicitly instead (see [setUpStandardStructure]).
      if (LocalDatabase.blockDemoSeeds) {
        return const ProprietorStructureSnapshot(sections: [], leaders: [], needsSetup: true);
      }
      await _seed(membership.schoolId);
      return const ProprietorStructureSnapshot(
        sections: initialAcademicSections,
        leaders: initialLeadershipAppointments,
        campuses: initialCampuses,
      );
    }

    final sections = sectionRecords
        .map((record) => AcademicSection.fromJson(record.payload))
        .toList(growable: false)
      ..sort((a, b) => a.id.compareTo(b.id));
    final leaders = leaderRecords
        .map((record) => LeadershipAppointment.fromJson(record.payload))
        .toList(growable: false)
      ..sort((a, b) => a.id.compareTo(b.id));
    final campuses = campusRecords
        .map((record) => Campus.fromJson(record.payload))
        .toList(growable: false)
      ..sort((a, b) => a.name.compareTo(b.name));

    return ProprietorStructureSnapshot(
      sections: sections.isEmpty && !LocalDatabase.blockDemoSeeds ? initialAcademicSections : sections,
      leaders: leaders.isEmpty && !LocalDatabase.blockDemoSeeds ? initialLeadershipAppointments : leaders,
      campuses: campuses.isEmpty && !LocalDatabase.blockDemoSeeds ? initialCampuses : campuses,
    );
  }

  Future<StructureChangeResult> appoint({
    required AcademicSection section,
    required String person,
    required LeadershipLevel level,
    required String title,
    String? department,
    String? reportsTo,
  }) async {
    final normalizedTitle = title.trim();
    if (person.trim().isEmpty || normalizedTitle.isEmpty) {
      return const StructureChangeResult(
        success: false,
        message: 'Choose a staff member and enter an official title.',
      );
    }

    if (level == LeadershipLevel.sectionHead && normalizedTitle == 'Headmaster / Headmistress') {
      return const StructureChangeResult(
        success: false,
        message: 'Say whether they are the Headmaster or the Headmistress.',
      );
    }

    final snapshot = await load();
    final sectionLeaders = snapshot.leaders
        .where((leader) => leader.sectionId == section.id)
        .toList(growable: false);

    if (level == LeadershipLevel.sectionHead &&
        sectionLeaders.any((leader) => leader.level == LeadershipLevel.sectionHead)) {
      return StructureChangeResult(
        success: false,
        message:
            '${section.name} already has a Section Head. Replace the existing appointment instead of creating a second active Section Head.',
      );
    }

    if (level != LeadershipLevel.sectionHead) {
      final manager = _leaderById(snapshot.leaders, reportsTo);
      if (manager == null ||
          manager.sectionId != section.id ||
          (manager.level != LeadershipLevel.sectionHead &&
              manager.level != LeadershipLevel.deputy)) {
        return const StructureChangeResult(
          success: false,
          message: 'Choose a reporting manager from the same academic section.',
        );
      }
    }

    if (level == LeadershipLevel.hod && (department?.trim().isEmpty ?? true)) {
      return const StructureChangeResult(
        success: false,
        message: 'Enter a department for an HOD appointment.',
      );
    }

    final nextId = _nextLeaderId(snapshot.leaders);
    final appointment = LeadershipAppointment(
      id: nextId,
      person: person,
      title: normalizedTitle,
      level: level,
      sectionId: section.id,
      department: level == LeadershipLevel.hod ? department!.trim() : null,
      reportsTo: level == LeadershipLevel.sectionHead ? null : reportsTo,
    );

    if (level == LeadershipLevel.sectionHead) {
      return _saveHead(section, appointment, SyncOperation.create);
    }

    final membership = _schoolSession.requireActiveMembership();
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _leaderEntity,
      entityId: appointment.id,
      payload: appointment.toJson(),
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _leaderEntity,
      entityId: appointment.id,
      operation: SyncOperation.create,
      payload: appointment.toJson(),
    );
    final refused = await _confirm(membership.schoolId, _leaderEntity, appointment.id);
    if (refused != null) return refused;

    return StructureChangeResult(
      success: true,
      message: '${appointment.person} appointed as ${appointment.title} for ${section.name}.',
    );
  }

  /// Makes [person] the section's head: replaces the current one, or - when nobody has been appointed yet - appoints the
  /// first. Either way the section itself is updated too, so its card shows the name. [title] is the head's title
  /// from [headTitleChoices]: the owner says whether Primary's head is its Headmaster or its Headmistress.
  Future<StructureChangeResult> replaceSectionHead({
    required AcademicSection section,
    required String person,
    String? title,
  }) async {
    if (person.trim().isEmpty) {
      return const StructureChangeResult(success: false, message: 'Choose a staff member.');
    }
    final snapshot = await load();
    LeadershipAppointment? currentHead;
    for (final leader in snapshot.leaders) {
      if (leader.sectionId == section.id &&
          leader.level == LeadershipLevel.sectionHead) {
        currentHead = leader;
        break;
      }
    }
    final choices = headTitleChoices(section);
    final chosen = title != null && choices.contains(title) ? title : defaultHeadTitle(section);
    if (chosen == null) {
      return StructureChangeResult(success: false, message: 'Choose ${choices.join(' or ')} first.');
    }
    if (currentHead == null) {
      final first = LeadershipAppointment(
        id: _nextLeaderId(snapshot.leaders),
        person: person,
        title: chosen,
        level: LeadershipLevel.sectionHead,
        sectionId: section.id,
      );
      return _saveHead(section, first, SyncOperation.create);
    }
    return _saveHead(section, currentHead.copyWith(person: person, title: chosen), SyncOperation.update);
  }

  /// Saves a section's head: the appointment first (the server checks it), then the section that shows the head's name.
  /// When the server refuses the appointment, the section is left as it was.
  Future<StructureChangeResult> _saveHead(
    AcademicSection section,
    LeadershipAppointment head,
    SyncOperation operation,
  ) async {
    final membership = _schoolSession.requireActiveMembership();
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _leaderEntity,
      entityId: head.id,
      payload: head.toJson(),
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _leaderEntity,
      entityId: head.id,
      operation: operation,
      payload: head.toJson(),
    );
    final refused = await _confirm(membership.schoolId, _leaderEntity, head.id);
    if (refused != null) return refused;

    final updatedSection = section.copyWith(leaderName: head.person, leaderTitle: head.title);
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId,
      entityType: _sectionEntity,
      entityId: updatedSection.id,
      payload: updatedSection.toJson(),
      isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId,
      membershipId: membership.id,
      entityType: _sectionEntity,
      entityId: updatedSection.id,
      operation: SyncOperation.update,
      payload: updatedSection.toJson(),
    );
    final sectionRefused = await _confirm(membership.schoolId, _sectionEntity, updatedSection.id);
    if (sectionRefused != null) return sectionRefused;

    // "the Head of Nursery", but "the Headmistress of Primary School".
    final where = head.title.startsWith('Head of ') ? '' : ' of ${section.name}';
    return StructureChangeResult(
      success: true,
      message: '${head.person} is now the ${head.title}$where.',
    );
  }

  /// Sends a change just queued and returns the server's refusal as a result, or null if it was
  /// accepted (or is waiting to be sent because there is no connection).
  Future<StructureChangeResult?> _confirm(String tenantId, String entityType, String entityId) async {
    try {
      await confirm?.afterQueued(tenantId, entityType, entityId);
    } on StateError catch (refused) {
      return StructureChangeResult(success: false, message: refused.message);
    }
    return null;
  }

  /// With a server: creates the standard sections (and one default campus) on it. Never
  /// invents leaders or a campus name for a real school - that was a bug (fake "Kaduna
  /// Campus" and fake staff names were being synced as if real); the owner names the
  /// campus and appoints their own real staff afterwards. Only the owner can.
  Future<StructureChangeResult> setUpStandardStructure() async {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.proprietor) {
      return const StructureChangeResult(success: false, message: 'Only the school owner can set up the structure.');
    }
    for (final campus in standardCampuses) {
      await _createOnServer(membership, _campusEntity, campus.id, campus.toJson());
      final refused = await _confirm(membership.schoolId, _campusEntity, campus.id);
      if (refused != null) return refused;
    }
    for (final section in standardAcademicSections) {
      await _createOnServer(membership, _sectionEntity, section.id, section.toJson());
      final refused = await _confirm(membership.schoolId, _sectionEntity, section.id);
      if (refused != null) return refused;
    }
    return const StructureChangeResult(
      success: true,
      message: 'The standard sections were set up with no leader yet. Rename the campus and appoint your own staff below.',
    );
  }

  /// Creates a new real campus ([id] left null) or renames an existing one ([id] given). Only the
  /// owner may.
  Future<StructureChangeResult> saveCampus({String? id, required String name}) async {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.proprietor) {
      return const StructureChangeResult(success: false, message: 'Only the school owner can manage campuses.');
    }
    final cleanName = name.trim();
    if (cleanName.isEmpty) {
      return const StructureChangeResult(success: false, message: 'Enter a campus name.');
    }
    final campus = Campus(id: id ?? 'CAMPUS-${DateTime.now().microsecondsSinceEpoch}', name: cleanName);
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId, entityType: _campusEntity, entityId: campus.id, payload: campus.toJson(), isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId, membershipId: membership.id, entityType: _campusEntity, entityId: campus.id,
      operation: id == null ? SyncOperation.create : SyncOperation.update, payload: campus.toJson(),
    );
    final refused = await _confirm(membership.schoolId, _campusEntity, campus.id);
    if (refused != null) return refused;
    return StructureChangeResult(
      success: true,
      message: id == null ? '${campus.name} was added.' : '${campus.name} was renamed.',
    );
  }

  /// Assigns (or, with '', clears) the real campus [section] belongs to. Only the owner may.
  Future<StructureChangeResult> assignCampus(AcademicSection section, String campusId) async {
    final membership = _schoolSession.requireActiveMembership();
    if (membership.role != SchoolRole.proprietor) {
      return const StructureChangeResult(success: false, message: "Only the school owner can change a section's campus.");
    }
    final updated = section.copyWith(campusId: campusId);
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId, entityType: _sectionEntity, entityId: updated.id, payload: updated.toJson(), isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId, membershipId: membership.id, entityType: _sectionEntity, entityId: updated.id,
      operation: SyncOperation.update, payload: updated.toJson(),
    );
    final refused = await _confirm(membership.schoolId, _sectionEntity, updated.id);
    if (refused != null) return refused;
    return StructureChangeResult(
      success: true,
      message: campusId.isEmpty
          ? '${section.name} is no longer assigned to a campus.'
          : '${section.name}\'s campus was updated.',
    );
  }

  Future<void> _createOnServer(SchoolMembership membership, String type, String id, Map<String, Object?> payload) async {
    await _localDatabase.upsertLocalRecord(
      tenantId: membership.schoolId, entityType: type, entityId: id, payload: payload, isDirty: true,
    );
    await _localDatabase.queueMutation(
      tenantId: membership.schoolId, membershipId: membership.id, entityType: type, entityId: id,
      operation: SyncOperation.create, payload: payload,
    );
  }

  List<LeadershipAppointment> possibleManagers(
    List<LeadershipAppointment> leaders,
    String sectionId,
  ) {
    return leaders
        .where(
          (leader) =>
              leader.sectionId == sectionId &&
              (leader.level == LeadershipLevel.sectionHead ||
                  leader.level == LeadershipLevel.deputy),
        )
        .toList(growable: false);
  }

  Future<void> _seed(String tenantId) async {
    for (final campus in initialCampuses) {
      await _localDatabase.upsertLocalRecord(
        tenantId: tenantId,
        entityType: _campusEntity,
        entityId: campus.id,
        payload: campus.toJson(),
      );
    }
    for (final section in initialAcademicSections) {
      await _localDatabase.upsertLocalRecord(
        tenantId: tenantId,
        entityType: _sectionEntity,
        entityId: section.id,
        payload: section.toJson(),
      );
    }
    for (final leader in initialLeadershipAppointments) {
      await _localDatabase.upsertLocalRecord(
        tenantId: tenantId,
        entityType: _leaderEntity,
        entityId: leader.id,
        payload: leader.toJson(),
      );
    }
  }

  LeadershipAppointment? _leaderById(
    List<LeadershipAppointment> leaders,
    String? id,
  ) {
    if (id == null || id.isEmpty) return null;
    for (final leader in leaders) {
      if (leader.id == id) return leader;
    }
    return null;
  }

  String _nextLeaderId(List<LeadershipAppointment> leaders) {
    var maxNumber = 0;
    for (final leader in leaders) {
      final parsed = int.tryParse(leader.id.replaceFirst('L-', '')) ?? 0;
      if (parsed > maxNumber) maxNumber = parsed;
    }
    return 'L-${(maxNumber + 1).toString().padLeft(3, '0')}';
  }
}
