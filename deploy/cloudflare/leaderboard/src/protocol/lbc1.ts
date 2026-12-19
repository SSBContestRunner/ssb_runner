// LBC1 canonical binary encoding (Protocol v1 §2.1).
// Types: 0x01 signed int64 (safe integer range), 0x02 string, 0x03 boolean,
// 0x04 array, 0x05 map (keys sorted by UTF-8 byte order), 0x06 byte string.

import { MAX_SAFE_INT, MIN_SAFE_INT } from './constants.ts';
import { asciiBytes, concatBytes, utf8Decode, utf8Encode } from './crypto.ts';

export type LbcValue =
  | number
  | string
  | boolean
  | Uint8Array
  | LbcValue[]
  | LbcMap;

export type LbcMap = { [key: string]: LbcValue };

export class LbcError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'LbcError';
  }
}

const TAG_INT = 0x01;
const TAG_STRING = 0x02;
const TAG_BOOL = 0x03;
const TAG_ARRAY = 0x04;
const TAG_MAP = 0x05;
const TAG_BYTES = 0x06;

function compareBytes(a: Uint8Array, b: Uint8Array): number {
  const len = Math.min(a.length, b.length);
  for (let i = 0; i < len; i += 1) {
    const av = a[i] ?? 0;
    const bv = b[i] ?? 0;
    if (av !== bv) return av - bv;
  }
  return a.length - b.length;
}

class Writer {
  private readonly chunks: Uint8Array[] = [];

  push(bytes: Uint8Array): void {
    this.chunks.push(bytes);
  }

  u32(value: number): void {
    const out = new Uint8Array(4);
    new DataView(out.buffer).setUint32(0, value, false);
    this.push(out);
  }

  i64(value: number): void {
    const out = new Uint8Array(8);
    const view = new DataView(out.buffer);
    const big = BigInt(value);
    view.setBigInt64(0, big, false);
    this.push(out);
  }

  finish(): Uint8Array {
    return concatBytes(...this.chunks);
  }
}

function writeValue(writer: Writer, value: LbcValue): void {
  if (typeof value === 'boolean') {
    writer.push(new Uint8Array([TAG_BOOL, value ? 0x01 : 0x00]));
    return;
  }
  if (typeof value === 'number') {
    if (!Number.isSafeInteger(value)) {
      throw new LbcError('integers must be safe integers');
    }
    if (value > MAX_SAFE_INT || value < MIN_SAFE_INT) {
      throw new LbcError('integer out of range');
    }
    writer.push(new Uint8Array([TAG_INT]));
    writer.i64(value);
    return;
  }
  if (typeof value === 'string') {
    const bytes = utf8Encode(value);
    writer.push(new Uint8Array([TAG_STRING]));
    writer.u32(bytes.length);
    writer.push(bytes);
    return;
  }
  if (value instanceof Uint8Array) {
    writer.push(new Uint8Array([TAG_BYTES]));
    writer.u32(value.length);
    writer.push(value);
    return;
  }
  if (Array.isArray(value)) {
    writer.push(new Uint8Array([TAG_ARRAY]));
    writer.u32(value.length);
    for (const item of value) writeValue(writer, item);
    return;
  }
  if (value !== null && typeof value === 'object') {
    const entries = Object.entries(value).map(([key, val]) => ({
      keyBytes: utf8Encode(key),
      key,
      val,
    }));
    entries.sort((a, b) => compareBytes(a.keyBytes, b.keyBytes));
    writer.push(new Uint8Array([TAG_MAP]));
    writer.u32(entries.length);
    for (const entry of entries) {
      writer.push(new Uint8Array([TAG_STRING]));
      writer.u32(entry.keyBytes.length);
      writer.push(entry.keyBytes);
      writeValue(writer, entry.val);
    }
    return;
  }
  throw new LbcError('unsupported LBC1 value');
}

export function lbc1Encode(value: LbcValue): Uint8Array {
  const writer = new Writer();
  writeValue(writer, value);
  return writer.finish();
}

class Reader {
  offset = 0;
  private readonly bytes: Uint8Array;
  constructor(bytes: Uint8Array) {
    this.bytes = bytes;
  }

  private need(count: number): void {
    if (this.offset + count > this.bytes.length) {
      throw new LbcError('unexpected end of LBC1 data');
    }
  }

  u8(): number {
    this.need(1);
    const v = this.bytes[this.offset] ?? 0;
    this.offset += 1;
    return v;
  }

  u32(): number {
    this.need(4);
    const view = new DataView(
      this.bytes.buffer,
      this.bytes.byteOffset + this.offset,
      4,
    );
    const value = view.getUint32(0, false);
    this.offset += 4;
    return value;
  }

  i64(): number {
    this.need(8);
    const view = new DataView(
      this.bytes.buffer,
      this.bytes.byteOffset + this.offset,
      8,
    );
    const big = view.getBigInt64(0, false);
    this.offset += 8;
    if (big > BigInt(MAX_SAFE_INT) || big < BigInt(MIN_SAFE_INT)) {
      throw new LbcError('integer out of safe range');
    }
    return Number(big);
  }

  take(length: number): Uint8Array {
    this.need(length);
    const out = this.bytes.subarray(this.offset, this.offset + length);
    this.offset += length;
    return out;
  }

  readString(): string {
    const tag = this.u8();
    if (tag !== TAG_STRING) throw new LbcError('expected string');
    const len = this.u32();
    const slice = this.take(len);
    try {
      return utf8Decode(slice);
    } catch {
      throw new LbcError('invalid UTF-8 string');
    }
  }

  readValue(depth: number): LbcValue {
    if (depth > 64) throw new LbcError('LBC1 nesting too deep');
    const tag = this.u8();
    switch (tag) {
      case TAG_INT:
        return this.i64();
      case TAG_STRING: {
        const len = this.u32();
        const slice = this.take(len);
        try {
          return utf8Decode(slice);
        } catch {
          throw new LbcError('invalid UTF-8 string');
        }
      }
      case TAG_BOOL: {
        const b = this.u8();
        if (b === 0x00) return false;
        if (b === 0x01) return true;
        throw new LbcError('invalid boolean');
      }
      case TAG_ARRAY: {
        const count = this.u32();
        if (count > 1_000_000) throw new LbcError('array too large');
        const out: LbcValue[] = [];
        for (let i = 0; i < count; i += 1) {
          out.push(this.readValue(depth + 1));
        }
        return out;
      }
      case TAG_MAP: {
        const count = this.u32();
        if (count > 10_000) throw new LbcError('map too large');
        const out: LbcMap = {};
        for (let i = 0; i < count; i += 1) {
          const key = this.readString();
          if (Object.hasOwn(out, key)) {
            throw new LbcError('duplicate map key');
          }
          out[key] = this.readValue(depth + 1);
        }
        return out;
      }
      case TAG_BYTES: {
        const len = this.u32();
        const slice = this.take(len);
        return new Uint8Array(slice);
      }
      default:
        throw new LbcError('unknown LBC1 type tag');
    }
  }
}

export function lbc1Decode(bytes: Uint8Array): LbcValue {
  const reader = new Reader(bytes);
  const value = reader.readValue(0);
  if (reader.offset !== bytes.length) {
    throw new LbcError('trailing bytes after LBC1 value');
  }
  return value;
}

export function domainBytes(domain: string, value: LbcValue): Uint8Array {
  return concatBytes(asciiBytes(domain), lbc1Encode(value));
}

export function isLbcMap(value: LbcValue): value is LbcMap {
  return (
    value !== null &&
    typeof value === 'object' &&
    !Array.isArray(value) &&
    !(value instanceof Uint8Array)
  );
}
