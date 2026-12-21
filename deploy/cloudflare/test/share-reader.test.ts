import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import { deflateRawSync } from 'node:zlib';

const REPO_ROOT = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
  '..',
  '..',
);
const PUBLIC_DIR = path.join(
  REPO_ROOT,
  'deploy',
  'cloudflare',
  'share',
  'public',
);
const FIXTURES_DIR = path.join(REPO_ROOT, 'test', 'fixtures', 'share_protocol');

function loadProtocol() {
  const sandbox: Record<string, unknown> = {
    TextDecoder,
    TextEncoder,
    Uint8Array,
    Int32Array,
    DataView,
    Buffer,
    atob,
    console,
  };
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  for (const name of [
    'protocol.generated.js',
    'inflate.js',
    'share_protocol.js',
  ]) {
    const source = fs.readFileSync(path.join(PUBLIC_DIR, name), 'utf8');
    vm.runInContext(source, sandbox, { filename: name });
  }
  return sandbox.SSBShareProtocol as {
    readToken(
      token: string,
      options?: Record<string, unknown>,
    ): Record<string, unknown>;
    readUrl(url: string): Record<string, unknown>;
    readLegacy(
      raw: Record<string, unknown>,
      options?: Record<string, unknown>,
    ): Record<string, unknown>;
    readText(
      text: string,
      options?: Record<string, unknown>,
    ): Record<string, unknown>;
    readPaste(
      text: string,
      options?: Record<string, unknown>,
    ): Record<string, unknown>;
    checkCarrier(carrier: string, tokenChars: number): Record<string, unknown>;
    diagJson(diag: Record<string, unknown>): Record<string, unknown>;
  };
}

function plain<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

function fixture(name: string): Record<string, unknown> {
  return JSON.parse(
    fs.readFileSync(path.join(FIXTURES_DIR, name), 'utf8'),
  ) as Record<string, unknown>;
}

const protocol = loadProtocol();

for (const file of ['samples.json', 'mutations.json']) {
  const data = fixture(file);
  const cases = (file === 'samples.json' ? data.samples : data.cases) as Array<
    Record<string, unknown>
  >;
  for (const item of cases) {
    test(`${file}: ${String(item.id)}`, () => {
      const expected = item.expected as Record<string, unknown>;
      const result = plain(protocol.readToken(String(item.token)));
      const diagnostics = plain(
        (result.diagnostics as Array<Record<string, unknown>>).map(
          protocol.diagJson,
        ),
      );
      assert.deepEqual(diagnostics, expected.diagnostics);
      assert.deepEqual(result.parse, expected.parse);
      assert.deepEqual(result.operations, expected.operations);
      assert.equal(result.canForward, expected.canForward);
      assert.deepEqual(result.phase1, expected.phase1);
      if (expected.display) {
        const display = result.display as Record<string, unknown>;
        for (const [key, value] of Object.entries(
          expected.display as Record<string, unknown>,
        )) {
          assert.deepEqual(display[key], value, key);
        }
      }
    });
  }
}

const historyData = fixture('history.json');
for (const item of historyData.cases as Array<Record<string, unknown>>) {
  test(`history: ${String(item.id)}`, () => {
    const result = plain(
      protocol.readLegacy(
        JSON.parse(String(item.rawJson)) as Record<string, unknown>,
        { markerVersion: item.format, behaviorId: item.behaviorId },
      ),
    );
    const expected = item.expected as Record<string, unknown>;
    const legacy = result.legacy as Record<string, unknown>;
    assert.equal(legacy.conclusion, expected.conclusion);
    assert.equal(legacy.readable, expected.readable);
    assert.equal(legacy.executable, expected.executable);
    assert.deepEqual(legacy.missing, expected.missing);
    assert.equal(
      (result.diagnostics as Array<Record<string, unknown>>)[0].reason,
      expected.reason,
    );
  });
}

