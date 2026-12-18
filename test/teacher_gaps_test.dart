import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/core/database/local_database.dart';
import 'package:schoolos_app/core/security/payload_cipher.dart';
import 'package:schoolos_app/core/tenancy/school_session_controller.dart';
import 'package:schoolos_app/features/administrator/data/administrator_students_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_dashboard_repository.dart';
import 'package:schoolos_app/features/teacher/data/teacher_roster.dart';
import 'package:schoolos_app/features/teacher/data/teacher_students_repository.dart';
import 'package:schoolos_app/features/teacher/domain/teacher_profile_models.dart';
import 'package:schoolos_app/features/teacher/domain/teacher_timetable_models.dart';
import 'package:schoolos_app/shared/models/school_membership.dart';

import 'core/backend_test_support.dart';
import 'core/local_database_queue_test.dart' show MemorySecureStorage;

const teacher = SchoolMembership(
  id: 'membership-real-teacher',
  schoolId: 'school-real',
  schoolName: 'Gap School',
  role: SchoolRole.teacher,
);

TeacherTimetableLesson lesson(int dayOfWeek, String day, String start, String end) => TeacherTimetableLesson(
      id: '$day-$start',
      day: day,
      date: '',
      time: '$start–$end',
      className: 'Primary 1',
      subject: 'Mathematics',
      topic: '',
      room: 'Room 4',
      status: TeacherTimetableLessonStatus.values.first,
      dayOfWeek: dayOfWeek,
      startTime: start,
      endTime: end,
    );

void main() {
  group('next lesson on the dashboard', () {
    final week = [lesson(1, 'Monday', '08:00', '08:40'), lesson(4, 'Thursday', '10:00', '10:40')];

    test('is the first lesson still to come this week', () {
      // Wednesday 16 Dec 2026.
      expect(nextLessonLabel(week, DateTime(2026, 12, 16, 9)), 'Thursday 10:00–10:40');
      // Thursday before the lesson starts.
      expect(nextLessonLabel(week, DateTime(2026, 12, 17, 9)), 'Today 10:00–10:40');
    });

    test('wraps to next week once this week\'s lessons are over', () {
      expect(nextLessonLabel(week, DateTime(2026, 12, 17, 11)), 'Monday 08:00–08:40');
      expect(nextLessonLabel(week, DateTime(2026, 12, 19, 9)), 'Monday 08:00–08:40');
    });

    test('says not scheduled only when the timetable has nothing', () {
      expect(nextLessonLabel(const [], DateTime(2026, 12, 17)), 'Not scheduled');
    });
  });

  group('a student\'s average and attendance', () {
    late LocalDatabase db;
    late TeacherStudentsRepository repository;

    setUp(() async {
      db = LocalDatabase(cipher: PayloadCipher(secureStorage: MemorySecureStorage()), databasePath: ':memory:');
      await db.initialize();
      final session = SchoolSessionController(store: FakeSessionStore());
      await session.setMemberships([teacher]);
      await session.selectSchool(teacher);
      final roster = TeacherRoster(
        database: db,
        session: session,
        students: AdministratorStudentsRepository(localDatabase: db, schoolSession: session),
      );
      repository = TeacherStudentsRepository(localDatabase: db, schoolSession: session, roster: roster);
      Future<void> put(String type, String id, Map<String, Object?> payload) =>
          db.upsertLocalRecord(tenantId: teacher.schoolId, entityType: type, entityId: id, payload: payload);
      Map<String, Object?> pupil(String id, String name) => {
            'id': id, 'name': name, 'className': 'Primary 1', 'admissionNumber': 'ADM-$id',
            'gender': '', 'primaryGuardian': '', 'status': 'Active',
          };
      await put(TeacherRoster.assignmentType, teacher.id, {
        'teacherMembershipId': teacher.id,
        'classes': [
          {'className': 'Primary 1', 'subject': 'Mathematics'},
        ],
      });
      await put(TeacherRoster.rosterType, teacher.id, {
        'teacherMembershipId': teacher.id,
        'classes': [
          {
            'className': 'Primary 1',
            'students': [pupil('S1', 'Ada'), pupil('S2', 'Bola')],
          },
        ],
      });
      await put('academic_assessment', 'A1', {
        'id': 'A1', 'maximumScore': 20,
        'entries': [
          {'studentId': 'S1', 'score': 17, 'percent': 85},
          {'studentId': 'S2', 'score': null},
        ],
      });
      await put('academic_assessment', 'A2', {
        'id': 'A2', 'maximumScore': 10,
        'entries': [
          {'studentId': 'S1', 'score': 7},
        ],
      });
      await put('teacher_lesson_attendance_register', 'R1', {
        'state': 'submitted',
        'entries': [
          {'studentId': 'S1', 'status': 'present'},
          {'studentId': 'S2', 'status': 'unmarked'},
        ],
      });
      await put('teacher_lesson_attendance_register', 'R2', {
        'state': 'submitted',
        'entries': [
          {'studentId': 'S1', 'status': 'absent'},
        ],
      });
      // Not yet submitted, so it is not evidence of anything.
      await put('teacher_lesson_attendance_register', 'R3', {
        'state': 'draft',
        'entries': [
          {'studentId': 'S2', 'status': 'absent'},
        ],
      });
    });

    test('come from real scores and submitted registers, and say so when there are none', () async {
      final students = (await repository.load()).students;
      final ada = students.singleWhere((s) => s.id == 'S1');
      final bola = students.singleWhere((s) => s.id == 'S2');

      expect(ada.average, 78); // (85 + 70) / 2
      expect(ada.averageLabel, '78%');
      expect(ada.attendance, 50);
      expect(ada.attendanceLabel, '50%');

      expect(bola.hasAverage, isFalse);
      expect(bola.averageLabel, 'No scores yet');
      expect(bola.hasAttendance, isFalse);
      expect(bola.attendanceLabel, 'Not marked yet');
    });
  });

  test('a teacher whose attendance was never taken is not shown a made-up 0%', () {
    expect(const TeacherAttendanceSummary().presentLabel, 'Not recorded');
    expect(const TeacherAttendanceSummary(hasRecord: true).presentLabel, '0%');
    expect(const TeacherAttendanceSummary(presentPercent: 96).presentLabel, '96%');
  });
}
