/* Tinydroid-Proxmox Service Worker – nur App-Shell + klare Offline-Seite.
 * Die Tinydroid-UI ist ein Live-Stream vom Server (WebSocket): online-only.
 * Deshalb wird NIE eine API-/Auth-Antwort gecacht; offline gibt es eine
 * ehrliche Fehlerseite statt einer weißen Seite oder Fake-Daten. */
const CACHE = 'tinydroid-shell-v1';
const SHELL = [
  '/offline.html',
  '/manifest.webmanifest',
  '/icons/icon-192.png',
  '/icons/icon-512.png',
  '/icons/icon-maskable-512.png',
  '/icons/apple-touch-icon-180.png',
  '/icons/favicon-32.png',
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(SHELL)).then(() => self.skipWaiting())
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  // Navigationen (die Tinydroid-Seite): immer zuerst ans Netz; offline → Fehlerseite.
  if (req.mode === 'navigate') {
    event.respondWith(
      fetch(req).catch(() => caches.match('/offline.html'))
    );
    return;
  }

  // Nur die statischen PWA-Dateien kommen aus dem Cache; /ws & alles andere nie.
  if (SHELL.includes(url.pathname)) {
    event.respondWith(caches.match(req).then((hit) => hit || fetch(req)));
  }
});
