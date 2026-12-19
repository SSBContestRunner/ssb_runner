// Stateless HMAC challenge + proof-of-work verification (no D1 writes).

import type { AppConfig } from '../config.ts';
import {
  base64UrlDecode,
  base64UrlEncode,
  hmacSha256Hex,
  randomHex,
  sha256Hex,
  timingSafeEqualString,
} from '../protocol/crypto.ts';
import { parseStrictJson } from '../util/strictJson.ts';

export interface PowNetworkBinding {
  ip: string;
  asn: string;
}

export interface PowChallenge {
  challenge: string;
  expiresAt: number;
  difficultyBits: number;
}

interface ChallengePayload {
  n: string;
  iat: number;
  exp: number;
  ip: string;
  asn: string;
  d: number;
  p: string;
}

async function networkHmac(
  config: AppConfig,
  kind: 'ip' | 'asn',
  value: string,
): Promise<string> {
  return hmacSha256Hex(
    config.serverSecret,
    `lb:v1:pow-binding\n${kind}\n${value}`,
  );
}

async function challengeSignature(
  config: AppConfig,
  payloadB64: string,
): Promise<string> {
  return hmacSha256Hex(
    config.serverSecret,
    `lb:v1:pow-challenge\n${payloadB64}`,
  );
}

export async function createPoWChallenge(
  config: AppConfig,
  now: number,
  purpose: 'standard' | 'claim',
  binding: PowNetworkBinding,
): Promise<PowChallenge> {
  const expiresAt = now + config.powTtlMs;
  const payload: ChallengePayload = {
    n: randomHex(32),
    iat: now,
    exp: expiresAt,
    ip: await networkHmac(config, 'ip', binding.ip),
    asn: await networkHmac(config, 'asn', binding.asn),
    d: config.powDifficultyBits,
    p: purpose,
  };
  const payloadB64 = base64UrlEncode(
    new TextEncoder().encode(JSON.stringify(payload)),
  );
  const sigB64 = base64UrlEncode(
    new TextEncoder().encode(await challengeSignature(config, payloadB64)),
  );
  return {
    challenge: `${payloadB64}.${sigB64}`,
    expiresAt,
    difficultyBits: config.powDifficultyBits,
  };
}

function leadingZeroBits(hex: string, bits: number): boolean {
  if (bits <= 0) return true;
  const fullBytes = Math.floor(bits / 8);
  const remBits = bits % 8;
  for (let i = 0; i < fullBytes; i += 1) {
    if (hex.slice(i * 2, i * 2 + 2) !== '00') return false;
  }
  if (remBits > 0) {
    const byteHex = hex.slice(fullBytes * 2, fullBytes * 2 + 2);
    const byte = Number.parseInt(byteHex, 16);
    if (Number.isNaN(byte)) return false;
    const mask = 0xff << (8 - remBits);
    if ((byte & mask) !== 0) return false;
  }
  return true;
}

export type PowVerifyResult =
  | { ok: true }
  | { ok: false; code: 'pow_invalid' | 'pow_expired' };

function decodePayload(
  challenge: string,
): { payload: ChallengePayload; payloadB64: string; sig: string } | null {
  const dot = challenge.indexOf('.');
  if (dot <= 0 || dot !== challenge.lastIndexOf('.')) return null;
  const payloadB64 = challenge.slice(0, dot);
  const sig = challenge.slice(dot + 1);
  try {
    const json = new TextDecoder().decode(base64UrlDecode(payloadB64));
    const parsed = parseStrictJson(json);
    if (
      parsed === null ||
      typeof parsed !== 'object' ||
      Array.isArray(parsed)
    ) {
      return null;
    }
    const record = parsed as Record<string, unknown>;
    const keys = Object.keys(record);
    if (keys.length !== 7) return null;
    if (
      typeof record.n !== 'string' ||
      typeof record.iat !== 'number' ||
      typeof record.exp !== 'number' ||
      typeof record.ip !== 'string' ||
      typeof record.asn !== 'string' ||
      typeof record.d !== 'number' ||
      typeof record.p !== 'string'
    ) {
      return null;
    }
    return {
      payload: {
        n: record.n,
        iat: record.iat,
        exp: record.exp,
        ip: record.ip,
        asn: record.asn,
        d: record.d,
        p: record.p,
      },
      payloadB64,
      sig,
    };
  } catch {
    return null;
  }
}

export async function verifyPoW(
  config: AppConfig,
  now: number,
  expectedPurpose: 'standard' | 'claim',
  binding: PowNetworkBinding,
  challenge: unknown,
  powNonce: unknown,
): Promise<PowVerifyResult> {
  if (typeof challenge !== 'string' || typeof powNonce !== 'string') {
    return { ok: false, code: 'pow_invalid' };
  }
  if (!/^[0-9]{1,10}$/.test(powNonce)) {
    return { ok: false, code: 'pow_invalid' };
  }
  const decoded = decodePayload(challenge);
  if (!decoded) return { ok: false, code: 'pow_invalid' };
  const expectedSig = await challengeSignature(config, decoded.payloadB64);
  let sigMatches = false;
  try {
    const sigBytes = base64UrlDecode(decoded.sig);
    const expectedBytes = new TextEncoder().encode(expectedSig);
    if (sigBytes.length === expectedBytes.length) {
      let diff = 0;
      for (let i = 0; i < sigBytes.length; i += 1) {
        diff |= (sigBytes[i] ?? 0) ^ (expectedBytes[i] ?? 0);
      }
      sigMatches = diff === 0;
    }
  } catch {
    sigMatches = false;
  }
  if (!sigMatches) return { ok: false, code: 'pow_invalid' };
  const payload = decoded.payload;
  if (payload.p !== expectedPurpose) return { ok: false, code: 'pow_invalid' };
  if (payload.exp <= now) return { ok: false, code: 'pow_expired' };
  if (payload.exp - payload.iat > config.powTtlMs + 5000) {
    return { ok: false, code: 'pow_invalid' };
  }
  if (payload.d !== config.powDifficultyBits) {
    return { ok: false, code: 'pow_invalid' };
  }
  const expectedIp = await networkHmac(config, 'ip', binding.ip);
  const expectedAsn = await networkHmac(config, 'asn', binding.asn);
  if (!timingSafeEqualString(payload.ip, expectedIp)) {
    return { ok: false, code: 'pow_invalid' };
  }
  if (!timingSafeEqualString(payload.asn, expectedAsn)) {
    return { ok: false, code: 'pow_invalid' };
  }
  const digest = await sha256Hex(`${challenge}:${powNonce}`);
  if (!leadingZeroBits(digest, payload.d)) {
    return { ok: false, code: 'pow_invalid' };
  }
  return { ok: true };
}

/** Test helper to solve a challenge with the given difficulty. */
export async function solvePoW(
  challenge: string,
  difficultyBits: number,
  maxIterations = 10_000_000,
): Promise<string | null> {
  for (let i = 0; i < maxIterations; i += 1) {
    const nonce = String(i);
    const digest = await sha256Hex(`${challenge}:${nonce}`);
    if (leadingZeroBits(digest, difficultyBits)) return nonce;
  }
  return null;
}
