// Settlement outbox summary encryption, digest and deterministic event IDs.
// AES-GCM key material is derived from the server secret + eventId; the encrypted
// summary is stored in settlement_outbox and appended to the external log.

import type { AppRuntime } from '../http/runtime.ts';
import {
  base64UrlDecode,
  base64UrlEncode,
  decryptAesGcm,
  encryptAesGcm,
  sha256Bytes,
  sha256Hex,
  utf8Decode,
  utf8Encode,
} from '../protocol/crypto.ts';

export async function deriveEventId(
  prefix: string,
  key: string,
): Promise<string> {
  const digest = await sha256Hex(`lb:v1:event:v1:${prefix}:${key}`);
  return `evt_${digest.slice(0, 32)}`;
}

async function summaryKey(
  runtime: AppRuntime,
  eventId: string,
): Promise<Uint8Array> {
  return sha256Bytes(
    `lb:v1:summary-key:v1\n${runtime.config.serverSecret}\n${eventId}`,
  );
}

export async function digestSummary(
  runtime: AppRuntime,
  summary: Record<string, unknown>,
): Promise<string> {
  const canonical = JSON.stringify(summary);
  return sha256Hex(`lb:v1:summary-digest\n${canonical}`);
}

export interface PreparedOutbox {
  eventId: string;
  digest: string;
  encryptedSummary: string;
}

export async function prepareOutbox(
  runtime: AppRuntime,
  eventId: string,
  summary: Record<string, unknown>,
  now: number,
): Promise<PreparedOutbox> {
  const digest = await digestSummary(runtime, summary);
  const key = await summaryKey(runtime, eventId);
  const plaintext = utf8Encode(JSON.stringify(summary));
  const { iv, ciphertext } = await encryptAesGcm(
    key,
    plaintext,
    utf8Encode(eventId),
  );
  const combined = new Uint8Array(iv.length + ciphertext.length);
  combined.set(iv, 0);
  combined.set(ciphertext, iv.length);
  void now;
  return {
    eventId,
    digest,
    encryptedSummary: base64UrlEncode(combined),
  };
}

export async function decryptOutboxSummary(
  runtime: AppRuntime,
  eventId: string,
  encryptedSummary: string,
): Promise<Record<string, unknown> | null> {
  try {
    const combined = base64UrlDecode(encryptedSummary);
    if (combined.length < 28) return null;
    const iv = combined.subarray(0, 12);
    const ciphertext = combined.subarray(12);
    const key = await summaryKey(runtime, eventId);
    const plaintext = await decryptAesGcm(
      key,
      iv,
      ciphertext,
      utf8Encode(eventId),
    );
    const parsed = JSON.parse(utf8Decode(plaintext)) as unknown;
    if (
      parsed === null ||
      typeof parsed !== 'object' ||
      Array.isArray(parsed)
    ) {
      return null;
    }
    return parsed as Record<string, unknown>;
  } catch {
    return null;
  }
}