const strictData = fixture('strict_inputs.json');
for (const item of strictData.cases as Array<Record<string, unknown>>) {
  const kind = String(item.kind);
  if (!['token', 'url', 'text', 'carrier'].includes(kind)) continue;
  test(`strict: ${String(item.id)}`, () => {
    const input = item.input as Record<string, unknown>;
    const expected = item.expected as Record<string, unknown>;
    if (kind === 'carrier') {
      const verdict = plain(
        protocol.checkCarrier(String(input.carrier), Number(input.tokenChars)),
      );
      assert.equal(verdict.forwardable, expected.forwardable);
      const diagnostic = verdict.diagnostic as Record<string, unknown> | null;
      if (expected.reason === 'none') {
        assert.equal(diagnostic, null);
      } else {
        assert.equal(diagnostic?.reason, expected.reason);
        assert.equal(diagnostic?.path, expected.minimalErrorScope);
        assert.deepEqual(
          diagnostic?.affectedOperations,
          expected.affectedOperations,
        );
      }
      return;
    }
    let result: Record<string, unknown>;
    if (kind === 'token') {
      result = plain(
        input.text
          ? protocol.readText(String(input.text))
          : protocol.readToken(String(input.token), {
              markerVersion: input.marker,
            }),
      );
    } else if (kind === 'url') {
      result = plain(protocol.readUrl(String(input.url)));
    } else {
      result = plain(protocol.readText(String(input.text)));
    }
    if (expected.reason === 'none') {
      assert.deepEqual(result.diagnostics, []);
      return;
    }
    const diagnostic = plain(
      protocol.diagJson(
        (result.diagnostics as Array<Record<string, unknown>>)[0],
      ),
    );
    assert.equal(diagnostic.reason, expected.reason);
    assert.equal(diagnostic.path, expected.minimalErrorScope);
    assert.deepEqual(
      diagnostic.affectedOperations,
      expected.affectedOperations,
    );
    assert.equal(result.canForward, expected.forwardable);
  });
}

function tokenForRawJson(raw: string): string {
  return deflateRawSync(Buffer.from(raw, 'utf8')).toString('base64url');
}

function diagnosticsOf(result: Record<string, unknown>) {
  return (result.diagnostics as Array<Record<string, unknown>>).map((diag) =>
    plain(protocol.diagJson(diag)),
  );
}

test('boundary: json size accepts 2048 bytes and rejects 2049 bytes', () => {
  const base = '{"e":[{"t":"o","d":{"cs":"A"}}]}';
  const accepted = tokenForRawJson(base + ' '.repeat(2048 - base.length));
  const acceptedResult = plain(protocol.readToken(accepted));
  assert.equal(acceptedResult.format, 'new');
  assert.equal(
    diagnosticsOf(acceptedResult).some((d) => d.reason === 'limit'),
    false,
  );

  const over = tokenForRawJson(base + ' '.repeat(2049 - base.length));
  const rejected = plain(protocol.readToken(over));
  assert.equal(rejected.format, 'unreadable');
  const diagnostics = diagnosticsOf(rejected);
  assert.equal(diagnostics.length, 1);
  assert.equal(diagnostics[0].reason, 'limit');
  assert.equal(diagnostics[0].path, '/');
  assert.equal(rejected.canForward, false);
});

test('boundary: json container depth accepts 12 and rejects 13', () => {
  const nested = (arrays: number) =>
    `{"e":[{"t":"o","d":{"cs":"A"},"x":${'['.repeat(arrays)}0${']'.repeat(arrays)}}]}`;
  const accepted = plain(protocol.readToken(tokenForRawJson(nested(9))));
  assert.equal(accepted.format, 'new');
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(nested(10))));
  assert.equal(rejected.format, 'unreadable');
  const diagnostics = diagnosticsOf(rejected);
  assert.equal(diagnostics.length, 1);
  assert.equal(diagnostics[0].reason, 'limit');
  assert.equal(rejected.canForward, false);
});

test('boundary: element depth accepts 4 and rejects 5', () => {
  const chain = (depth: number) => {
    let node = '{"t":"xk","d":{}}';
    for (let index = 1; index < depth; index++) {
      node = `{"t":"xk","d":{},"e":[${node}]}`;
    }
    return `{"e":[${node}]}`;
  };
  const accepted = plain(protocol.readToken(tokenForRawJson(chain(4))));
  assert.equal(accepted.format, 'new');
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(chain(5))));
  assert.equal(rejected.format, 'unreadable');
  const diagnostics = diagnosticsOf(rejected);
  assert.equal(diagnostics.length, 1);
  assert.equal(diagnostics[0].reason, 'limit');
  assert.equal(rejected.canForward, false);
});

test('boundary: element count accepts 32 and rejects 33', () => {
  const raw = (count: number) =>
    `{"e":[${Array.from({ length: count }, () => '{"t":"o","d":{"cs":"A"}}').join(',')}]}`;
  const accepted = plain(protocol.readToken(tokenForRawJson(raw(32))));
  assert.equal(accepted.format, 'new');
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(raw(33))));
  assert.equal(rejected.format, 'unreadable');
  const diagnostics = diagnosticsOf(rejected);
  assert.equal(diagnostics.length, 1);
  assert.equal(diagnostics[0].reason, 'limit');
  assert.equal(rejected.canForward, false);
});

test('boundary: string bytes accept 128 and reject 129 at the field', () => {
  const raw = (length: number) =>
    `{"e":[{"t":"v","d":{"sc":1,"q":1,"ok":1,"es":60,"av":"${'A'.repeat(length)}"}}]}`;
  const accepted = plain(protocol.readToken(tokenForRawJson(raw(128))));
  assert.equal(
    diagnosticsOf(accepted).some(
      (d) => d.reason === 'limit' && d.path === '/e/0/d/av',
    ),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(raw(129))));
  const limit = diagnosticsOf(rejected).find(
    (d) => d.reason === 'limit' && d.path === '/e/0/d/av',
  );
  assert.deepEqual(limit?.affectedOperations, ['view']);
  assert.equal(rejected.canForward, true);
});

