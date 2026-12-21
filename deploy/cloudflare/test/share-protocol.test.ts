import assert from 'node:assert/strict';
import crypto from 'node:crypto';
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
const SHARE_PUBLIC_DIR = path.join(
  REPO_ROOT,
  'deploy',
  'cloudflare',
  'share',
  'public',
);
const FIXTURES_DIR = path.join(REPO_ROOT, 'test', 'fixtures', 'share_protocol');
const REGISTRY_PATH = path.join(
  REPO_ROOT,
  'protocol',
  'share',
  'registry.json',
);
const RELEASE_PATH = path.join(
  REPO_ROOT,
  'protocol',
  'share',
  'releases',
  'protocol-1.json',
);
const DEPENDENCIES_PATH = path.join(
  REPO_ROOT,
  'protocol',
  'share',
  'releases',
  'protocol-1-dependencies.json',
);
const SAMPLES_PATH = path.join(FIXTURES_DIR, 'samples.json');
const FIXED_SAMPLE_A_TOKEN =
  'LcoxDoAgEADBv2xNcVgg3FeMFVJZGIXuwt-9GKtJNms0dDMGykPgQI1e0SgSuNElcJ0f1U9v7aejyR1uXEsqkrPInPt8AQ';
const ALL_EFFECT_TYPE_IDS = [
  'qsb',
  'off',
  'var',
  'qrn',
  'beat',
  'cw',
  'rtty',
  'speech',
  'adj',
  'leak',
  'spl',
  'vol',
  'spd',
  'tone',
  'freq',
];
const ALL_OPERATIONS = ['view', 'forward', 'savePoster', 'd', 's', 'c'];

function readJson(filePath) {
  return JSON.parse(fs.readFileSync(filePath, 'utf8'));
}

function sha256(data) {
  return crypto.createHash('sha256').update(data).digest('hex');
}

function loadGeneratedProtocol() {
  const source = fs.readFileSync(
    path.join(SHARE_PUBLIC_DIR, 'protocol.generated.js'),
    'utf8',
  );
  const sandbox = { module: { exports: {} }, exports: {} };
  vm.runInNewContext(source, sandbox, { filename: 'protocol.generated.js' });
  return JSON.parse(JSON.stringify(sandbox.module.exports));
}

function decodeTokenBytes(token) {
  const padded = token + '='.repeat((4 - (token.length % 4)) % 4);
  return Buffer.from(padded, 'base64url');
}

function decodeTokenJson(token) {
  return zlib.inflateRawSync(decodeTokenBytes(token)).toString('utf8');
}

function stripKeys(value, keys) {
  if (Array.isArray(value)) {
    return value.map((item) => stripKeys(item, keys));
  }
  if (value !== null && typeof value === 'object') {
    return Object.fromEntries(
      Object.entries(value)
        .filter(([key]) => !keys.has(key))
        .map(([key, item]) => [key, stripKeys(item, keys)]),
    );
  }
  return value;
}

