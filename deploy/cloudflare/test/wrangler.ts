import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const CLOUDFLARE_DIR = path.resolve(
  path.dirname(fileURLToPath(import.meta.url)),
  '..',
);

interface WranglerRoute {
  pattern: string;
  custom_domain?: boolean;
  zone_name?: string;
}

export interface WranglerObservability {
  enabled?: boolean;
  traces?: {
    enabled?: boolean;
    head_sampling_rate?: number;
  };
}

interface WranglerRateLimit {
  name: string;
  namespace_id: string;
  simple?: {
    limit: number;
    period: number;
  };
}

export interface WranglerBinding {
  binding: string;
  database_name?: string;
  database_id?: string;
  bucket_name?: string;
  migrations_dir?: string;
}

export interface WranglerEnvConfig {
  compatibility_date?: string;
  workers_dev?: boolean;
  preview_urls?: boolean;
  assets?: {
    directory?: string;
    not_found_handling?: string;
  };
  routes?: WranglerRoute[];
  vars?: Record<string, string>;
  ratelimits?: WranglerRateLimit[];
  observability?: WranglerObservability;
  d1_databases?: WranglerBinding[];
  r2_buckets?: WranglerBinding[];
}

export interface WranglerConfig extends WranglerEnvConfig {
  name: string;
  main?: string;
  compatibility_date: string;
  env?: Record<string, WranglerEnvConfig>;
}

export interface LeaderboardWranglerConfig extends WranglerConfig {
  env?: Record<string, WranglerEnvConfig>;
}

export function loadLeaderboardConfig(
  relativePath: string,
): LeaderboardWranglerConfig {
  return loadConfig(relativePath) as LeaderboardWranglerConfig;
}

/**
 * Strips `//` and `/* ... *\/` comments and trailing commas from JSONC while
 * preserving string literals (e.g., `https://...` URLs).
 */
export function parseJsonc<T>(raw: string): T {
  let out = '';
  let inString = false;
  let escaped = false;
  let i = 0;

  while (i < raw.length) {
    const ch = raw[i];
    if (ch === undefined) break;
    const next = raw[i + 1];

    if (inString) {
      out += ch;
      if (escaped) {
        escaped = false;
      } else if (ch === '\\') {
        escaped = true;
      } else if (ch === '"') {
        inString = false;
      }
      i += 1;
      continue;
    }

    if (ch === '"') {
      inString = true;
      out += ch;
      i += 1;
      continue;
    }

    if (ch === '/' && next === '/') {
      i += 2;
      while (i < raw.length && raw[i] !== '\n') {
        i += 1;
      }
      continue;
    }

    if (ch === '/' && next === '*') {
      i += 2;
      while (i + 1 < raw.length && !(raw[i] === '*' && raw[i + 1] === '/')) {
        i += 1;
      }
      i += 2;
      continue;
    }

    if (ch === '}' || ch === ']') out = out.replace(/,\s*$/, '');
    out += ch;
    i += 1;
  }

  return JSON.parse(out) as T;
}

export function loadConfig(relativePath: string): WranglerConfig {
  const fullPath = path.join(CLOUDFLARE_DIR, relativePath);
  return parseJsonc<WranglerConfig>(fs.readFileSync(fullPath, 'utf8'));
}
