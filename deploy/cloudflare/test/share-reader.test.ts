import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';

const REPO_ROOT = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
  '..',
  '..',
);
const PUBLIC_DIR = path.join(REPO_ROOT, 'deploy', 'cloudflare', 'share', 'public');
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
    readToken(token: string, options?: Record<string, unknown>): Record<string, unknown>;
    readUrl(url: string): Record<string, unknown>;
    readLegacy(raw: Record<string, unknown>, options?: Record<string, unknown>): Record<string, unknown>;
    readText(text: string, options?: Record<string, unknown>): Record<string, unknown>;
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
    assert.equal((result.diagnostics as Array<Record<string, unknown>>)[0].reason, expected.reason);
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
