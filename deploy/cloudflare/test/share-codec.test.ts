import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import zlib from 'node:zlib';
import {
  buildSharedI18nData,
  generateSharedI18nSource,
  LOCALE_ARB_FILES,
  OUTPUT_REL_PATH,
  parseContestNames,
  readContestDefinitionSource,
  runSyncShareI18n,
  SHARED_ENUM_KEYS,
  SHARED_STATIC_KEYS,
  SHARED_TEMPLATE_KEYS,
} from '../scripts/sync-share-i18n.mjs';

const REPO_ROOT = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
  '..',
  '..',
);
const VECTORS_PATH = path.join(
  REPO_ROOT,
  'test',
  'fixtures',
  'share_payload_vectors.json',
);
const SHARE_DIR = path.join(REPO_ROOT, 'deploy', 'cloudflare', 'share');
const SHARE_PUBLIC_DIR = path.join(SHARE_DIR, 'public');

interface ShareCodecEnv {
  mount: (root: unknown) => void;
  inflateRaw: (input: Uint8Array, maxOutputBytes?: number) => Uint8Array;
  encodeQr: (text: string) => {
    version: number;
    size: number;
    mask: number;
    isDark: (r: number, c: number) => boolean;
  };
  MAX_TOKEN_LENGTH: number;
  CONTEST_NAMES: Record<string, string>;
  I18N: Record<string, Record<string, unknown>>;
  posterFontStacks: (lang: string) => { mono: string; body: string };
  drawTrackedText: (
    ctx: unknown,
    text: string,
    x: number,
    y: number,
    letterSpacing: number,
    maxWidth: number,
    align: string,
  ) => void;
  drawWrappedText: (
    ctx: unknown,
    text: string,
    x: number,
    y: number,
    maxWidth: number,
    lineHeight: number,
    maxLines: number,
  ) => void;
  decodeShareToken: (token: string) => Record<string, unknown>;
  parseShareFragment: (hash: string) => {
    token: string | null;
    mode: 'save' | 'challenge';
  };
  resolveHosts: (hostname: string) => {
    shareOrigin: string;
    webOrigin: string;
  };
  buildTextReport: (
    payload: Record<string, unknown>,
    lang: string,
    shareUrl: string,
  ) => string;
}

function loadShareScripts(globals = {}): ShareCodecEnv {
  const sandbox: Record<string, unknown> = {
    ...globals,
    URLSearchParams,
    TextDecoder,
    TextEncoder,
    Buffer,
    Uint8Array,
    Int32Array,
    atob,
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);

  for (const file of [
    'inflate.js',
    'qr.js',
    'i18n_shared.generated.js',
    'app.js',
  ]) {
    const code = fs.readFileSync(path.join(SHARE_PUBLIC_DIR, file), 'utf8');
    vm.runInContext(code, sandbox, { filename: file });
  }

  const inflateMod = sandbox.SSBInflate as {
    inflateRaw: ShareCodecEnv['inflateRaw'];
  };
  const qrMod = sandbox.SSBQr as {
    encodeQr: ShareCodecEnv['encodeQr'];
  };
  const appMod = sandbox.SSBShareApp as Omit<
    ShareCodecEnv,
    'inflateRaw' | 'encodeQr'
  >;

  return {
    inflateRaw: inflateMod.inflateRaw,
    encodeQr: qrMod.encodeQr,
    ...appMod,
  };
}

const {
  inflateRaw,
  encodeQr,
  MAX_TOKEN_LENGTH,
  CONTEST_NAMES,
  I18N,
  posterFontStacks,
  drawTrackedText,
  drawWrappedText,
  decodeShareToken,
  parseShareFragment,
  resolveHosts,
  buildTextReport,
} = loadShareScripts();

interface GoldenVector {
  name: string;
  token: string;
  json: Record<string, unknown>;
  expectedReports?: Record<string, string>;
}

function loadVectors(): GoldenVector[] {
  const raw = JSON.parse(fs.readFileSync(VECTORS_PATH, 'utf8')) as {
    vectors: GoldenVector[];
  };
  return raw.vectors;
}

function encodeRawDeflate(json: Record<string, unknown>): string {
  const deflated = zlib.deflateRawSync(
    Buffer.from(JSON.stringify(json), 'utf8'),
    {
      level: 6,
    },
  );
  return deflated
    .toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

function plain<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

test('JS decoder reproduces every golden Dart vector identically', () => {
  const vectors = loadVectors();
  assert.ok(vectors.length >= 2);

  for (const vec of vectors) {
    const decoded = plain(decodeShareToken(vec.token));
    for (const [key, expected] of Object.entries(vec.json)) {
      assert.deepEqual(
        decoded[key],
        expected,
        `vector "${vec.name}" mismatch on field "${key}"`,
      );
    }
  }
});

function requireVector(vectors: GoldenVector[], index: number): GoldenVector {
  const vec = vectors[index];
  assert.ok(vec, `expected golden vector at index ${index}`);
  return vec;
}

test('JS decoder accepts the Chinese challenge accent', () => {
  const base = requireVector(loadVectors(), 0).json;
  const decoded = decodeShareToken(encodeRawDeflate({ ...base, a: 'cn' }));
  assert.equal(decoded.a, 'cn');
});

test('JS decoder enforces strict schema and zip-bomb bounds', () => {
  const base = requireVector(loadVectors(), 0).json;

  assert.throws(() => decodeShareToken(''));
  assert.throws(() => decodeShareToken('a'.repeat(MAX_TOKEN_LENGTH + 1)));
  assert.throws(() => decodeShareToken('abc$def'));
  assert.throws(() =>
    decodeShareToken(Buffer.from('not-deflate').toString('base64url')),
  );

  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, v: 2 })));
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, c: 'UNKNOWN' })),
  );
  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, q: 0 })));
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, ok: (base.q as number) + 1 })),
  );
  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, dm: 0 })));
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, cs: 'bad_call' })),
  );

  // Zip bomb: valid deflate stream exceeding 2048 inflated bytes.
  const hugeToken = encodeRawDeflate({ ...base, av: 'x'.repeat(1800) });
  assert.throws(() => decodeShareToken(hugeToken));

  // Direct inflateRaw limit test with stream > 2048 bytes.
  const bigRaw = zlib.deflateRawSync(Buffer.alloc(3000, 65));
  assert.throws(() => inflateRaw(new Uint8Array(bigRaw), 2048));
});

