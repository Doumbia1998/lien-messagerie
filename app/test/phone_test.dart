import 'package:axis/services/phone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('numéros : format international', () async {
    expect(normalizePhone('+223 74 74 57 58'), '+22374745758');
    expect(normalizePhone('74 74 57 58'), '+22374745758');
    expect(normalizePhone('0022374745758'), '+22374745758');
    expect(normalizePhone('22374745758'), '+22374745758');
    expect(normalizePhone('06 12 34 56 78', countryCode: '33'), '+33612345678');
    expect(normalizePhone('moussa'), isNull);
    expect(looksLikePhone('+223 74 74 57 58'), isTrue);
    expect(looksLikePhone('moussa'), isFalse);
    // Même empreinte que le serveur (test Node) : sha256("axis-phone-v1:+22374745758").
    expect(await phoneHash('+22374745758'), '93e196ec774c24ee85e623b674e4829465867e638cdcd76e4a54a1a972681de6');
  });
}