test('generated protocol mirror matches the registry contract', () => {
  const registry = readJson(REGISTRY_PATH);
  const generated = loadGeneratedProtocol();

  assert.equal(generated.registryVersion, 1);
  assert.equal(generated.registryVersion, registry.registryVersion);

  const expected = structuredClone(registry);
  expected.types = stripKeys(expected.types, new Set(['sampleIds']));
  expected.behaviorProfiles = stripKeys(
    expected.behaviorProfiles,
    new Set(['sourceDependencies']),
  );
  const publicKeys = [
    'protocol',
    'types',
    'fields',
    'operations',
    'capabilities',
    'resources',
    'behaviorProfiles',
    'legacy',
  ];
  const comparable = structuredClone(generated);
  delete comparable.domain;
  delete comparable.registryVersion;
  assert.deepEqual(Object.keys(comparable).sort(), [...publicKeys].sort());
  for (const key of publicKeys) {
    assert.deepEqual(comparable[key], expected[key], key);
  }

  assert.deepEqual(generated.domain.contests, [
    'CQ-WPX',
    'CQ-WW-SSB',
    'ARRL-DX',
    'IARU-HF',
    'JIDX-SSB',
  ]);
  assert.deepEqual(generated.domain.modes, [
    'run',
    'search-and-pounce',
    'pileup',
  ]);
  assert.deepEqual(
    generated.domain.accents.map((entry) => entry.id),
    ['auto', 'us', 'uk', 'jp', 'ru', 'in', 'cn'],
  );
  assert.deepEqual(generated.domain.phonics, ['standard', 'location', 'mixed']);
  assert.equal(generated.domain.myAudioAccentDir, 'Global');
  assert.equal(generated.domain.defaultAccentDir, 'US');

  const presetById = Object.fromEntries(
    generated.domain.difficulty.presets.map((preset) => [preset.id, preset]),
  );
  assert.deepEqual(Object.keys(presetById), [
    'beginner',
    'standard',
    'advanced',
  ]);
  assert.equal(presetById.beginner.speed, 100);
  assert.equal(presetById.beginner.snr, 20);
  assert.equal(presetById.standard.speed, 108);
  assert.equal(presetById.standard.snr, 10);
  assert.equal(presetById.standard.qsb, 2);
  assert.equal(presetById.standard.rtty, 0);
  assert.equal(presetById.advanced.speed, 118);
  assert.equal(presetById.advanced.snr, 3);
  assert.equal(presetById.advanced.stations, 4);
  assert.equal(presetById.advanced.freq, 2);
  assert.equal(presetById.advanced.version, 1);

  for (const type of generated.types) {
    assert.match(type.handlers.dart, /^ShareProtocol.+Reader$/);
    assert.match(type.handlers.js, /^shareProtocolRead/);
  }

  const typeIds = generated.types.map((entry) => entry.id);
  assert.equal(generated.types.length, 22);
  assert.deepEqual(
    generated.types
      .filter((entry) => entry.parentPath === '/e')
      .map((entry) => entry.id)
      .sort(),
    ['c', 'd', 'o', 'p', 'r', 's', 'v'],
  );
  for (const effectId of ALL_EFFECT_TYPE_IDS) {
    assert.ok(typeIds.includes(effectId), `missing effect ${effectId}`);
    const effect = generated.types.find((entry) => entry.id === effectId);
    assert.equal(effect.parentPath, '/e/*/e');
  }

  assert.equal(generated.resources.length, 115);
  assert.deepEqual(
    generated.resources.map((entry) => entry.id).sort(),
    generated.resources.map((entry) => entry.id).sort(),
  );
  for (const category of ['pool', 'audio', 'rules']) {
    const ids = generated.resources
      .filter((entry) => entry.category === category)
      .map((entry) => entry.id);
    assert.ok(ids.length > 0);
    assert.equal(new Set(ids).size, ids.length);
  }
  assert.equal(
    generated.resources.filter((entry) => entry.category === 'pool').length,
    5,
  );
  assert.equal(
    generated.resources.filter((entry) => entry.category === 'audio').length,
    105,
  );
  assert.equal(
    generated.resources.filter((entry) => entry.category === 'rules').length,
    5,
  );
  assert.deepEqual(generated.legacy.executionAllowlist, []);
});

