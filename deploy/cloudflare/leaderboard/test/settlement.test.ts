import assert from 'node:assert/strict';
import test from 'node:test';
import { dbFirst, dbRun } from '../src/db/client.ts';
import { sha256Hex } from '../src/protocol/crypto.ts';
import { detailKeyFor } from '../src/settlement/details.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';
import {
  type buildPayload,
  setupPlayerWithTicket,
  submitPayload,
} from './harness/payloads.ts';

async function flowWithPayload(
  h: TestHarness,
  transform?: Parameters<typeof buildPayload>[2],
) {
  const f = await setupPlayerWithTicket(h, 'JA1ABC', {
    poolCount: 1,
    buildPayloadOptions: transform,
  });
  assert.equal(f.issueStatus, 201, JSON.stringify(f.ticket));
  assert.equal(f.startStatus, 200);
  return f;
}

test('scoring via full API matches shared vectors and stores verified run/boards/detail', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.body.verifiedScore, 84);
  assert.equal(res.body.verifiedQsoCount, 6);
  assert.equal(res.body.normalizedScore, 1);
  assert.equal(res.body.initialStatus, 'verified');
  assert.equal(res.body.status, 'verified');
  assert.equal(res.body.duplicate, false);
  assert.equal(res.body.rejectReason, null);
  // Response never exposes internal pack keys or truth.
  const text = JSON.stringify(res.body);
  assert.equal(text.includes('packObject'), false);
  const run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.equal(run?.status, 'verified');
  assert.equal(run?.verified_score, 84);
  assert.equal(run?.verified_qso_count, 6);
  assert.equal(run?.leaderboard_eligible, 1);
  assert.equal(run?.visibility, 'public');
  assert.equal(run?.payload_sha256?.length, 64);
  assert.ok(run?.detail_key);
  assert.ok(run?.detail_expires_at);
  const detailCount = h.buckets.details.count(`runs/${f.ticket.runId}/`);
  assert.equal(detailCount, 1);
  const outbox = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM settlement_outbox WHERE run_id = ?',
    f.ticket.runId,
  );
  assert.equal(outbox?.event_type, 'accepted');
  assert.ok(outbox?.confirmed_at);
  const log = await h.external.settlementLog.list();
  assert.equal(log.length, 1);
  assert.equal(log[0]?.digest, outbox?.outcome_digest);
  // Outbox summary is encrypted (digest/secret not plaintext).
  const summaryRaw = String(outbox?.encrypted_summary ?? '');
  assert.equal(summaryRaw.includes('verifiedScore'), false);
  // Board materialization all/week/month rows exist.
  const boards = await h.db
    .prepare(
      'SELECT * FROM player_board_scores WHERE player_id = ? ORDER BY window_key',
    )
    .bind(f.playerId)
    .all<Record<string, any>>();
  assert.equal(boards.results.length, 3);
});

test('partial answers and wrong-callsign penalty match vector expectations', async () => {
  // Wrong callsign on ordinal 1: expected 49 / 5.
  {
    const h = await createTestHarness();
    const f = await flowWithPayload(h, {
      rawCallsignTransform: (callsign, ordinal) =>
        ordinal === 1 ? 'W1AWX' : callsign.toLowerCase(),
    });
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.verifiedScore, 49);
    assert.equal(res.body.verifiedQsoCount, 5);
  }
  // Partial answers (0,2,3): expected 15 / 3.
  {
    const h = await createTestHarness();
    const f = await flowWithPayload(h, { answerOrdinals: [0, 2, 3] });
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.verifiedScore, 15);
    assert.equal(res.body.verifiedQsoCount, 3);
  }
  // Wrong exchange -> NIL (expected 55 / 5).
  {
    const h = await createTestHarness();
    const f = await flowWithPayload(h, {
      rawExchangeTransform: (exchange, ordinal) =>
        ordinal === 1 ? '999' : `00${exchange}`,
    });
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.verifiedScore, 55);
    assert.equal(res.body.verifiedQsoCount, 5);
  }
});

