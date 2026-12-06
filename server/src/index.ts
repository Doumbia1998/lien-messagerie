import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { buildApp } from './app.ts';
import { FcmSender } from './push.ts';

const dataDir = process.env.AXIS_DATA_DIR ?? './data';
const adminToken = process.env.AXIS_ADMIN_TOKEN ?? '';
if (adminToken.length < 16) {
  console.error('AXIS_ADMIN_TOKEN doit contenir au moins 16 caractères (secret du propriétaire).');
  process.exit(1);
}
mkdirSync(dataDir, { recursive: true });

// Firebase (facultatif) : contenu du fichier JSON du compte de service, brut ou en base64.
let push: FcmSender | undefined;
if (process.env.AXIS_FCM_SERVICE_ACCOUNT) {
  try {
    push = new FcmSender(process.env.AXIS_FCM_SERVICE_ACCOUNT);
    console.log(`Notifications Firebase activées (projet ${push.projectId}).`);
  } catch (e) {
    console.error(`AXIS_FCM_SERVICE_ACCOUNT ignoré : ${(e as Error).message}`);
  }
}

const app = await buildApp({
  push,
  memberInvitesPerDay: process.env.AXIS_MEMBER_INVITES === undefined ? 20 : Number(process.env.AXIS_MEMBER_INVITES),
  dbPath: join(dataDir, 'axis.db'),
  dataDir,
  adminToken,
  maxBlobBytes: Number(process.env.AXIS_MAX_UPLOAD_MB ?? 50) * 1024 * 1024,
  logger: true,
  webDir: process.env.AXIS_WEB_DIR,
  turnSecret: process.env.AXIS_TURN_SECRET,
  turnUrls: process.env.AXIS_TURN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
  // Lives (facultatif) : serveur LiveKit installé à côté (voir docs/LIVES.md).
  livekit: process.env.AXIS_LIVEKIT_URL && process.env.AXIS_LIVEKIT_KEY && process.env.AXIS_LIVEKIT_SECRET
    ? { url: process.env.AXIS_LIVEKIT_URL.trim(), apiKey: process.env.AXIS_LIVEKIT_KEY.trim(), apiSecret: process.env.AXIS_LIVEKIT_SECRET.trim() }
    : undefined,
  stunUrls: process.env.AXIS_STUN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
});

const port = Number(process.env.PORT ?? 8080);
await app.listen({ port, host: process.env.HOST ?? '0.0.0.0' });
