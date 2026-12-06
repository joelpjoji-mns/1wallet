// Self-cleaning service worker that removes legacy PWA/Flutter shell caches
// so browsers always load live hosting assets and HTTP response headers.
self.addEventListener('install', () => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.map((key) => caches.delete(key))))
      .then(() => self.registration.unregister())
      .catch(() => {}),
  );
});