test('empty answers verify with zero QSO and do not write board aggregation', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h, { includeAnswers: false });
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.body.verifiedScore, 0);
  assert.equal(res.body.verifiedQsoCount, 0);
  assert.equal(res.body.initialStatus, 'verified');
  const boards = await h.db
    .prepare(
      'SELECT COUNT(*) AS cnt FROM player_board_scores WHERE player_id = ?',
    )
    .bind(f.playerId)
    .first<{ cnt: number }>();
  assert.equal(boards?.cnt, 0);
});

test('risk flags quarantine before write and never enter boards', async () => {
  const h = await createTestHarness({
    vars: {
      RISK_CONFIG: JSON.stringify({
        maxAnswersPerMinute: 10,
        maxAccuracyTimesSpeed: 10,
      }),
    },
  });
  const f = await flowWithPayload(h);
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.body.initialStatus, 'quarantined');
  assert.equal(res.body.status, 'quarantined');
  const run = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.equal(run?.status, 'quarantined');
  assert.equal(run?.initial_status, 'quarantined');
  assert.ok(run?.risk_score > 0);
  assert.match(String(run?.risk_flags), /high_answer_rate/);
  assert.ok(run?.quarantined_at);
  assert.ok(run?.evidence_json);
  const boards = await h.db
    .prepare(
      'SELECT COUNT(*) AS cnt FROM player_board_scores WHERE player_id = ?',
    )
    .bind(f.playerId)
    .first<{ cnt: number }>();
  assert.equal(boards?.cnt, 0);
});

test('R2 detail write failure returns 503 not_committed without consuming the ticket', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  h.buckets.details.faults.failNextPut = true;
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 503);
  assert.equal(res.body.code, 'not_committed');
  const ticket = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    f.ticket.ticketId,
  );
  assert.equal(ticket?.status, 'open');
  const runs = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM runs',
  );
  assert.equal(runs?.cnt, 0);
});

test('D1 batch failure rolls back ticket/run/board; after-commit failure is resolved by re-read', async () => {
  // Explicit failure before execution -> full rollback, 503 not_committed.
  {
    const h = await createTestHarness();
    const f = await flowWithPayload(h);
    h.db.faults.batchFailContains = {
      contains: 'INSERT INTO runs',
      mode: 'before',
    };
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'not_committed');
    const ticket = await dbFirst<Record<string, any>>(
      h.db,
      'SELECT * FROM tickets WHERE id = ?',
      f.ticket.ticketId,
    );
    assert.equal(ticket?.status, 'open');
    for (const table of ['runs', 'player_board_scores', 'settlement_outbox']) {
      const row = await dbFirst<{ cnt: number }>(
        h.db,
        `SELECT COUNT(*) AS cnt FROM ${table}`,
      );
      assert.equal(row?.cnt, 0, `${table} must be empty after rollback`);
    }
  }
  // Failure after commit (simulated timeout): re-read finds our run and settles.
  {
    const h = await createTestHarness();
    const f = await flowWithPayload(h);
    h.db.faults.batchFailContains = {
      contains: 'INSERT INTO runs',
      mode: 'after',
    };
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
    assert.equal(res.body.status, 'verified');
    const runs = await dbFirst<{ cnt: number }>(
      h.db,
      'SELECT COUNT(*) AS cnt FROM runs',
    );
    assert.equal(runs?.cnt, 1);
  }
});

test('10 concurrent submissions for the same ticket leave exactly one run', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  const payloads = Array.from({ length: 10 }, (_, i) => {
    const p = structuredClone(f.payload);
    if (i > 0) {
      // Mutate one answer so each payload has a distinct canonical hash while
      // remaining structurally/timeline valid.
      p.answers[0] = {
        ...p.answers[0]!,
        callsign: `JA1AB${String.fromCharCode(65 + (i % 20))}`,
      };
    }
    return p;
  });
  h.clock.set(f.submitAt);
  const results = await Promise.all(
    payloads.map((payload) =>
      h.json('POST', `/api/lb/v1/runs/${f.ticket.runId}/result`, payload, {
        auth: f.auth,
      }),
    ),
  );
  const ok = results.filter((r) => r.status === 200);
  assert.equal(ok.length, 1, JSON.stringify(results.map((r) => r.status)));
  for (const r of results) {
    if (r.status !== 200) {
      assert.ok([409, 503].includes(r.status), `unexpected status ${r.status}`);
    }
  }
  const runs = await h.db
    .prepare('SELECT * FROM runs WHERE ticket_id = ?')
    .bind(f.ticket.ticketId)
    .all();
  assert.equal(runs.results.length, 1);
  const ticket = await dbFirst<{ status: string; consumed_reason: string }>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    f.ticket.ticketId,
  );
  assert.equal(ticket?.status, 'consumed');
  assert.equal(ticket?.consumed_reason, 'submitted');
  const boards = await h.db
    .prepare(
      'SELECT COUNT(*) AS cnt FROM player_board_scores WHERE player_id = ?',
    )
    .bind(f.playerId)
    .first<{ cnt: number }>();
  assert.equal(boards?.cnt, 3);
});

