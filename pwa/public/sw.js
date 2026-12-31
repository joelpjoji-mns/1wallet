// 1Wallet PWA service worker.
//
// IMPORTANT: this worker caches ONLY the static app shell (the built HTML,
// JS, CSS, and icon assets served from this same origin). It must never
// intercept, cache, or otherwise touch requests for authentication or wallet
// data — those all go to different origins (Firebase Auth,
// firestore.googleapis.com, accounts.google.com, etc.), which are skipped
// below via the same-origin check before anything is cached.

const CACHE_NAME = 'onewallet-shell-v3';
const SHELL_URLS = ['/', '/index.html', '/manifest.webmanifest', '/favicon.svg'];

function isCacheableResponse(response) {
  if (!(response && response.ok && response.type === 'basic')) return false;
  const cacheControl = (response.headers.get('cache-control') || '').toLowerCase();
  if (cacheControl.includes('no-store') || cacheControl.includes('private')) {
    return false;
  }
  return true;
}

function isSensitiveConfigPath(pathname) {
  return pathname.endsWith('.env') || pathname.includes('config.env');
}

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(CACHE_NAME)
      .then((cache) => cache.addAll(SHELL_URLS))
      .catch(() => {
        // Best-effort precache; individual assets are still cached on first fetch.
      }),
  );
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== CACHE_NAME).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;

  // Never cache non-GET requests (writes must always hit the network).
  if (request.method !== 'GET') return;

  const url = new URL(request.url);

  // Never touch cross-origin requests: this is where all Firebase Auth and
  // Firestore wallet-data traffic lives. Let the browser handle them normally
  // so the service worker can never serve stale/cached auth or wallet data.
  if (url.origin !== self.location.origin) return;

  // Skip Firebase Auth's own same-origin popup/redirect handler path, API/MCP endpoints, and env files.
  if (
    url.pathname.startsWith('/__/auth') ||
    url.pathname.startsWith('/api/') ||
    url.pathname === '/mcp' ||
    url.pathname.startsWith('/mcp/') ||
    isSensitiveConfigPath(url.pathname)
  ) {
    return;
  }

  // Network-first for HTML / navigation so newly deployed app bundles are
  // always picked up immediately, falling back to cache only when offline.
  if (request.mode === 'navigate' || url.pathname === '/' || url.pathname === '/index.html') {
    event.respondWith(
      fetch(request)
        .then((response) => {
          if (isCacheableResponse(response)) {
            const copy = response.clone();
            caches
              .open(CACHE_NAME)
              .then((cache) => cache.put(request, copy))
              .catch(() => {});
          }
          return response;
        })
        .catch(() => caches.match(request).then((cached) => cached || caches.match('/index.html'))),
    );
    return;
  }

  // Stale-while-revalidate for static hashed shell assets only.
  event.respondWith(
    caches.match(request).then((cached) => {
      const network = fetch(request)
        .then((response) => {
          const contentType = (response && response.headers.get('content-type')) || '';
          const isHtmlFallback = contentType.includes('text/html');
          if (isCacheableResponse(response) && !isHtmlFallback) {
            const copy = response.clone();
            caches
              .open(CACHE_NAME)
              .then((cache) => cache.put(request, copy))
              .catch(() => {});
          }
          return response;
        })
        .catch(() => cached);
      return cached || network;
    }),
  );
});
