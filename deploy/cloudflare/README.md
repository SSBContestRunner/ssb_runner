# Cloudflare Deployment (Dual-Channel, Dual-Worker)

SSB Runner Web deploys to two isolated channels on Cloudflare Workers managed by Wrangler:

| Channel | Domain | Trigger | Static Assets Worker | Crash Proxy Worker |
| --- | --- | --- | --- | --- |
| **Stable** | `https://app.ssbrunner.com` | Release tag `vX.Y.Z` (prerelease tags containing `-` are skipped) | `ssb-runner-web` | `ssb-runner-crash-proxy` (`/api/crash`, label `web-crash`) |
| **Nightly** | `https://nightly.ssbrunner.com` | Push to `main` (unless skipped) | `ssb-runner-web-nightly` (`--env nightly`) | `ssb-runner-crash-proxy-nightly` (`--env nightly`, `/api/crash`, labels `web-crash,nightly`) |

The stateless share landing page runs as a single channel-independent Worker (`ssb-runner-share`, bound to `https://s.ssbrunner.com`) deployed from `main` whenever `deploy/cloudflare/share/**` changes (or via manual `workflow_dispatch` with `target=share` / `all`), so QR codes and share links stay on one permanent domain across desktop, Stable web, and Nightly web. Pre-merge device testing uses Cloudflare Workers Preview URLs (`npm run preview:share -- --preview-alias <name>`).

Static asset requests are free and unlimited. Both channels run on separate origins, so IndexedDB/OPFS history, settings, and Service Worker caches remain completely isolated.

## CI Automation ([deploy-web.yml](../../.github/workflows/deploy-web.yml))

Configure these GitHub Actions Repository Secrets and Variables before enabling CI deployment:

**Repository Secrets:**
- `CLOUDFLARE_API_TOKEN`
- `CLOUDFLARE_ACCOUNT_ID`
- `TURNSTILE_SECRET` — Cloudflare Turnstile secret key synced atomically into both `ssb-runner-crash-proxy` and `ssb-runner-crash-proxy-nightly` via `wrangler deploy --secrets-file`. `crash-proxy` fails closed (`503`) until this secret is set.
- `WEB_CRASH_GITHUB_TOKEN` *(recommended)* — fine-grained GitHub token (`SSBContestRunner/ssb_runner`, `Issues: Read and write`) synced atomically into both crash-proxy Workers. When unset, CI falls back to `CRASH_ISSUE_TOKEN` (shared with desktop builds).

**Repository Variables (or Secrets):**
- `TURNSTILE_SITE_KEY` — public Cloudflare Turnstile sitekey injected into the Flutter Web bundle via `--turnstile-site-key`. (Stored as a GitHub Actions Variable so it can be audited cleanly; falls back to `secrets.TURNSTILE_SITE_KEY` if stored as a Secret.)

Skipping a Nightly deploy on `main`:
- Include `[skip web]` or `[skip nightly]` in the commit message (does not skip normal `ci.yml` tests), or use GitHub's native `[skip ci]`.
- Commits touching only `docs/**`, `README*.md`, `img/**`, `LICENSE`, native platform folders (`windows/`, `macos/`, `linux/`, `android/`, `ios/`), `tool/packaging/`, or `deploy/cloudflare/{crash-proxy,share,test,waf,scripts}/` skip rebuilding the Flutter Web bundle automatically (`deploy/cloudflare/share/**` deploys `ssb-runner-share` independently).

## Abuse & Quota Protection (P0 + P1)

Because `ssb-runner-crash-proxy` disables `workers_dev` and `preview_urls`, **all traffic to `/api/crash` must pass through the `ssbrunner.com` Cloudflare Zone**. Requests blocked by Zone WAF rules never invoke the Worker and consume **0 Worker requests** and **0 Observability quota**.

### P0: Cloudflare Zone WAF Rules (Free Plan Compatible)

The canonical rule definitions live in [waf/rules.json](./waf/rules.json) and fit within Cloudflare's Free plan limits (2 of 5 Custom Rules + 1 of 1 IP Rate Limiting Rule):

1. **Custom Rule 1 (`ssb_crash_proxy_edge_filter`, P0)** — blocks non-`POST`, non-`application/json`, missing/invalid `Sec-Fetch-Site`, or mismatched `Origin` on `app.ssbrunner.com/api/crash` and `nightly.ssbrunner.com/api/crash` before the Worker runs.
2. **Custom Rule 2 (`ssb_crash_proxy_require_turnstile_header`, P1)** — blocks `/api/crash` requests without a `20..2048`-character `X-Turnstile-Token` header before the Worker runs. Enable this once Turnstile is configured on both channels.
3. **Rate Limiting Rule (`ssb_crash_proxy_ip_rate_limit`, P0)** — blocks an IP for 10 seconds if it sends more than 3 requests in 10 seconds to `/api/crash` (evaluated before Worker invocation).

