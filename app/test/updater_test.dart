import 'package:axis/services/updater.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const universal = (url: 'https://x/AxisFree-android.apk', sha: 'aaa');
  const arm64 = (url: 'https://x/AxisFree-android-arm64.apk', sha: 'bbb');

  test('téléphone 64 bits : APK légère, APK complète en secours', () {
    final p = pickApk({apkUniversal: universal, apkArm64: arm64}, ['arm64-v8a', 'armeabi-v7a']);
    expect(p.url, arm64.url);
    expect(p.sha, 'bbb');
    expect(p.fallback, universal.url);
  });

  test('téléphone 32 bits ou APK légère absente : APK complète', () {
    expect(pickApk({apkUniversal: universal, apkArm64: arm64}, ['armeabi-v7a']).url, universal.url);
    final p = pickApk({apkUniversal: universal}, ['arm64-v8a']);
    expect(p.url, universal.url);
    expect(p.fallback, isNull);
  });

  test('progression', () {
    expect(const UpdateProgress('downloading', bytes: 50, total: 200).fraction, 0.25);
    expect(const UpdateProgress('downloading').fraction, isNull);
  });
}
