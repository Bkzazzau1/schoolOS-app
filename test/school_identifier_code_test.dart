import 'package:flutter_test/flutter_test.dart';
import 'package:schoolos_app/features/administrator/domain/administrator_registration_models.dart';

void main() {
  test('a real school gets identifiers from its own name, never the demo school\'s code', () {
    expect(schoolIdentifierCode('Play Review Academy'), 'PRA');
    expect(schoolIdentifierCode('St. Mary\'s College'), 'SMSC');
    expect(schoolIdentifierCode('Greenfield'), 'GRE');
    expect(admissionPrefixFor('Play Review Academy'), 'PRA');
    expect(admissionNumberForSection('Primary', schoolName: 'Play Review Academy'), startsWith('PRA/PRI/'));
    expect(admissionNumberForSection('Secondary', schoolName: 'Play Review Academy'), isNot(contains('BGA')));
  });

  test('the standalone demo school keeps the code its sample records use', () {
    expect(admissionPrefixFor('BrightGate Academy'), 'BGA/KD');
    expect(admissionNumberForSection('Primary'), startsWith('BGA/KD/PRI/'));
  });
}
