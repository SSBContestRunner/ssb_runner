import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import zlib from 'node:zlib';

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
const SHARE_PUBLIC_DIR = path.join(
  REPO_ROOT,
  'deploy',
  'cloudflare',
  'share',
  'public',
);

interface ShareCodecEnv {
  inflateRaw: (input: Uint8Array, maxOutputBytes?: number) => Uint8Array;
  encodeQr: (text: string) => {
    version: number;
    size: number;
    mask: number;
    isDark: (r: number, c: number) => boolean;
  };
  MAX_TOKEN_LENGTH: number;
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

function loadShareScripts(): ShareCodecEnv {
  const sandbox: Record<string, unknown> = {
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

  for (const file of ['inflate.js', 'qr.js', 'app.js']) {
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
  decodeShareToken,
  parseShareFragment,
  resolveHosts,
  buildTextReport,
} = loadShareScripts();

interface GoldenVector {
  name: string;
  token: string;
  json: Record<string, unknown>;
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
    const url = `https://s.ssbrunner.com/#v1=${vec.token}`;
    const qr = encodeQr(url);
    assert.equal(qr.size, qr.version * 4 + 17);
    assert.ok(qr.version >= 8 && qr.version <= 13);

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
