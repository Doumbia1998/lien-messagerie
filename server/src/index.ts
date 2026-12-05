import { mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { buildApp } from './app.ts';

const dataDir = process.env.AXIS_DATA_DIR ?? './data';
const adminToken = process.env.AXIS_ADMIN_TOKEN ?? '';
if (adminToken.length < 16) {
  console.error('AXIS_ADMIN_TOKEN doit contenir au moins 16 caractères (secret du propriétaire).');
  process.exit(1);
}
mkdirSync(dataDir, { recursive: true });

const app = await buildApp({
  dbPath: join(dataDir, 'axis.db'),
  dataDir,
  adminToken,
  maxBlobBytes: Number(process.env.AXIS_MAX_UPLOAD_MB ?? 50) * 1024 * 1024,
  logger: true,
  webDir: process.env.AXIS_WEB_DIR,
  turnSecret: process.env.AXIS_TURN_SECRET,
  turnUrls: process.env.AXIS_TURN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
  stunUrls: process.env.AXIS_STUN_URLS?.split(',').map((u) => u.trim()).filter(Boolean),
});

const port = Number(process.env.PORT ?? 8080);
await app.listen({ port, host: process.env.HOST ?? '0.0.0.0' });