test('JS decoder accepts v2 custom difficulty payloads and rejects drift', () => {
  const vectors = loadVectors();
  const vec = requireVector(vectors, 3);
  const decoded = plain(decodeShareToken(vec.token));
  assert.equal(decoded.v, 2);
  assert.equal(decoded.d, 'custom');
  assert.equal(decoded.fp, vec.json.fp);
  assert.equal(decoded.df.src, 'standard');
  assert.equal(decoded.df.speed, 112);
  assert.equal(decoded.df.qsb.lvl, 2);

  const base = vec.json;
  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, v: 3 })));
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, df: undefined })),
  );
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, fp: 'abc' })),
  );
  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, mv: 2 })));
  assert.throws(() => decodeShareToken(encodeRawDeflate({ ...base, tv: 2 })));
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, d: 'advanced' })),
  );
  assert.throws(() =>
    decodeShareToken(
      encodeRawDeflate({ ...base, df: { ...base.df, speed: 200 } }),
    ),
  );
  assert.throws(() =>
    decodeShareToken(
      encodeRawDeflate({ ...base, df: { ...base.df, letters: 25 } }),
    ),
  );
  assert.throws(() =>
    decodeShareToken(
      encodeRawDeflate({
        ...base,
        df: { ...base.df, qsb: { on: true, lvl: 4 } },
      }),
    ),
  );
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, tmin: 30 })),
  );
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, tmin: 20, tmax: 10 })),
  );
  assert.throws(() =>
    decodeShareToken(encodeRawDeflate({ ...base, tmin: 20, tmax: 80, tid: 4 })),
  );
  const otherSource = plain(
    decodeShareToken(
      encodeRawDeflate({
        ...base,
        d: 'custom',
        df: { ...base.df, src: 'advanced' },
      }),
    ),
  );
  assert.equal(otherSource.df.src, 'advanced');
  const wired = plain(
    decodeShareToken(encodeRawDeflate({ ...base, tmin: 20, tmax: 80, tid: 2 })),
  );
  assert.equal(wired.tmin, 20);
  assert.equal(wired.tmax, 80);
  assert.equal(wired.tid, 2);

  const official = plain(
    decodeShareToken(
      encodeRawDeflate({
        ...base,
        d: 'standard',
        df: { ...base.df, src: 'standard' },
      }),
    ),
  );
  assert.equal(official.d, 'standard');
  assert.equal(official.df.src, 'standard');

  const report = buildTextReport(
    decoded,
    'en',
    `https://s.ssbrunner.com/#v2=${vec.token}`,
  );
  assert.match(report, /Custom \(from Standard\)/);
  assert.match(report, /#v2=/);
});

test('fragment parser and host resolver handle save and challenge views', () => {
  const token = requireVector(loadVectors(), 0).token;
  assert.deepEqual(plain(parseShareFragment(`#v1=${token}`)), {
    token,
    mode: 'challenge',
  });
  assert.deepEqual(plain(parseShareFragment(`#v1=${token}&m=save`)), {
    token,
    mode: 'save',
  });
  const v2Token = requireVector(loadVectors(), 3).token;
  assert.deepEqual(plain(parseShareFragment(`#v2=${v2Token}`)), {
    token: v2Token,
    mode: 'challenge',
  });
  assert.deepEqual(plain(parseShareFragment(`#v2=${v2Token}&m=save`)), {
    token: v2Token,
    mode: 'save',
  });
  assert.deepEqual(plain(parseShareFragment('')), {
    token: null,
    mode: 'challenge',
  });

  assert.deepEqual(plain(resolveHosts('s.ssbrunner.com')), {
    shareOrigin: 'https://s.ssbrunner.com',
    webOrigin: 'https://app.ssbrunner.com',
    nightlyWebOrigin: 'https://nightly.ssbrunner.com',
  });
  assert.deepEqual(plain(resolveHosts('preview.workers.dev')), {
    shareOrigin: 'https://s.ssbrunner.com',
    webOrigin: 'https://app.ssbrunner.com',
    nightlyWebOrigin: 'https://nightly.ssbrunner.com',
  });
});

