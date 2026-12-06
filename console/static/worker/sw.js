// Service worker dell'app del lavoratore — strategia NETWORK-FIRST (audit 30/11/2026, SL-05).
// Prima era cache-first con una versione fissa: le correzioni salva-vita (es. SOS con accesso
// scaduto, 29/11) non arrivavano ai telefoni già installati finché questo file non cambiava.
// Ora con la rete si serve SEMPRE la versione nuova; la copia salvata serve solo senza rete, così
// l'app (e il pulsante SOS con la sua coda) si apre anche offline. /api/* mai in cache: SOS e
// allarmi sono sempre live.
const RT = 'yw-worker-rt-v7'; // v2: notifiche push (SL-13); v3: Leaflet servito dal server (UI-06); v4: «programma cambiato» (M3); v5: caposquadra e presenze (M4); v6: azioni in coda senza rete (M4); v7: note e bozze della segnalazione per persona
const SHELL = ['/worker/', '/worker/index.html', '/app.css', '/app.js', '/i18n.js', '/i18n-en.js', '/worker/manifest.webmanifest',
  '/vendor/leaflet/1.9.4/leaflet.min.js', '/vendor/leaflet/1.9.4/leaflet.min.css'];
self.addEventListener('install', e => { self.skipWaiting(); e.waitUntil(caches.open(RT).then(c => c.addAll(SHELL)).catch(() => {})); });
self.addEventListener('activate', e => e.waitUntil((async () => {
  const ks = await caches.keys(); await Promise.all(ks.filter(k => k !== RT).map(k => caches.delete(k)));
  await self.clients.claim();
})()));
self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const u = new URL(req.url);
  if (u.pathname.startsWith('/api/')) return;              // live only
  if (u.origin !== location.origin) return;                // UI-06: altri server (sfondo mappe) diretti dal browser
  e.respondWith((async () => {
    try {
      const net = await fetch(req);
      if (net && net.ok && u.origin === location.origin) { const c = await caches.open(RT); c.put(req, net.clone()); }
      return net;
    } catch (err) {
      const c = await caches.open(RT);
      const hit = await c.match(req, { ignoreSearch: true });
      if (hit) return hit;
      if (req.mode === 'navigate') { const app = await c.match('/worker/index.html'); if (app) return app; }
      throw err;
    }
  })());
});

// SL-13 (decisione PO 30/11/2026): notifica push del preavviso di immobilità «Stai bene?».
// M3 (decisione PO 05/12/2026): anche «Il tuo programma è cambiato» (codice `programma`, nessun dettaglio:
// cosa è cambiato si legge nell'app). Toccandola si apre «Oggi».
// Il messaggio (cifrato per questo telefono) porta solo un codice e i secondi mancanti all'allarme:
// il testo è scelto qui, nella lingua del telefono. Toccandola si apre l'app sul «Stai bene?».
const PUSH_TXT = {
  it: { stai_bene: ['Stai bene?', s => `Sei fermo da tempo. Tocca per rispondere «Sto bene»: ${s ? 'tra circa ' + s + ' secondi' : 'a breve'} la centrale riceve un allarme.`],
        prova: ['Notifiche attive', () => 'Gli avvisi arriveranno anche a schermo bloccato.'],
        programma: ['Il tuo programma è cambiato', () => "Apri l'app per vedere cosa."] },
  en: { stai_bene: ['Are you OK?', s => `You have not moved for a while. Tap to answer "I'm OK": ${s ? 'in about ' + s + ' seconds' : 'shortly'} the control room receives an alarm.`],
        prova: ['Notifications on', () => 'Alerts will also reach you with the screen locked.'],
        programma: ['Your schedule has changed', () => 'Open the app to see what.'] },
};
self.addEventListener('push', e => {
  let d = {}; try { d = e.data ? e.data.json() : {}; } catch (x) {}
  const lang = (self.navigator.language || 'it').toLowerCase().startsWith('it') ? 'it' : 'en';
  const t = (PUSH_TXT[lang][d.k] || PUSH_TXT[lang].stai_bene);
  // app aperta: si aggiorna subito il riquadro dei cambi
  if (d.k === 'programma') self.clients.matchAll({ type: 'window' }).then(cs => cs.forEach(c => c.postMessage({ k: 'programma' })));
  e.waitUntil(self.registration.showNotification(t[0], {
    body: t[1](d.s), tag: 'yw-' + (d.k || 'stai_bene'), renotify: true, requireInteraction: d.k === 'stai_bene',
    vibrate: d.k === 'programma' ? [200] : [400, 200, 400, 200, 400], icon: '/worker/icon.svg', badge: '/worker/icon.svg',
    data: { url: d.k === 'programma' ? '/worker/' : '/worker/?stai_bene=1', k: d.k || 'stai_bene' },
  }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || '/worker/';
  const k = (e.notification.data && e.notification.data.k) || 'stai_bene';
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
    for (const c of all) { if (new URL(c.url).pathname.startsWith('/worker')) { c.postMessage({ k }); return c.focus(); } }
    return self.clients.openWindow(url);
  })());
});
