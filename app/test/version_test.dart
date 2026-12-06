import 'dart:io';

import 'package:axis/config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('appVersion correspond à pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':')[1].trim().split('+').first, appVersion);
  });
}
