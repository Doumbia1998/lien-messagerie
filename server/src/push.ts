import { createSign } from 'node:crypto';

/// Réveil des téléphones dont l'appli est fermée.
/// Le message envoyé à Google ne contient AUCUN contenu : seulement « réveille-toi » (type message ou appel).
export interface PushSender {
  send(token: string, data: Record<string, string>, opts?: { ttlSeconds?: number }): Promise<'ok' | 'invalid' | 'error'>;
  /// Dernière erreur, en clair, pour l'Espace propriétaire.
  lastError?: string | null;
}

interface ServiceAccount { project_id: string; client_email: string; private_key: string; }

const b64url = (b: Buffer | string) => Buffer.from(b).toString('base64url');

/// Firebase Cloud Messaging (API HTTP v1), authentifié avec le compte de service du projet.
export class FcmSender implements PushSender {
  sa: ServiceAccount;
  token: { value: string; exp: number } | null = null;
  log: (msg: string) => void;
  lastError: string | null = null;

  constructor(serviceAccountJson: string, log: (msg: string) => void = console.error) {
    const raw = serviceAccountJson.trim().startsWith('{') ? serviceAccountJson : Buffer.from(serviceAccountJson, 'base64').toString('utf8');
    this.sa = JSON.parse(raw);
    if (!this.sa.project_id || !this.sa.client_email || !this.sa.private_key) throw new Error('AXIS_FCM_SERVICE_ACCOUNT : fichier de compte de service incomplet');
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
