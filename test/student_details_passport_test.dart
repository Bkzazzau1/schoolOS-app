import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/media/media_api.dart';
import 'package:schoolos_app/core/media/media_local_files.dart';
import 'package:schoolos_app/core/media/media_upload_queue.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/sync/sync_mutation.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_registration_repository.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_registration_models.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_students_models.dart';
import 'package:schoolos_app/features/administrator/domain/student_details.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_registration_page.dart';
import 'package:schoolos_app/features/administrator/presentation/administrator_student_profile_page.dart';
import 'package:schoolos_app/features/administrator/presentation/student_passport.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const admin = SchoolMembership(
  id: 'membership-admin-001',
  schoolId: 'school-1',
  schoolName: 'BrightGate',
  role: SchoolRole.administrator,
);

const fullDetails = StudentDetails(
  nationality: 'Nigerian',
  stateOfOrigin: 'kaduna',
  lgaOfOrigin: 'Zaria',
  religion: 'Islam',
  nin: '123 4567 8901',
  bloodGroup: 'O+',
  genotype: 'AS',
  allergies: 'Groundnuts',
  medicalConditions: 'Asthma',
  guardianOccupation: 'Civil servant',
  otherParentName: 'Hauwa Bello',
  otherParentRelationship: 'Mother',
  otherParentPhone: '+234 803 111 2222',
  otherParentOccupation: 'Nurse',
  emergencyName: 'Musa Bello',
  emergencyRelationship: 'Uncle',
  emergencyPhone: '0805 333 4444',
);

/// A landscape photo, as a phone camera takes it.
Uint8List photo({int width = 800, int height = 600}) =>
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: height)..clear(img.ColorRgb8(30, 120, 200))));

