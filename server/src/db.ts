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
  // Empreinte SHA-256 du numéro de téléphone (le numéro lui-même n'est pas stocké).
  if (!cols.includes('phone_hash')) db.exec('ALTER TABLE users ADD COLUMN phone_hash TEXT');
  db.exec('CREATE UNIQUE INDEX IF NOT EXISTS users_phone ON users(phone_hash) WHERE phone_hash IS NOT NULL');
  // Sauvegarde des clés chiffrée par mot de passe sur l'appareil (le serveur ne peut pas la lire).
  if (!cols.includes('backup')) db.exec('ALTER TABLE users ADD COLUMN backup TEXT');
  // Nom affiché (modifiable) ; le nom d'utilisateur reste l'identifiant de connexion.
  if (!cols.includes('display_name')) db.exec('ALTER TABLE users ADD COLUMN display_name TEXT');
  // Espace de stockage : offre payante (taille en octets, fin) et demande en attente de paiement.
  if (!cols.includes('quota_bytes')) db.exec('ALTER TABLE users ADD COLUMN quota_bytes INTEGER');
  if (!cols.includes('quota_until')) db.exec('ALTER TABLE users ADD COLUMN quota_until INTEGER');
  if (!cols.includes('storage_request')) db.exec('ALTER TABLE users ADD COLUMN storage_request TEXT');
  // Taille des messages texte envoyés (chiffrés), comptée dans l'espace de stockage.
  if (!cols.includes('msg_bytes')) db.exec('ALTER TABLE users ADD COLUMN msg_bytes INTEGER NOT NULL DEFAULT 0');
  // Pièces jointes : « import » (médias importés de WhatsApp, comptés dans l'espace) ou « msg ».
  const bcols = (db.prepare('PRAGMA table_info(blobs)').all() as { name: string }[]).map((c) => c.name);
  if (!bcols.includes('kind')) db.exec("ALTER TABLE blobs ADD COLUMN kind TEXT NOT NULL DEFAULT 'msg'");
  db.exec('CREATE INDEX IF NOT EXISTS blobs_owner ON blobs(owner_id, kind)');
  db.exec(`CREATE TABLE IF NOT EXISTS push_tokens (
    token        TEXT PRIMARY KEY,
    user_id      TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    session_hash TEXT,
    platform     TEXT,
    updated_at   INTEGER NOT NULL
  )`);
  const icols = (db.prepare('PRAGMA table_info(invites)').all() as { name: string }[]).map((c) => c.name);
  if (!icols.includes('username')) db.exec('ALTER TABLE invites ADD COLUMN username TEXT');
  if (!icols.includes('note')) db.exec('ALTER TABLE invites ADD COLUMN note TEXT');
  if (!icols.includes('created_by')) db.exec('ALTER TABLE invites ADD COLUMN created_by TEXT');
  // Comptes Business : profil public, catalogue, activation manuelle par le propriétaire.
  db.exec(`CREATE TABLE IF NOT EXISTS businesses (
    user_id      TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    name         TEXT NOT NULL,
    category     TEXT,
    description  TEXT,
    address      TEXT,
    hours        TEXT,
    phone        TEXT,
    website      TEXT,
    status       TEXT NOT NULL DEFAULT 'pending',
    created_at   INTEGER NOT NULL,
    updated_at   INTEGER NOT NULL,
    activated_at INTEGER
  )`);
  db.exec(`CREATE TABLE IF NOT EXISTS catalog_items (
    id          TEXT PRIMARY KEY,
    user_id     TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name        TEXT NOT NULL,
    description TEXT,
    price       TEXT,
    image_ver   INTEGER,
    position    INTEGER NOT NULL DEFAULT 0,
    created_at  INTEGER NOT NULL
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS catalog_user ON catalog_items(user_id, position)');
  db.exec('CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT)');
  // Demandes d'achat de stockage et leur suivi (rapport des paiements de l'Espace propriétaire).
  db.exec(`CREATE TABLE IF NOT EXISTS storage_payments (
    id           TEXT PRIMARY KEY,
    user_id      TEXT NOT NULL, -- gardé même si le compte est supprimé (historique des paiements)
    username     TEXT,
    plan_id      TEXT NOT NULL,
    gb           REAL NOT NULL,
    price        TEXT NOT NULL,
    amount       INTEGER,
    payer_name   TEXT,
    payer_phone  TEXT,
    reference    TEXT,
    status       TEXT NOT NULL DEFAULT 'pending',
    requested_at INTEGER NOT NULL,
    decided_at   INTEGER,
    expires_at   INTEGER
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS storage_payments_user ON storage_payments(user_id, status)');
  const pcols = (db.prepare('PRAGMA table_info(storage_payments)').all() as { name: string }[]).map((c) => c.name);
  if (!pcols.includes('period')) db.exec("ALTER TABLE storage_payments ADD COLUMN period TEXT NOT NULL DEFAULT 'month'");
  if (!pcols.includes('days')) db.exec('ALTER TABLE storage_payments ADD COLUMN days INTEGER');
  // Produit acheté : « storage » (espace de stockage) ou « live » (offre Live, plus de spectateurs).
  if (!pcols.includes('product')) db.exec("ALTER TABLE storage_payments ADD COLUMN product TEXT NOT NULL DEFAULT 'storage'");
  // Offre Live : fin de l'offre payée et demande en attente de paiement.
  if (!cols.includes('live_until')) db.exec('ALTER TABLE users ADD COLUMN live_until INTEGER');
  if (!cols.includes('live_request')) db.exec('ALTER TABLE users ADD COLUMN live_request TEXT');
  return db;
}