#### Option A: Apply via Script (Idempotent, Preserves Unrelated Rules)

Preview the exact expressions without calling Cloudflare:

```bash
cd deploy/cloudflare
npm run waf:dry-run
```

Apply using an API token with `Zone -> Zone: Read` and `Zone -> Zone WAF: Edit` (or `Firewall Services: Edit`):

```bash
cd deploy/cloudflare
# Apply P0 + P1 rules (recommended once Turnstile is configured):
CLOUDFLARE_API_TOKEN="<WAF_SCOPED_TOKEN>" npm run waf:apply

# Or apply P0 rules only during initial rollout before Turnstile is active:
CLOUDFLARE_API_TOKEN="<WAF_SCOPED_TOKEN>" node scripts/apply-waf-rules.mjs --apply --p0-only
```

#### Option B: Apply Manually in Cloudflare Dashboard (`ssbrunner.com`)

1. **Security → WAF → Custom rules → Create rule** (switch to **Edit expression**):
   - **Rule 1 (P0)** — Action: `Block`
     ```text
     (http.host in {"app.ssbrunner.com" "nightly.ssbrunner.com"} and http.request.uri.path eq "/api/crash") and (http.request.method ne "POST" or not starts_with(lower(http.request.headers["content-type"][0]), "application/json") or not (http.request.headers["sec-fetch-site"][0] eq "same-origin") or not ((http.host eq "app.ssbrunner.com" and http.request.headers["origin"][0] eq "https://app.ssbrunner.com") or (http.host eq "nightly.ssbrunner.com" and http.request.headers["origin"][0] eq "https://nightly.ssbrunner.com")))
     ```
   - **Rule 2 (P1, enable with Turnstile)** — Action: `Block`
     ```text
     (http.host in {"app.ssbrunner.com" "nightly.ssbrunner.com"} and http.request.uri.path eq "/api/crash") and not (len(http.request.headers["x-turnstile-token"][0]) ge 20 and len(http.request.headers["x-turnstile-token"][0]) le 2048)
     ```
2. **Security → WAF → Rate limiting rules → Create rule** (uses the 1 Free-plan rule):
   - **Expression**: `http.host in {"app.ssbrunner.com" "nightly.ssbrunner.com"} and http.request.uri.path eq "/api/crash"`
   - **Characteristics**: IP (default on Free plan)
   - **When rate exceeds**: `3` requests per `10 seconds`
   - **Action**: `Block` for `10 seconds`

#### P0 Account-Level Guardrails

- **Observability sampling**: `crash-proxy/wrangler.jsonc` caps trace sampling at `0.1` (Stable) and `0.25` (Nightly) so spikes cannot quickly burn the daily Observability ingestion quota.
- **Free plan**: Workers Free caps at 100,000 requests/day with no overage billing. Static assets (`ssb-runner-web`) continue serving normally even if the account's Worker quota is exhausted. Avoid sharing the same Free account with unrelated mission-critical Workers.
- **Paid plan (if upgraded later)**: Set a hard cap under **Cloudflare Dashboard → Billing → Spend limits** plus usage alerts to prevent denial-of-wallet overage charges.

### P1: Cloudflare Turnstile Setup

Turnstile protects `/api/crash` against distributed proxy pools that bypass per-IP WAF rate limits and prevents automated GitHub Issue spam. The Turnstile script (`https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit`) is **lazy-loaded only when the crash report page opens**, never during normal app startup.

> **COEP note**: `web/_headers` uses `Cross-Origin-Embedder-Policy: credentialless` (supported since Chrome/Edge 96; SSB Runner Web requires 100+), preserving `crossOriginIsolated` and `SharedArrayBuffer` for multi-threaded SoLoud AudioWorklet while allowing Turnstile's cross-origin iframe to render.

1. **Create a Turnstile widget** in Cloudflare Dashboard (**Turnstile → Add widget**) or via Wrangler (`wrangler turnstile widget create`):
   - **Widget mode**: `Managed`
   - **Hostnames**: `app.ssbrunner.com`, `nightly.ssbrunner.com` (optionally add `localhost` and `127.0.0.1` for local testing; production Workers strictly validate `TURNSTILE_HOSTNAMES` and never accept `localhost` or `127.0.0.1`).
2. **Store credentials in GitHub Actions**:
   - Add the public Site Key as Repository Variable `TURNSTILE_SITE_KEY`.
   - Add the Secret Key as Repository Secret `TURNSTILE_SECRET`.
