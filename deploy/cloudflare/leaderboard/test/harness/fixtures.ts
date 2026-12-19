// Shared frozen fixtures loader (fixtures/leaderboard/v1).

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
export const FIXTURE_DIR = path.resolve(
  here,
  '../../../../../fixtures/leaderboard/v1',
);

export interface ManifestFixture {
  alg: string;
  manifestVersion: number;
  issuedAt: number;
  expiresAt: number;
  minManifestVersion: number;
  entries: Array<{
    packHash: string;
    objectKey: string;
    length: number;
    maxScore: number;
    stationContinent: string;
    variantNonce: string;
  }>;
  signature: string;
}

export interface TrustFixture {
  minManifestVersion: number;
  versions: Record<
    string,
    {
      keyId: string;
      alg: string;
      publicKey: string;
      acceptExisting?: boolean;
      issueNew?: boolean;
    }
  >;
}

export interface Fixtures {
  vectors: any;
  manifestText: string;
  manifest: ManifestFixture;
  trustText: string;
  trust: TrustFixture;
  signingKey: {
    warning: string;
    keyId: string;
    alg: string;
    seedHex: string;
    publicKeyBase64Url: string;
  };
  packSmallBytes: Uint8Array;
  packLegacyBytes: Uint8Array;
}

let cached: Fixtures | null = null;

export function loadFixtures(): Fixtures {
  if (cached) return cached;
  const readText = (name: string) =>
    fs.readFileSync(path.join(FIXTURE_DIR, name), 'utf8');
  const vectors = JSON.parse(readText('vectors.json')) as any;
  const manifestText = readText('manifest.test.json');
  const manifest = JSON.parse(manifestText) as ManifestFixture;
  const trustText = readText('trust.test.json');
  const trust = JSON.parse(trustText) as TrustFixture;
  const signingKey = JSON.parse(
    readText('test_signing_key.json'),
  ) as Fixtures['signingKey'];
  const packSmallBytes = new Uint8Array(
    fs.readFileSync(path.join(FIXTURE_DIR, 'pack.small.lbp1.bin')),
  );
  const packLegacyBytes = new Uint8Array(
    fs.readFileSync(path.join(FIXTURE_DIR, 'pack.legacy.lbp1.bin')),
  );
  cached = {
    vectors,
    manifestText,
    manifest,
    trustText,
    trust,
    signingKey,
    packSmallBytes,
    packLegacyBytes,
  };
  return cached;
}

/** Fixed server time within fixture manifest validity (2026-01-01T00:00:00Z). */
export const TEST_NOW = 1_767_225_600_000;
export const TEST_ISSUED_MAX = 1_789_000_000_000;