test('text report formatter covers personal and VS challenge payloads', () => {
  const vec = requireVector(loadVectors(), 1);
  const vsDecoded = decodeShareToken(vec.token);
  const report = buildTextReport(
    vsDecoded,
    'en',
    `https://s.ssbrunner.com/#v1=${vec.token}`,
  );
  assert.match(report, /\[PK\]/);
  assert.match(report, /BG1XXX/);
  assert.match(report, /https:\/\/s\.ssbrunner\.com\/#v1=/);
});

test('QR encoder builds valid finder and timing matrices for share URLs', () => {
  for (const vec of loadVectors()) {
    const url = `https://s.ssbrunner.com/#v${vec.json.v}=${vec.token}`;
    const qr = encodeQr(url);
    assert.equal(qr.size, qr.version * 4 + 17);
    assert.ok(qr.version >= 8 && qr.version <= 40);

    // Top-left 7x7 finder outer ring and 3x3 core.
    for (let i = 0; i < 7; i++) {
      assert.equal(qr.isDark(0, i), true);
      assert.equal(qr.isDark(6, i), true);
      assert.equal(qr.isDark(i, 0), true);
      assert.equal(qr.isDark(i, 6), true);
    }
    assert.equal(qr.isDark(3, 3), true);
    // Dark module at (4*version + 9, 8).
    assert.equal(qr.isDark(4 * qr.version + 9, 8), true);
  }
});

test('share landing page static assets never use innerHTML or external CDNs', () => {
  for (const name of [
    'index.html',
    'i18n_shared.generated.js',
    'app.js',
    'inflate.js',
    'qr.js',
    'styles.css',
  ]) {
    const content = fs.readFileSync(path.join(SHARE_PUBLIC_DIR, name), 'utf8');
    assert.equal(
      content.includes('innerHTML'),
      false,
      `${name} must never use innerHTML`,
    );
    assert.equal(
      /fonts\.googleapis|unpkg\.com|cdn\.jsdelivr/.test(content),
      false,
      `${name} must not depend on external CDNs`,
    );
  }
});

test('share landing page serves the same logo mark as the app assets', () => {
  const masterPath = path.join(REPO_ROOT, 'assets', 'logo', 'logo_mark.png');
  assert.ok(
    fs.existsSync(masterPath),
    `Missing ${masterPath}; run git submodule update --init --depth 1 assets`,
  );
  const master = fs.readFileSync(masterPath);
  const served = fs.readFileSync(path.join(SHARE_PUBLIC_DIR, 'logo_mark.png'));
  assert.ok(master.equals(served));
});

test('i18n_shared.generated.js stays in sync with Dart ContestRegistry and ARB SSOT', () => {
  const disk = fs.readFileSync(
    path.join(SHARE_PUBLIC_DIR, 'i18n_shared.generated.js'),
    'utf8',
  );
  assert.equal(
    disk,
    generateSharedI18nSource(REPO_ROOT),
    'Run: cd deploy/cloudflare && npm run sync:share-i18n',
  );

  const contestDefSrc = readContestDefinitionSource(REPO_ROOT);
  const expectedContests = parseContestNames(contestDefSrc);
  assert.deepEqual(plain(CONTEST_NAMES), expectedContests);

  for (const [locale, arbFile] of Object.entries(LOCALE_ARB_FILES)) {
    const arb = JSON.parse(
      fs.readFileSync(path.join(REPO_ROOT, 'lib', 'l10n', arbFile), 'utf8'),
    ) as Record<string, unknown>;
    const shareLocale = I18N[locale];
    assert.ok(shareLocale, `Missing I18N entry for ${locale}`);

    for (const [shareKey, arbKey] of Object.entries(SHARED_STATIC_KEYS)) {
      assert.equal(
        shareLocale[shareKey],
        arb[arbKey],
        `${locale}.${shareKey} diverged from ${arbFile}#${arbKey}`,
      );
    }
    for (const [shareKey, arbKey] of Object.entries(SHARED_TEMPLATE_KEYS)) {
      assert.equal(
        shareLocale[shareKey],
        arb[arbKey],
        `${locale}.${shareKey} diverged from ${arbFile}#${arbKey}`,
      );
    }
    for (const [groupKey, mapping] of Object.entries(SHARED_ENUM_KEYS)) {
      const groupObj = shareLocale[groupKey] as Record<string, string>;
      for (const [enumId, arbKey] of Object.entries(mapping)) {
        assert.equal(
          groupObj[enumId],
          arb[arbKey],
          `${locale}.${groupKey}.${enumId} diverged from ${arbFile}#${arbKey}`,
        );
      }
    }
  }

  // Verify the 7 unified page-exclusive terms (design §1.1.E).
  assert.equal(I18N['zh-Hans']?.openNightlyLink, '或使用 Nightly 测试版打开');
  assert.equal(I18N['zh-Hant']?.openNightlyLink, '或使用 Nightly 測試版開啟');
  assert.equal(
    I18N['zh-Hant']?.saveBanner,
    '長按下方成績單儲存圖片，即可發布到微信朋友圈',
  );
  assert.equal(I18N.ja?.openNightlyLink, 'または Nightly 版で開く');
  assert.equal(I18N.ja?.pageTitle, 'SSB Runner · 成績');
  assert.equal(
    I18N.ja?.saveBanner,
    '下の成績表を長押しして画像を保存し、SNS で共有できます',
  );
  assert.equal(I18N.ja?.challengeCardTitle, '同シードチャレンジに挑戦');
});

test('JS text report matches golden Dart expectedReports across all 4 locales', () => {
  const vectors = loadVectors();
  assert.ok(vectors.length >= 3);
  for (const vec of vectors) {
    assert.ok(
      vec.expectedReports,
      `vector "${vec.name}" missing expectedReports`,
    );
    const decoded = decodeShareToken(vec.token);
    const shareUrl = `https://s.ssbrunner.com/#v${vec.json.v}=${vec.token}`;
    for (const locale of Object.keys(LOCALE_ARB_FILES)) {
      const actual = buildTextReport(decoded, locale, shareUrl);
      assert.equal(
        actual,
        vec.expectedReports[locale],
        `vector "${vec.name}" text report mismatch for ${locale}`,
      );
    }
  }
});

test('posterFontStacks enforces Iosevka-first and per-locale Noto fallback', () => {
  const enStacks = posterFontStacks('en');
  assert.match(enStacks.mono, /^"SSB Iosevka"/);
  assert.equal(enStacks.body, enStacks.mono);

  for (const lang of ['zh-Hans', 'zh-Hant', 'ja']) {
    const stacks = posterFontStacks(lang);
    assert.match(stacks.body, new RegExp(`^"SSB Iosevka", "SSB Noto ${lang}"`));
  }
});

test('poster WOFF2 font subsets, manifest, headers, and preloads satisfy budgets', () => {
  interface FontManifestEntry {
    family: string;
    weight: number;
    lang: string | null;
    bytes: number;
    glyphCount: number;
    codepoints: number[];
  }
  interface FontManifest {
    version: string;
    posterArbKeys: string[];
    files: Record<string, FontManifestEntry>;
  }

  const manifest = JSON.parse(
    fs.readFileSync(path.join(SHARE_DIR, 'poster-fonts.manifest.json'), 'utf8'),
  ) as FontManifest;
  assert.equal(manifest.version, 'v1');
  assert.equal(manifest.posterArbKeys.length, 38);

  const expectedFiles = [
    'iosevka-regular-sub.v1.woff2',
    'iosevka-bold-sub.v1.woff2',
    'noto-zh-Hans-regular.v1.woff2',
    'noto-zh-Hans-bold.v1.woff2',
    'noto-zh-Hant-regular.v1.woff2',
    'noto-zh-Hant-bold.v1.woff2',
    'noto-ja-regular.v1.woff2',
    'noto-ja-bold.v1.woff2',
  ];
  assert.deepEqual(
    Object.keys(manifest.files).sort(),
    [...expectedFiles].sort(),
  );

  for (const name of expectedFiles) {
    const filePath = path.join(SHARE_PUBLIC_DIR, 'fonts', name);
    assert.equal(fs.existsSync(filePath), true, `Missing font ${name}`);
    const bytes = fs.readFileSync(filePath);
    assert.equal(
      bytes.subarray(0, 4).toString('ascii'),
      'wOF2',
      `${name} must be valid WOFF2`,
    );
    const meta = manifest.files[name];
    assert.ok(meta, `Missing manifest entry for ${name}`);
    assert.equal(bytes.length, meta.bytes, `${name} byte size mismatch`);
    if (name.startsWith('iosevka-')) {
      assert.ok(
        bytes.length <= 28 * 1024,
        `${name} exceeds 28 KiB budget (${bytes.length})`,
      );
    } else {
      assert.ok(
        bytes.length <= 25 * 1024,
        `${name} exceeds 25 KiB budget (${bytes.length})`,
      );
    }
  }

  const iosevkaBytes =
    (manifest.files['iosevka-regular-sub.v1.woff2']?.bytes ?? 0) +
    (manifest.files['iosevka-bold-sub.v1.woff2']?.bytes ?? 0);
  assert.ok(
    iosevkaBytes <= 50 * 1024,
    `EN poster font payload too large (${iosevkaBytes})`,
  );

  for (const lang of ['zh-Hans', 'zh-Hant', 'ja']) {
    const pairBytes =
      (manifest.files[`noto-${lang}-regular.v1.woff2`]?.bytes ?? 0) +
      (manifest.files[`noto-${lang}-bold.v1.woff2`]?.bytes ?? 0);
    assert.ok(
      iosevkaBytes + pairBytes <= 90 * 1024,
      `${lang} poster font payload too large (${iosevkaBytes + pairBytes})`,
    );
  }

  // Verify Iosevka covers printable ASCII + poster symbols.
  for (const weightName of ['regular', 'bold']) {
    const cpSet = new Set(
      manifest.files[`iosevka-${weightName}-sub.v1.woff2`]?.codepoints ?? [],
    );
    for (let cp = 0x20; cp <= 0x7e; cp++) {
      assert.equal(
        cpSet.has(cp),
        true,
        `Iosevka ${weightName} missing ASCII U+${cp.toString(16)}`,
      );
    }
    assert.equal(cpSet.has(0x00b7), true, 'Iosevka missing middle dot');
    assert.equal(cpSet.has(0x2026), true, 'Iosevka missing ellipsis');
  }

  // Verify each CJK poster font covers 100% of non-ASCII chars in the 38 ARB keys.
  const iosevkaSym = new Set([
    0x00a7, 0x00b7, 0x00d7, 0x2013, 0x2014, 0x2019, 0x2026, 0x2192, 0x2715,
  ]);
  for (const lang of ['zh-Hans', 'zh-Hant', 'ja'] as const) {
    const arbFile = LOCALE_ARB_FILES[lang];
    const arb = JSON.parse(
      fs.readFileSync(path.join(REPO_ROOT, 'lib', 'l10n', arbFile), 'utf8'),
    ) as Record<string, string>;
    const required = new Set<number>();
    for (const key of manifest.posterArbKeys) {
      const val = arb[key] ?? '';
      for (const ch of val) {
        const cp = ch.codePointAt(0) ?? 0;
        if (cp > 0x7f && !iosevkaSym.has(cp)) required.add(cp);
      }
    }
    for (const weightName of ['regular', 'bold']) {
      const cpSet = new Set(
        manifest.files[`noto-${lang}-${weightName}.v1.woff2`]?.codepoints ?? [],
      );
      for (const cp of required) {
        assert.equal(
          cpSet.has(cp),
          true,
          `noto-${lang}-${weightName} missing U+${cp.toString(16)} (${String.fromCodePoint(cp)})`,
        );
      }
    }
  }

  const headers = fs.readFileSync(
    path.join(SHARE_PUBLIC_DIR, '_headers'),
    'utf8',
  );
  assert.match(
    headers,
    /\/fonts\/\*\s+Cache-Control:\s*public,\s*max-age=31536000,\s*immutable/,
  );

  const html = fs.readFileSync(
    path.join(SHARE_PUBLIC_DIR, 'index.html'),
    'utf8',
  );
  assert.match(
    html,
    /<link\s+rel="preload"\s+as="font"\s+type="font\/woff2"\s+href="\/fonts\/iosevka-regular-sub\.v1\.woff2"\s+crossorigin>/,
  );
  assert.match(
    html,
    /<link\s+rel="preload"\s+as="font"\s+type="font\/woff2"\s+href="\/fonts\/iosevka-bold-sub\.v1\.woff2"\s+crossorigin>/,
  );
  assert.equal(
    /rel="preload"[^>]*noto-/.test(html),
    false,
    'CJK Noto fonts must be loaded on demand, not preloaded',
  );
});

test('drawTrackedText and drawWrappedText handle tracking, alignment, CJK/Latin wrapping, and truncation', () => {
  interface DrawCall {
    text: string;
    x: number;
    y: number;
  }
  function mockCtx() {
    const calls: DrawCall[] = [];
    return {
      calls,
      textAlign: 'left',
      measureText(s: string) {
        return { width: s.length * 10 };
      },
      fillText(text: string, x: number, y: number) {
        calls.push({ text, x, y });
      },
    };
  }

  // Left-aligned tracked text: 3 chars with 2px letterSpacing -> advances 12px each.
  const c1 = mockCtx();
  drawTrackedText(c1, 'ABC', 10, 50, 2, 100, 'left');
  assert.deepEqual(c1.calls, [
    { text: 'A', x: 10, y: 50 },
    { text: 'B', x: 22, y: 50 },
    { text: 'C', x: 34, y: 50 },
  ]);

  // Center-aligned tracked text: width = 2*10 + 2 = 22 -> startX = 100 - 11 = 89.
  const c2 = mockCtx();
  c2.textAlign = 'center';
  drawTrackedText(c2, 'AB', 100, 20, 2, 100, 'center');
  assert.deepEqual(c2.calls, [
    { text: 'A', x: 89, y: 20 },
    { text: 'B', x: 101, y: 20 },
  ]);
  assert.equal(c2.textAlign, 'center');

  // Latin word wrapping with maxLines: 2 and ellipsis overflow.
  const c3 = mockCtx();
  drawWrappedText(c3, 'Same callsigns and band conditions', 0, 10, 120, 9, 2);
  assert.equal(c3.calls.length, 2);
  assert.equal(c3.calls[0]?.text, 'Same');
  assert.equal(c3.calls[0]?.y, 10);
  assert.equal(c3.calls[1]?.y, 19);
  assert.ok(c3.calls[1]?.text.endsWith('…'));
  assert.ok((c3.calls[1]?.text.length ?? 99) * 10 <= 120);

  // CJK character wrapping across 2 lines without spaces (fits on 2 lines).
  const c4 = mockCtx();
  drawWrappedText(c4, '复现完全一致的呼号与波段条件', 5, 20, 80, 9, 2);
  assert.equal(c4.calls.length, 2);
  assert.equal(c4.calls[0]?.text, '复现完全一致的呼');
  assert.equal(c4.calls[1]?.text, '号与波段条件');

  // CJK overflow past 2 lines adds ellipsis on line 2.
  const c5 = mockCtx();
  drawWrappedText(c5, '复现完全一致的呼号与波段条件', 5, 20, 50, 9, 2);
  assert.equal(c5.calls.length, 2);
  assert.equal(c5.calls[0]?.text, '复现完全一');
  assert.ok(c5.calls[1]?.text.endsWith('…'));
  assert.ok((c5.calls[1]?.text.length ?? 99) * 10 <= 50);
});

const FIXTURE_CONTEST_SOURCE = `class ContestRegistry {
  static const all = <ContestDefinition>[
    // Retired: ObsoleteContest(),
    AlphaContest(),
    BetaContest(
      // Not a getter call, only a comment.
    ),
    GammaContest (),
  ];
}

class AlphaContest extends ContestDefinition {
  @override
  String get id => 'ALPHA';

  @override
  String get name => 'Alpha Contest';
}

class BetaContest extends ContestDefinition {
  @override
  String get id => 'BETA';

  @override
  String get name => 'Beta Contest';
}

class GammaContest extends ContestDefinition {
  @override
  String get id => 'GAMMA';

  @override
  String get name => 'Gamma Contest';
}
`;

const FIXTURE_ARB_KEYS = [
  ...Object.values(SHARED_STATIC_KEYS),
  ...Object.values(SHARED_TEMPLATE_KEYS),
  ...Object.values(SHARED_ENUM_KEYS).flatMap((group) => Object.values(group)),
];

// Minimal SSOT tree in a temp directory so CLI tests never touch the checkout.
function writeRepoFixture(
  options: { omitKey?: string; emptyKey?: string } = {},
): string {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ssb-share-i18n-'));
  const contestDir = path.join(root, 'lib', 'contest_type');
  fs.mkdirSync(contestDir, { recursive: true });
  fs.writeFileSync(
    path.join(contestDir, 'contest_definition.dart'),
    FIXTURE_CONTEST_SOURCE,
    'utf8',
  );

  const l10nDir = path.join(root, 'lib', 'l10n');
  fs.mkdirSync(l10nDir, { recursive: true });
  for (const arbFile of Object.values(LOCALE_ARB_FILES)) {
    const entries: Record<string, string> = {};
    for (const key of FIXTURE_ARB_KEYS) {
      if (key === options.omitKey) {
        continue;
      }
      entries[key] = key === options.emptyKey ? '' : `${key} value`;
    }
    fs.writeFileSync(
      path.join(l10nDir, arbFile),
      JSON.stringify(entries, null, 2),
      'utf8',
    );
  }
  return root;
}

test('parseContestNames skips comments and rejects malformed registries', () => {
  assert.deepEqual(plain(parseContestNames(FIXTURE_CONTEST_SOURCE)), {
    ALPHA: 'Alpha Contest',
    BETA: 'Beta Contest',
    GAMMA: 'Gamma Contest',
  });

  assert.throws(
    () => parseContestNames('class ContestRegistry {}'),
    /Could not locate ContestRegistry\.all in Dart source/,
  );
  assert.throws(
    () => parseContestNames('static const all = <ContestDefinition>[];'),
    /contains no ContestDefinition items/,
  );
  assert.throws(
    () => parseContestNames('static const all = <ContestDefinition>[Ghost()];'),
    /Could not find class definition for Ghost/,
  );
  assert.throws(
    () =>
      parseContestNames(
        'static const all = <ContestDefinition>[NoGetter()];\n' +
          "class NoGetter extends ContestDefinition {\n  String get id => 'NONE';\n}",
      ),
    /Missing id or name getter on ContestDefinition NoGetter/,
  );
});

test('buildSharedI18nData rejects missing and empty ARB values', () => {
  const missingRoot = writeRepoFixture({
    omitKey: SHARED_STATIC_KEYS.themeLight,
  });
  try {
    assert.throws(
      () => buildSharedI18nData(missingRoot),
      /Missing or invalid ARB key "shareThemeLight" in app_zh_Hans\.arb/,
    );
  } finally {
    fs.rmSync(missingRoot, { recursive: true, force: true });
  }

  const emptyRoot = writeRepoFixture({ emptyKey: 'modeRun' });
  try {
    assert.throws(
      () => buildSharedI18nData(emptyRoot),
      /Missing or invalid ARB key "modeRun" in app_zh_Hans\.arb/,
    );
  } finally {
    fs.rmSync(emptyRoot, { recursive: true, force: true });
  }
});

test('runSyncShareI18n covers check-only and write CLI paths', () => {
  const root = writeRepoFixture();
  const outPath = path.join(root, OUTPUT_REL_PATH);
  const logs: string[] = [];
  const errors: string[] = [];
  const log = (message: string) => logs.push(message);
  const error = (message: string) => errors.push(message);
  try {
    // 1. --check with no generated file: exit 1 and a "Missing" message.
    assert.equal(
      runSyncShareI18n({ checkOnly: true, repoRoot: root, log, error }),
      1,
    );
    assert.match(errors.at(-1) ?? '', /^Missing /);
    assert.equal(fs.existsSync(outPath), false);

    // 2. Default write mode: exit 0, "Generated" log, exact content on disk.
    assert.equal(runSyncShareI18n({ repoRoot: root, log, error }), 0);
    assert.match(logs.at(-1) ?? '', /^Generated /);
    assert.equal(
      fs.readFileSync(outPath, 'utf8'),
      generateSharedI18nSource(root),
    );

    // 3. --check against the freshly written file: exit 0 and "OK".
    assert.equal(
      runSyncShareI18n({ checkOnly: true, repoRoot: root, log, error }),
      0,
    );
    assert.match(logs.at(-1) ?? '', /^OK: /);

    // 4. --check after the file drifts: exit 1 and "Out-of-sync".
    fs.appendFileSync(outPath, '// drift\n', 'utf8');
    assert.equal(
      runSyncShareI18n({ checkOnly: true, repoRoot: root, log, error }),
      1,
    );
    assert.match(errors.at(-1) ?? '', /^Out-of-sync /);
  } finally {
    fs.rmSync(root, { recursive: true, force: true });
  }
});

const flushPoster = () => new Promise<void>((resolve) => setImmediate(resolve));

function mountPoster(legacy = false, logoMode: 'sync' | 'hold' = 'sync') {
  const vectors = loadVectors();
  const location = { hash: `#v1=${vectors[0].token}` };
  const fonts: PromiseWithResolvers<void>[] = [];
  const images: PromiseWithResolvers<void>[] = [];
  const ctxCalls: [PropertyKey, unknown[]][] = [];
  const timers = new Map<() => void, number>();
  const copied: string[] = [];
  let hashChange: () => void;
  let draws = 0;
  let pendingLogo: { ok: () => void; error: () => void } | null = null;
  const ctx = new Proxy(
    {
      measureText: () => ({ width: 10 }),
      createLinearGradient: () => ({ addColorStop() {} }),
    },
    {
      get: (target, key) => {
        const value = Reflect.get(target, key);
        if (value !== undefined) return value;
        return (...args: unknown[]) => {
          ctxCalls.push([key, args]);
        };
      },
    },
  );

  class ElementStub {
    children: ElementStub[] = [];
    attrs: Record<string, string> = {};
    className = '';
    textContent = '';
    hidden = false;
    src = '';
    click = () => {};
    get firstChild() {
      return this.children[0];
    }
    appendChild(child: ElementStub) {
      this.children.push(child);
    }
    removeChild(child: ElementStub) {
      this.children.splice(this.children.indexOf(child), 1);
    }
    insertBefore(child: ElementStub, before: ElementStub) {
      this.children.splice(this.children.indexOf(before), 0, child);
    }
    setAttribute(key: string, value: string) {
      this.attrs[key] = value;
      if (key === 'class') this.className = value;
      if (key === 'hidden') this.hidden = true;
    }
    removeAttribute(key: string) {
      if (key === 'src') this.src = '';
    }
    addEventListener(event: string, handler: () => void) {
      assert.equal(event, 'click');
      this.click = handler;
    }
    getContext() {
      return ctx;
    }
    toDataURL() {
      return `data:image/png;base64,${++draws}`;
    }
    all(): ElementStub[] {
      return [this, ...this.children.flatMap((c) => c.all())];
    }
  }
  const root = new ElementStub();
  const app = loadShareScripts({
    document: {
      documentElement: {},
      createElement: () => new ElementStub(),
      addEventListener() {},
      fonts: {
        load() {
          const pending = Promise.withResolvers<void>();
          fonts.push(pending);
          return pending.promise;
        },
      },
    },
    navigator: {
      language: 'en',
      userAgent: 'Desktop',
      clipboard: {
        async writeText(text: string) {
          copied.push(text);
        },
      },
    },
    window: {
      location,
      addEventListener(event: string, handler: () => void) {
        assert.equal(event, 'hashchange');
        hashChange = handler;
      },
    },
    Image: legacy
      ? class {
          onload: (() => void) | null = null;
          onerror: (() => void) | null = null;
          naturalWidth = 0;
          naturalHeight = 0;
          srcValue = '';
          get src() {
            return this.srcValue;
          }
          set src(url: string) {
            this.srcValue = url;
            if (url === '/logo_mark.png') {
              this.naturalWidth = 512;
              this.naturalHeight = 512;
              if (logoMode === 'hold') {
                pendingLogo = {
                  ok: () => this.onload?.(),
                  error: () => this.onerror?.(),
                };
              } else {
                this.onload?.();
              }
            } else if (legacy) {
              queueMicrotask(() => this.onload?.());
            }
          }
        }
      : class {
          onload: (() => void) | null = null;
          onerror: (() => void) | null = null;
          naturalWidth = 0;
          naturalHeight = 0;
          srcValue = '';
          get src() {
            return this.srcValue;
          }
          set src(url: string) {
            this.srcValue = url;
            if (url === '/logo_mark.png') {
              this.naturalWidth = 512;
              this.naturalHeight = 512;
              if (logoMode === 'hold') {
                pendingLogo = {
                  ok: () => this.onload?.(),
                  error: () => this.onerror?.(),
                };
              } else {
                this.onload?.();
              }
            } else if (legacy) {
              queueMicrotask(() => this.onload?.());
            }
          }
          decode() {
            const pending = Promise.withResolvers<void>();
            images.push(pending);
            return pending.promise;
          }
        },
    setTimeout(fn: () => void, ms: number) {
      timers.set(fn, ms);
      return fn;
    },
    clearTimeout(fn: () => void) {
      timers.delete(fn);
    },
  });
  app.mount(root);
  function find(name: string, index = 0) {
    const node = root
      .all()
      .filter((n) => n.className.split(' ').includes(name))[index];
    assert.ok(node, name);
    return node;
  }
  return {
    find,
    fonts,
    images,
    copied,
    ctxCalls,
    draws: () => draws,
    tick(ms = 0) {
      for (const [fn, delay] of timers)
        if (delay === ms) {
          timers.delete(fn);
          fn();
        }
    },
    async ready() {
      for (const font of fonts) font.resolve();
      await flushPoster();
    },
    async decode(index = images.length - 1) {
      images[index].resolve();
      await flushPoster();
    },
    deliverLogo(ok = true) {
      if (!pendingLogo) return false;
      if (ok) pendingLogo.ok();
      else pendingLogo.error();
      pendingLogo = null;
      return true;
    },
    navigate(index: number, mode = 'challenge') {
      location.hash = `#v1=${vectors[index]?.token ?? 'invalid'}&m=${mode}`;
      hashChange();
    },
  };
}

test('poster waits for decode, overlays old PNG and reuses cached language and theme', async () => {
  for (const lang of ['zh-Hans', 'zh-Hant', 'ja', 'en']) {
    assert.match(String(I18N[lang].posterLoading ?? ''), /\S/);
  }
  const page = mountPoster();
  const { find } = page;
  const img = find('poster-img'),
    stage = find('poster-stage'),
    loading = find('poster-loading');
  assert.ok(img.hidden);
  assert.equal(stage.attrs['aria-busy'], 'true');
  assert.equal(loading.hidden, false);
  assert.match(loading.className, /is-initial/);
  await page.ready();
  assert.ok(img.hidden);
  await page.decode();
  assert.equal(img.hidden, false);
  assert.ok(loading.hidden);
  assert.equal(stage.attrs['aria-busy'], 'false');
  const old = img.src;
  assert.match(old, /^data:image\/png/);
  find('lang-btn', 3).click();
  assert.equal(find('poster-img'), img);
  assert.equal(img.src, old);
  assert.match(loading.className, /is-overlay/);
  assert.equal(loading.hidden, false);
  assert.equal(find('poster-loading-text').textContent, '成績表を生成中…');
  await page.ready();
  assert.equal(img.src, old);
  await page.decode();
  assert.notEqual(img.src, old);
  find('lang-btn').click();
  assert.equal(img.src, old);
  assert.ok(loading.hidden);
  find('theme-btn').click();
  find('theme-btn').click();
  assert.equal(stage.attrs['data-poster-theme'], 'l');
  page.tick();
  await page.decode();
  find('theme-btn', 1).click();
  assert.equal(img.src, old);
  assert.ok(loading.hidden);
  assert.equal(page.draws(), 3);
});

test('poster waits for the logo mark and still draws when it cannot load', async () => {
  const held = mountPoster(false, 'hold');
  await held.ready();
  assert.equal(held.draws(), 0);
  assert.equal(held.deliverLogo(), true);
  held.tick();
  await held.decode();
  assert.equal(held.draws(), 1);
  assert.match(held.find('poster-img').src, /^data:image\/png/);
  assert.ok(
    held.ctxCalls.some(
      ([name, args]) =>
        name === 'drawImage' && args[1] === 21.33 && args[2] === 17.33,
    ),
  );

  const failed = mountPoster(false, 'hold');
  await failed.ready();
  assert.equal(failed.draws(), 0);
  assert.equal(failed.deliverLogo(false), true);
  failed.tick();
  await failed.decode();
  assert.equal(failed.draws(), 1);
  assert.match(failed.find('poster-img').src, /^data:image\/png/);
  assert.equal(
    failed.ctxCalls.some(([name]) => name === 'drawImage'),
    false,
  );
});

test('English reuses Iosevka and supersedes pending font and image callbacks', async () => {
  const page = mountPoster();
  await page.ready();
  await page.decode();
  const lang = (i: number) => page.find('lang-btn', i).click();
  lang(1);
  await page.ready();
  lang(3);
  const requests = page.fonts.length;
  lang(2);
  lang(2);
  assert.equal(page.fonts.length, requests);
  page.tick();
  await page.decode(2);
  const img = page.find('poster-img');
  const english = img.src;
  assert.equal(english, 'data:image/png;base64,3');
  await page.decode(1);
  await page.ready();
  assert.equal(img.src, english);
  assert.equal(page.draws(), 3);
  assert.ok(page.find('poster-loading').hidden);
});

test('timeout shows uncached fallback and silently upgrades after fonts arrive', async () => {
  const page = mountPoster();
  page.tick(2500);
  await page.decode();
  const img = page.find('poster-img'),
    fallback = img.src;
  assert.ok(fallback);
  assert.ok(page.find('poster-loading').hidden);
  await page.ready();
  assert.ok(page.find('poster-loading').hidden);
  await page.decode();
  assert.notEqual(img.src, fallback);
  assert.ok(page.find('poster-loading').hidden);
});

test('slow fallback decode cannot overwrite a final PNG', async () => {
  const page = mountPoster();
  page.tick(2500);
  await page.ready();
  await page.decode(1);
  await page.decode(0);
  assert.equal(page.find('poster-img').src, 'data:image/png;base64,2');
});

test('font rejection uses legacy image load and retries on revisit', async () => {
  const page = mountPoster(true);
  page.fonts[0].reject(new Error('blocked'));
  await flushPoster();
  assert.ok(page.find('poster-img').src);
  assert.ok(page.find('poster-loading').hidden);
  page.find('lang-btn', 2).click();
  page.find('lang-btn').click();
  assert.equal(page.find('poster-loading').hidden, false);
  await page.ready();
  assert.equal(page.draws(), 2);
});

test('copy only changes feedback and a new fragment clears previous results', async () => {
  const page = mountPoster();
  const { find } = page;
  await page.ready();
  await page.decode();
  const img = find('poster-img');
  find('btn-compact').click();
  await flushPoster();
  assert.equal(find('feedback').textContent, I18N['zh-Hans'].copiedReport);
  find('actions').children.at(-1)?.click();
  await flushPoster();
  assert.equal(find('feedback').textContent, I18N['zh-Hans'].copiedToken);
  assert.equal(page.copied[1], find('token-box').textContent);
  assert.equal(find('poster-img'), img);
  page.tick();
  assert.equal(page.draws(), 1);
  page.navigate(1, 'save');
  assert.equal(find('poster-img'), img);
  assert.ok(img.hidden);
  assert.equal(img.src, '');
  assert.ok(find('card').hidden);
  assert.equal(find('save-banner').hidden, false);
  assert.notEqual(find('token-box').textContent, page.copied[1]);
  page.navigate(0);
  assert.ok(img.hidden);
  page.tick();
  await page.decode();
  assert.equal(page.draws(), 2);
  page.navigate(-1);
  assert.ok(find('error-card'));
  page.navigate(0);
  assert.notEqual(find('poster-img'), img);
});
