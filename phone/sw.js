// Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
// SPDX-License-Identifier: MIT
// Minimal service worker for MacSide's Add to Home Screen shortcut.
// Only the static shell is cached. API calls always go to the local server so
// status, auth, and actions stay live.
var CACHE = "macside-shell-v11";
var SHELL = [
  "/",
  "/panel.html",
  "/panel.css",
  "/panel.js",
  "/logo.png",
  "/manifest.webmanifest"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches
      .open(CACHE)
      .then(function (cache) {
        return cache.addAll(
          SHELL.map(function (url) {
            return new Request(url, { cache: "reload" });
          })
        );
      })
      .then(function () {
        return self.skipWaiting();
      })
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(
    caches
      .keys()
      .then(function (keys) {
        return Promise.all(
          keys.map(function (key) {
            return key === CACHE ? null : caches.delete(key);
          })
        );
      })
      .then(function () {
        return self.clients.claim();
      })
  );
});

self.addEventListener("fetch", function (event) {
  var request = event.request;
  if (request.method !== "GET") {
    return;
  }
  var url = new URL(request.url);
  if (url.origin !== self.location.origin) {
    return;
  }
  if (SHELL.indexOf(url.pathname) === -1) {
    // Never cache /actions, /status, /backup, or any other API response.
    return;
  }
  event.respondWith(
    fetch(request)
      .then(function (response) {
        if (response && response.ok) {
          var copy = response.clone();
          caches.open(CACHE).then(function (cache) {
            cache.put(request, copy);
          });
        }
        return response;
      })
      .catch(function () {
        return caches.match(request);
      })
  );
});
