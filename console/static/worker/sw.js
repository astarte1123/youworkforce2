// Service worker dell'app del lavoratore — strategia NETWORK-FIRST (audit 30/11/2026, SL-05).
// Prima era cache-first con una versione fissa: le correzioni salva-vita (es. SOS con accesso
// scaduto, 29/11) non arrivavano ai telefoni già installati finché questo file non cambiava.
// Ora con la rete si serve SEMPRE la versione nuova; la copia salvata serve solo senza rete, così
// l'app (e il pulsante SOS con la sua coda) si apre anche offline. /api/* mai in cache: SOS e
// allarmi sono sempre live.
const RT = 'yw-worker-rt-v1';
const SHELL = ['/worker/', '/worker/index.html', '/app.css', '/app.js', '/i18n.js', '/i18n-en.js', '/worker/manifest.webmanifest'];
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
