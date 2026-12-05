# Cloudflare Deployment (Dual-Channel, Dual-Worker)

SSB Runner Web deploys to two isolated channels on Cloudflare Workers managed by Wrangler:

| Channel | Domain | Trigger | Static Assets Worker | Crash Proxy Worker |
| --- | --- | --- | --- | --- |
| **Stable** | `https://app.ssbrunner.com` | Release tag `vX.Y.Z` (prerelease tags containing `-` are skipped) | `ssb-runner-web` | `ssb-runner-crash-proxy` (`/api/crash`, label `web-crash`) |
| **Nightly** | `https://nightly.ssbrunner.com` | Push to `main` (unless skipped) | `ssb-runner-web-nightly` (`--env nightly`) | `ssb-runner-crash-proxy-nightly` (`--env nightly`, `/api/crash`, labels `web-crash,nightly`) |

Static asset requests are free and unlimited. Both channels run on separate origins, so IndexedDB/OPFS history, settings, and Service Worker caches remain completely isolated.

## CI Automation ([deploy-web.yml](../../.github/workflows/deploy-web.yml))

Configure these GitHub Actions Repository Secrets before enabling CI deployment:
- `CLOUDFLARE_API_TOKEN`
- `CLOUDFLARE_ACCOUNT_ID`
- `WEB_CRASH_GITHUB_TOKEN` *(optional)* — fine-grained GitHub token (`SSBContestRunner/ssb_runner`, `Issues: Read and write`) synced atomically into both `ssb-runner-crash-proxy` and `ssb-runner-crash-proxy-nightly` via `wrangler deploy --secrets-file`. When unset, CI automatically falls back to the repository's existing `CRASH_ISSUE_TOKEN` secret.

Skipping a Nightly deploy on `main`:
- Include `[skip web]` or `[skip nightly]` in the commit message (does not skip normal `ci.yml` tests), or use GitHub's native `[skip ci]`.
- Commits touching only `docs/**`, `README*.md`, `img/**`, `LICENSE`, native platform folders (`windows/`, `macos/`, `linux/`, `android/`, `ios/`), or `tool/packaging/` are skipped automatically.

## Manual Secret Override (Only Needed for Local Ad-Hoc Deploys)

In normal CI deployments `GITHUB_TOKEN` is synced automatically via `--secrets-file`, so no manual `wrangler secret put` step is required. For local ad-hoc overrides:

```bash
(
  set -a && source web_deploy.env && set +a
  cd deploy/cloudflare
  npx wrangler secret put GITHUB_TOKEN -c crash-proxy/wrangler.jsonc --env=""
  npx wrangler secret put GITHUB_TOKEN -c crash-proxy/wrangler.jsonc --env nightly
)
```

## Local Verification & Dry-Run

```bash
# 1. Build and validate a Nightly or Stable web bundle locally
dart run tool/web/build_web.dart \
  --output=build/web \
  --base-href=/ \
  --crash-proxy-url=/api/crash \
  --release-channel=nightly \
  --channel-switch-url=https://app.ssbrunner.com

# 2. Typecheck, test crash-proxy, and dry-run all four Workers
cd deploy/cloudflare
npm ci
npm run typecheck
npm run test:crash-proxy
npm run dry-run:web
npm run dry-run:web:nightly
npm run dry-run:crash-proxy
npm run dry-run:crash-proxy:nightly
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
# 1. Cross-origin isolation headers & build metadata
curl -sSI https://<HOST>/ | grep -iE 'cross-origin|cache-control|content-encoding'
curl -sS  https://<HOST>/version.json

# 2. Brotli compression + MIME type on WASM assets
curl -sSI -H 'Accept-Encoding: br, gzip' https://<HOST>/canvaskit/chromium/canvaskit.wasm | grep -iE 'content-type|content-encoding|cache-control'
curl -sSI -H 'Accept-Encoding: br, gzip' https://<HOST>/assets/packages/flutter_soloud/web/libflutter_soloud_plugin_mt.wasm | grep -iE 'content-type|content-encoding|cache-control'

# 3. Internal build metadata is excluded by .assetsignore (expect 404)
curl -sSI https://<HOST>/.last_build_id | head -n 1

# 4. Crash proxy rejects GET (405) and forged origin (403)
curl -sSI https://<HOST>/api/crash | head -n 1
curl -sS -o /dev/null -w '%{http_code}\n' -X POST https://<HOST>/api/crash \
  -H 'Origin: https://evil.example' -H 'Sec-Fetch-Site: cross-site' -H 'Content-Type: application/json' -d '{}'
```
