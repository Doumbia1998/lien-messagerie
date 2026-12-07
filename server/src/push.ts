import { createSign } from 'node:crypto';

/// Réveil des téléphones dont l'appli est fermée.
/// Le message envoyé à Google ne contient AUCUN contenu : seulement « réveille-toi » (type message ou appel).
export interface PushSender {
  send(token: string, data: Record<string, string>, opts?: { ttlSeconds?: number }): Promise<'ok' | 'invalid' | 'error'>;
  /// Dernière erreur, en clair, pour l'Espace propriétaire.
  lastError?: string | null;
}

interface ServiceAccount { project_id: string; client_email: string; private_key: string; }

/// Lit le fichier du compte de service tel qu'il a été collé dans le panneau d'hébergement :
/// JSON brut, JSON entre guillemets, JSON dont les retours à la ligne ont été remplacés, ou base64.
export function parseServiceAccount(input: string): ServiceAccount {
  let raw = input.trim();
  if ((raw.startsWith("'") && raw.endsWith("'")) || (raw.startsWith('"') && raw.endsWith('"') && !raw.startsWith('"{'))) raw = raw.slice(1, -1).trim();
  if (raw.startsWith('"{')) { try { raw = JSON.parse(raw); } catch { raw = raw.slice(1, -1); } }
  if (!raw.startsWith('{')) raw = Buffer.from(raw, 'base64').toString('utf8').trim();
  if (!raw.startsWith('{')) throw new Error('ni du JSON ni du base64 de JSON : colle tout le contenu du fichier .json');
  try {
    return JSON.parse(raw);
  } catch {
    // Vrais retours à la ligne à l'intérieur de la clé privée (copier-coller) : on les remet en \n.
    try { return JSON.parse(escapeNewlinesInStrings(raw)); } catch (e) {
      throw new Error(`JSON invalide (${(e as Error).message}) : colle le fichier en base64 pour éviter ce problème`);
    }
  }
}

/// Explique en clair quel fichier a été collé à la place du compte de service (erreur la plus fréquente).
export function describeWrongFile(j: Record<string, unknown>, missing: readonly string[]): string {
  const how = 'Console Firebase > ⚙ Paramètres du projet > Comptes de service > « Générer une nouvelle clé privée » : '
    + 'colle tout le contenu de ce fichier .json (il contient "type": "service_account", "client_email" et "private_key")';
  if (j.project_info || j.client) return `ceci est le fichier google-services.json (configuration Android), pas le compte de service. ${how}`;
  if (j.apiKey || j.authDomain || j.appId) return `ceci est la configuration web de Firebase, pas le compte de service. ${how}`;
  if (j.type && j.type !== 'service_account') return `fichier de type « ${j.type} », pas un compte de service. ${how}`;
  return `fichier de compte de service incomplet (il manque ${missing.join(', ')}) : le copier-coller a probablement été coupé. ${how}`;
}

function escapeNewlinesInStrings(json: string): string {
  let out = '', inStr = false, esc = false;
  for (const ch of json) {
    if (inStr && !esc && (ch === '\n' || ch === '\r')) { if (ch === '\n') out += '\\n'; continue; }
    out += ch;
    if (esc) esc = false;
    else if (ch === '\\') esc = inStr;
    else if (ch === '"') inStr = !inStr;
  }
  return out;
}

const b64url = (b: Buffer | string) => Buffer.from(b).toString('base64url');

/// Firebase Cloud Messaging (API HTTP v1), authentifié avec le compte de service du projet.
export class FcmSender implements PushSender {
  sa: ServiceAccount;
  token: { value: string; exp: number } | null = null;
  log: (msg: string) => void;
  lastError: string | null = null;

  constructor(serviceAccountJson: string, log: (msg: string) => void = console.error) {
    this.sa = parseServiceAccount(serviceAccountJson);
    // Clé collée avec des « \n » écrits en toutes lettres : on remet de vrais retours à la ligne.
    if (typeof this.sa.private_key === 'string' && !this.sa.private_key.includes('\n')) this.sa.private_key = this.sa.private_key.replace(/\\n/g, '\n');
    const missing = (['project_id', 'client_email', 'private_key'] as const).filter((k) => !this.sa[k]);
    if (missing.length) throw new Error(describeWrongFile(this.sa as any, missing));
    this.log = log;
  }

  get projectId() { return this.sa.project_id; }

  async accessToken(): Promise<string> {
    if (this.token && this.token.exp > Date.now() + 60_000) return this.token.value;
    const iat = Math.floor(Date.now() / 1000);
    const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
    const claims = b64url(JSON.stringify({
      iss: this.sa.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token', iat, exp: iat + 3600,
    }));
    const signature = createSign('RSA-SHA256').update(`${header}.${claims}`).sign(this.sa.private_key);
    const jwt = `${header}.${claims}.${b64url(signature)}`;
    const r = await fetch('https://oauth2.googleapis.com/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: jwt }),
    });
    const j = await r.json() as any;
    if (!r.ok) throw new Error(`jeton Google refusé : ${j.error_description ?? j.error ?? r.status}`);
    this.token = { value: j.access_token, exp: Date.now() + (j.expires_in ?? 3600) * 1000 };
    return this.token.value;
  }

  async send(token: string, data: Record<string, string>, opts: { ttlSeconds?: number } = {}) {
    try {
      const r = await fetch(`https://fcm.googleapis.com/v1/projects/${this.sa.project_id}/messages:send`, {
        method: 'POST',
        headers: { authorization: `Bearer ${await this.accessToken()}`, 'content-type': 'application/json' },
        body: JSON.stringify({
          message: {
            token, data,
            android: { priority: 'high', ttl: `${opts.ttlSeconds ?? 3600}s` },
            apns: { headers: { 'apns-priority': '10' }, payload: { aps: { 'content-available': 1 } } },
          },
        }),
      });
      if (r.ok) return 'ok';
      const j = await r.json().catch(() => ({})) as any;
      const code = j?.error?.details?.find((d: any) => d.errorCode)?.errorCode ?? j?.error?.status;
      const text = String(j?.error?.message ?? '');
      // Jeton périmé (appli désinstallée, données effacées) : on l'oublie. Une autre erreur « INVALID_ARGUMENT »
      // ne concerne pas le jeton : on le garde, sinon le téléphone ne pourrait plus jamais être réveillé.
      if (r.status === 404 || code === 'UNREGISTERED' || (code === 'INVALID_ARGUMENT' && /registration token/i.test(text))) return 'invalid';
      this.lastError = code === 'SENDER_ID_MISMATCH'
        ? `le compte de service Firebase du serveur (projet ${this.sa.project_id}) n'est pas celui de l'appli : utilise le fichier du projet de l'appli`
        : code === 'THIRD_PARTY_AUTH_ERROR' || r.status === 401 || r.status === 403
          ? `Google refuse l'accès (${code ?? r.status}) : vérifie le compte de service et que l'API Firebase Cloud Messaging est activée`
          : `envoi refusé (${r.status} ${code ?? ''} ${text})`.trim();
      this.log(`FCM : ${this.lastError}`);
      return 'error';
    } catch (e) {
      this.lastError = `Google injoignable : ${(e as Error).message}`;
      this.log(`FCM : ${this.lastError}`);
      return 'error';
    }
  }
}
