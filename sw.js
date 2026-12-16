// Keeps the game launcher opening when you're offline.
// Upload this file next to index.html. Nothing else to set up.
const CACHE = 'game-launcher-v1';

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then(c => Promise.all(['./', './index.html'].map(u => c.add(u).catch(() => {})))));
});

self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));

// Network first, so updates show up right away; the saved copy is used when offline
// or when the network takes longer than 2.5 seconds.
self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== location.origin) return;
  const fresh = fetch(req).then(res => {
    if (res.ok) { const copy = res.clone(); caches.open(CACHE).then(c => c.put(req, copy)); }
    return res;
  });
  fresh.catch(() => {});
  const cached = () => caches.match(req, {ignoreSearch: true}).then(hit => hit || (req.mode === 'navigate' ? caches.match('./index.html') : undefined));
  const slow = new Promise(r => setTimeout(r, 2500)).then(cached);
  e.respondWith(
    Promise.race([fresh, slow])
      .then(res => res || fresh)
      .catch(() => cached().then(hit => hit || Response.error()))
  );
});
