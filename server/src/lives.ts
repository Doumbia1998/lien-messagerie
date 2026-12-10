// Lives : une personne diffuse en direct (caméra + micro), ses contacts regardent, commentent et envoient des cœurs.
// La vidéo passe par un serveur LiveKit (open source, installé à côté d'Axis Free) : ce module ne fait que
// donner les autorisations (jetons LiveKit signés), compter les spectateurs et appliquer l'offre Live.
// Aucun enregistrement : les Lives ne sont jamais gardés sur le serveur.
//
// Offre : un Live gratuit accepte `liveFreeViewers` spectateurs (50 par défaut). Au-delà, le spectateur suivant
// ne peut pas entrer et le diffuseur est prévenu, avec la proposition de l'offre Live (2 000 FCFA par mois,
// ou un an avec remise). Le paiement suit le même parcours que le stockage (table storage_payments, produit « live »).
import type { FastifyInstance, FastifyRequest } from 'fastify';
import { createHmac, randomUUID } from 'node:crypto';
import type { Db } from './db.ts';
import { BETA_PAYMENTS_MESSAGE } from './storage.ts';

export interface LiveKitConfig { url: string; apiKey: string; apiSecret: string }

export interface LivesDeps {
  db: Db;
  livekit?: LiveKitConfig;
  isAdmin: (req: FastifyRequest) => boolean;
  fail: (status: number, message: string) => never;
  /** Événement temps réel (non réveillant) pour un utilisateur. */
  deliver: (userId: string, payload: Record<string, unknown>) => void;
  /** Personnes qui partagent au moins une discussion avec `userId`. */
  contactsOf: (userId: string) => string[];
  /** Tous les comptes du serveur (Live public). */
  allUsers?: () => string[];
  displayName: (userId: string) => string;
  /** Comptes du propriétaire : jamais limités. */
  exempt?: (userId: string) => boolean;
  alertOwners?: (payload: Record<string, unknown>) => void;
  /** Appel HTTP vers LiveKit (remplaçable dans les tests). */
  fetch?: typeof fetch;
  now?: () => number;
}

export const LIVE_DEFAULTS = { monthAmount: 2000, yearDiscount: 10, freeViewers: 50, paidViewers: 300 };

const fcfa = (n: number) => `${String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ' ')} FCFA`;

/** Prix de l'offre Live : mois, an avec remise (calcul automatique), économie réalisée. */
export function liveOfferPrices(monthAmount: number, yearDiscount: number) {
  const yearFull = monthAmount * 12;
  const yearAmount = Math.round(yearFull * (1 - yearDiscount / 100));
  return {
    monthAmount, yearDiscount, yearAmount, yearFull,
    price: `${fcfa(monthAmount)} / mois`,
    yearPrice: `${fcfa(yearAmount)} / an`,
    yearSaving: yearFull - yearAmount,
  };
}

const b64url = (b: Buffer | string) => Buffer.from(b).toString('base64url');

/** Jeton d'accès LiveKit (JWT HS256) : droits limités à une salle, valable `ttl` secondes pour se connecter. */
export function liveKitToken(cfg: LiveKitConfig, identity: string, name: string, video: Record<string, unknown>, ttl = 300, metadata?: string) {
  const nowS = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = b64url(JSON.stringify({
    iss: cfg.apiKey, sub: identity, name, nbf: nowS - 10, exp: nowS + ttl, jti: randomUUID(), video, ...(metadata ? { metadata } : {}),
  }));
  const sig = createHmac('sha256', cfg.apiSecret).update(`${header}.${payload}`).digest('base64url');
  return `${header}.${payload}.${sig}`;
}

/** Salle de classe / conférence louée (voir classrooms.ts) : qui peut entrer, combien de places, jusqu'à quand. */
export interface ClassroomLink {
  id: string;
  kind: string; // 'classe' ou 'conference'
  seats: number;
  endsAt: number; // fin de la location : la salle se ferme d'elle-même
  allowed: (uid: string) => boolean; // participant inscrit avec le code d'accès
  audience: () => string[]; // participants prévenus du début et de la fin
  seen: (uid: string) => void; // présence : le participant est dans la salle
}

