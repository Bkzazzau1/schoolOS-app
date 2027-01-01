import '../../../core/database/local_database.dart';
import '../../../shared/models/school_membership.dart';

/// A term or a class to choose for a print order. The ids are the server's own (the same ones report cards are
/// compiled with), so the synced records already carry them.
class PrintChoice {
  const PrintChoice({required this.id, required this.name, this.detail = '', this.active = false, this.order = 0});

  final String id;
  final String name;
  final String detail;
  final bool active;
  final int order;
}

class PrintOrderChoices {
  const PrintOrderChoices({required this.terms, required this.classes});

  final List<PrintChoice> terms;
  final List<PrintChoice> classes;

  PrintChoice? get currentTerm => terms.where((t) => t.active).firstOrNull ?? terms.firstOrNull;
}

typedef PrintChoicesLoader = Future<PrintOrderChoices> Function();

/// Reads the terms and classes this device already has (academic_session, academic_term, academic_class). The server
/// checks again that the person may order for each class.
Future<PrintOrderChoices> loadPrintOrderChoices(LocalDatabase database, SchoolMembership membership) async {
  Future<List<Map<String, Object?>>> read(String type) async => [
        for (final record in await database.getLocalRecords(tenantId: membership.schoolId, entityType: type))
          if (record.payload['deleted'] != true) record.payload,
      ];

  final sessions = {for (final s in await read('academic_session')) '${s['id'] ?? ''}': '${s['name'] ?? ''}'};
  final terms = [
    for (final t in await read('academic_term'))
      if ('${t['id'] ?? ''}'.isNotEmpty)
        PrintChoice(
          id: '${t['id']}',
          name: '${t['name'] ?? 'Term'}',
          detail: sessions['${t['sessionId'] ?? ''}'] ?? '',
          active: t['status'] == 'active',
          order: (t['sequence'] as num?)?.toInt() ?? 0,
        ),
  ]..sort((a, b) {
      final bySession = b.detail.compareTo(a.detail);
      return bySession != 0 ? bySession : b.order.compareTo(a.order);
    });
  final classes = [
    for (final c in await read('academic_class'))
      if ('${c['id'] ?? ''}'.isNotEmpty && c['isActive'] != false)
        PrintChoice(
          id: '${c['id']}',
          name: '${c['name'] ?? c['code'] ?? 'Class'}',
          detail: '${c['section'] ?? ''}',
          order: (c['levelOrder'] as num?)?.toInt() ?? 0,
        ),
  ]..sort((a, b) {
      final byLevel = a.order.compareTo(b.order);
      return byLevel != 0 ? byLevel : a.name.compareTo(b.name);
    });
  return PrintOrderChoices(terms: terms, classes: classes);
}
