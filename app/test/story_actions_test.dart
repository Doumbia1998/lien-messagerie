import 'package:axis/ui/story_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nombres courts sous les boutons de la Story', () {
    expect(compactCount(0), '0');
    expect(compactCount(999), '999');
    expect(compactCount(1000), '1 k');
    expect(compactCount(1240), '1,2 k');
    expect(compactCount(15300), '15 k');
    expect(compactCount(2500000), '2,5 M');
  });
}