interface Live {
  classroom?: ClassroomLink;
  id: string; hostId: string; title: string; startedAt: number; hostSeen: number;
  public: boolean; // Live public (offre Live) : visible par tous les utilisateurs, sinon seulement les contacts
  viewers: Map<string, number>; // spectateur → dernier signe de vie
  hearts: number; peak: number; lastFullAlert: number; refused: number;
  // Invités : spectateurs montés en direct avec le diffuseur (caméra + micro, écran partagé).
  guests: Set<string>;
  requests: Map<string, number>; // spectateur qui demande à monter → heure de la demande
  invites: Set<string>; // spectateurs invités par le diffuseur, qui n'ont pas encore répondu
  declined: Map<string, number>; // demande refusée → heure (pas de nouvelle demande pendant 1 min)
}

/** Nombre maximum d'invités en même temps que le diffuseur (écran partagé en 4 au plus). */
export const MAX_GUESTS = 3;

const VIEWER_TIMEOUT = 45_000; // un spectateur qui ne donne plus signe de vie libère sa place
const HOST_TIMEOUT = 90_000; // un diffuseur qui ne donne plus signe de vie : Live terminé
const PHONE_RE = /^\+?[0-9][0-9 ().-]{5,24}$/;
const tidy = (v: unknown, max: number) => String(v ?? '').replace(/[<>\u0000-\u001f]/g, '').replace(/\s+/g, ' ').trim().slice(0, max);

