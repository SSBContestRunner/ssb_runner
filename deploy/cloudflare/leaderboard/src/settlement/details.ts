// Private R2 run detail objects written BEFORE the D1 consume batch (R4).

import { ProblemError } from '../http/problem.ts';
import type { AppRuntime } from '../http/runtime.ts';
import type { AnswerEvent, ServedEvent } from '../protocol/scoring.ts';

export interface DetailContent {
  schemaVersion: 1;
  runId: string;
  finishedAtMs: number;
  served: ServedEvent[];
  answers: Array<{
    ordinal: number;
    atMs: number;
    callsign: string;
    exchange: string;
  }>;
  versions: {
    contentVersion: string;
    rulesetVersion: number;
    generatorVersion: number;
    seedPoolVersion: number;
    manifestVersion: number;
  };
  boardKey: string;
  resultRef: string;
}

export function detailKeyFor(runId: string, payloadSha256: string): string {
  return `runs/${runId}/${payloadSha256}`;
}

export async function writeDetailObject(
  runtime: AppRuntime,
  key: string,
  content: DetailContent,
): Promise<void> {
  const body = JSON.stringify(content);
  try {
    await runtime.details.put(key, body, {
      httpMetadata: { contentType: 'application/json' },
      customMetadata: { schemaVersion: '1', runId: content.runId },
    });
    const head = await runtime.details.head(key);
    if (!head) throw new Error('detail head missing');
    const readBack = await runtime.details.get(key);
    if (!readBack) throw new Error('detail readback missing');
    void (await readBack.arrayBuffer());
  } catch {
    throw new ProblemError(503, 'not_committed', {
      detail: 'detail write failed',
    });
  }
}

export interface DetailReadResult {
  ok: boolean;
  missing: boolean;
  content?: DetailContent;
}

export async function readDetailObject(
  runtime: AppRuntime,
  key: string,
): Promise<DetailReadResult> {
  let object: Awaited<ReturnType<AppRuntime['details']['get']>>;
  try {
    object = await runtime.details.get(key);
  } catch {
    return { ok: false, missing: false };
  }
  if (!object) return { ok: false, missing: true };
  try {
    const parsed = JSON.parse(await object.text()) as DetailContent;
    if (!parsed || typeof parsed !== 'object' || parsed.schemaVersion !== 1) {
      return { ok: false, missing: false };
    }
    return { ok: true, missing: false, content: parsed };
  } catch {
    return { ok: false, missing: false };
  }
}

export async function deleteDetailObject(
  runtime: AppRuntime,
  key: string,
): Promise<void> {
  await runtime.details.delete(key);
}