test('generated manifest and release files are internally consistent', () => {
  const manifest = readJson(
    path.join(SHARE_PUBLIC_DIR, 'protocol-manifest.json'),
  );
  const registryBytes = fs.readFileSync(REGISTRY_PATH);
  const registry = JSON.parse(registryBytes.toString('utf8'));
  const release = readJson(RELEASE_PATH);
  const dependencies = readJson(DEPENDENCIES_PATH);

  assert.equal(manifest.manifestVersion, 1);
  assert.equal(manifest.registryVersion, 1);
  assert.equal(manifest.releaseId, 'protocol-1');
  assert.equal(
    manifest.protocolData.path,
    'protocol.generated.js',
    'protocol data artifact path must stay stable',
  );
  assert.equal(
    manifest.protocolData.sha256,
    sha256(
      fs.readFileSync(path.join(SHARE_PUBLIC_DIR, 'protocol.generated.js')),
    ),
  );
  assert.equal(
    manifest.indexHtml.sha256,
    sha256(
      fs.readFileSync(path.join(SHARE_PUBLIC_DIR, 'index.html')),
      'index.html hash must match checked-in HTML',
    ),
  );
  assert.ok(manifest.indexHtml.scriptSrcs.includes('/protocol.generated.js'));
  for (const script of manifest.scripts) {
    assert.equal(
      script.sha256,
      sha256(fs.readFileSync(path.join(SHARE_PUBLIC_DIR, script.path))),
      `script digest mismatch for ${script.path}`,
    );
  }

  assert.equal(release.releaseSchema, 1);
  assert.equal(release.registryVersion, 1);
  assert.equal(release.releaseId, 'protocol-1');
  assert.equal(release.registryDigest, sha256(registryBytes));
  assert.equal(release.resources.length, registry.resources.length);
  assert.equal(release.legacy.baselineCommit, registry.legacy.baselineCommit);
  assert.deepEqual(release.legacy.executionAllowlist, []);
  assert.equal(
    release.dependencies.path,
    'protocol/share/releases/protocol-1-dependencies.json',
  );
  assert.equal(
    release.dependencies.sha256,
    sha256(fs.readFileSync(DEPENDENCIES_PATH)),
  );
  assert.equal(dependencies.releaseId, 'protocol-1');
  assert.equal(dependencies.hashAlgorithm, 'sha256');
  assert.equal(
    Object.keys(dependencies.resources).length,
    release.resources.length,
  );
  for (const resource of release.resources) {
    const lines = dependencies.resources[resource.id];
    assert.ok(Array.isArray(lines), `missing dependencies for ${resource.id}`);
    assert.equal(resource.dependencyCount, lines.length);
    assert.ok(lines.length > 0);
    const sorted = [...lines].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
    assert.deepEqual(lines, sorted);
    for (const line of lines) {
      assert.match(line, /^[^\t]+\t[0-9a-f]{64}$/);
    }
    const recomputed = sha256(
      lines.map((line) => `${line}\n`).join(''),
      'utf8',
    );
    assert.equal(resource.digest, recomputed);
    assert.equal(
      resource.digest,
      registry.resources.find((entry) => entry.id === resource.id).digest,
    );
  }

  for (const label of ['protocol.generated.js', 'protocol-manifest.json']) {
    const source = fs.readFileSync(path.join(SHARE_PUBLIC_DIR, label), 'utf8');
    assert.ok(!source.includes(REPO_ROOT));
    assert.ok(!source.includes('/Users/'));
  }
  const releaseText = fs.readFileSync(RELEASE_PATH, 'utf8');
  assert.ok(!releaseText.includes(REPO_ROOT));
  assert.ok(!releaseText.includes('/Users/'));
});

