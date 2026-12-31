import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/proprietor/data/job_assignment_repository.dart';

void main() {
  // The server's duties for SkulGen Print orders (apps/owner/jobs/constants.py, apps/printing/access.py).
  const printDuties = {
    'printing.order': 'Prepare SkulGen Print orders',
    'printing.approve': 'Approve SkulGen Print orders',
    'printing.pay': 'Pay for SkulGen Print orders',
  };

  test('the owner can give each SkulGen Print duty, and no job preset includes one', () {
    for (final e in printDuties.entries) {
      expect(assignableDuties[e.key], e.value);
      expect(explicitOnlyDuties, contains(e.key));
      for (final role in ['administrator', 'sectionHead', 'finance', 'teacher', 'custom']) {
        expect(dutiesForJobRole(role), isNot(contains(e.key)), reason: '$role ${e.key}');
      }
    }
  });

  test('preparing, approving and paying for an order are different duties', () {
    expect(printDuties.keys.toSet().length, 3);
  });
}
