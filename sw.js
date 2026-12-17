// Keeps the game launcher opening when you're offline, fonts included.
// Upload this file next to index.html. Nothing else to set up.
const CACHE = 'game-launcher-v2';
const FONT_HOSTS = ['fonts.googleapis.com', 'fonts.gstatic.com'];

self.addEventListener('install', e => {
  self.skipWaiting();
  e.waitUntil(caches.open(CACHE).then(c => Promise.all(['./', './index.html'].map(u => c.add(u).catch(() => {})))));
});

self.addEventListener('activate', e => e.waitUntil(
  caches.keys()
    .then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k))))
    .then(() => self.clients.claim())
));

self.addEventListener('fetch', e => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);

  // Theme fonts: keep a copy the first time they load, so they also work offline
  if (FONT_HOSTS.includes(url.hostname)) {
    e.respondWith(caches.open(CACHE).then(c => c.match(req).then(hit => hit || fetch(req).then(res => {
      if (res.ok || res.type === 'opaque') c.put(req, res.clone());
      return res;
    }))));
    return;
  }
  if (url.origin !== location.origin) return;

  // The launcher itself: network first, so updates show up right away; the saved copy
  // is used when offline or when the network takes longer than 2.5 seconds.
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