test('outbox pending returns 202 and retry confirms without re-scoring', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  h.external.settlementLog.faults.failNextAppend = 1;
  const pending = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(pending.status, 202);
  assert.equal(pending.body.state, 'pending');
  assert.ok(pending.body.retryAfter > 0);
  const run1 = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.equal(run1?.status, 'verified');
  const ticket1 = await dbFirst<{ status: string }>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    f.ticket.ticketId,
  );
  assert.equal(ticket1?.status, 'consumed');
  const resultPending = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(resultPending.body.state, 'pending');
  // Retry same payload confirms outbox and replays first adjudication.
  const retry = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    f.payload,
    { auth: f.auth },
  );
  assert.equal(retry.status, 200);
  assert.equal(retry.body.duplicate, true);
  assert.equal(retry.body.verifiedScore, run1?.verified_score);
  const outbox = await dbFirst<{ confirmed_at: number | null }>(
    h.db,
    'SELECT confirmed_at FROM settlement_outbox WHERE run_id = ?',
    f.ticket.runId,
  );
  assert.ok(outbox?.confirmed_at);
  const resultSettled = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(resultSettled.body.state, 'settled');
  assert.equal(resultSettled.body.initialStatus, 'verified');
});

test('settlement digest conflict freezes and returns outcome_unknown', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  h.external.settlementLog.faults.failNextAppend = 1;
  const pending = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(pending.status, 202);
  const outbox = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM settlement_outbox WHERE ticket_id = ?',
    f.ticket.ticketId,
  );
  assert.ok(outbox);
  // Pre-seed a conflicting digest for the same event id.
  h.external.settlementLog.events.set(outbox!.event_id, {
    eventId: outbox!.event_id,
    digest: 'different-digest',
    encryptedSummary: 'different',
    ts: h.clock.now(),
  });
  const retry = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    f.payload,
    { auth: f.auth },
  );
  assert.equal(retry.status, 503);
  assert.equal(retry.body.code, 'outcome_unknown');
  const flag = await dbFirst<{ value: string }>(
    h.db,
    `SELECT value FROM runtime_flags WHERE key = 'settlement_frozen'`,
  );
  assert.equal(flag?.value, 'true');
});

test('GET /runs/{runId} detail: owner only, hidden/rejected invisible, no truth/object key, missing detail alerts', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200);
  const detail = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(detail.status, 200);
  assert.equal(detail.response.headers.get('cache-control'), 'no-store');
  assert.equal(detail.body.runId, f.ticket.runId);
  assert.ok(Array.isArray(detail.body.served));
  assert.ok(Array.isArray(detail.body.answers));
  assert.equal(detail.body.finishedAtMs, 1_800_000);
  assert.ok(detail.body.result);
  const text = JSON.stringify(detail.body);
  for (const forbidden of [
    'packObjectKey',
    'packHash',
    'prefix',
    'continent',
    'evidence',
    'riskFlags',
  ]) {
    assert.equal(text.includes(forbidden), false, `detail leaks ${forbidden}`);
  }
  // Non-owner -> 404.
  const other = await setupPlayerWithTicket(h, 'JA2ABC', { seedPool: false });
  const otherDetail = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}`,
    undefined,
    { auth: other.auth },
  );
  assert.equal(otherDetail.status, 404);
  // Hidden -> 404, unhide -> visible again.
  const hide = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${f.ticket.runId}/hide`,
    { recoveryCode: f.recoveryCode },
    { auth: f.auth },
  );
  assert.equal(hide.status, 200);
  const hiddenDetail = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(hiddenDetail.status, 404);
  const unhide = await h.json(
    'POST',
    `/api/lb/v1/me/runs/${f.ticket.runId}/unhide`,
    { recoveryCode: f.recoveryCode },
    { auth: f.auth },
  );
  assert.equal(unhide.status, 200);
  // Missing R2 detail object with run row -> 503 and incident alert.
  const run = await dbFirst<{ detail_key: string }>(
    h.db,
    'SELECT detail_key FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.ok(run?.detail_key);
  await h.buckets.details.delete(run!.detail_key);
  const missing = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(missing.status, 503);
  assert.equal(missing.body.code, 'detail_unavailable');
  const incident = await dbFirst<{ kind: string }>(
    h.db,
    `SELECT kind FROM integrity_incidents WHERE kind = 'detail_missing' LIMIT 1`,
  );
  assert.ok(incident);
});

