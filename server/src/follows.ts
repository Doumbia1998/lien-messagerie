// Abonnements entre profils : suivre quelqu'un, voir ses abonnés et ses abonnements,
// et le nombre de « J'aime » reçus sur ses stories (cumulé, gardé après l'expiration des stories).
// Rien de chiffré ici : ce sont des informations de profil, visibles par les membres connectés du serveur.
import type { FastifyInstance } from 'fastify';
import type { Db } from './db.ts';

export interface FollowsDeps {
  db: Db;
  fail: (status: number, message: string) => never;
  /** Prévient quelqu'un (sans réveiller son téléphone). */
  deliver: (userId: string, payload: object) => void;
  now?: () => number;
}

const MAX_FOLLOWING = 5000; // abonnements par personne
const PAGE = 200; // personnes renvoyées par liste

interface UserRow { id: string; username: string; display_name: string | null; avatar_ver: number | null; likes_received: number | null }

export function followsModule(deps: FollowsDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  db.exec(`CREATE TABLE IF NOT EXISTS follows (
    follower_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    followee_id  TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at           INTEGER NOT NULL,
    PRIMARY KEY (follower_id, followee_id)
  )`);
  db.exec('CREATE INDEX IF NOT EXISTS follows_followee ON follows(followee_id, at)');
  const cols = (db.prepare('PRAGMA table_info(users)').all() as { name: string }[]).map((c) => c.name);
  if (!cols.includes('likes_received')) db.exec('ALTER TABLE users ADD COLUMN likes_received INTEGER NOT NULL DEFAULT 0');

  const q = {
    user: db.prepare('SELECT id, username, display_name, avatar_ver, likes_received FROM users WHERE id = ?'),
    biz: db.prepare("SELECT name FROM businesses WHERE user_id = ? AND status = 'active'"),
    following: db.prepare('SELECT COUNT(*) AS n FROM follows WHERE follower_id = ?'),
    followers: db.prepare('SELECT COUNT(*) AS n FROM follows WHERE followee_id = ?'),
    is: db.prepare('SELECT 1 FROM follows WHERE follower_id = ? AND followee_id = ?'),
    add: db.prepare('INSERT OR IGNORE INTO follows (follower_id, followee_id, at) VALUES (?, ?, ?)'),
    remove: db.prepare('DELETE FROM follows WHERE follower_id = ? AND followee_id = ?'),
    like: db.prepare('UPDATE users SET likes_received = MAX(0, likes_received + ?) WHERE id = ?'),
  };

  const count = (stmt: typeof q.following, id: string) => (stmt.get(id) as { n: number }).n;
  const getUser = (id: string) => {
    const u = q.user.get(id) as UserRow | undefined;
    if (!u) fail(404, 'utilisateur inconnu');
    return u!;
  };

  /** Profil public avec ses compteurs, vu par « viewer ». */
  function profile(id: string, viewer: string) {
    const u = getUser(id);
    return {
      id: u.id, username: u.username, displayName: u.display_name ?? null, avatarVer: u.avatar_ver ?? null,
      business: (q.biz.get(u.id) as { name: string } | undefined)?.name ?? null,
      following: count(q.following, u.id),
      followers: count(q.followers, u.id),
      likes: u.likes_received ?? 0,
      isFollowing: id !== viewer && !!q.is.get(viewer, id),
      followsMe: id !== viewer && !!q.is.get(id, viewer),
    };
  }

  /** Une story a reçu (+1) ou perdu (-1) un « J'aime » : compteur cumulé de son auteur. */
  function addLike(ownerId: string, delta: 1 | -1) {
    q.like.run(delta, ownerId);
  }

  function list(id: string, viewer: string, kind: 'followers' | 'following') {
    getUser(id);
    const sql = kind === 'followers'
      ? 'SELECT u.id, u.username, u.display_name, u.avatar_ver, f.at FROM follows f JOIN users u ON u.id = f.follower_id WHERE f.followee_id = ? ORDER BY f.at DESC LIMIT ?'
      : 'SELECT u.id, u.username, u.display_name, u.avatar_ver, f.at FROM follows f JOIN users u ON u.id = f.followee_id WHERE f.follower_id = ? ORDER BY f.at DESC LIMIT ?';
    const rows = db.prepare(sql).all(id, PAGE) as unknown as (UserRow & { at: number })[];
    return rows.map((r) => ({
      id: r.id, username: r.username, displayName: r.display_name ?? null, avatarVer: r.avatar_ver ?? null, at: r.at,
      business: (q.biz.get(r.id) as { name: string } | undefined)?.name ?? null,
      isFollowing: r.id !== viewer && !!q.is.get(viewer, r.id),
      isMe: r.id === viewer,
    }));
  }

  function routes(api: FastifyInstance) {
    api.get('/api/profiles/:id', async (req) => profile((req.params as any).id, req.userId!));

    api.get('/api/profiles/:id/followers', async (req) => list((req.params as any).id, req.userId!, 'followers'));
    api.get('/api/profiles/:id/following', async (req) => list((req.params as any).id, req.userId!, 'following'));

    // Suivre : la personne suivie est prévenue (son compteur d'abonnés se met à jour).
    api.put('/api/follows/:id', async (req) => {
      const me = req.userId!;
      const id = (req.params as any).id as string;
      if (id === me) fail(400, 'impossible de s’abonner à soi-même');
      getUser(id);
      if (!q.is.get(me, id)) {
        if (count(q.following, me) >= MAX_FOLLOWING) fail(429, `${MAX_FOLLOWING} abonnements au maximum`);
        q.add.run(me, id, now());
        deps.deliver(id, { kind: 'follow', action: 'follow', from: me });
      }
      return profile(id, me);
    });

    api.delete('/api/follows/:id', async (req) => {
      const me = req.userId!;
      const id = (req.params as any).id as string;
      getUser(id);
      if (q.remove.run(me, id).changes) deps.deliver(id, { kind: 'follow', action: 'unfollow', from: me });
      return profile(id, me);
    });

    // Retirer un abonné de sa liste.
    api.delete('/api/followers/:id', async (req) => {
      const me = req.userId!;
      const id = (req.params as any).id as string;
      if (q.remove.run(id, me).changes) deps.deliver(id, { kind: 'follow', action: 'removed', from: me });
      return profile(me, me);
    });
  }

  return { routes, profile, addLike };
}
