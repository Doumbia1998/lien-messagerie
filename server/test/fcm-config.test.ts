import { test } from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync } from 'node:crypto';
import { FcmSender, parseServiceAccount } from '../src/push.ts';

const key = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
const sa = { type: 'service_account', project_id: 'axis-free', client_email: 'x@axis-free.iam.gserviceaccount.com', private_key: key };
const json = JSON.stringify(sa, null, 2);

test('compte de service Firebase lu quelle que soit la façon dont il a été collé', () => {
  const variants = [
    json,
    Buffer.from(json).toString('base64'),
    `'${json}'`,
    JSON.stringify(json), // JSON mis entre guillemets
    json.replace(/\\n/g, '\n'), // retours à la ligne réels dans la clé
  ];
  for (const v of variants) {
    const s = new FcmSender(v, () => {});
    assert.equal(s.projectId, 'axis-free');
    assert.ok(s.sa.private_key.includes('\n-----END'), 'clé privée avec de vrais retours à la ligne');
  }
  // « \n » écrits en toutes lettres (double échappement)
  const doubled = new FcmSender(JSON.stringify({ ...sa, private_key: key.replace(/\n/g, '\\n') }), () => {});
  assert.ok(doubled.sa.private_key.includes('\n-----END'));
  assert.throws(() => parseServiceAccount('pas du tout du json'), /JSON/);
  assert.throws(() => new FcmSender('{"project_id":"x"}', () => {}), /incomplet \(il manque client_email, private_key\)/);
  // Erreur fréquente : google-services.json collé à la place du compte de service.
  assert.throws(() => new FcmSender(JSON.stringify({ project_info: { project_id: 'x' }, client: [] }), () => {}), /google-services\.json/);
});