test('sample fixtures round-trip tokens and preserve measurements', () => {
  const fixtures = readJson(SAMPLES_PATH);
  const environments = readJson(path.join(FIXTURES_DIR, 'environments.json'));
  const registry = readJson(REGISTRY_PATH);
  const environment = environments.environments.find(
    (entry) => entry.id === fixtures.environment,
  );
  assert.ok(environment);

  assert.deepEqual(
    fixtures.samples.map((sample) => sample.id),
    ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I'],
  );
  for (const sample of fixtures.samples) {
    assert.equal(decodeTokenJson(sample.token), sample.rawJson);
    const decodedBytes = decodeTokenBytes(sample.token);
    assert.deepEqual(sample.measurements, {
      jsonBytes: Buffer.byteLength(sample.rawJson, 'utf8'),
      rawDeflateBytes: decodedBytes.length,
      tokenChars: sample.token.length,
      saveLinkBytes: 34 + sample.token.length,
    });
    assert.equal(sample.url, `https://s.ssbrunner.com/#s=${sample.token}`);
    assert.equal(
      sample.saveUrl,
      `https://s.ssbrunner.com/#s=${sample.token}&m=save`,
    );
    assert.equal(sample.expected.canForward, true);
    for (const operation of ALL_OPERATIONS) {
      assert.ok(
        [
          'not_applicable',
          'available',
          'upgrade_required',
          'legacy_missing',
          'retired',
          'data_error',
          'resource_unavailable',
          'carrier_limit',
        ].includes(sample.expected.operations[operation]),
        `${sample.id}.${operation}`,
      );
    }
    for (const diagnostic of sample.expected.diagnostics) {
      assert.ok(diagnostic.path.startsWith('/'));
      assert.ok(registry.protocol.reasonCodes.includes(diagnostic.reason));
    }
  }

  const sampleA = fixtures.samples[0];
  assert.equal(sampleA.token, FIXED_SAMPLE_A_TOKEN);
  assert.equal(
    sampleA.url,
    `https://s.ssbrunner.com/#s=${FIXED_SAMPLE_A_TOKEN}`,
  );
  assert.equal(sampleA.expected.display.accuracy, 1);
  assert.equal(sampleA.expected.display.ratePerHour, 120);

  const sampleF = fixtures.samples.find((sample) => sample.id === 'F');
  assert.deepEqual(sampleF.expected.diagnostics[0].path, '/e/1');
  assert.equal(sampleF.expected.diagnostics[0].reason, 'unknown_type');
  assert.equal(sampleF.expected.operations.c, 'available');

  const sampleG = fixtures.samples.find((sample) => sample.id === 'G');
  assert.equal(sampleG.expected.operations.c, 'upgrade_required');
  assert.equal(sampleG.expected.diagnostics[0].reason, 'capability');

  const sampleH = fixtures.samples.find((sample) => sample.id === 'H');
  assert.equal(sampleH.expected.diagnostics[0].path, '/e/2/e/14');
  assert.equal(sampleH.expected.operations.c, 'upgrade_required');

  const sampleI = fixtures.samples.find((sample) => sample.id === 'I');
  assert.equal(sampleI.expected.operations.c, 'available');
  assert.equal(sampleI.expected.carrier.saveTokenHeadroom, 37);
  assert.equal(824 - sampleI.token.length, 37);
});

