// WebCrypto-backed hashing, HMAC, base64url and randomness helpers. Runs identically on
// Cloudflare Workers and Node 26 (globalThis.crypto).

const textEncoder = new TextEncoder();
const textDecoder = new TextDecoder('utf-8', { fatal: true });

export function utf8Encode(input: string): Uint8Array {
  return textEncoder.encode(input);
}

export function utf8Decode(bytes: Uint8Array): string {
  return textDecoder.decode(bytes);
}

export function asciiBytes(input: string): Uint8Array {
  const out = new Uint8Array(input.length);
  for (let i = 0; i < input.length; i += 1) {
    const code = input.charCodeAt(i);
    if (code > 0x7f) throw new Error('non-ASCII input');
    out[i] = code;
  }
  return out;
}

export function concatBytes(...parts: Uint8Array[]): Uint8Array {
  let total = 0;
  for (const part of parts) total += part.length;
  const out = new Uint8Array(total);
  let offset = 0;
  for (const part of parts) {
    out.set(part, offset);
    offset += part.length;
  }
  return out;
}

export function bytesToHex(bytes: Uint8Array): string {
  let out = '';
  for (const byte of bytes) out += byte.toString(16).padStart(2, '0');
  return out;
}

export function hexToBytes(hex: string): Uint8Array {
  if (hex.length % 2 !== 0 || !/^[0-9a-fA-F]*$/.test(hex)) {
    throw new Error('invalid hex');
  }
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i += 1) {
    out[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary)
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

export function base64UrlDecode(input: string): Uint8Array {
  if (!/^[A-Za-z0-9_-]*$/.test(input)) throw new Error('invalid base64url');
  const padded = input + '='.repeat((4 - (input.length % 4)) % 4);
  const binary = atob(padded.replace(/-/g, '+').replace(/_/g, '/'));
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) out[i] = binary.charCodeAt(i);
  return out;
}

export async function sha256Bytes(
  input: Uint8Array | string,
): Promise<Uint8Array> {
  const data = typeof input === 'string' ? utf8Encode(input) : input;
  const copy = new Uint8Array(data.length);
  copy.set(data);
  const digest = await crypto.subtle.digest(
    'SHA-256',
    copy as unknown as BufferSource,
  );
  return new Uint8Array(digest);
}

export async function sha256Hex(input: Uint8Array | string): Promise<string> {
  return bytesToHex(await sha256Bytes(input));
}

export async function hmacSha256Bytes(
  key: Uint8Array | string,
  message: Uint8Array | string,
): Promise<Uint8Array> {
  const keyBytes = typeof key === 'string' ? utf8Encode(key) : key;
  const msgBytes = typeof message === 'string' ? utf8Encode(message) : message;
  const keyCopy = new Uint8Array(keyBytes.length);
  keyCopy.set(keyBytes);
  const msgCopy = new Uint8Array(msgBytes.length);
  msgCopy.set(msgBytes);
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    keyCopy as unknown as BufferSource,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign(
    'HMAC',
    cryptoKey,
    msgCopy as unknown as BufferSource,
  );
  return new Uint8Array(sig);
}

export async function hmacSha256Hex(
  key: Uint8Array | string,
  message: Uint8Array | string,
): Promise<string> {
  return bytesToHex(await hmacSha256Bytes(key, message));
}

export function randomBytes(length: number): Uint8Array {
  const out = new Uint8Array(length);
  crypto.getRandomValues(out);
  return out;
}

export function randomHex(length: number): string {
  return bytesToHex(randomBytes(Math.ceil(length / 2))).slice(0, length);
}

export function randomId(prefix: string): string {
  return `${prefix}${randomHex(32)}`;
}

const BASE32 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

export function base32Encode(bytes: Uint8Array): string {
  let bits = 0;
  let value = 0;
  let out = '';
  for (const byte of bytes) {
    value = (value << 8) | byte;
    bits += 8;
    while (bits >= 5) {
      out += BASE32[(value >>> (bits - 5)) & 31];
      bits -= 5;
    }
  }
  if (bits > 0) {
    out += BASE32[(value << (5 - bits)) & 31];
  }
  return out;
}

/** 16-character base32 recovery code derived from 80 random bits. */
export function generateRecoveryCode(): string {
  return base32Encode(randomBytes(10)).slice(0, 16);
}

/** 32-byte bearer token encoded as base64url (43 characters). */
export function generateToken(): string {
  return base64UrlEncode(randomBytes(32));
}

export function timingSafeEqualBytes(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  }
  return diff === 0;
}

export function timingSafeEqualString(a: string, b: string): boolean {
  return timingSafeEqualBytes(utf8Encode(a), utf8Encode(b));
}

export async function encryptAesGcm(
  keyMaterial: Uint8Array,
  plaintext: Uint8Array,
  aad?: Uint8Array,
): Promise<{ iv: Uint8Array; ciphertext: Uint8Array }> {
  const keyBytes = new Uint8Array(keyMaterial.length);
  keyBytes.set(keyMaterial);
  const key = await crypto.subtle.importKey(
    'raw',
    keyBytes as unknown as BufferSource,
    { name: 'AES-GCM' },
    false,
    ['encrypt'],
  );
  const iv = randomBytes(12);
  const plainCopy = new Uint8Array(plaintext.length);
  plainCopy.set(plaintext);
  const params: AesGcmParams = {
    name: 'AES-GCM',
    iv: iv as unknown as BufferSource,
  };
  if (aad) {
    const aadCopy = new Uint8Array(aad.length);
    aadCopy.set(aad);
    params.additionalData = aadCopy as unknown as BufferSource;
  }
  const encrypted = await crypto.subtle.encrypt(
    params,
    key,
    plainCopy as unknown as BufferSource,
  );
  return { iv, ciphertext: new Uint8Array(encrypted) };
}

export async function decryptAesGcm(
  keyMaterial: Uint8Array,
  iv: Uint8Array,
  ciphertext: Uint8Array,
  aad?: Uint8Array,
): Promise<Uint8Array> {
  const keyBytes = new Uint8Array(keyMaterial.length);
  keyBytes.set(keyMaterial);
  const key = await crypto.subtle.importKey(
    'raw',
    keyBytes as unknown as BufferSource,
    { name: 'AES-GCM' },
    false,
    ['decrypt'],
  );
  const ivCopy = new Uint8Array(iv.length);
  ivCopy.set(iv);
  const ctCopy = new Uint8Array(ciphertext.length);
  ctCopy.set(ciphertext);
  const params: AesGcmParams = {
    name: 'AES-GCM',
    iv: ivCopy as unknown as BufferSource,
  };
  if (aad) {
    const aadCopy = new Uint8Array(aad.length);
    aadCopy.set(aad);
    params.additionalData = aadCopy as unknown as BufferSource;
  }
  const decrypted = await crypto.subtle.decrypt(
    params,
    key,
    ctCopy as unknown as BufferSource,
  );
  return new Uint8Array(decrypted);
}