test('boundary: object keys accept 32 bytes and reject 33 bytes', () => {
  const atMax = `{"e":[{"t":"o","d":{"cs":"A"}}],"${'k'.repeat(32)}":1}`;
  const accepted = plain(protocol.readToken(tokenForRawJson(atMax)));
  assert.equal(accepted.format, 'new');
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const over = `{"e":[{"t":"o","d":{"cs":"A"}}],"${'k'.repeat(33)}":1}`;
  const rejected = plain(protocol.readToken(tokenForRawJson(over)));
  assert.equal(rejected.format, 'unreadable');
  const diagnostics = diagnosticsOf(rejected);
  assert.equal(diagnostics.length, 1);
  assert.equal(diagnostics[0].reason, 'limit');
  assert.equal(diagnostics[0].path, '/');
  assert.equal(rejected.canForward, false);
});

const caps = (count: number) =>
  Array.from({ length: count }, (_, index) => `"cap${index}"`).join(',');

test('boundary: requirement lists accept 8 per operation and reject 9', () => {
  const raw = (count: number) =>
    `{"e":[{"t":"r","d":{"sc":1,"q":1,"ok":1,"ce":0,"ee":0,"es":60,"ts":1796908800}},` +
    `{"t":"s","d":{"c":"CQ-WPX","m":"pileup","a":"us","ph":"mixed","dm":15}},` +
    `{"t":"d","d":{"id":"standard","m":"pileup","pv":1,"b":{"schema":1,"map":1,"dsp":1,"rng":1,"bed":1,"time":1}}},` +
    `{"t":"c","d":{"qs":77,"as":88,"gv":2,"pf":"practice","pool":"pool1","audio":"voice1","rules":"rules1"},"req":{"c":[${caps(count)}]}}]}`;
  const accepted = plain(protocol.readToken(tokenForRawJson(raw(8))));
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(raw(9))));
  const limit = diagnosticsOf(rejected).find((d) => d.reason === 'limit');
  assert.equal(limit?.path, '/e/3/req/c/8');
  assert.deepEqual(limit?.affectedOperations, ['c']);
  assert.equal(rejected.canForward, true);
});

test('boundary: global requirement count accepts 32 and rejects 33', () => {
  const raw = (over: boolean) => {
    const extra = over ? `,"c":[${caps(8)},"cap8"]` : '';
    return (
      `{"e":[` +
      `{"t":"r","d":{"sc":1,"q":1,"ok":1,"ce":0,"ee":0,"es":60,"ts":1796908800},"req":{"c":[${caps(8)}]}},` +
      `{"t":"s","d":{"c":"CQ-WPX","m":"pileup","a":"us","ph":"mixed","dm":15},"req":{"c":[${caps(8)}]}},` +
      `{"t":"d","d":{"id":"standard","m":"pileup","pv":1,"b":{"schema":1,"map":1,"dsp":1,"rng":1,"bed":1,"time":1}},"req":{"c":[${caps(8)}]}},` +
      `{"t":"c","d":{"qs":77,"as":88,"gv":2,"pf":"practice","pool":"pool1","audio":"voice1","rules":"rules1"},"req":{"c":[${caps(8)}]${extra}}}` +
      `]}`
    );
  };
  const accepted = plain(protocol.readToken(tokenForRawJson(raw(false))));
  assert.equal(
    diagnosticsOf(accepted).some((d) => d.reason === 'limit'),
    false,
  );

  const rejected = plain(protocol.readToken(tokenForRawJson(raw(true))));
  const limit = diagnosticsOf(rejected).find((d) => d.reason === 'limit');
  assert.equal(limit?.path, '/');
  assert.deepEqual(limit?.affectedOperations, ['c']);
  assert.equal(rejected.canForward, true);
});

test('boundary: paste accepts 65536 bytes with 16 candidates', () => {
  const samples = fixture('samples.json').samples as Array<
    Record<string, unknown>
  >;
  const token = String(samples[0].token);
  const candidates = [
    `SSB-SHARE:${token}`,
    ...Array.from({ length: 15 }, (_, index) => `SSB-SHARE:bad${index}`),
  ].join(' ');
  const padded = candidates + ' '.repeat(65536 - candidates.length);
  assert.equal(Buffer.byteLength(padded, 'utf8'), 65536);
  const result = plain(protocol.readPaste(padded));
  assert.equal(result.format, 'new');
  assert.equal(
    diagnosticsOf(result).some((d) => d.reason === 'limit'),
    false,
  );
});
