import 'package:axis/crypto/e2ee.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('sauvegarde des clés : bon mot de passe seulement', () async {
    final id = await Identity.generate();
    final sw = Stopwatch()..start();
    final b = await createKeyBackup(id, 'user-123', 'awa', 'mot de passe solide');
    // ignore: avoid_print
    print('PBKDF2 : ${sw.elapsedMilliseconds} ms');
    final (key, auth) = await backupKeysFor('mot de passe solide', b);
    expect(auth, b['auth']);
    final restored = await openKeyBackup(key, {...b, 'userId': 'user-123'});
    expect(await restored.publicBundle().then((x) => x['identityKey']), (await id.publicBundle())['identityKey']);
    final (badKey, badAuth) = await backupKeysFor('mauvais', b);
    expect(badAuth == b['auth'], isFalse);
    expect(() => openKeyBackup(badKey, {...b, 'userId': 'user-123'}), throwsA(anything));
  });
}
