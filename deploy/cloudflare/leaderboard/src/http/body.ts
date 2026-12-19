// Body size/header enforcement and strict JSON object parsing.

import {
  parseStrictJson,
  StrictJsonError,
  scalarLength,
} from '../util/strictJson.ts';
import { ProblemError } from './problem.ts';

export interface BodyLimits {
  maxBytes: number;
  maxStringChars?: number;
}

export type HeaderCheckResult =
  | { ok: true; contentLength: number }
  | { ok: false; status: number; code: string };

/** Checks size/encoding headers WITHOUT reading the request body. */
export function checkBodyHeaders(
  request: Request,
  maxBytes: number,
): HeaderCheckResult {
  const transferEncoding = request.headers.get('transfer-encoding');
  if (transferEncoding && /\bchunked\b/i.test(transferEncoding)) {
    return { ok: false, status: 413, code: 'payload_too_large' };
  }
  const contentEncoding = request.headers.get('content-encoding');
  if (
    contentEncoding &&
    contentEncoding.trim().length > 0 &&
    contentEncoding.trim().toLowerCase() !== 'identity'
  ) {
    return { ok: false, status: 413, code: 'payload_too_large' };
  }
  const lengthHeader = request.headers.get('content-length');
  if (lengthHeader === null || !/^[0-9]+$/.test(lengthHeader.trim())) {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  const length = Number(lengthHeader.trim());
  if (!Number.isSafeInteger(length) || length < 0) {
    return { ok: false, status: 400, code: 'malformed_payload' };
  }
  if (length > maxBytes) {
    return { ok: false, status: 413, code: 'payload_too_large' };
  }
  return { ok: true, contentLength: length };
}

function checkContentType(request: Request): boolean {
  const contentType = request.headers.get('content-type');
  if (!contentType) return false;
  const mediaType = contentType.split(';')[0]?.trim().toLowerCase() ?? '';
  return (
    mediaType === 'application/json' || mediaType === 'application/problem+json'
  );
}

function validateStringLimits(value: unknown, maxStringChars: number): void {
  if (typeof value === 'string') {
    if (scalarLength(value) > maxStringChars) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'string too long',
      });
    }
    return;
  }
  if (Array.isArray(value)) {
    if (value.length > 4096) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'array too long',
      });
    }
    for (const item of value) validateStringLimits(item, maxStringChars);
    return;
  }
  if (value !== null && typeof value === 'object') {
    for (const item of Object.values(value as Record<string, unknown>)) {
      validateStringLimits(item, maxStringChars);
    }
  }
}

export interface ReadJsonOptions extends BodyLimits {
  allowEmpty?: boolean;
  maxStringChars?: number;
}

/** Reads and strictly parses a JSON object body. Rejects sizes before reading. */
export async function readJsonObject(
  request: Request,
  options: ReadJsonOptions,
): Promise<Record<string, unknown>> {
  const headerCheck = checkBodyHeaders(request, options.maxBytes);
  if (!headerCheck.ok) {
    throw new ProblemError(headerCheck.status, headerCheck.code);
  }
  if (headerCheck.contentLength === 0) {
    if (options.allowEmpty) return {};
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'empty body',
    });
  }
  if (!checkContentType(request)) {
    throw new ProblemError(415, 'unsupported_media_type');
  }
  let buffer: ArrayBuffer;
  try {
    buffer = await request.arrayBuffer();
  } catch {
    throw new ProblemError(400, 'malformed_payload');
  }
  if (buffer.byteLength > options.maxBytes) {
    throw new ProblemError(413, 'payload_too_large');
  }
  if (buffer.byteLength !== headerCheck.contentLength) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'content-length mismatch',
    });
  }
  let text: string;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(buffer);
  } catch {
    throw new ProblemError(400, 'malformed_payload');
  }
  let parsed: unknown;
  try {
    parsed = parseStrictJson(text);
  } catch (err) {
    if (err instanceof StrictJsonError && err.code === 'duplicate_key') {
      throw new ProblemError(400, 'malformed_payload', {
        detail: 'duplicate key',
      });
    }
    throw new ProblemError(400, 'malformed_payload');
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    throw new ProblemError(400, 'malformed_payload', {
      detail: 'body must be an object',
    });
  }
  const record = parsed as Record<string, unknown>;
  validateStringLimits(record, options.maxStringChars ?? 256);
  return record;
}

export function assertExactKeys(
  body: Record<string, unknown>,
  allowed: string[],
  required: string[] = allowed,
): void {
  const allowedSet = new Set(allowed);
  for (const key of Object.keys(body)) {
    if (!allowedSet.has(key)) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: `unknown field ${key}`,
      });
    }
  }
  for (const key of required) {
    if (!(key in body) || body[key] === undefined) {
      throw new ProblemError(400, 'malformed_payload', {
        detail: `missing field ${key}`,
      });
    }
  }
}

export function isPlainObject(
  value: unknown,
): value is Record<string, unknown> {
  return (
    value !== null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    Object.getPrototypeOf(value) === Object.prototype
  );
}
