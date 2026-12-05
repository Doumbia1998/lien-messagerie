import { DatabaseSync } from 'node:sqlite';

// Le serveur ne stocke que :
//  - des clés PUBLIQUES (jamais de clé privée),
//  - des métadonnées nécessaires au routage (qui est membre de quel groupe),
//  - des enveloppes chiffrées en attente de livraison (supprimées après accusé de réception).
const SCHEMA = `
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS users (
  id            TEXT PRIMARY KEY,
  username      TEXT NOT NULL UNIQUE COLLATE NOCASE,
  identity_key  TEXT NOT NULL,   -- Ed25519, base64
  enc_key       TEXT NOT NULL,   -- X25519, base64
  enc_sig       TEXT NOT NULL,   -- signature Ed25519 de enc_key
  created_at    INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS invites (
  code        TEXT PRIMARY KEY,
  created_at  INTEGER NOT NULL,
  used_by     TEXT REFERENCES users(id),
  used_at     INTEGER
);

CREATE TABLE IF NOT EXISTS challenges (
  nonce       TEXT PRIMARY KEY,
  username    TEXT NOT NULL,
  expires_at  INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash  TEXT PRIMARY KEY,
  user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at  INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS conversations (
  id           TEXT PRIMARY KEY,
  type         TEXT NOT NULL CHECK (type IN ('direct','group')),
  name         TEXT,
  direct_key   TEXT UNIQUE,      -- "idA:idB" trié, pour ne créer qu'une discussion 1:1 par paire
  invite_code  TEXT UNIQUE,
  created_by   TEXT NOT NULL REFERENCES users(id),
  created_at   INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS members (
  conv_id    TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  user_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role       TEXT NOT NULL CHECK (role IN ('admin','member')),
  joined_at  INTEGER NOT NULL,
  PRIMARY KEY (conv_id, user_id)
);

CREATE TABLE IF NOT EXISTS queue (
  id            INTEGER PRIMARY KEY AUTOINCREMENT,
  recipient_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  payload       TEXT NOT NULL,   -- JSON : enveloppe chiffrée ou événement système
  created_at    INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS queue_recipient ON queue(recipient_id, id);

CREATE TABLE IF NOT EXISTS blobs (
  id          TEXT PRIMARY KEY,
  owner_id    TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  size        INTEGER NOT NULL,
  created_at  INTEGER NOT NULL
);
`;

export type Db = DatabaseSync;

export function openDb(path: string): Db {
  const db = new DatabaseSync(path);
  db.exec(SCHEMA);
  // Migrations douces des bases existantes.
  const cols = (db.prepare('PRAGMA table_info(users)').all() as { name: string }[]).map((c) => c.name);
  if (!cols.includes('avatar_ver')) db.exec('ALTER TABLE users ADD COLUMN avatar_ver INTEGER');
  return db;
}