test('GET result covers open, abandoned, expired and semantic rejected states', async () => {
  // open
  {
    const h = await createTestHarness();
    const f = await setupPlayerWithTicket(h, 'JA1ABC', { poolCount: 1 });
    const res = await h.json(
      'GET',
      `/api/lb/v1/runs/${f.ticket.runId}/result`,
      undefined,
      { auth: f.auth },
    );
    assert.equal(res.status, 200);
    assert.equal(res.body.state, 'open');
    assert.equal(res.response.headers.get('cache-control'), 'no-store');
  }
  // abandoned
  {
    const h = await createTestHarness();
    const f = await setupPlayerWithTicket(h, 'JA1ABC', {
      poolCount: 1,
      start: false,
    });
    await h.json(
      'POST',
      `/api/lb/v1/tickets/${f.ticket.ticketId}/abandon`,
      {},
      { auth: f.auth },
    );
    const res = await h.json(
      'GET',
      `/api/lb/v1/runs/${f.ticket.runId}/result`,
      undefined,
      { auth: f.auth },
    );
    assert.equal(res.body.state, 'abandoned');
  }
  // expired
  {
    const h = await createTestHarness();
    const f = await setupPlayerWithTicket(h, 'JA1ABC', {
      poolCount: 1,
      start: false,
    });
    h.clock.advance(100_000);
    const res = await h.json(
      'GET',
      `/api/lb/v1/runs/${f.ticket.runId}/result`,
      undefined,
      { auth: f.auth },
    );
    assert.equal(res.body.state, 'expired');
  }
  // semantic rejected
  {
    const h = await createTestHarness();
    const f = await setupPlayerWithTicket(h, 'JA1ABC', {
      poolCount: 1,
      start: false,
    });
    const rejected = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.ticket.issuedAt + 30_000,
    });
    assert.equal(rejected.status, 422);
    const res = await h.json(
      'GET',
      `/api/lb/v1/runs/${f.ticket.runId}/result`,
      undefined,
      { auth: f.auth },
    );
    assert.equal(res.body.state, 'settled');
    assert.equal(res.body.initialStatus, 'rejected');
    assert.equal(res.body.rejectReason, 'not_started');
    // Rejected run detail is not readable.
    const detail = await h.json(
      'GET',
      `/api/lb/v1/runs/${f.ticket.runId}`,
      undefined,
      { auth: f.auth },
    );
    assert.equal(detail.status, 404);
  }
});

test('detail object key includes payload hash and payload differs by hash', async () => {
  const h = await createTestHarness();
  const f = await flowWithPayload(h);
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200);
  const run = await dbFirst<{ payload_sha256: string; detail_key: string }>(
    h.db,
    'SELECT payload_sha256, detail_key FROM runs WHERE id = ?',
    f.ticket.runId,
  );
  assert.equal(
    run?.detail_key,
    detailKeyFor(f.ticket.runId, run?.payload_sha256 ?? ''),
  );
  assert.equal(
    run?.detail_key,
    `runs/${f.ticket.runId}/${run?.payload_sha256}`,
  );
  assert.equal((await sha256Hex('x')) === '', false);
  void dbRun;
});
