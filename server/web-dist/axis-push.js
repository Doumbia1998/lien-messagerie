// Abonnement aux notifications de la version web (appelé depuis l'appli Flutter).
(function () {
  const isIos = /iPad|iPhone|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  const standalone = () => window.navigator.standalone === true || window.matchMedia('(display-mode: standalone)').matches;
  const supported = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window;

  function b64ToBytes(s) {
    const pad = '='.repeat((4 - (s.length % 4)) % 4);
    const raw = atob((s + pad).replace(/-/g, '+').replace(/_/g, '/'));
    return Uint8Array.from(raw, (c) => c.charCodeAt(0));
  }
  async function registration() {
    return navigator.serviceWorker.register('push-sw.js', { scope: 'push/' });
  }

  // « ios-install » : iPhone dans Safari, il faut d'abord ajouter Axis Free à l'écran d'accueil.
  window.axisPushState = function () {
    if (isIos && !standalone()) return 'ios-install';
    if (!supported()) return 'unsupported';
    return Notification.permission; // default, granted, denied
  };
  window.axisPushIsIos = function () { return isIos; };

  // À appeler depuis un geste de l'utilisateur (bouton) : demande l'autorisation puis s'abonne.
  window.axisPushSubscribe = async function (publicKey) {
    if (window.axisPushState() === 'ios-install' || !supported()) return null;
    const perm = Notification.permission === 'granted' ? 'granted' : await Notification.requestPermission();
    if (perm !== 'granted') return null;
    const reg = await registration();
    await navigator.serviceWorker.ready.catch(() => null);
    let sub = await reg.pushManager.getSubscription();
    if (!sub) sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: b64ToBytes(publicKey) });
    return JSON.stringify(sub);
  };

  // Abonnement déjà en place (sans rien demander) : renvoyé au serveur à chaque connexion.
  window.axisPushCurrent = async function (publicKey) {
    if (!supported() || Notification.permission !== 'granted' || window.axisPushState() === 'ios-install') return null;
    const reg = await registration();
    let sub = await reg.pushManager.getSubscription();
    if (!sub && publicKey) sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: b64ToBytes(publicKey) });
    return sub ? JSON.stringify(sub) : null;
  };
})();
