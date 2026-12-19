// Request context with a single injected server clock, request ID and safe log sink.

import { randomId } from '../protocol/crypto.ts';

export interface Clock {
  now(): number;
}

export const systemClock: Clock = {
  now: () => Date.now(),
};

export interface LogFields {
  requestId: string;
  routeTemplate: string;
  method: string;
  status: number;
  code?: string;
  durationMs: number;
  counts?: Record<string, number>;
  versions?: Record<string, string | number>;
}

export type LogSink = (fields: LogFields) => void;

export const defaultLogSink: LogSink = (fields) => {
  // Structured logs only: no bodies, tokens, cookies, recovery codes, callsigns or
  // object keys are ever passed to the sink.
  console.log(JSON.stringify({ event: 'leaderboard_request', ...fields }));
};

export function createRequestId(): string {
  return randomId('req_');
}

export function defaultIp(request: Request): string {
  return request.headers.get('cf-connecting-ip')?.trim() ?? '';
}

export function requestAsn(request: Request): string {
  const cf = (request as unknown as { cf?: { asn?: number | string } }).cf;
  if (cf && cf.asn !== undefined) return String(cf.asn);
  return request.headers.get('cf-asn')?.trim() ?? '';
}

export function requestOrigin(request: Request): string | null {
  const origin = request.headers.get('origin');
  return origin && origin.length > 0 ? origin : null;
}

export interface RequestContext {
  requestId: string;
  now: number;
  method: string;
  url: URL;
  path: string;
  routeTemplate: string;
  ip: string;
  asn: string;
  origin: string | null;
}
