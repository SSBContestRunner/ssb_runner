// Strict JSON parser used for all API request bodies and read-only JSON config.
// Rejects: duplicate object keys, floating point / exponent numbers, trailing data,
// malformed escapes and excessive nesting. `null` parses as null and is rejected later
// by schema validation when undeclared.

export class StrictJsonError extends Error {
  readonly code: 'syntax' | 'duplicate_key' | 'float' | 'depth';
  constructor(
    message: string,
    code: 'syntax' | 'duplicate_key' | 'float' | 'depth' = 'syntax',
  ) {
    super(message);
    this.name = 'StrictJsonError';
    this.code = code;
  }
}

const MAX_DEPTH = 24;

class Parser {
  private index = 0;
  private readonly text: string;

  constructor(text: string) {
    this.text = text;
  }

  parse(): unknown {
    this.skipWs();
    const value = this.parseValue(0);
    this.skipWs();
    if (this.index !== this.text.length) {
      throw new StrictJsonError('trailing data');
    }
    return value;
  }

  private skipWs(): void {
    while (this.index < this.text.length) {
      const ch = this.text[this.index];
      if (ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r') {
        this.index += 1;
      } else {
        break;
      }
    }
  }

  private peek(): string | undefined {
    return this.text[this.index];
  }

  private parseValue(depth: number): unknown {
    if (depth > MAX_DEPTH)
      throw new StrictJsonError('nesting too deep', 'depth');
    const ch = this.peek();
    if (ch === undefined) throw new StrictJsonError('unexpected end');
    if (ch === '{') return this.parseObject(depth);
    if (ch === '[') return this.parseArray(depth);
    if (ch === '"') return this.parseString();
    if (ch === 't') {
      this.expectWord('true');
      return true;
    }
    if (ch === 'f') {
      this.expectWord('false');
      return false;
    }
    if (ch === 'n') {
      this.expectWord('null');
      return null;
    }
    if (ch === '-' || (ch >= '0' && ch <= '9')) return this.parseNumber();
    throw new StrictJsonError('unexpected token');
  }

  private expectWord(word: string): void {
    if (this.text.slice(this.index, this.index + word.length) !== word) {
      throw new StrictJsonError('invalid literal');
    }
    this.index += word.length;
  }

  private parseNumber(): number {
    const start = this.index;
    if (this.text[this.index] === '-') this.index += 1;
    const digitStart = this.index;
    while (this.index < this.text.length) {
      const ch = this.text[this.index];
      if (ch !== undefined && ch >= '0' && ch <= '9') {
        this.index += 1;
      } else {
        break;
      }
    }
    if (this.index === digitStart) throw new StrictJsonError('invalid number');
    if (this.index > digitStart + 1 && this.text[digitStart] === '0') {
      throw new StrictJsonError('leading zero');
    }
    const next = this.peek();
    if (next === '.' || next === 'e' || next === 'E') {
      throw new StrictJsonError(
        'floating point numbers are not allowed',
        'float',
      );
    }
    const raw = this.text.slice(start, this.index);
    const value = Number(raw);
    if (!Number.isSafeInteger(value)) {
      throw new StrictJsonError('integer out of safe range', 'float');
    }
    return value;
  }

  private parseString(): string {
    // Use JSON.parse for a single string token to handle escapes precisely.
    if (this.text[this.index] !== '"')
      throw new StrictJsonError('expected string');
    const start = this.index;
    this.index += 1;
    while (this.index < this.text.length) {
      const ch = this.text[this.index];
      if (ch === '\\') {
        this.index += 2;
        continue;
      }
      if (ch === '"') {
        this.index += 1;
        const token = this.text.slice(start, this.index);
        let value: unknown;
        try {
          value = JSON.parse(token);
        } catch {
          throw new StrictJsonError('invalid string escape');
        }
        if (typeof value !== 'string')
          throw new StrictJsonError('invalid string');
        return value;
      }
      const code = this.text.charCodeAt(this.index);
      if (code < 0x20) throw new StrictJsonError('control character in string');
      this.index += 1;
    }
    throw new StrictJsonError('unterminated string');
  }

  private parseArray(depth: number): unknown[] {
    this.index += 1; // [
    const out: unknown[] = [];
    this.skipWs();
    if (this.peek() === ']') {
      this.index += 1;
      return out;
    }
    while (true) {
      this.skipWs();
      out.push(this.parseValue(depth + 1));
      this.skipWs();
      const ch = this.peek();
      if (ch === ',') {
        this.index += 1;
        continue;
      }
      if (ch === ']') {
        this.index += 1;
        return out;
      }
      throw new StrictJsonError('expected , or ]');
    }
  }

  private parseObject(depth: number): Record<string, unknown> {
    this.index += 1; // {
    const out: Record<string, unknown> = {};
    this.skipWs();
    if (this.peek() === '}') {
      this.index += 1;
      return out;
    }
    while (true) {
      this.skipWs();
      if (this.peek() !== '"') throw new StrictJsonError('expected string key');
      const key = this.parseString();
      if (Object.hasOwn(out, key)) {
        throw new StrictJsonError('duplicate object key', 'duplicate_key');
      }
      this.skipWs();
      if (this.peek() !== ':') throw new StrictJsonError('expected :');
      this.index += 1;
      this.skipWs();
      out[key] = this.parseValue(depth + 1);
      this.skipWs();
      const ch = this.peek();
      if (ch === ',') {
        this.index += 1;
        continue;
      }
      if (ch === '}') {
        this.index += 1;
        return out;
      }
      throw new StrictJsonError('expected , or }');
    }
  }
}

export function parseStrictJson(text: string): unknown {
  return new Parser(text).parse();
}

/** Counts Unicode scalar values (code points). */
export function scalarLength(value: string): number {
  let count = 0;
  for (const _ of value) count += 1;
  return count;
}
