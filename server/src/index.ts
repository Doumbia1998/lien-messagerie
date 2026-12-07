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
let pushConfigError: string | undefined;
const fcmRaw = process.env.AXIS_FCM_SERVICE_ACCOUNT ?? process.env.FCM_SERVICE_ACCOUNT ?? process.env.GOOGLE_SERVICE_ACCOUNT;
if (fcmRaw?.trim()) {
  try {
    push = new FcmSender(fcmRaw);
    console.log(`Notifications Firebase activées (projet ${push.projectId}).`);
  } catch (e) {
    pushConfigError = `AXIS_FCM_SERVICE_ACCOUNT illisible : ${(e as Error).message}`;
    console.error(pushConfigError);
  }
} else {
  pushConfigError = 'AXIS_FCM_SERVICE_ACCOUNT absente des variables d’environnement du serveur';
  console.log('Notifications Firebase désactivées : AXIS_FCM_SERVICE_ACCOUNT n’est pas définie.');
}

const app = await buildApp({
  push,
  pushConfigError,
  memberInvitesPerDay: process.env.AXIS_MEMBER_INVITES === undefined ? 20 : Number(process.env.AXIS_MEMBER_INVITES),
  dbPath: join(dataDir, 'axis.db'),
  dataDir,
  adminToken,
  maxBlobBytes: Number(process.env.AXIS_MAX_UPLOAD_MB ?? 50) * 1024 * 1024,
  logger: true,
  logLevel: process.env.AXIS_LOG_LEVEL?.trim() || undefined,
  webDir: process.env.AXIS_WEB_DIR,
  turnSecret: process.env.AXIS_TURN_SECRET,
  turnUrls: process.env.AXIS_TURN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
  // Lives (facultatif) : serveur LiveKit installé à côté (voir docs/LIVES.md).
  livekit: process.env.AXIS_LIVEKIT_URL && process.env.AXIS_LIVEKIT_KEY && process.env.AXIS_LIVEKIT_SECRET
    ? { url: process.env.AXIS_LIVEKIT_URL.trim(), apiKey: process.env.AXIS_LIVEKIT_KEY.trim(), apiSecret: process.env.AXIS_LIVEKIT_SECRET.trim() }
    : undefined,
  vpsPlan: process.env.AXIS_VPS_PLAN,
  stunUrls: process.env.AXIS_STUN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
});

const port = Number(process.env.PORT ?? 8080);
await app.listen({ port, host: process.env.HOST ?? '0.0.0.0' });
console.log(`Axis Free : serveur prêt sur le port ${port}.`);
