// Axis Free : notifications de la version web (iPhone avec Axis Free sur l'écran d'accueil, navigateurs).
// Le serveur n'envoie que le type de réveil (appel, message…), chiffré : jamais le contenu ni le nom.
// Ce service worker a sa propre portée (« push/ ») : il ne touche pas au cache de l'appli.

const TEXTS = {
  call: { title: 'Appel entrant', body: 'Touche pour ouvrir Axis Free et répondre', tag: 'axis-call', requireInteraction: true },
  missed: { title: 'Appel manqué', body: 'Quelqu’un t’a appelé sur Axis Free : touche pour voir qui', tag: 'axis-call' },
  owner: { title: 'Axis Free', body: 'Nouvelle demande d’achat de stockage : touche pour valider', tag: 'axis-owner' },
  message: { title: 'Axis Free', body: 'Nouveau message', tag: 'axis-message' },
  cotisation: { title: 'Cotisation du grin', body: 'Baptême, mariage… : touche pour voir le rappel', tag: 'axis-cotisation' },
};

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

self.addEventListener('push', (event) => {
  let type = 'message';
  try { type = (event.data && event.data.json().type) || 'message'; } catch (_) {}
  const t = TEXTS[type] || TEXTS.message;
  event.waitUntil(self.registration.showNotification(t.title, {
    body: t.body,
    tag: t.tag,
    renotify: true,
    requireInteraction: !!t.requireInteraction,
    icon: new URL('../icons/Icon-192.png', self.registration.scope).href,
    badge: new URL('../icons/Icon-192.png', self.registration.scope).href,
    vibrate: type === 'call' ? [400, 200, 400, 200, 400] : [200],
    data: { type },
  }));
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const app = new URL('../', self.registration.scope).href;
  event.waitUntil((async () => {
    const wins = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const w of wins) {
      if (w.url.startsWith(app) && 'focus' in w) return w.focus();
    }
    return self.clients.openWindow(app);
  })());
});
