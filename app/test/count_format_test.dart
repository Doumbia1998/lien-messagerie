import 'package:flutter_test/flutter_test.dart';
import 'package:axis/services/count_format.dart';

void main() {
  test('compteurs de profil courts, à la française', () {
    expect(compactCount(0), '0');
    expect(compactCount(999), '999');
    expect(compactCount(1000), '1 k');
    expect(compactCount(1250), '1,2 k');
    expect(compactCount(12800), '12 k');
    expect(compactCount(474300), '474 k');
    expect(compactCount(4600000), '4,6 M');
    expect(compactCount(2000000000), '2 Md');
    expect(compactCount(-3), '0');
  });
}
