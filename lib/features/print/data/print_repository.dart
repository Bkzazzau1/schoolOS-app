import 'package:flutter/widgets.dart';
import 'print_order_choices.dart';

import '../../../core/database/local_database.dart';
import '../../../core/sync/server_confirm.dart';
import '../../../core/sync/sync_mutation.dart';
import '../../../core/tenancy/campus_scope.dart';
import '../../../shared/models/school_membership.dart';
import '../domain/brand_kit.dart';
import '../domain/design_format.dart';

/// SkulGen Print's synced records on this device (docs/contracts/design-format.md in the backend): the brand kit, the
/// draft designs and the published ones. Drafts and the kit are changed offline like every other record and sent
/// with the next sync; the server checks them again. Publishing is online only (DesignsApi).
class PrintRepository {
  PrintRepository({required LocalDatabase database, this.confirm}) : _database = database;

  static const draftType = 'school_design';
  static const publishedType = 'school_design_published';
  static const sectionType = 'academic_section';
  static const product = 'report_card';

  final LocalDatabase _database;

  /// The terms and classes on this device, to choose for a print order.
  Future<PrintOrderChoices> orderChoices(SchoolMembership membership) => loadPrintOrderChoices(_database, membership);

  /// Sends a change at once when online, so the server's refusal shows on the screen that made it.
  final ServerConfirm? confirm;

  /// The whole school's design id, or a section's (`report_card:<section id>`), of the report card or an exam
  /// sheet ([sheetProducts]).
  static String designId(String? sectionId, [String of = product]) => sectionId == null ? of : '$of:$sectionId';

