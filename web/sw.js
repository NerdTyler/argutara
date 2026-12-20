/* Argutara PWA service worker — offline shell only.
 *
 * Scope: this file's directory (argutus.party/play/ when deployed there).
 * It caches the landing-page shell so the installed app opens offline and
 * can show download/login info without a network. It deliberately does NOT
 * cache:
 *   - play/           the Godot web build (large, versioned; its own loader
 *                     and the update flow own it — see docs/WEB.md)
 *   - downloads/      game binaries/APKs
 *   - version.json    the update manifest (always network, so update checks
 *                     are never stale)
 *
 * Update flow: a new worker installs and waits; app.js shows a refresh
 * banner; on tap it posts {type:"SKIP_WAITING"} here, this worker activates,
 * and app.js reloads on controllerchange. Bump SHELL_VERSION on any shell
 * change so old caches are dropped on activate.
 */
"use strict";

var SHELL_VERSION = "argutara-shell-v2";
var SHELL_FILES = [
  "./",
  "index.html",
  "style.css",
  "app.js",
  "manifest.json",
  "icons/icon-192.png",
  "icons/icon-512.png",
  "icons/icon-maskable-512.png",
  "icons/icon-180.png"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(SHELL_VERSION).then(function (cache) {
      /* addAll is atomic: if one file 404s the whole install fails and the
         old shell keeps serving. That is the safe failure mode. */
      return cache.addAll(SHELL_FILES);
    })
    /* No skipWaiting() here: activation waits for the user's refresh tap
       (or for every tab of the old version to close). */
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(
    caches.keys().then(function (keys) {
      return Promise.all(keys.map(function (key) {
        return key === SHELL_VERSION ? null : caches.delete(key);
      }));
    }).then(function () {
      return self.clients.claim();
    })
  );
});

self.addEventListener("message", function (event) {
  if (event.data && event.data.type === "SKIP_WAITING") {
    self.skipWaiting();
  }
});

self.addEventListener("fetch", function (event) {
  var request = event.request;
  if (request.method !== "GET") return;

  var url = new URL(request.url);
  if (url.origin !== self.location.origin) return; /* relays/CDNs: untouched */

  var scopePath = new URL(self.registration.scope).pathname;
  var rel = url.pathname.indexOf(scopePath) === 0
    ? url.pathname.slice(scopePath.length)
    : null;
  if (rel === null) return; /* outside /craft/: not ours (Argutus Social etc.) */

  /* Never cache the game build, binaries, or the update manifest. */
  if (rel.indexOf("play/") === 0 ||
      rel.indexOf("downloads/") === 0 ||
      rel === "version.json") {
    return; /* default network handling */
  }

  /* Navigations: network-first so a fresh deploy shows immediately when
     online; cached shell is the offline fallback. */
  if (request.mode === "navigate") {
    event.respondWith(
      fetch(request).catch(function () {
        return caches.match("index.html", { ignoreSearch: true });
      })
    );
    return;
  }

  /* Shell assets: cache-first (they are versioned by SHELL_VERSION). */
  event.respondWith(
    caches.match(request, { ignoreSearch: true }).then(function (cached) {
      return cached || fetch(request);
    })
  );
});
