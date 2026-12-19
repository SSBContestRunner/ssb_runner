// In-memory R2Bucket harness with prefix/list support and fault injection.

import type {
  R2Bucket,
  R2ListOptions,
  R2Object,
  R2ObjectBody,
  R2Objects,
  R2PutOptions,
} from '../../src/types.ts';

interface StoredObject {
  bytes: Uint8Array;
  etag: string;
  customMetadata?: Record<string, string>;
  uploaded: Date;
}

export interface R2Faults {
  failNextGet: boolean;
  failNextPut: boolean;
  failNextDelete: boolean;
  failNextList: boolean;
  failGetKey: string | null;
}

function encodeValue(
  value: ArrayBuffer | ArrayBufferView | string,
): Uint8Array {
  if (typeof value === 'string') {
    return new TextEncoder().encode(value);
  }
  if (value instanceof ArrayBuffer) {
    return new Uint8Array(value.slice(0));
  }
  const view = value as ArrayBufferView;
  const out = new Uint8Array(view.byteLength);
  out.set(new Uint8Array(view.buffer, view.byteOffset, view.byteLength));
  return out;
}

export class MemoryR2 implements R2Bucket {
  private readonly store = new Map<string, StoredObject>();
  private etagCounter = 0;
  readonly faults: R2Faults = {
    failNextGet: false,
    failNextPut: false,
    failNextDelete: false,
    failNextList: false,
    failGetKey: null,
  };

  resetFaults(): void {
    this.faults.failNextGet = false;
    this.faults.failNextPut = false;
    this.faults.failNextDelete = false;
    this.faults.failNextList = false;
    this.faults.failGetKey = null;
  }

  private makeObject(key: string, stored: StoredObject): R2Object {
    return {
      key,
      size: stored.bytes.length,
      etag: stored.etag,
      customMetadata: stored.customMetadata,
      uploaded: stored.uploaded,
    };
  }

  async head(key: string): Promise<R2Object | null> {
    const stored = this.store.get(key);
    if (!stored) return null;
    return this.makeObject(key, stored);
  }

  async get(key: string): Promise<R2ObjectBody | null> {
    if (this.faults.failNextGet || this.faults.failGetKey === key) {
      this.faults.failNextGet = false;
      this.faults.failGetKey = null;
      throw new Error('injected r2 get failure');
    }
    const stored = this.store.get(key);
    if (!stored) return null;
    const bytes = stored.bytes;
    const meta = this.makeObject(key, stored);
    const copy = () => {
      const out = new Uint8Array(bytes.length);
      out.set(bytes);
      return out;
    };
    const body: ReadableStream<Uint8Array> = new ReadableStream({
      start(controller) {
        controller.enqueue(copy());
        controller.close();
      },
    });
    return {
      ...meta,
      body,
      arrayBuffer: async () => copy().buffer,
      text: async () => new TextDecoder().decode(bytes),
    };
  }

  async put(
    key: string,
    value: ArrayBuffer | ArrayBufferView | string,
    options?: R2PutOptions,
  ): Promise<R2Object> {
    if (this.faults.failNextPut) {
      this.faults.failNextPut = false;
      throw new Error('injected r2 put failure');
    }
    this.etagCounter += 1;
    const stored: StoredObject = {
      bytes: encodeValue(value),
      etag: `etag-${this.etagCounter}`,
      customMetadata: options?.customMetadata,
      uploaded: new Date(),
    };
    this.store.set(key, stored);
    return this.makeObject(key, stored);
  }

  async delete(keys: string | string[]): Promise<void> {
    if (this.faults.failNextDelete) {
      this.faults.failNextDelete = false;
      throw new Error('injected r2 delete failure');
    }
    const list = Array.isArray(keys) ? keys : [keys];
    for (const key of list) this.store.delete(key);
  }

  async list(options: R2ListOptions = {}): Promise<R2Objects> {
    if (this.faults.failNextList) {
      this.faults.failNextList = false;
      throw new Error('injected r2 list failure');
    }
    const prefix = options.prefix ?? '';
    const allKeys = [...this.store.keys()]
      .filter((key) => key.startsWith(prefix))
      .sort();
    const start = options.cursor ? Number(options.cursor) : 0;
    const limit = options.limit ?? 1000;
    const pageKeys = allKeys.slice(start, start + limit);
    const objects: R2Object[] = [];
    const delimited = new Set<string>();
    for (const key of pageKeys) {
      if (options.delimiter) {
        const rest = key.slice(prefix.length);
        const idx = rest.indexOf(options.delimiter);
        if (idx >= 0) {
          delimited.add(prefix + rest.slice(0, idx + options.delimiter.length));
          continue;
        }
      }
      const stored = this.store.get(key);
      if (stored) objects.push(this.makeObject(key, stored));
    }
    const next = start + pageKeys.length;
    const truncated = next < allKeys.length;
    return {
      objects,
      truncated,
      cursor: truncated ? String(next) : undefined,
      delimitedPrefixes: [...delimited],
    };
  }

  keys(prefix = ''): string[] {
    return [...this.store.keys()]
      .filter((key) => key.startsWith(prefix))
      .sort();
  }

  count(prefix = ''): number {
    return this.keys(prefix).length;
  }
}
