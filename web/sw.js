'use strict';

// Shell + runtime cache for the static deployment. Rendered by
// tool/web/build_web.dart from web/sw.js: the placeholders below are replaced
// with the build id and the list of shell resources.
//
// This worker deliberately does not precache the voice library (18 MB). Voice
// clips enter the runtime cache on first use, so a repeat visit stays small.
const VERSION = '__SSB_BUILD_ID__';
const SHELL = __SSB_SHELL__;

const SHELL_CACHE = `ssb-shell-${VERSION}`;
const RUNTIME_CACHE = 'ssb-runtime';
const MAX_RUNTIME_ENTRIES = 700;

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(SHELL_CACHE);
    await Promise.all(SHELL.map(async (url) => {
      try {
        await cache.add(new Request(url, { cache: 'default' }));
      } catch (error) {
        console.warn('[sw] could not precache', url, error);
      }
    }));
    // First install takes over immediately; an update waits for the page's
    // "reload" prompt so the old shell is never mixed with new assets.
    if (!self.registration.active) {
      await self.skipWaiting();
    }
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(
      keys
        .filter((key) => key.startsWith('ssb-shell-') && key !== SHELL_CACHE)
        .map((key) => caches.delete(key)),
    );
    await self.clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  if (url.pathname.endsWith('/sw.js') ||
      url.pathname.endsWith('/version.json') ||
      url.pathname.endsWith('/precache_manifest.json')) {
    return;
  }

  if (request.mode === 'navigate') {
    event.respondWith(navigationResponse(request));
    return;
  }

  if (url.pathname.includes('/assets/assets/voice/')) {
    event.respondWith(cacheFirst(request, RUNTIME_CACHE, true));
    return;
  }

  if (isVolatileShell(url.pathname)) {
    event.respondWith(networkFirst(request, SHELL_CACHE));
    return;
  }

  if (isShell(url.pathname)) {
    event.respondWith(cacheFirst(request, SHELL_CACHE, false));
    return;
  }

  event.respondWith(staleWhileRevalidate(request));
});

function scopePath(pathname) {
  const scope = new URL(self.registration.scope).pathname;
  if (pathname.startsWith(scope)) {
    return pathname.slice(scope.length);
  }
  return pathname.replace(/^\/+/, '');
}

function isShell(pathname) {
  const relative = scopePath(pathname);
  return SHELL.indexOf(relative) >= 0;
}

// Stable filenames that a new deployment replaces in place. They must be
// refreshed from the network first, otherwise an old shell keeps serving the
// previous bootstrap against the new index.html.
function isVolatileShell(pathname) {
  const relative = scopePath(pathname);
  return relative === 'index.html' ||
    relative === 'flutter_bootstrap.js' ||
    relative === 'flutter.js' ||
    relative === 'manifest.json' ||
    relative === 'version.json' ||
    (relative.startsWith('main.dart.js_') && relative.endsWith('.part.js')) ||
    relative.startsWith('canvaskit/') ||
    relative.startsWith('assets/packages/flutter_soloud/web/');
}

async function networkFirst(request, cacheName) {
  const cache = await caches.open(cacheName);
  try {
    const response = await fetch(request);
    if (response && response.ok) {
      try {
        await cache.put(request, response.clone());
      } catch (error) {
        console.warn('[sw] could not cache', request.url, error);
      }
    }
    return response;
  } catch (error) {
    const cached = (await cache.match(request, { ignoreSearch: true })) ||
      (await cache.match('index.html'));
    if (cached) return cached;
    throw error;
  }
}

async function navigationResponse(request) {
  try {
    const response = await fetch(request);
    if (response && response.ok) return response;
    throw new Error(`navigation returned ${response && response.status}`);
  } catch (error) {
    const cache = await caches.open(SHELL_CACHE);
    const cached = (await cache.match('index.html')) || (await cache.match(request));
    if (cached) return cached;
    throw error;
  }
}

async function cacheFirst(request, cacheName, trim) {
  const cache = await caches.open(cacheName);
  const cached = await cache.match(request, { ignoreSearch: true });
  if (cached) {
    if (trim) {
      // Re-insert on a hit so eviction is roughly least-recently-used.
      await cache.delete(request, { ignoreSearch: true });
      await cache.put(request, cached.clone());
    }
    return cached;
  }

  const response = await fetch(request);
  if (response && response.ok) {
    try {
      await cache.put(request, response.clone());
      if (trim) await trimCache(cache, MAX_RUNTIME_ENTRIES);
    } catch (error) {
      console.warn('[sw] could not cache', request.url, error);
    }
  }
  return response;
}

async function staleWhileRevalidate(request) {
  const cache = await caches.open(RUNTIME_CACHE);
  const cached = await cache.match(request, { ignoreSearch: true });
  const network = fetch(request)
    .then(async (response) => {
      if (response && response.ok) {
        try {
          await cache.put(request, response.clone());
        } catch (error) {
          console.warn('[sw] could not cache', request.url, error);
        }
      }
      return response;
    })
    .catch((error) => {
      if (cached) return cached;
      throw error;
    });
  return cached || network;
}

async function trimCache(cache, limit) {
  const keys = await cache.keys();
  while (keys.length > limit) {
    const oldest = keys.shift();
    if (oldest) await cache.delete(oldest);
  }
}