void main() {
  late LocalDatabase db;
  late SchoolSessionController session;
  late AdministratorRegistrationRepository repository;
  late Directory mediaRoot;

  setUp(() async {
    LocalDatabase.blockDemoSeeds = true;
    db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
    await db.initialize();
    session = SchoolSessionController(store: FakeSessionStore());
    await session.setMemberships([admin]);
    await session.selectSchool(admin);
    repository = AdministratorRegistrationRepository(localDatabase: db, schoolSession: session);
    mediaRoot = Directory.systemTemp.createTempSync('skulgen_passport_test_');
  });

  tearDown(() {
    LocalDatabase.blockDemoSeeds = false;
    db.close();
    try {
      mediaRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<StudentRegistrationRecord> registered({StudentDetails details = const StudentDetails()}) async {
    final draft = (await repository.load()).record;
    final result = await repository.completeRegistration(draft.copyWith(
      firstName: 'Amina',
      surname: 'Bello',
      primaryGuardian: 'Sani Bello',
      guardianPhone: '0803 999 8877',
      academicSection: 'Primary',
      proposedClass: 'Primary 1',
      details: details,
    ));
    expect(result.success, isTrue, reason: result.message);
    return result.record!;
  }

  group('student details', () {
    test('travel inside the registration under the server\'s own keys', () {
      final record = StudentRegistrationRecord.fromJson(
        const StudentRegistrationRecord(
          registrationId: 'REG-1', firstName: 'A', surname: 'B', otherName: '', dateOfBirth: '', gender: 'Female',
          academicSection: 'Primary', proposedClass: 'Primary 1', previousSchool: '', address: '',
          admissionNumber: '', studentId: '', status: StudentRegistrationStatus.inProgress, primaryGuardian: 'G',
          relationship: 'Father', guardianPhone: '08031234567', guardianEmail: '', familyAccount: '', siblingLink: '',
          birthCertificateStatus: '', previousSchoolRecordStatus: '', guardianIdentificationStatus: '',
          financeSetupStatus: '', transportMealStatus: '', details: fullDetails,
        ).toJson(),
      );
      expect(record.toJson()['genotype'], 'AS');
      expect(record.toJson()['stateOfOrigin'], 'kaduna');
      expect(record.details.emergencyName, 'Musa Bello');
      expect(record.details.origin, 'Zaria, Kaduna');
    });

    test('say what is still to be collected, and what must be fixed first', () {
      expect(const StudentDetails().missing, contains('Genotype'));
      expect(fullDetails.missing, isEmpty);
      expect(const StudentDetails(nin: '1234').problem, 'The NIN must be exactly 11 digits.');
      expect(const StudentDetails(emergencyPhone: '080').problem, contains('emergency phone'));
      expect(fullDetails.problem, isNull);
    });

    test('are checked and saved with numbers written the server\'s way', () async {
      final draft = (await repository.load()).record.copyWith(
        firstName: 'Amina', surname: 'Bello', primaryGuardian: 'Sani Bello', guardianPhone: '08039998877',
      );
      final refused = await repository.saveDraft(draft.copyWith(details: const StudentDetails(nin: '12')));
      expect(refused.success, isFalse);
      expect(refused.message, 'The NIN must be exactly 11 digits.');

      final saved = await repository.saveDraft(draft.copyWith(details: fullDetails));
      expect(saved.success, isTrue, reason: saved.message);
      final stored = await repository.stored(draft.registrationId);
      expect(stored!.details.nin, '12345678901');
      expect(stored.details.otherParentPhone, '08031112222');
      expect(stored.details.emergencyPhone, '08053334444');
      final queued = await db.pendingMutations(tenantId: admin.schoolId);
      expect(queued.single.payload['genotype'], 'AS');
    });

    test('of a registered student can be changed without touching who they are', () async {
      final record = await registered();
      final opened = await repository.loadExisting(record.registrationId);
      expect(opened, isNotNull);
      final changed = await repository.saveChanges(opened!.record.copyWith(details: fullDetails));
      expect(changed.success, isTrue, reason: changed.message);
      expect(changed.message, contains('Changes to Amina Bello saved'));
      final stored = (await repository.stored(record.registrationId))!;
      expect(stored.status, StudentRegistrationStatus.active);
      expect(stored.admissionNumber, record.admissionNumber);
      expect(stored.studentId, record.studentId);
      expect(stored.details.genotype, 'AS');
      expect(await repository.loadExisting('REG-NOT-HERE'), isNull);
    });

    test('a blank draft on screen is not a saved registration', () async {
      final draft = (await repository.load()).record;
      expect(await repository.wasSaved(draft.registrationId), isFalse);
      final record = await registered();
      expect(await repository.wasSaved(record.registrationId), isTrue);
    });
  });

  group('passport photograph', () {
    test('is cut to 3:4, made 480 x 640 and kept small, whatever the photo', () async {
      for (final source in [photo(), photo(width: 600, height: 900), photo(width: 200, height: 200)]) {
        final passport = await preparePassport(source);
        final decoded = img.decodeJpg(passport)!;
        expect(decoded.width, passportWidth);
        expect(decoded.height, passportHeight);
        expect(passport.length, lessThan(120 * 1024));
      }
    });

    test('refuses a file that is not a picture', () async {
      await expectLater(preparePassport(Uint8List.fromList([1, 2, 3, 4])), throwsA(isA<StateError>()));
    });

    test('waits on the device until the student\'s registration has reached the server', () async {
      final mutationId = await db.queueMutation(
        tenantId: admin.schoolId, membershipId: admin.id, entityType: passportOwnerType, entityId: 'REG-9',
        operation: SyncOperation.create, payload: const {'registrationId': 'REG-9'},
      );
      final files = MediaLocalFiles(rootDirectory: () async => mediaRoot);
      final copied = await files.copyIntoAppStorage(photo(), suggestedExtension: '.jpg');
      await db.queueMediaUpload(
        tenantId: admin.schoolId, membershipId: admin.id, ownerType: passportOwnerType, ownerId: 'REG-9',
        category: passportCategory, fileName: 'passport.jpg', mimeType: 'image/jpeg', byteSize: copied.byteSize,
        sha256: copied.sha256, localPath: copied.localPath, caption: '', visibility: 'staff',
      );
      expect(db.dueMediaUploads(tenantId: admin.schoolId), isEmpty);
      db.markMutationSynced(mutationId, serverVersion: 1);
      expect(db.dueMediaUploads(tenantId: admin.schoolId), hasLength(1));
    });
  });

  group('on screen', () {
    late MediaUploadQueue queue;
    late FakeServer server;

    Future<void> show(WidgetTester tester, Widget page) async {
      tester.view.physicalSize = const Size(1400, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      server = FakeServer((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('/assets/')) return jsonResponse({'assets': <Object?>[]});
        return jsonResponse({}, 404);
      });
      // No api on the queue: nothing is really sent - these tests are about what is queued.
      queue = MediaUploadQueue(
        database: db,
        schoolSession: session,
        files: MediaLocalFiles(rootDirectory: () async => mediaRoot),
        observeLifecycle: false,
      );
      addTearDown(queue.dispose);
      await tester.pumpWidget(MaterialApp(
        home: MediaScope(api: MediaApi(api: apiFor(server)), queue: queue, child: Scaffold(body: page)),
      ));
      await tester.pumpAndSettle();
    }

    /// Lets the real work (a background isolate, the disk) finish, then the screen catch up.
    Future<void> settleReal(WidgetTester tester) async {
      // Each disk step (open, write, flush, close...) needs its own real turn, then a frame.
      // Fixed steps, not "until settled": a photo still loading shows a spinner that never settles.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> pickPassport(WidgetTester tester, Finder button) async {
      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('passport-gallery')));
      await settleReal(tester);
      expect(find.byKey(const ValueKey('passport-preview')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('passport-use')));
      await settleReal(tester);
    }

    Future<void> choose(WidgetTester tester, String key, String option) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    testWidgets('a new registration keeps its details, and a passport picked before saving goes with it', (tester) async {
      await show(
        tester,
        AdministratorRegistrationPage(
          schoolName: 'BrightGate',
          repository: repository,
          passportPicker: (_) async => photo(),
        ),
      );
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'Amina');
      await tester.enterText(fields.at(1), 'Bello');
      await tester.enterText(find.widgetWithText(TextField, 'Primary guardian'), 'Sani Bello');
      await tester.enterText(find.widgetWithText(TextField, 'Phone').first, '0803 999 8877');
      await choose(tester, 'student-genotype', 'AS');
      await choose(tester, 'student-state-of-origin', 'Kaduna');
      await tester.enterText(find.byKey(const ValueKey('student-nin')), '123 4567 8901');
      await tester.enterText(find.byKey(const ValueKey('student-emergency-name')), 'Musa Bello');
      await tester.enterText(find.byKey(const ValueKey('student-emergency-phone')), '0805 333 4444');

      await pickPassport(tester, find.byKey(const ValueKey('passport-choose')));
      expect(find.textContaining('It is sent when you save the registration'), findsOneWidget);
      expect(find.text('Not sent yet'), findsOneWidget);
      expect(queue.uploadsForOwner(admin, ownerType: passportOwnerType, ownerId: 'x'), isEmpty);

      // Let the first message run its course, so the next one shows.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Save draft'));
      await settleReal(tester);
      expect(find.textContaining('The passport photograph goes with it.'), findsOneWidget);

      final mutation = (await db.pendingMutations(tenantId: admin.schoolId)).single;
      expect(mutation.payload['genotype'], 'AS');
      expect(mutation.payload['stateOfOrigin'], 'kaduna');
      expect(mutation.payload['nin'], '12345678901');
      expect(mutation.payload['emergencyPhone'], '08053334444');
      final uploads = queue.uploadsForOwner(admin, ownerType: passportOwnerType, ownerId: mutation.entityId);
      expect(uploads, hasLength(1));
      expect(uploads.single.category, passportCategory);
      expect(uploads.single.mimeType, 'image/jpeg');
    });

    testWidgets('a student\'s profile shows every detail, what is missing, and takes a new passport', (tester) async {
      final record = await registered(details: const StudentDetails(genotype: 'SS', allergies: 'Penicillin', stateOfOrigin: 'kano'));
      await show(
        tester,
        AdministratorStudentProfilePage(
          schoolName: 'BrightGate',
          student: AdministratorStudentRecord(
            id: record.studentId,
            name: record.fullName,
            className: 'Primary 1',
            primaryGuardian: record.primaryGuardian,
            status: AdministratorStudentStatus.active,
            registrationId: record.registrationId,
          ),
          registrations: repository,
          passportPicker: (_) async => photo(width: 600, height: 900),
        ),
      );
      await settleReal(tester);
      expect(find.text('SS'), findsOneWidget);
      expect(find.text('Penicillin'), findsOneWidget);
      expect(find.text('Kano'), findsOneWidget);
      expect(find.byKey(const ValueKey('passport-none')), findsOneWidget);
      expect(find.textContaining('Still to collect from the family'), findsOneWidget);
      expect(find.textContaining('Blood group'), findsWidgets);
      expect(
        server.requests.any((r) => r.url.queryParameters['ownerType'] == passportOwnerType && r.url.queryParameters['ownerId'] == record.registrationId),
        isTrue,
      );

      await pickPassport(tester, find.byKey(const ValueKey('student-change-passport')));
      expect(find.textContaining('Passport photograph saved'), findsOneWidget);
      expect(queue.uploadsForOwner(admin, ownerType: passportOwnerType, ownerId: record.registrationId), hasLength(1));
      expect(find.text('Not sent yet'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('student-edit-details')));
      await settleReal(tester);
      expect(find.text('Save changes'), findsOneWidget);
      expect(find.text('Save draft'), findsNothing);
      expect(find.text('Edit Amina Bello'), findsOneWidget);
    });
  });
}
