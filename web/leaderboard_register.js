(function () {
  'use strict';

  var API = '/api/lb/v1';
  var MAX_POW_ATTEMPTS = 1 << 22;
  var siteKeyMeta = document.querySelector('meta[name="lb-turnstile-site-key"]');
  var siteKey = siteKeyMeta ? siteKeyMeta.getAttribute('content') || '' : '';
  var form = document.getElementById('register-form');
  var callsign = document.getElementById('callsign');
  var submit = document.getElementById('submit');
  var status = document.getElementById('status');
  var slot = document.getElementById('turnstile-slot');
  var recovery = document.getElementById('recovery');
  var playerIdOut = document.getElementById('player-id');
  var recoveryCodeOut = document.getElementById('recovery-code');
  var turnstileToken = '';

  function setStatus(message) {
    status.textContent = message;
  }

  function unavailable() {
    setStatus(
      'Registration is unavailable: the Turnstile site key is not configured ' +
        'for this deployment.',
    );
    submit.disabled = true;
  }

  function leadingZeroBits(bytes) {
    var bits = 0;
    for (var i = 0; i < bytes.length; i++) {
      var value = bytes[i];
      if (value !== 0) {
        while ((value & 0x80) === 0) {
          bits++;
          value = (value << 1) & 0xff;
        }
        return bits;
      }
      bits += 8;
    }
    return bits;
  }

  async function solvePow(challenge, difficultyBits) {
    var encoder = new TextEncoder();
    for (var counter = 0; counter < MAX_POW_ATTEMPTS; counter++) {
      var input = encoder.encode(challenge + ':' + counter);
      var digest = new Uint8Array(await crypto.subtle.digest('SHA-256', input));
      if (leadingZeroBits(digest) >= difficultyBits) return String(counter);
      if ((counter & 255) === 0) {
        await new Promise(function (resolve) {
          setTimeout(resolve, 0);
        });
      }
    }
    throw new Error('pow_exhausted');
  }

  async function readProblem(response) {
    try {
      var body = await response.json();
      if (body && typeof body.code === 'string') return body.code;
    } catch (_) {
      /* ignore non-JSON error bodies */
    }
    return 'http_' + response.status;
  }

  async function register(evt) {
    evt.preventDefault();
    if (!turnstileToken) {
      setStatus('Complete the verification challenge first.');
      return;
    }
    submit.disabled = true;
    setStatus('Requesting challenge…');
    try {
      var challengeResponse = await fetch(API + '/players/challenge', {
        method: 'POST',
        credentials: 'include',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ purpose: 'standard' }),
      });
      if (!challengeResponse.ok) {
        throw new Error(await readProblem(challengeResponse));
      }
      var challengeBody = await challengeResponse.json();
      setStatus('Solving proof of work…');
      var powNonce = await solvePow(
        challengeBody.challenge,
        challengeBody.difficultyBits,
      );
      setStatus('Registering…');
      var response = await fetch(API + '/players', {
        method: 'POST',
        credentials: 'include',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({
          callsign: callsign.value,
          challenge: challengeBody.challenge,
          powNonce: powNonce,
          purpose: 'standard',
          turnstileToken: turnstileToken,
        }),
      });
      if (!response.ok) {
        throw new Error(await readProblem(response));
      }
      var result = await response.json();
      playerIdOut.textContent = result.playerId;
      recoveryCodeOut.textContent = result.recoveryCode;
      recovery.style.display = 'block';
      form.style.display = 'none';
      setStatus('Registration complete. Save your recovery details.');
    } catch (error) {
      setStatus('Registration failed: ' + String(error.message || error));
      submit.disabled = false;
    }
  }

  function initTurnstile() {
    if (!siteKey || siteKey.indexOf('__LB_') === 0) {
      unavailable();
      return;
    }
    if (!window.turnstile) {
      setStatus('Verification widget could not be loaded.');
      return;
    }
    window.turnstile.render(slot, {
      sitekey: siteKey,
      action: 'leaderboard_register',
      callback: function (token) {
        turnstileToken = token;
        submit.disabled = false;
        setStatus('Verification complete.');
      },
      'expired-callback': function () {
        turnstileToken = '';
        submit.disabled = true;
        setStatus('Verification expired; please retry.');
      },
      'error-callback': function () {
        turnstileToken = '';
        submit.disabled = true;
        setStatus('Verification failed; please reload the page.');
      },
    });
  }

  form.addEventListener('submit', register);

  if (!siteKey || siteKey.indexOf('__LB_') === 0) {
    unavailable();
    return;
  }
  var script = document.createElement('script');
  script.src =
    'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';
  script.async = true;
  script.defer = true;
  script.onload = initTurnstile;
  script.onerror = function () {
    setStatus('Verification widget could not be loaded.');
  };
  document.head.appendChild(script);
})();