test('mutation fixtures keep valid envelopes and expected errors', () => {
  const fixtures = readJson(path.join(FIXTURES_DIR, 'mutations.json'));
  const registry = readJson(REGISTRY_PATH);
  assert.ok(fixtures.cases.length >= 15);
  const mutationIds = new Set();
  for (const item of fixtures.cases) {
    assert.ok(!mutationIds.has(item.id), `duplicate mutation id ${item.id}`);
    mutationIds.add(item.id);
    assert.equal(decodeTokenJson(item.token), item.mutatedRawJson);
    const decodedBytes = decodeTokenBytes(item.token);
    assert.deepEqual(item.measurements, {
      jsonBytes: Buffer.byteLength(item.mutatedRawJson, 'utf8'),
      rawDeflateBytes: decodedBytes.length,
      tokenChars: item.token.length,
      saveLinkBytes: 34 + item.token.length,
    });
    assert.equal(item.expected.canForward, true);
    assert.ok(
      ['supported', 'partially_supported', 'unsupported', 'invalid'].includes(
        item.expected.parse.summary,
      ),
    );
    for (const diagnostic of item.expected.diagnostics) {
      assert.ok(diagnostic.path.startsWith('/'));
      assert.ok(
        registry.protocol.reasonCodes.includes(diagnostic.reason),
        `unknown reason ${diagnostic.reason}`,
      );
    }
  }
  const byId = Object.fromEntries(
    fixtures.cases.map((item) => [item.id, item]),
  );
  assert.equal(
    byId['C-mode-conflict'].expected.diagnostics[0].reason,
    'conflict',
  );
  assert.equal(byId['C-delete-c-gv'].expected.diagnostics[0].reason, 'missing');
  assert.equal(
    byId['C-add-unknown-c-param'].expected.operations.c,
    'upgrade_required',
  );
  assert.equal(byId['C-unknown-gv'].expected.operations.c, 'upgrade_required');
  assert.equal(
    byId['D-fp-bitflip'].expected.diagnostics[0].reason,
    'fingerprint',
  );
  assert.equal(byId['D-unknown-dsp'].expected.operations.c, 'upgrade_required');
  assert.deepEqual(
    byId['H-qsb-level-4'].expected.diagnostics.map((entry) => entry.reason),
    ['range', 'unknown_type'],
  );
  assert.equal(byId['E-versus-ok-gt-q'].expected.display.versusVisible, false);
  assert.equal(
    byId['E-versus-ok-gt-q'].expected.display.nextChallengeTargetScore,
    4321,
  );
  const privacy = byId['E-rebuild-without-identity'];
  for (const hidden of ['BA4YYY', 'JA1ABC']) {
    assert.ok(!privacy.mutatedRawJson.includes(hidden));
    assert.ok(!privacy.token.includes(hidden));
  }
  assert.equal(
    byId['G-unknown-rules-without-req'].expected.operations.c,
    'upgrade_required',
  );
  assert.equal(
    byId['C-unknown-root-key'].expected.operations.c,
    'upgrade_required',
  );
});

test('strict input fixtures cover lexer, envelope and boundary failures', () => {
  const fixtures = readJson(path.join(FIXTURES_DIR, 'strict_inputs.json'));
  const registry = readJson(REGISTRY_PATH);
  const ids = new Set();
  for (const item of fixtures.cases) {
    assert.ok(!ids.has(item.id), `duplicate strict input id ${item.id}`);
    ids.add(item.id);
    assert.ok(item.kind.length > 0);
    assert.equal(typeof item.input, 'object');
    const expected = item.expected;
    assert.equal(typeof expected.forwardable, 'boolean');
    if (expected.reason !== 'none') {
      assert.ok(
        registry.protocol.reasonCodes.includes(expected.reason),
        `unknown reason ${expected.reason}`,
      );
      assert.ok(expected.minimalErrorScope.startsWith('/'));
    } else {
      assert.ok(
        expected.minimalErrorScope === '' ||
          expected.minimalErrorScope.startsWith('/'),
      );
      assert.equal(expected.forwardable, true);
    }
    for (const operation of expected.affectedOperations) {
      assert.ok(ALL_OPERATIONS.includes(operation));
    }
  }

  const byId = Object.fromEntries(
    fixtures.cases.map((item) => [item.id, item]),
  );
  assert.equal(
    byId['escaped-duplicate-element-key'].expected.reason,
    'duplicate',
  );
  assert.equal(byId['negative-zero-integer'].expected.reason, 'malformed');
  assert.equal(byId['integer-exponent'].expected.reason, 'malformed');
  assert.equal(byId['unpaired-surrogate-string'].expected.reason, 'malformed');
  assert.equal(
    byId['noncanonical-base64url-trailing-bits'].expected.reason,
    'envelope',
  );
  assert.equal(
    byId['noncanonical-base64url-trailing-bits'].input.token.length,
    FIXED_SAMPLE_A_TOKEN.length,
  );
  assert.notEqual(
    byId['noncanonical-base64url-trailing-bits'].input.token,
    FIXED_SAMPLE_A_TOKEN,
  );
  assert.deepEqual(
    decodeTokenBytes(byId['noncanonical-base64url-trailing-bits'].input.token),
    decodeTokenBytes(FIXED_SAMPLE_A_TOKEN),
  );
  assert.equal(
    byId['noncanonical-base64url-trailing-bits'].expected.forwardable,
    false,
  );
  assert.equal(byId['valid-stream-plus-one-byte'].expected.reason, 'envelope');
  assert.equal(byId['two-compressed-streams'].expected.reason, 'envelope');
  assert.equal(byId['container-depth-13-limit'].expected.reason, 'limit');
  assert.equal(byId['url-multiple-payload-keys'].expected.reason, 'conflict');
  assert.equal(
    byId['url-new-fragment-with-legacy-query'].expected.reason,
    'conflict',
  );
  assert.equal(
    byId['text-first-valid-candidate'].expected.selectedCandidate,
    'A',
  );
  assert.equal(byId['save-qr-824-max'].expected.reason, 'none');
  assert.equal(byId['save-qr-825-over'].expected.reason, 'carrier');
  assert.equal(byId['poster-qr-831-max'].expected.reason, 'none');
  assert.equal(byId['poster-qr-832-over'].expected.reason, 'carrier');
  assert.equal(byId['text-link-1024-max'].expected.reason, 'none');
  assert.equal(byId['text-link-1025-over'].expected.reason, 'limit');
  assert.equal(byId['json-bytes-2048-max'].expected.reason, 'none');
  assert.equal(byId['json-bytes-2049-over'].expected.reason, 'limit');
  assert.equal(byId['string-bytes-128-max'].expected.reason, 'none');
  assert.equal(byId['string-bytes-129-over'].expected.reason, 'limit');
  assert.equal(byId['req-per-op-8-max'].expected.reason, 'none');
  assert.equal(byId['req-per-op-9-over'].expected.reason, 'limit');
  assert.equal(byId['req-total-32-max'].expected.reason, 'none');
  assert.equal(byId['req-total-33-over'].expected.reason, 'limit');
  assert.equal(byId['paste-65536-bytes-max'].expected.reason, 'none');
  assert.equal(byId['paste-candidates-17-over'].expected.reason, 'limit');
});

