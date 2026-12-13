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

    // index.html carries the build id of the deployment the page is running.
    // `flutter run` and other unbundled builds have none.
    var pageBuildId = window.__ssbBuildId || '';
    var hadController = !!navigator.serviceWorker.controller;
    var userRequestedReload = false;
    var reloading = false;

    // Only the reload button may reload the page: a silent takeover (see
    // SKIP_WAITING_IF_SAFE) changes the controller too, and reloading there
    // would interrupt a training session.
    navigator.serviceWorker.addEventListener('controllerchange', function () {
      if (!hadController || !userRequestedReload || reloading) return;
      reloading = true;
      location.reload();
    });

    navigator.serviceWorker
      .register(new URL('sw.js', document.baseURI).toString())
      .then(function (registration) {
        function promptUpdate(worker) {
          ssb.updateReady(function () {
            userRequestedReload = true;
            worker.postMessage({ type: 'SKIP_WAITING' });
          });
        }

        function offerUpdate(worker) {
          if (!worker) return;
          getWorkerVersion(worker, 1500).then(function (workerVersion) {
            if (pageBuildId && workerVersion === pageBuildId) {
              // Network-first navigation already loaded this deployment, so
              // the waiting worker only has to take over; no banner.
              worker.postMessage({ type: 'SKIP_WAITING_IF_SAFE' });
              return;
            }
            // A worker without the version protocol (an older deployment) or a
            // page without a build id keeps the conservative prompt.
            promptUpdate(worker);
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

        // A tab that stays open never reloads on its own, so it would miss a
        // deployment forever. Re-check on visibility with a throttle; the new
        // worker then triggers the normal banner because its version differs
        // from the page's build id.
        var lastUpdateCheck = Date.now();
        var updateCheckInterval = 10 * 60 * 1000;
        document.addEventListener('visibilitychange', function () {
          if (document.visibilityState !== 'visible') return;
          if (Date.now() - lastUpdateCheck < updateCheckInterval) return;
          lastUpdateCheck = Date.now();
          registration.update().catch(function () {});
        });
      })
      .catch(function (error) {
        console.warn('Service worker registration failed:', error);
      });
  }

  // Asks the waiting worker for its VERSION over a MessageChannel. Resolves to
  // null when the worker does not answer the protocol within the timeout.
  function getWorkerVersion(worker, timeoutMs) {
    return new Promise(function (resolve) {
      if (!worker || typeof MessageChannel !== 'function') {
        resolve(null);
        return;
      }

      var channel = new MessageChannel();
      var settled = false;
      var timer = setTimeout(function () {
        finish(null);
      }, timeoutMs);

      function finish(version) {
        if (settled) return;
        settled = true;
        clearTimeout(timer);
        channel.port1.onmessage = null;
        channel.port1.close();
        resolve(version);
      }

      channel.port1.onmessage = function (event) {
        var data = event.data || {};
        finish(typeof data.version === 'string' ? data.version : null);
      };

      try {
        worker.postMessage({ type: 'GET_VERSION' }, [channel.port2]);
      } catch (_) {
        finish(null);
      }
    });
  }
})();
