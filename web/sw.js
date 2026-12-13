'use strict';

// Shell + runtime cache for the static deployment. Rendered by
// tool/web/builder/bin/build_web.dart from web/sw.js: the placeholders below
// are replaced with the build id and the list of shell resources.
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
    // Hashed Voice Packs are immutable, but an old deployment's packs must not
    // accumulate forever in the stable runtime cache. Earlier workers also
    // cached the entrypoint there; those entries are dead weight now.
    await pruneVoicePacks();
    await pruneRuntimeEntrypoints();
    await self.clients.claim();
  })());
});

async function pruneRuntimeEntrypoints() {
  try {
    const cache = await caches.open(RUNTIME_CACHE);
    for (const request of await cache.keys()) {
      if (isHashedRootAsset(new URL(request.url).pathname)) {
        await cache.delete(request);
      }
    }
  } catch (error) {
    console.warn('[sw] runtime entrypoint prune failed', error);
  }
}

async function pruneVoicePacks() {
  try {
    const cache = await caches.open(RUNTIME_CACHE);
    const manifestUrl = new URL(
      'assets/voice_packs/manifest.json',
      self.registration.scope,
    );
    const response = await fetch(manifestUrl, { cache: 'no-store' });
    if (!response.ok) return;
    const manifest = await response.json();
    const keep = new Set();
    for (const pack of Object.values(manifest.packs || {})) {
      if (pack && pack.file) {
        keep.add(
          new URL('assets/voice_packs/' + pack.file, self.registration.scope)
            .href,
        );
      }
    }
    for (const request of await cache.keys()) {
      if (request.url.includes('/assets/voice_packs/') &&
          !request.url.endsWith('/manifest.json') &&
          !keep.has(request.url)) {
        await cache.delete(request);
      }
    }
  } catch (error) {
    console.warn('[sw] voice pack prune failed', error);
  }
}

self.addEventListener('message', (event) => {
  const data = event.data || {};
  if (data.type === 'GET_VERSION') {
    // flutter_bootstrap.js compares this with the build id of the running
    // page, so a page that is already on this deployment does not show the
    // "new version ready" banner.
    event.ports[0]?.postMessage({ version: VERSION });
    return;
  }
  if (data.type === 'SKIP_WAITING') {
    self.skipWaiting();
    return;
  }
  if (data.type === 'SKIP_WAITING_IF_SAFE') {
    event.waitUntil(skipWaitingIfSafe());
  }
});

// Silent takeover: a second window may still be running the previous shell,
// so the waiting worker only activates when it is the only one that would be
// moved mid-session.
//
// `includeUncontrolled` must be true. A waiting worker controls no clients, so
// `false` reports an empty list even while other tabs are still running the
// previous shell, and the takeover would interrupt them.
async function skipWaitingIfSafe() {
  try {
    const windows = await self.clients.matchAll({
      type: 'window',
      includeUncontrolled: true,
    });
    if (windows.length > 1) {
      return;
    }
  } catch (error) {
    console.warn('[sw] client check failed', error);
    return;
  }
  await self.skipWaiting();
}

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
    event.respondWith(cacheFirst(request, RUNTIME_CACHE, true, event));
    return;
  }

  if (url.pathname.includes('/assets/voice_packs/')) {
    if (url.pathname.endsWith('/manifest.json')) {
      event.respondWith(networkFirst(request, RUNTIME_CACHE));
    } else {
      event.respondWith(cacheFirst(request, RUNTIME_CACHE, true, event));
    }
    return;
  }

  if (isVolatileShell(url.pathname)) {
    event.respondWith(networkFirst(request, SHELL_CACHE));
    return;
  }

  if (isShell(url.pathname)) {
    event.respondWith(cacheFirst(request, SHELL_CACHE, false, event));
    return;
  }

  if (isHashedRootAsset(url.pathname)) {
    // An entrypoint from another deployment. Its content hash and the
    // immutable _headers rule make the native HTTP cache authoritative;
    // ssb-runtime must stay voice-only instead of accumulating old builds.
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
// previous bootstrap and shell manifests against the new index.html. Even
// entries that belong to SHELL are revalidated: Cloudflare answers an unchanged
// file with a light 304, and offline still falls back to SHELL_CACHE.
function isVolatileShell(pathname) {
  const relative = scopePath(pathname);
  return relative === 'index.html' ||
    relative === 'flutter_bootstrap.js' ||
    relative === 'flutter.js' ||
    relative === 'manifest.json' ||
    relative === 'version.json' ||
    relative === 'favicon.png' ||
    (relative.startsWith('main.dart.js_') && relative.endsWith('.part.js')) ||
    relative.startsWith('canvaskit/') ||
    relative.startsWith('assets/packages/flutter_soloud/web/') ||
    relative.startsWith('assets/AssetManifest') ||
    relative.startsWith('assets/FontManifest') ||
    relative.startsWith('assets/shaders/') ||
    relative.startsWith('assets/fonts/') ||
    relative.startsWith('assets/assets/logo/') ||
    relative.startsWith('assets/assets/callsign/') ||
    relative.startsWith('assets/packages/cupertino_icons/') ||
    relative.startsWith('assets/packages/material_ui/') ||
    relative.startsWith('icons/');
}

// Content-hashed files from the root of a deployment. A version that is not in
// this worker's SHELL can only come from another deployment (the previous shell
// is still controlling a freshly loaded page), and the browser HTTP cache
// already covers it.
function isHashedRootAsset(pathname) {
  const relative = scopePath(pathname);
  return /^(main|drift_worker|noise_bed_worker)\.[0-9a-f]{8}\.js$/.test(
    relative,
  ) || /^sqlite3\.[0-9a-f]{8}\.wasm$/.test(relative);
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

async function cacheFirst(request, cacheName, trim, event) {
  const cache = await caches.open(cacheName);
  const cached = await cache.match(request, { ignoreSearch: true });
  if (cached) {
    // A hit must stay a pure read: re-putting on every hit turned a cached
    // voice clip into two blocking disk writes, which showed up as lag on the
    // high-RTT deployment. The runtime cache is large enough (700 entries vs
    // 559 clips) that pseudo-LRU refresh is unnecessary.
    return cached;
  }

  const response = await fetch(request);
  if (response && response.ok) {
    if (trim && event) {
      // Write the new entry after the response is handed to the page.
      event.waitUntil((async () => {
        try {
          await cache.put(request, response.clone());
          await trimCache(cache, MAX_RUNTIME_ENTRIES);
        } catch (error) {
          console.warn('[sw] could not cache', request.url, error);
        }
      })());
    } else {
      try {
        await cache.put(request, response.clone());
        if (trim) await trimCache(cache, MAX_RUNTIME_ENTRIES);
      } catch (error) {
        console.warn('[sw] could not cache', request.url, error);
      }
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