export function livesModule(deps: LivesDeps) {
  const { db, fail } = deps;
  const now = deps.now ?? Date.now;
  const lives = new Map<string, Live>();
  const q = {
    setting: db.prepare('SELECT value FROM settings WHERE key = ?'),
    putSetting: db.prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value'),
    offer: db.prepare('SELECT live_until, live_request FROM users WHERE id = ?'),
    cancelPending: db.prepare("UPDATE storage_payments SET status = 'cancelled', decided_at = ? WHERE user_id = ? AND status = 'pending' AND product = 'live'"),
  };
  const setting = (k: string) => (q.setting.get(k) as { value: string } | undefined)?.value ?? null;
  const num = (k: string, def: number, min: number, max: number) => {
    const n = Number(setting(k));
    return setting(k) !== null && Number.isFinite(n) && n >= min && n <= max ? n : def;
  };
  // Paiement de l'offre Live : case séparée dans l'Espace propriétaire, fermée par défaut.
  const paymentsOpen = () => setting('livePaymentsOpen') === '1';
  const settings = () => ({
    monthAmount: num('liveMonthAmount', LIVE_DEFAULTS.monthAmount, 1, 10_000_000),
    yearDiscount: num('liveYearDiscount', LIVE_DEFAULTS.yearDiscount, 0, 90),
    freeViewers: num('liveFreeViewers', LIVE_DEFAULTS.freeViewers, 1, 100_000),
    paidViewers: num('livePaidViewers', LIVE_DEFAULTS.paidViewers, 1, 100_000),
  });

  /** Offre Live d'un utilisateur : active jusqu'à quand, demande en cours. */
  function offerOf(uid: string) {
    const row = q.offer.get(uid) as { live_until: number | null; live_request: string | null } | undefined;
    const active = !!row?.live_until && row.live_until > now();
    let request: { at: number; id: string; period: string } | null = null;
    try { request = row?.live_request ? JSON.parse(row.live_request) : null; } catch { /* ignoré */ }
    return { active, until: active ? row!.live_until : null, expired: !!row?.live_until && !active, request };
  }

  /** Nombre maximum de spectateurs pour un Live de `uid` (null : sans limite, propriétaire). */
  function limitFor(uid: string): number | null {
    if (deps.exempt?.(uid)) return null;
    const s = settings();
    return offerOf(uid).active ? Math.max(s.paidViewers, s.freeViewers) : s.freeViewers;
  }

  const offerView = (uid: string) => {
    const s = settings();
    return {
      ...liveOfferPrices(s.monthAmount, s.yearDiscount),
      freeViewers: s.freeViewers, paidViewers: s.paidViewers,
      ...offerOf(uid), limit: limitFor(uid), canPublic: canGoPublic(uid),
      paymentsOpen: paymentsOpen(),
      payment: paymentsOpen() ? setting('storagePayment') || null : null,
      notice: paymentsOpen() ? null : 'Pas disponible pour le moment. ' + BETA_PAYMENTS_MESSAGE,
    };
  };

  // ---------- état des Lives (en mémoire : un Live n'existe que pendant la diffusion) ----------
  function sweep() {
    const t = now();
    for (const live of lives.values()) {
      for (const [v, seen] of live.viewers) if (seen < t - VIEWER_TIMEOUT) dropViewer(live, v);
      if (live.hostSeen < t - HOST_TIMEOUT) end(live, 'timeout');
      else if (live.classroom && live.classroom.endsAt < t) end(live, 'time');
    }
  }

  const liveView = (live: Live) => ({
    id: live.id, hostId: live.hostId, hostName: deps.displayName(live.hostId), title: live.title,
    startedAt: live.startedAt, viewers: live.viewers.size, hearts: live.hearts, public: live.public,
    guests: [...live.guests].map((id) => ({ id, name: deps.displayName(id) })),
    ...(live.classroom ? { classroom: { id: live.classroom.id, kind: live.classroom.kind, seats: live.classroom.seats, endsAt: live.classroom.endsAt } } : {}),
  });

  /** Événement « invités » envoyé au diffuseur, aux invités et à la personne concernée. */
  function stageEvent(live: Live, action: string, userId: string, to: string[]) {
    const payload = { kind: 'live-stage', action, liveId: live.id, userId, name: deps.displayName(userId), hostName: deps.displayName(live.hostId), guests: liveView(live).guests };
    for (const id of new Set(to)) deps.deliver(id, payload);
  }

  /** Retire un invité de l'écran : il redevient spectateur et LiveKit lui retire le droit de diffuser. */
  function dropGuest(live: Live, uid: string) {
    if (!live.guests.delete(uid)) return;
    void livekitApi('UpdateParticipant', { room: live.id, identity: uid, permission: { canSubscribe: true, canPublish: false, canPublishData: true } });
    stageEvent(live, 'removed', uid, [live.hostId, uid, ...live.guests]);
  }

  function dropViewer(live: Live, uid: string) {
    live.viewers.delete(uid);
    live.requests.delete(uid);
    live.invites.delete(uid);
    dropGuest(live, uid);
  }

  const canWatch = (uid: string, live: Live) => uid === live.hostId
    || (live.classroom ? live.classroom.allowed(uid) : live.public || deps.contactsOf(live.hostId).includes(uid));
  /** Personnes prévenues du début et de la fin du Live (hors diffuseur). */
  const audience = (live: Live) => (live.classroom ? live.classroom.audience() : live.public && deps.allUsers ? deps.allUsers() : deps.contactsOf(live.hostId))
    .filter((id) => id !== live.hostId);
  /** Places d'un Live : celles louées pour une salle de classe, sinon l'offre Live du diffuseur. */
  const limitOf = (live: Live) => (live.classroom ? live.classroom.seats : limitFor(live.hostId));
  /** Le Live public fait partie de l'offre Live (le propriétaire y a toujours droit). */
  const canGoPublic = (uid: string) => !!deps.exempt?.(uid) || offerOf(uid).active;

  async function livekitApi(method: string, body: Record<string, unknown>) {
    const cfg = deps.livekit;
    if (!cfg) return;
    const http = cfg.url.replace(/^ws/, 'http').replace(/\/+$/, '');
    const token = liveKitToken(cfg, 'axis-server', 'Axis Free', { roomCreate: true, roomAdmin: true, room: String(body.room ?? body.name ?? '') }, 60);
    try {
      await (deps.fetch ?? fetch)(`${http}/twirp/livekit.RoomService/${method}`, {
        method: 'POST', headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' }, body: JSON.stringify(body),
        signal: AbortSignal.timeout(5000),
      });
    } catch { /* LiveKit injoignable : la salle se fermera seule quand elle sera vide */ }
  }

  function end(live: Live, reason: string) {
    if (!lives.delete(live.id)) return;
    // Ferme la salle LiveKit : tous les spectateurs sont déconnectés aussitôt.
    void livekitApi('DeleteRoom', { room: live.id });
    for (const id of new Set([live.hostId, ...audience(live)])) {
      deps.deliver(id, { kind: 'live', action: 'end', liveId: live.id, userId: live.hostId, reason });
    }
  }

  const sweepTimer = setInterval(() => { try { sweep(); } catch { /* base fermée */ } }, 15_000);
  sweepTimer.unref();

  function getLive(id: string) {
    sweep();
    const live = lives.get(id);
    if (!live) fail(404, 'ce Live est terminé');
    return live!;
  }

  const requireLiveKit = () => {
    if (!deps.livekit) fail(503, 'Les Lives ne sont pas encore activés sur ce serveur (LiveKit à installer par le propriétaire).');
    return deps.livekit!;
  };

  function hostStatus(live: Live) {
    const limit = limitOf(live);
    return { ...liveView(live), limit, full: limit !== null && live.viewers.size >= limit, refused: live.refused, peak: live.peak };
  }

  /** Démarre un Live (un seul à la fois par diffuseur) et renvoie le jeton LiveKit du diffuseur. */
  function startLive(uid: string, title: string, opts: { isPublic?: boolean; classroom?: ClassroomLink; id?: string } = {}) {
    const cfg = requireLiveKit();
    sweep();
    for (const l of [...lives.values()]) if (l.hostId === uid) end(l, 'restart'); // un seul Live à la fois
    const isPublic = !opts.classroom && opts.isPublic === true;
    const live: Live = {
      id: opts.id ?? randomUUID(), hostId: uid, title, startedAt: now(), hostSeen: now(), public: isPublic, viewers: new Map(), hearts: 0, peak: 0, lastFullAlert: 0, refused: 0,
      guests: new Set(), requests: new Map(), invites: new Set(), declined: new Map(), classroom: opts.classroom,
    };
    lives.set(live.id, live);
    for (const id of audience(live)) {
      deps.deliver(id, { kind: 'live', action: 'start', liveId: live.id, userId: uid, name: deps.displayName(uid), title, public: isPublic, ...(opts.classroom ? { classroomId: opts.classroom.id } : {}) });
    }
    return {
      live: hostStatus(live), url: cfg.url,
      token: liveKitToken(cfg, uid, deps.displayName(uid), { room: live.id, roomJoin: true, canPublish: true, canSubscribe: true, canPublishData: true }, 600, JSON.stringify({ host: true })),
      offer: offerView(uid),
    };
  }

  /** Live en cours d'une salle de classe (null si le formateur n'a pas démarré). */
  const classroomLive = (classroomId: string) => { sweep(); return [...lives.values()].find((l) => l.classroom?.id === classroomId) ?? null; };
  /** Présents dans la salle en ce moment (spectateurs, invités). */
  const presentIn = (classroomId: string) => new Set(classroomLive(classroomId)?.viewers.keys() ?? []);
  /** Ferme la salle d'une location (annulée, participant retiré…). */
  const endClassroom = (classroomId: string, reason = 'ended') => { const l = classroomLive(classroomId); if (l) end(l, reason); };
  /** Retire un participant d'une salle en cours. */
  const kickFromClassroom = (classroomId: string, uid: string) => {
    const l = classroomLive(classroomId);
    if (!l || !l.viewers.has(uid)) return;
    dropViewer(l, uid);
    void livekitApi('RemoveParticipant', { room: l.id, identity: uid });
    deps.deliver(uid, { kind: 'live', action: 'end', liveId: l.id, userId: l.hostId, reason: 'removed' });
  };

  function user(api: FastifyInstance) {
    // Lives de mes contacts en cours, et mon offre Live.
    api.get('/api/lives', async (req) => {
      sweep();
      const uid = req.userId!;
      const list = [...lives.values()].filter((l) => l.hostId !== uid && canWatch(uid, l)).map(liveView);
      const mine = [...lives.values()].find((l) => l.hostId === uid);
      return { enabled: !!deps.livekit, lives: list, mine: mine ? hostStatus(mine) : null, offer: offerView(uid) };
    });

    // Démarrer un Live : jeton LiveKit avec droit de diffuser.
    api.post('/api/lives', async (req) => {
      const uid = req.userId!;
      const title = tidy((req.body as any)?.title, 80);
      const isPublic = (req.body as any)?.public === true;
      if (isPublic && !canGoPublic(uid)) {
        fail(402, 'Le Live public (visible par tous les utilisateurs d’Axis Free) fait partie de l’offre Live. Sans l’offre, ton Live est visible par tes contacts.');
      }
      return startLive(uid, title, { isPublic });
    });

    // Regarder : refusé si le Live est complet ; le diffuseur est prévenu (avec l'offre Live).
    api.post('/api/lives/:id/join', async (req) => {
      const cfg = requireLiveKit();
      const uid = req.userId!;
      const live = getLive((req.params as any).id);
      if (!canWatch(uid, live) || uid === live.hostId) fail(404, 'ce Live est terminé');
      const limit = limitOf(live);
      if (!live.viewers.has(uid) && limit !== null && live.viewers.size >= limit) {
        live.refused++;
        if (live.lastFullAlert < now() - 60_000) {
          live.lastFullAlert = now();
          deps.deliver(live.hostId, { kind: 'live-full', liveId: live.id, limit, refused: live.refused });
        }
        fail(409, `Ce Live est complet (${limit} spectateurs maximum). Réessaie un peu plus tard.`);
      }
      live.viewers.set(uid, now());
      live.classroom?.seen(uid);
      live.peak = Math.max(live.peak, live.viewers.size);
      return {
        live: liveView(live), url: cfg.url,
        token: liveKitToken(cfg, uid, deps.displayName(uid), { room: live.id, roomJoin: true, canPublish: false, canSubscribe: true, canPublishData: true }, 300),
      };
    });

    // Signe de vie (toutes les 20 s) : garde la place du spectateur, ou le Live du diffuseur.
    api.post('/api/lives/:id/ping', async (req) => {
      const uid = req.userId!;
      const live = getLive((req.params as any).id);
      if (uid !== live.hostId && !live.viewers.has(uid)) fail(410, 'ta place a été libérée : rouvre le Live');
      // Cœurs comptés seulement pour le diffuseur et les spectateurs présents (pas pour n'importe qui).
      const hearts = Number((req.body as any)?.hearts);
      if (Number.isInteger(hearts) && hearts > 0) live.hearts += Math.min(hearts, 500);
      if (uid === live.hostId) { live.hostSeen = now(); return { ...hostStatus(live), offer: offerView(uid) }; }
      live.viewers.set(uid, now());
      live.classroom?.seen(uid);
      return liveView(live);
    });

    api.post('/api/lives/:id/leave', async (req) => {
      const live = lives.get((req.params as any).id);
      if (live) dropViewer(live, req.userId!);
      return { ok: true };
    });

    // ----- invités : monter en direct avec le diffuseur (écran partagé) -----
    const stageLive = (req: FastifyRequest) => {
      const live = getLive((req.params as any).id);
      const uid = req.userId!;
      if (uid !== live.hostId && !live.viewers.has(uid)) fail(404, 'ce Live est terminé');
      return { live, uid, isHost: uid === live.hostId };
    };
    const target = (live: Live, raw: unknown) => {
      const id = String(raw ?? '');
      if (!live.viewers.has(id)) fail(404, 'cette personne ne regarde plus le Live');
      return id;
    };
    const roomFull = (live: Live) => { if (live.guests.size >= MAX_GUESTS) fail(409, `Il y a déjà ${MAX_GUESTS} invités en direct : retires-en un d’abord.`); };

    // Spectateur : demander à monter en direct. Le diffuseur est prévenu.
    api.post('/api/lives/:id/stage/request', async (req) => {
      const { live, uid, isHost } = stageLive(req);
      if (isHost) fail(400, 'tu es déjà en direct');
      if (live.guests.has(uid)) return { status: 'guest' };
      if ((live.declined.get(uid) ?? 0) > now() - 60_000) fail(429, 'Le diffuseur vient de refuser : réessaie dans une minute.');
      if (!live.requests.has(uid)) {
        live.requests.set(uid, now());
        stageEvent(live, 'request', uid, [live.hostId]);
      }
      return { status: 'requested' };
    });

    // Diffuseur : inviter un spectateur à monter en direct.
    api.post('/api/lives/:id/stage/invite', async (req) => {
      const { live, isHost } = stageLive(req);
      if (!isHost) fail(403, 'seul le diffuseur peut inviter');
      const who = target(live, (req.body as any)?.userId);
      if (live.guests.has(who)) return { status: 'guest' };
      roomFull(live);
      live.invites.add(who);
      stageEvent(live, 'invite', who, [who]);
      return { status: 'invited' };
    });

    // Diffuseur : accepter la demande d'un spectateur. Il reçoit l'événement « accepted » puis appelle /stage/join.
    api.post('/api/lives/:id/stage/accept', async (req) => {
      const { live, isHost } = stageLive(req);
      if (!isHost) fail(403, 'seul le diffuseur peut accepter');
      const who = target(live, (req.body as any)?.userId);
      if (!live.requests.has(who) && !live.guests.has(who)) fail(404, 'cette personne n’a pas demandé à monter');
      if (!live.guests.has(who)) roomFull(live);
      live.requests.delete(who);
      live.invites.add(who); // l'accord vaut invitation : c'est l'invité qui monte (/stage/join)
      stageEvent(live, 'accepted', who, [who]);
      return { status: 'accepted' };
    });

    // Refuser : le diffuseur refuse une demande (userId), ou le spectateur refuse une invitation.
    api.post('/api/lives/:id/stage/decline', async (req) => {
      const { live, uid, isHost } = stageLive(req);
      if (isHost) {
        const who = String((req.body as any)?.userId ?? '');
        if (live.requests.delete(who)) {
          live.declined.set(who, now());
          stageEvent(live, 'declined', who, [who]);
        }
        live.invites.delete(who);
      } else if (live.invites.delete(uid)) {
        stageEvent(live, 'invite-declined', uid, [live.hostId]);
      }
      return { ok: true };
    });

    // Invité (invitation reçue ou demande acceptée) : jeton LiveKit avec caméra + micro.
    api.post('/api/lives/:id/stage/join', async (req) => {
      const cfg = requireLiveKit();
      const { live, uid, isHost } = stageLive(req);
      if (isHost) fail(400, 'tu es déjà en direct');
      if (!live.guests.has(uid)) {
        if (!live.invites.has(uid)) fail(403, 'Le diffuseur ne t’a pas (ou plus) invité.');
        roomFull(live);
        live.invites.delete(uid);
        live.requests.delete(uid);
        live.guests.add(uid);
        stageEvent(live, 'joined', uid, [live.hostId, ...live.guests]);
      }
      return {
        live: liveView(live), url: cfg.url,
        token: liveKitToken(cfg, uid, deps.displayName(uid), {
          room: live.id, roomJoin: true, canPublish: true, canSubscribe: true, canPublishData: true,
          // Salle de classe : la personne qui a la parole peut aussi montrer son écran.
          canPublishSources: live.classroom ? ['camera', 'microphone', 'screen_share', 'screen_share_audio'] : ['camera', 'microphone'],
        }, 300, JSON.stringify({ guest: true })),
      };
    });

    // Quitter l'écran : l'invité lui-même, ou le diffuseur qui le retire (userId). Il redevient spectateur.
    api.post('/api/lives/:id/stage/leave', async (req) => {
      const { live, uid, isHost } = stageLive(req);
      const who = isHost ? String((req.body as any)?.userId ?? '') : uid;
      live.invites.delete(who);
      live.requests.delete(who);
      dropGuest(live, who);
      return { live: liveView(live) };
    });

    // Diffuseur : qui demande à monter, qui est invité.
    api.get('/api/lives/:id/stage', async (req) => {
      const { live, isHost } = stageLive(req);
      if (!isHost) return { guests: liveView(live).guests };
      const named = (ids: Iterable<string>) => [...ids].filter((id) => live.viewers.has(id)).map((id) => ({ id, name: deps.displayName(id) }));
      return { guests: liveView(live).guests, requests: named(live.requests.keys()), invites: named(live.invites), max: MAX_GUESTS };
    });

    api.delete('/api/lives/:id', async (req) => {
      const live = lives.get((req.params as any).id);
      if (live && live.hostId === req.userId) end(live, 'ended');
      return { ok: true, peak: live?.peak ?? 0, hearts: live?.hearts ?? 0 };
    });

    // ----- offre Live : même parcours que le stockage -----
    api.get('/api/me/live-offer', async (req) => offerView(req.userId!));

    api.post('/api/me/live-offer/request', async (req) => {
      if (!paymentsOpen()) fail(403, 'Offre Live pas disponible pour le moment. ' + BETA_PAYMENTS_MESSAGE);
      const uid = req.userId!;
      const b = (req.body ?? {}) as Record<string, unknown>;
      const u = db.prepare('SELECT username, display_name FROM users WHERE id = ?').get(uid) as { username: string; display_name: string | null };
      const payerName = tidy(b.payerName, 60) || u.display_name || u.username;
      const payerPhone = tidy(b.payerPhone, 25) || null;
      if (payerPhone && !PHONE_RE.test(payerPhone)) fail(400, 'numéro de téléphone invalide');
      const reference = tidy(b.reference, 60) || null;
      const year = b.period === 'year';
      const o = offerView(uid);
      const price = year ? `Offre Live : ${o.yearPrice} (remise ${o.yearDiscount} %)` : `Offre Live : ${o.price}`;
      const amount = year ? o.yearAmount : o.monthAmount;
      const days = year ? 365 : 30;
      const id = randomUUID();
      const at = now();
      db.exec('BEGIN');
      try {
        q.cancelPending.run(at, uid); // une seule demande d'offre Live en cours
        db.prepare(`INSERT INTO storage_payments (id, user_id, username, plan_id, gb, price, amount, payer_name, payer_phone, reference, status, requested_at, period, days, product)
          VALUES (?, ?, ?, 'live', 0, ?, ?, ?, ?, ?, 'pending', ?, ?, ?, 'live')`)
          .run(id, uid, u.username, price, amount, payerName, payerPhone, reference, at, year ? 'year' : 'month', days);
        db.prepare('UPDATE users SET live_request = ? WHERE id = ?').run(JSON.stringify({ at, id, period: year ? 'year' : 'month' }), uid);
        db.exec('COMMIT');
      } catch (e) { db.exec('ROLLBACK'); throw e; }
      deps.alertOwners?.({ kind: 'storage-request', product: 'live', id, name: payerName, phone: payerPhone, gb: 0, price, period: year ? 'year' : 'month', at });
      return offerView(uid);
    });

    api.delete('/api/me/live-offer/request', async (req) => {
      q.cancelPending.run(now(), req.userId!);
      db.prepare('UPDATE users SET live_request = NULL WHERE id = ?').run(req.userId!);
      return offerView(req.userId!);
    });
  }

  /** Paiement validé : offre Live active `days` jours (prolongée si déjà active). */
  function grant(uid: string, days: number | null) {
    const o = offerOf(uid);
    const until = days === null ? 4_102_444_800_000 /* 2100 : sans fin */ : (o.active && o.until ? o.until : now()) + Math.round(days * 86_400_000);
    db.prepare('UPDATE users SET live_until = ?, live_request = NULL WHERE id = ?').run(until, uid);
    deps.deliver(uid, { kind: 'live-offer' });
    return until;
  }

  function clearRequest(uid: string) {
    db.prepare('UPDATE users SET live_request = NULL WHERE id = ?').run(uid);
    deps.deliver(uid, { kind: 'live-offer' });
  }

  function admin(app: FastifyInstance) {
    const view = () => ({ enabled: !!deps.livekit, url: deps.livekit?.url ?? null, ...settings(), ...liveOfferPrices(settings().monthAmount, settings().yearDiscount), active: [...lives.values()].map(liveView) });
    app.get('/api/admin/lives', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      sweep();
      return view();
    });
    app.put('/api/admin/lives', async (req, reply) => {
      if (!deps.isAdmin(req)) return reply.code(403).send({ error: 'réservé au propriétaire' });
      const b = (req.body ?? {}) as Record<string, unknown>;
      const set = (key: string, field: string, min: number, max: number, label: string) => {
        if (!(field in b)) return;
        const n = Number(b[field]);
        if (!Number.isFinite(n) || n < min || n > max) fail(400, `${label} invalide (${min} à ${max})`);
        q.putSetting.run(key, String(Math.round(n)));
      };
      set('liveMonthAmount', 'monthAmount', 1, 10_000_000, 'prix par mois');
      set('liveYearDiscount', 'yearDiscount', 0, 90, 'remise pour un an');
      set('liveFreeViewers', 'freeViewers', 1, 100_000, 'nombre de spectateurs gratuits');
      set('livePaidViewers', 'paidViewers', 1, 100_000, 'nombre de spectateurs avec l’offre');
      return view();
    });
  }

  return { user, admin, grant, clearRequest, offerOf, limitFor, startLive, classroomLive, presentIn, endClassroom, kickFromClassroom, view: liveView, close: () => clearInterval(sweepTimer), lives };
}