3. **Deploy both channels** (or push to `main` / run `workflow_dispatch` on `Deploy Web (Cloudflare)`).
4. **Enable WAF Custom Rule 2** (`ssb_crash_proxy_require_turnstile_header`) once both channels are serving the Turnstile-enabled web bundle.

## Manual Secret Override (Only Needed for Local Ad-Hoc Deploys)

In normal CI deployments `GITHUB_TOKEN` and `TURNSTILE_SECRET` are synced automatically via `--secrets-file`, so no manual `wrangler secret put` step is required. For local ad-hoc overrides:

```bash
(
  set -a && source web_deploy.env && set +a
  cd deploy/cloudflare
  npx wrangler secret put GITHUB_TOKEN -c crash-proxy/wrangler.jsonc --env=""
  npx wrangler secret put GITHUB_TOKEN -c crash-proxy/wrangler.jsonc --env nightly
  npx wrangler secret put TURNSTILE_SECRET -c crash-proxy/wrangler.jsonc --env=""
  npx wrangler secret put TURNSTILE_SECRET -c crash-proxy/wrangler.jsonc --env nightly
)
```

## Local Verification & Dry-Run

Use Cloudflare's official Turnstile always-pass test sitekey (`1x00000000000000000000AA`) for local web builds:

```bash
# 1. Build and validate a Nightly or Stable web bundle locally
dart run tool/web/builder/bin/build_web.dart \
  --output=build/web \
  --base-href=/ \
  --crash-proxy-url=/api/crash \
  --turnstile-site-key=1x00000000000000000000AA \
  --release-channel=nightly \
  --channel-switch-url=https://app.ssbrunner.com

# 2. Typecheck, test configs + WAF + crash-proxy + share, and dry-run all Workers
cd deploy/cloudflare
npm ci
npm run typecheck
npm test
npm run waf:dry-run
npm run dry-run:web
npm run dry-run:web:nightly
npm run dry-run:crash-proxy
npm run dry-run:crash-proxy:nightly
npm run dry-run:share

# Optional: upload an isolated share preview URL for pre-merge phone/WeChat testing
# npm run preview:share -- --preview-alias pr-preview
```

## Optional: 24-Hour Fingerprint Deduplication with KV

```bash
(
  set -a && source web_deploy.env && set +a
  cd deploy/cloudflare
  npx wrangler kv namespace create CRASH_DEDUP_KV -c crash-proxy/wrangler.jsonc
  npx wrangler kv namespace create CRASH_DEDUP_KV -c crash-proxy/wrangler.jsonc --env nightly
)
```

Add the returned IDs to `kv_namespaces` in [crash-proxy/wrangler.jsonc](./crash-proxy/wrangler.jsonc) (both top-level and `env.nightly`), run `npm run types:crash-proxy`, and redeploy. When KV is absent or hits free-tier write limits, the proxy degrades gracefully and still forwards reports.

## Post-Deploy Verification Checklist

Replace `<HOST>` with `app.ssbrunner.com` or `nightly.ssbrunner.com`:

```bash
# 1. Cross-origin isolation headers (COOP same-origin + COEP credentialless) & build metadata
curl -sSI https://<HOST>/ | grep -iE 'cross-origin|cache-control|content-encoding'
curl -sS  https://<HOST>/version.json

# 2. Brotli compression + MIME type on WASM assets
curl -sSI -H 'Accept-Encoding: br, gzip' https://<HOST>/canvaskit/chromium/canvaskit.wasm | grep -iE 'content-type|content-encoding|cache-control'
curl -sSI -H 'Accept-Encoding: br, gzip' https://<HOST>/assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm | grep -iE 'content-type|content-encoding|cache-control'

# 3. Internal build metadata is excluded by .assetsignore (expect 404)
curl -sSI https://<HOST>/.last_build_id | head -n 1

# 4. Edge WAF & crash-proxy reject GET (403 via WAF / 405 via Worker), forged origin (403), and missing Turnstile token (403)
curl -sSI https://<HOST>/api/crash | head -n 1
curl -sS -o /dev/null -w '%{http_code}\n' -X POST https://<HOST>/api/crash \
  -H 'Origin: https://evil.example' -H 'Sec-Fetch-Site: cross-site' -H 'Content-Type: application/json' -d '{}'
curl -sS -o /dev/null -w '%{http_code}\n' -X POST https://<HOST>/api/crash \
  -H "Origin: https://<HOST>" -H 'Sec-Fetch-Site: same-origin' -H 'Content-Type: application/json' \
  -d '{"version":"0.3.0","errorType":"Test","fingerprint":"a1b2c3d4"}'
```