test('history fixture preserves legacy baselines and empty execution allowlist', () => {
  const history = readJson(path.join(FIXTURES_DIR, 'history.json'));
  const legacyVectors = readJson(
    path.join(REPO_ROOT, 'test/fixtures/share_payload_vectors.json'),
  );
  const registry = readJson(REGISTRY_PATH);

  assert.deepEqual(history.executionAllowlist, []);
  assert.deepEqual(history.legacyVectorIds, [
    'personal-run',
    'challenge-with-vs',
    'jidx-snp-india-vs-win',
    'v2-custom-pileup',
  ]);
  assert.deepEqual(
    legacyVectors.vectors.map((vector) => vector.name),
    history.legacyVectorIds,
  );
  assert.equal(
    registry.legacy.baselineCommit,
    'c3f9c09a330491a1a66c77d2bedf61db94e1cf59',
  );
  for (const vector of legacyVectors.vectors) {
    assert.ok(typeof vector.token === 'string' && vector.token.length > 0);
    assert.equal(typeof vector.json, 'object');
  }
  for (const item of history.cases) {
    assert.equal(item.expected.executable, false);
    assert.ok(
      ['legacy_missing', 'retired', 'conflict', 'malformed'].includes(
        item.expected.conclusion,
      ),
    );
    assert.ok(Array.isArray(item.expected.missing));
    const decoded = JSON.parse(item.rawJson);
    assert.equal(typeof decoded, 'object');
  }
  const conclusions = history.cases.map((item) => item.expected.conclusion);
  assert.ok(conclusions.includes('legacy_missing'));
  assert.ok(conclusions.includes('retired'));
  assert.ok(conclusions.includes('conflict'));
  assert.ok(conclusions.includes('malformed'));
  const provenance = history.cases.map((item) => item.provenanceGroup);
  assert.ok(provenance.includes('with-generator-and-source-proof'));
  assert.ok(provenance.includes('with-generator-without-source-proof'));
  assert.ok(provenance.includes('retired-historical-algorithm'));
  assert.deepEqual(registry.legacy.executionAllowlist, []);
});

