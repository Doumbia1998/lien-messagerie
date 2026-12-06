import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:axis/ui/app_lock_ui.dart';
import 'package:axis/services/app_lock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await AppLock.instance.disable();
    await AppLock.instance.load();
  });

  test('désactivé par défaut', () {
    expect(AppLock.instance.enabled, isFalse);
    expect(AppLock.instance.locked, isFalse);
  });

  test('code juste ou faux, puis attente après 5 erreurs', () async {
    final lock = AppLock.instance;
    await lock.setCode(LockKind.pin, '1234');
    expect(lock.enabled, isTrue);
    expect(lock.pinLength, 4);
    lock.lock();
    expect(lock.locked, isTrue);
    expect(await lock.unlockWithCode('0000'), isFalse);
    expect(lock.locked, isTrue);
    expect(await lock.unlockWithCode('1234'), isTrue);
    expect(lock.locked, isFalse);

    lock.lock();
    for (var i = 0; i < 5; i++) {
      await lock.unlockWithCode('9999');
    }
    expect(lock.waitLeft, greaterThan(Duration.zero));
    // Même le bon code est refusé pendant l'attente.
    expect(await lock.unlockWithCode('1234'), isFalse);
  });

  test('le réglage survit au redémarrage, verrouillé au démarrage, code jamais stocké en clair', () async {
    await AppLock.instance.setCode(LockKind.password, 'secret!');
    await AppLock.instance.setDelay(300);
    final stored = await const FlutterSecureStorage().readAll();
    expect(stored.values.join(), isNot(contains('secret!')));
    await AppLock.instance.load();
    expect(AppLock.instance.locked, isTrue);
    expect(AppLock.instance.kind, LockKind.password);
    expect(AppLock.instance.delaySeconds, 300);
    expect(await AppLock.instance.checkCode('secret!'), isTrue);
  });

  test('désactiver efface le code', () async {
    await AppLock.instance.setCode(LockKind.pin, '123456');
    await AppLock.instance.disable();
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    await AppLock.instance.load();
    expect(AppLock.instance.enabled, isFalse);
  });

  testWidgets('écran de verrouillage : cache l’appli et se déverrouille avec le code', (tester) async {
    await tester.runAsync(() async {
      await AppLock.instance.setCode(LockKind.pin, '2580');
      await AppLock.instance.load();
    });
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => Stack(children: [child!, const AppLockOverlay(ready: true, active: true)]),
      home: const _Home(),
    ));
    await tester.pump();
    expect(find.textContaining('est verrouillé'), findsOneWidget);
    for (final d in ['2', '5', '8']) {
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.runAsync(() async {
      await tester.tap(find.text('0'));
      await Future.delayed(const Duration(milliseconds: 500));
    });
    await tester.pump();
    expect(AppLock.instance.locked, isFalse);
    expect(find.textContaining('est verrouillé'), findsNothing);
    expect(find.text('discussions secrètes'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // arrête le minuteur de l'écran de verrouillage
  });
}

class _Home extends StatelessWidget {
  const _Home();
  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('discussions secrètes'));
}
