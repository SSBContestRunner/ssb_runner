{{flutter_js}}
{{flutter_build_config}}

// Custom bootstrap for the static, Chromium-only deployment described in
// docs/design/web_static_deployment_design.md. It keeps the inline loader in
// web/index.html alive through engine start-up, reports stage changes, and
// registers the hand-written service worker (web/sw.js) after the first frame.
//
// The device/browser decision lives in the inline support gate in
// web/index.html (window.__ssb.evaluateSupport). This file only re-runs it as
// defence in depth, in case the loader is reached through an unexpected path.
(function () {
  'use strict';

  var ssb = window.__ssb;
  var firstFrame = false;
  var slowTimer = null;
  var serviceWorkerRegistered = false;

  function supportResult() {
    try {
      if (ssb && typeof ssb.evaluateSupport === 'function') {
        return ssb.evaluateSupport();
      }
    } catch (_) {}
    return { supported: true, reason: null };
  }

  window.addEventListener('flutter-first-frame', function () {
    firstFrame = true;
    if (slowTimer) {
      clearTimeout(slowTimer);
      slowTimer = null;
    }
    if (ssb) ssb.done();
    registerServiceWorker();
  });

  if (!ssb) {
    return;
  }

  var gate = supportResult();
  if (!gate.supported) {
    if (typeof ssb.block === 'function') {
      ssb.block(gate.reason);
    } else if (typeof ssb.unsupported === 'function') {
      ssb.unsupported();
    }
    return;
  }

  ssb.stage('app');
  slowTimer = setTimeout(function () {
    if (!firstFrame) ssb.stage('slow');
  }, 12000);

  // Preloads in index.html already started CanvasKit in parallel with the
  // entrypoint. The loader only has to initialize the engine and run the app.
  _flutter.loader.load({
    onEntrypointLoaded: function (engineInitializer) {
      ssb.stage('engine');
      return engineInitializer
        .initializeEngine({
          renderer: 'canvaskit',
          canvasKitBaseUrl: new URL('canvaskit', document.baseURI).toString()
        })
        .then(function (appRunner) {
          ssb.stage('start');
          return appRunner.runApp();
        })
        .catch(function (error) {
          ssb.fail(error);
        });
    }
  }).catch(function (error) {
    ssb.fail(error);
  });

  function registerServiceWorker() {
    if (!('serviceWorker' in navigator) || serviceWorkerRegistered) return;
    serviceWorkerRegistered = true;

    var hadController = !!navigator.serviceWorker.controller;
    var reloading = false;
    navigator.serviceWorker.addEventListener('controllerchange', function () {
      if (!hadController || reloading) return;
      reloading = true;
      location.reload();
    });

    navigator.serviceWorker
      .register(new URL('sw.js', document.baseURI).toString())
      .then(function (registration) {
        function offerUpdate(worker) {
          if (!worker) return;
          ssb.updateReady(function () {
            worker.postMessage({ type: 'SKIP_WAITING' });
          });
        }

        if (registration.waiting) {
          offerUpdate(registration.waiting);
        }

        registration.addEventListener('updatefound', function () {
          var worker = registration.installing;
          if (!worker) return;
          worker.addEventListener('statechange', function () {
            if (worker.state === 'installed' && navigator.serviceWorker.controller) {
              offerUpdate(registration.waiting || worker);
            }
          });
        });
      })
      .catch(function (error) {
        console.warn('Service worker registration failed:', error);
      });
  }
})();