test('runtime fixture matches design trajectories and streams', () => {
  const runtime = readJson(path.join(FIXTURES_DIR, 'runtime.json'));
  const byId = Object.fromEntries(runtime.cases.map((item) => [item.id, item]));

  const normal = byId['normal-draw-30'];
  assert.equal(normal.draws.length, 30);
  assert.equal(normal.draws[0].call, 'K1AA');
  assert.equal(normal.draws[0].exchange, 2826);
  assert.equal(normal.draws[5].call, 'DL1AE');
  assert.equal(normal.draws[5].exchange, 618);
  assert.equal(normal.draws[29].call, 'PY2AE');
  assert.equal(normal.draws[29].exchange, 2683);
  assert.equal(new Set(normal.draws.map((draw) => draw.call)).size, 30);
  assert.equal(new Set(normal.draws.map((draw) => draw.exchange)).size, 30);
  const regions = ['AF', 'AS', 'EU', 'NA', 'OC', 'SA'];
  for (const region of regions) {
    assert.equal(
      normal.draws.filter((draw) => draw.region === region).length,
      5,
    );
  }
  assert.deepEqual(normal.streams['practice2.region'], {
    derivedInitial: 1638362296,
    firstOutput: 171277984,
    consumed: 25,
    finalState: 3329259037,
  });
  assert.deepEqual(normal.streams['practice2.call'], {
    derivedInitial: 1902928162,
    firstOutput: 1413721926,
    consumed: 24,
    finalState: 915752753,
  });
  assert.deepEqual(normal.streams.exchange, {
    derivedInitial: 254734704,
    firstOutput: 4044597232,
    consumed: 30,
    finalState: 3841038288,
  });

  const rejection = byId['unbiased-rejection'];
  assert.equal(rejection.candidates, 6);
  assert.deepEqual(rejection.inputs, [4294967295, 7]);
  assert.equal(rejection.expected.discardedFirst, true);
  assert.equal(rejection.expected.selectedIndex, 0);
  assert.equal(byId['single-candidate-no-random'].randomRequests, 0);

  const pool = byId['pool-and-pileup'];
  assert.equal(pool.steps.length, 6);
  assert.deepEqual(
    pool.steps.map((step) => step.id),
    [
      'asia-completion-order',
      'single-mode-skip-twice',
      'single-mode-relisten-skip-complete',
      'pileup-whole-group-swap',
      'pileup-abandon-f',
      'pileup-rotate-three',
    ],
  );
  for (const step of pool.steps) {
    assert.ok(step.initial);
    assert.ok(Array.isArray(step.actions) && step.actions.length > 0);
  }

  assert.equal(
    byId['phonics-mixed-rx1-us'].expectedDirectories.join(','),
    'Alphabet,Number,ICAO,Location,ICAO',
  );
  assert.equal(byId['phonics-mixed-rx1-us'].derivedInitial, 1648010486);
  assert.equal(
    byId['phonics-mixed-rx1-ru'].expectedDirectories.join(','),
    'ICAO,Number,ICAO,ICAO,ICAO',
  );
  assert.equal(byId['phonics-mixed-rx1-ru'].derivedInitial, 1228441812);
  assert.equal(
    byId['phonics-mixed-rx2-us'].expectedDirectories.join(','),
    'ICAO,Number,Location,Location,Location',
  );
  assert.equal(byId['phonics-mixed-rx2-us'].derivedInitial, 1008078647);
  assert.equal(byId['phonics-mixed-invariants'].invariants.length, 5);

  const fault = byId['fault-injection-checklist'];
  assert.equal(fault.scenarios.length, 7);
  assert.equal(new Set(fault.scenarios.map((scenario) => scenario.id)).size, 7);
});