  Future<PrintSnapshot> load(SchoolMembership membership) async {
    final school = membership.schoolId;
    final kitRecord = await _database.getLocalRecord(tenantId: school, entityType: BrandKit.entityType, entityId: BrandKit.entityId);
    final scope = await campusScopeFor(_database, membership);
    final sections = <PrintSection>[
      for (final record in await _database.getLocalRecords(tenantId: school, entityType: sectionType))
        PrintSection(
          id: record.entityId,
          name: '${record.payload['name'] ?? record.entityId}',
          stage: '${record.payload['stage'] ?? ''}',
          campusId: '${record.payload['campusId'] ?? ''}',
        ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final drafts = <String, DesignDraft>{
      for (final record in await _database.getLocalRecords(tenantId: school, entityType: draftType))
        if (DesignDraft.maybeFromJson(record.payload) case final draft?) record.entityId: draft,
    };
    final published = <String, PublishedDesign>{
      for (final record in await _database.getLocalRecords(tenantId: school, entityType: publishedType))
        if (PublishedDesign.maybeFromJson(record.payload) case final design?) record.entityId: design,
    };
    return PrintSnapshot(
      membership: membership,
      kit: kitRecord == null ? const BrandKit() : BrandKit.fromJson(kitRecord.payload),
      sections: [for (final section in sections) if (campusVisibleTo(scope, section.campusId)) section],
      drafts: drafts,
      published: published,
      campusScope: scope,
    );
  }

  /// Saves the brand kit (the owner only). The result says what happened, in words for the owner.
  Future<PrintResult> saveBrandKit(SchoolMembership membership, BrandKit kit) async {
    if (membership.role != SchoolRole.proprietor) {
      return const PrintResult(false, 'Only the owner changes the brand kit.');
    }
    final BrandKit tidy;
    try {
      tidy = kit.checked();
    } on DesignRejected catch (problem) {
      return PrintResult(false, problem.message);
    }
    return _save(membership, BrandKit.entityType, BrandKit.entityId, tidy.toJson(), 'Brand kit saved.');
  }

  /// Saves a draft design (the owner or the administrator, within their campus).
  Future<PrintResult> saveDraft(
    SchoolMembership membership,
    PrintSnapshot snapshot, {
    required String? sectionId,
    required Map<String, Object?> design,
    String name = '',
    String of = product,
  }) async {
    if (!snapshot.mayEdit(sectionId)) {
      return PrintResult(
        false,
        snapshot.canEditDesigns
            ? "You look after one campus only: the school's own design is for every campus."
            : 'Only the owner and the administrator change designs.',
      );
    }
    final Map<String, Object?> complete;
    final String tidyName;
    try {
      complete = normalizeDesign(design, product: of);
      tidyName = cleanDesignText(name, 'name', maxLength: 60, required: false);
    } on DesignRejected catch (problem) {
      return PrintResult(false, problem.message);
    }
    return _save(membership, draftType, designId(sectionId, of), {'name': tidyName, 'design': complete}, 'Draft saved.');
  }

  /// Whether a draft saved here is still waiting to reach the school server (offline, or someone changed it first):
  /// checking or publishing would then act on the server's older copy.
  bool draftWaiting(SchoolMembership membership, String? sectionId, [String of = product]) {
    final id = designId(sectionId, of);
    return _database
        .syncQueueItems(tenantId: membership.schoolId, limit: 1000)
        .any((item) => item.entityType == draftType && item.entityId == id);
  }

  Future<PrintResult> _save(
    SchoolMembership membership,
    String entityType,
    String entityId,
    Map<String, Object?> payload,
    String done,
  ) async {
    final school = membership.schoolId;
    final existing = await _database.getLocalRecord(tenantId: school, entityType: entityType, entityId: entityId);
    await _database.upsertLocalRecord(
      tenantId: school,
      entityType: entityType,
      entityId: entityId,
      payload: {...?existing?.payload, ...payload},
      serverVersion: existing?.serverVersion,
      isDirty: true,
    );
    await _database.queueMutation(
      tenantId: school,
      membershipId: membership.id,
      entityType: entityType,
      entityId: entityId,
      operation: existing == null ? SyncOperation.create : SyncOperation.update,
      payload: payload,
      baseVersion: existing?.serverVersion,
    );
    try {
      await confirm?.afterQueued(school, entityType, entityId);
    } on StateError catch (refused) {
      return PrintResult(false, refused.message);
    }
    return PrintResult(true, confirm == null ? '$done It will be sent with the next sync.' : done);
  }
}

class PrintResult {
  const PrintResult(this.success, this.message);

  final bool success;
  final String message;
}

class PrintSection {
  const PrintSection({required this.id, required this.name, required this.stage, required this.campusId});

  final String id;
  final String name;
  final String stage;
  final String campusId;
}

class DesignDraft {
  const DesignDraft({required this.name, required this.design});

  /// A draft as synced, or null when its design is not one this app can read (a newer format): never guessed at.
  static DesignDraft? maybeFromJson(Map<String, Object?> json) {
    try {
      return DesignDraft(name: json['name'] is String ? json['name']! as String : '', design: normalizeDesign(json['design']));
    } on DesignRejected {
      return null;
    }
  }

  final String name;
  final Map<String, Object?> design;
}

class PublishedDesign {
  const PublishedDesign({required this.version, required this.design, required this.checksum, this.publishedAt});

  static PublishedDesign? maybeFromJson(Map<String, Object?> json) {
    try {
      return PublishedDesign(
        version: (json['version'] as num?)?.toInt() ?? 0,
        design: normalizeDesign(json['design']),
        checksum: '${json['checksum'] ?? ''}',
        publishedAt: DateTime.tryParse('${json['publishedAt'] ?? ''}'),
      );
    } on DesignRejected {
      return null;
    }
  }

  final int version;
  final Map<String, Object?> design;
  final String checksum;
  final DateTime? publishedAt;
}

/// Everything the Print screens show, read once.
class PrintSnapshot {
  const PrintSnapshot({
    required this.membership,
    required this.kit,
    required this.sections,
    required this.drafts,
    required this.published,
    required this.campusScope,
  });

  final SchoolMembership membership;
  final BrandKit kit;

  /// The sections this person may see (their campus's only, when the owner limited them to one).
  final List<PrintSection> sections;
  final Map<String, DesignDraft> drafts;
  final Map<String, PublishedDesign> published;

  /// The campus this person is limited to, or null for the whole school.
  final String? campusScope;

  bool get isOwner => membership.role == SchoolRole.proprietor;
  bool get canEditDesigns => isOwner || membership.role == SchoolRole.administrator;
  bool get canPublish => isOwner;

  /// Whether this person may change the design for [sectionId] (null: the whole school's).
  bool mayEdit(String? sectionId) => canEditDesigns && (campusScope == null || sectionId != null);

  DesignDraft? draft(String? sectionId, [String of = PrintRepository.product]) =>
      drafts[PrintRepository.designId(sectionId, of)];
  PublishedDesign? publishedFor(String? sectionId, [String of = PrintRepository.product]) =>
      published[PrintRepository.designId(sectionId, of)];

  /// The design a card of this section prints with, as the server picks it (apps/designs/issuing.py design_for):
  /// the section's own published design, else the school's, else the classic template as it comes. A card names its
  /// section by stage ("Primary"), matched to a section by id, name or stage; a stage that matches sections with
  /// different designs uses the school's design rather than a guess.
  Map<String, Object?> designForCard(String cardSection) {
    final key = cardSection.trim().toLowerCase();
    final found = <String, Map<String, Object?>>{};
    if (key.isNotEmpty) {
      for (final entry in published.entries) {
        final sectionId = entry.key.startsWith('${PrintRepository.product}:')
            ? entry.key.substring(PrintRepository.product.length + 1)
            : null;
        if (sectionId == null) continue;
        final section = allSections[sectionId];
        final names = {sectionId.toLowerCase(), if (section != null) ...[section.name.toLowerCase(), section.stage.toLowerCase()]};
        if (names.contains(key)) found[entry.value.checksum] = entry.value.design;
      }
    }
    if (found.length == 1) return found.values.single;
    return publishedFor(null)?.design ?? startingDesign();
  }

  Map<String, PrintSection> get allSections => {for (final section in sections) section.id: section};
}

/// Hands the Print records to the screens and print buttons that need them. Present whenever the app has its
/// local database, with or without a school server.
class PrintScope extends InheritedWidget {
  const PrintScope({super.key, required this.repository, required super.child});

  final PrintRepository repository;

  static PrintRepository? maybeOf(BuildContext context) => context.getInheritedWidgetOfExactType<PrintScope>()?.repository;

  @override
  bool updateShouldNotify(PrintScope oldWidget) => repository != oldWidget.repository;
}
