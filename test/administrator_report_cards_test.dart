import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/core/tenancy/school_session_store.dart';
import 'package:schoolos_app/features/administrator/data/administrator_report_card_repository.dart';
import 'package:schoolos_app/features/administrator/domain/report_card_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'print_feature_test.dart' show PrintDatabase, member;

/// A card as the server syncs it: released, with its session and grading key (apps/report_cards serialize_report_card).
Map<String, Object?> cardJson({String state = 'reviewed'}) => {
      'id': 'rc-1',
      'studentId': 'STU-0001',
      'studentName': 'Amina Bello',
      'admissionNumber': 'ADM-0001',
      'termId': 't1',
      'term': 'Term 1',
      'session': '2026/2027',
      'gradingKey': [
        {'grade': 'A', 'from': 70},
        {'grade': 'F', 'from': 0},
      ],
      'className': 'Primary 5A',
      'section': 'Primary',
      'state': state,
      'subjects': [
        {'classSubjectId': 'cs-1', 'subject': 'Mathematics', 'percent': 75, 'grade': 'A', 'assessmentsIncluded': 2},
      ],
      'overallAverage': 75,
      'overallGrade': 'A',
      'events': <Object?>[],
      'version': 3,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PrintDatabase database;
  late SchoolSessionController session;
  late AdministratorReportCardRepository repository;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    database = PrintDatabase();
    session = SchoolSessionController(store: SchoolSessionStore());
    repository = AdministratorReportCardRepository(localDatabase: database, schoolSession: session);
    final admin = member(SchoolRole.administrator);
    await session.setMemberships([admin]);
    await session.selectSchool(admin);
  });
  tearDown(() => session.dispose());

  test('acting on a card keeps its session and grading key on this device', () async {
    database.put(reportCardEntityType, 'rc-1', cardJson());
    final card = ReportCard.fromJson(cardJson());
    expect((await repository.release(card)).success, isTrue);
    final kept = ReportCard.fromJson(database.records['$reportCardEntityType/rc-1']!.payload.cast());
    expect(kept.state, ReportCardState.released);
    expect(kept.session, '2026/2027');
    expect(kept.gradingKey, [('A', 70), ('F', 0)]);
  });
}
