// Callsign and exchange normalization (Protocol v1 §3).

import { scalarLength } from '../util/strictJson.ts';
import { CALLSIGN_RE, EXCHANGE_RE, RAW_FIELD_MAX_CHARS } from './constants.ts';

const ASCII_WS = new Set([' ', '\t', '\r', '\n', '\f', '\v']);

function trimAsciiWhitespace(value: string): string {
  let start = 0;
  let end = value.length;
  while (start < end && ASCII_WS.has(value[start] ?? '')) start += 1;
  while (end > start && ASCII_WS.has(value[end - 1] ?? '')) end -= 1;
  return value.slice(start, end);
}

/**
 * NFKC expands each Unicode scalar independently and fails when any scalar maps to a
 * non-ASCII result (so homoglyphs, zero-width characters and combining marks are
 * rejected instead of being deleted).
 */
function nfkcAsciiExpand(raw: string): string | null {
  let out = '';
  for (const ch of raw) {
    const normalized = ch.normalize('NFKC');
    for (let i = 0; i < normalized.length; i += 1) {
      const code = normalized.charCodeAt(i);
      if (code > 0x7f) return null;
      out += normalized[i] ?? '';
    }
  }
  return out;
}

export type NormalizeResult =
  | { ok: true; normalized: string }
  | { ok: false; reason: 'length' | 'charset' | 'unsupported_contest' };

export function normalizeCallsign(raw: unknown): NormalizeResult {
  if (typeof raw !== 'string') return { ok: false, reason: 'charset' };
  if (scalarLength(raw) > RAW_FIELD_MAX_CHARS) {
    return { ok: false, reason: 'length' };
  }
  const expanded = nfkcAsciiExpand(raw);
  if (expanded === null) return { ok: false, reason: 'charset' };
  const trimmed = trimAsciiWhitespace(expanded).toUpperCase();
  if (!CALLSIGN_RE.test(trimmed)) return { ok: false, reason: 'charset' };
  return { ok: true, normalized: trimmed };
}

export function normalizeExchange(
  raw: unknown,
  contestId: string,
): NormalizeResult {
  if (contestId !== 'CQ-WPX') {
    return { ok: false, reason: 'unsupported_contest' };
  }
  if (typeof raw !== 'string') return { ok: false, reason: 'charset' };
  if (scalarLength(raw) > RAW_FIELD_MAX_CHARS) {
    return { ok: false, reason: 'length' };
  }
  const expanded = nfkcAsciiExpand(raw);
  if (expanded === null) return { ok: false, reason: 'charset' };
  const trimmed = trimAsciiWhitespace(expanded);
  if (!EXCHANGE_RE.test(trimmed)) return { ok: false, reason: 'charset' };
  return { ok: true, normalized: trimmed.replace(/^0+(?=\d)/, '') };
}

/** Returns the normalized callsign or null when invalid. */
export function normalizeCallsignOrNull(raw: unknown): string | null {
  const result = normalizeCallsign(raw);
  return result.ok ? result.normalized : null;
}

export function normalizeExchangeOrNull(
  raw: unknown,
  contestId: string,
): string | null {
  const result = normalizeExchange(raw, contestId);
  return result.ok ? result.normalized : null;
}
