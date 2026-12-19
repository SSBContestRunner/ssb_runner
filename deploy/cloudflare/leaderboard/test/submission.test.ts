import assert from 'node:assert/strict';
import test from 'node:test';
import { dbFirst, dbRun } from '../src/db/client.ts';
import { randomHex } from '../src/protocol/crypto.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';
import {
  buildPayload,
  type StandardFlowResult,
  setupPlayerWithTicket,
  submitPayload,
} from './harness/payloads.ts';

async function ticketRow(
  h: TestHarness,
  ticketId: string,
): Promise<Record<string, any>> {
  const row = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM tickets WHERE id = ?',
    ticketId,
  );
  assert.ok(row);
  return row;
}

async function flow(h?: TestHarness): Promise<{
  h: TestHarness;
  flow: StandardFlowResult;
}> {
  const harness = h ?? (await createTestHarness());
  const f = await setupPlayerWithTicket(harness, 'JA1ABC', { poolCount: 1 });
  assert.equal(f.issueStatus, 201, JSON.stringify(f.ticket));
  assert.equal(f.startStatus, 200);
  return { h: harness, flow: f };
}

test('unauthorized and not-owned requests are rejected before reading body or counting', async () => {
  const { h, flow: f } = await flow();
  const before = await ticketRow(h, f.ticket.ticketId);
  // Unauthorized with missing/invalid content-length headers: must be 401, not 400/413.
  const unauth = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    { ticketId: 'x' },
    { contentLength: null },
  );
  assert.equal(unauth.status, 401);
  assert.equal(unauth.body.code, 'unauthorized');
  const afterUnauth = await ticketRow(h, f.ticket.ticketId);
  assert.equal(afterUnauth.malformed_attempts, before.malformed_attempts);
  assert.equal(afterUnauth.status, 'open');

  // Not-owned ticket -> uniform 404, no body read/count.
  const other = await setupPlayerWithTicket(h, 'JA2ABC', {
    seedPool: false,
  });
  assert.ok(other.ticket);
  const notOwned = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    { ticketId: 'x' },
    { auth: other.auth, contentLength: null },
  );
  assert.equal(notOwned.status, 404);
  assert.equal(notOwned.body.code, 'not_found');
  const afterNotOwned = await ticketRow(h, f.ticket.ticketId);
  assert.equal(afterNotOwned.malformed_attempts, 0);
  // Unknown runId -> uniform 404.
  const unknown = await h.json(
    'POST',
    '/api/lb/v1/runs/run_00000000000000000000000000000000/result',
    {},
    { auth: f.auth },
  );
  assert.equal(unknown.status, 404);
});

test('malformed attempts count atomically and the third consumes via rejection row', async () => {
  const { h, flow: f } = await flow();
  const badPayload = { ...f.payload, unknownField: 1 };
  const first = await submitPayload(h, f.auth, f.ticket, badPayload, {
    submitAt: f.submitAt,
  });
  assert.equal(first.status, 400);
  assert.equal(first.body.code, 'malformed_payload');
  let row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'open');
  assert.equal(row.malformed_attempts, 1);

  const second = await submitPayload(h, f.auth, f.ticket, badPayload, {
    submitAt: f.submitAt,
  });
  assert.equal(second.status, 400);
  row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'open');
  assert.equal(row.malformed_attempts, 2);

  const third = await submitPayload(h, f.auth, f.ticket, badPayload, {
    submitAt: f.submitAt,
  });
  assert.equal(third.status, 422);
  assert.equal(third.body.code, 'malformed_attempts_exceeded');
  row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'consumed');
  assert.equal(row.consumed_reason, 'rejected');
  const rejection = await dbFirst<Record<string, any>>(
    h.db,
    'SELECT * FROM submission_rejections WHERE ticket_id = ?',
    f.ticket.ticketId,
  );
  assert.equal(rejection?.reason, 'malformed_attempts_exceeded');
  assert.equal(rejection?.attempts, 3);
  const runCount = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM runs',
  );
  assert.equal(runCount?.cnt, 0, 'no fabricated runs row or payload hash');
  const outbox = await dbFirst<{ confirmed_at: number | null }>(
    h.db,
    'SELECT confirmed_at FROM settlement_outbox WHERE ticket_id = ?',
    f.ticket.ticketId,
  );
  assert.ok(outbox?.confirmed_at);

  // Replay returns 422 without reading a new body.
  const replay = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    {},
    { auth: f.auth, contentLength: 1 },
  );
  assert.equal(replay.status, 422);
  assert.equal(replay.body.code, 'malformed_attempts_exceeded');
  // GET result reports settled rejected receipt.
  const result = await h.json(
    'GET',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    undefined,
    { auth: f.auth },
  );
  assert.equal(result.status, 200);
  assert.equal(result.body.state, 'settled');
  assert.equal(result.body.rejectReason, 'malformed_attempts_exceeded');
});

test('concurrent third malformed requests write a single rejection row', async () => {
  const { h, flow: f } = await flow();
  await dbRun(
    h.db,
    'UPDATE tickets SET malformed_attempts = 2 WHERE id = ?',
    f.ticket.ticketId,
  );
  const badPayload = { ...f.payload, unknownField: true };
  const results = await Promise.all([
    submitPayload(h, f.auth, f.ticket, badPayload, { submitAt: f.submitAt }),
    submitPayload(h, f.auth, f.ticket, badPayload, { submitAt: f.submitAt }),
  ]);
  for (const r of results) {
    assert.ok([422, 202].includes(r.status), `status ${r.status}`);
  }
  assert.ok(results.some((r) => r.status === 422));
  const rows = await h.db
    .prepare('SELECT * FROM submission_rejections WHERE ticket_id = ?')
    .bind(f.ticket.ticketId)
    .all();
  assert.equal(rows.results.length, 1);
  const row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'consumed');
  assert.equal(row.consumed_reason, 'rejected');
});

test('oversized/chunked/encoding failures count as 413 without reading the body', async () => {
  const { h, flow: f } = await flow();
  const chunked = await h.request(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    {
      auth: f.auth,
      rawBody: '{}',
      headers: { 'transfer-encoding': 'chunked', 'content-length': '2' },
    },
  );
  assert.equal(chunked.status, 413);
  let row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.malformed_attempts, 1);
  assert.equal(row.status, 'open');

  const encoded = await h.request(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    {
      auth: f.auth,
      rawBody: '{}',
      headers: { 'content-encoding': 'gzip' },
    },
  );
  assert.equal(encoded.status, 413);
  row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.malformed_attempts, 2);

  const oversizedHeaders = await h.request(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    {
      auth: f.auth,
      rawBody: '{}',
      contentLength: 262_145,
    },
  );
  assert.equal(oversizedHeaders.status, 422);
  row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'consumed');
  assert.equal(row.consumed_reason, 'rejected');
});

test('structural validation covers floats, nulls, ordering, normalization and ticketId', async () => {
  const cases: Array<(p: any) => unknown> = [
    (p) => ({ ...p, finishedAtMs: 1800000.5 }),
    (p) => ({ ...p, served: null }),
    (p) => ({ ...p, extra: 1 }),
    (p) => ({ ...p, served: [...p.served].reverse() }),
    (p) => ({
      ...p,
      served: [p.served[0], { ...p.served[0] }],
    }),
    (p) => ({
      ...p,
      answers: [{ ...p.answers[0], callsign: 'JA1ABC/P/P/P/P/P/P/P/P/P' }],
    }),
    (p) => ({
      ...p,
      answers: [{ ...p.answers[0], callsign: 'JA1!' }],
    }),
    (p) => ({ ...p, ticketId: 'tkt_00000000000000000000000000000000' }),
    (p) => ({ ...p, answers: [{ ...p.answers[0], exchange: '12A' }] }),
    (p) => ({ ...p, schemaVersion: 2 }),
  ];
  for (const mutate of cases) {
    const { h, flow: f } = await flow();
    const payload = mutate(structuredClone(f.payload));
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 400, JSON.stringify(res.body));
    assert.equal(res.body.code, 'malformed_payload');
    const row = await ticketRow(h, f.ticket.ticketId);
    assert.equal(row.malformed_attempts, 1);
    assert.equal(row.status, 'open');
  }
});

test('runId mismatch returns 409 without counting malformed attempts', async () => {
  const { h, flow: f } = await flow();
  const mismatched = {
    ...f.payload,
    runId: `run_${randomHex(32)}`,
  };
  const res = await submitPayload(h, f.auth, f.ticket, mismatched, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 409);
  assert.equal(res.body.code, 'run_mismatch');
  const row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.malformed_attempts, 0);
  assert.equal(row.status, 'open');
});

test('semantic rejections consume ticket, write runs(rejected) with payload hash, and replay', async () => {
  // not_started
  {
    const h = await createTestHarness();
    const f = await setupPlayerWithTicket(h, 'JA1ABC', {
      poolCount: 1,
      start: false,
    });
    assert.equal(f.issueStatus, 201);
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.ticket.issuedAt + 30_000,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.code, 'semantic_rejection');
    assert.equal(res.body.rejectReason, 'not_started');
    const row = await ticketRow(h, f.ticket.ticketId);
    assert.equal(row.status, 'consumed');
    assert.equal(row.consumed_reason, 'rejected');
    const run = await dbFirst<Record<string, any>>(
      h.db,
      'SELECT * FROM runs WHERE id = ?',
      f.ticket.runId,
    );
    assert.equal(run?.status, 'rejected');
    assert.equal(run?.reject_reason, 'not_started');
    assert.equal(run?.payload_sha256?.length, 64);
    assert.equal(run?.started_at, null);
    assert.equal(run?.ended_at, null);
    assert.ok(run?.detail_key === null);
    // Replay same payload -> first 422.
    const replay = await h.json(
      'POST',
      `/api/lb/v1/runs/${f.ticket.runId}/result`,
      f.payload,
      { auth: f.auth },
    );
    assert.equal(replay.status, 422);
    assert.equal(replay.body.code, 'semantic_rejection');
    assert.equal(replay.body.rejectReason, 'not_started');
  }
  // pack_hash_mismatch
  {
    const { h, flow: f } = await flow();
    const payload = { ...f.payload, packHash: randomHex(64) };
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'pack_hash_mismatch');
    const run = await dbFirst<Record<string, any>>(
      h.db,
      'SELECT * FROM runs WHERE id = ?',
      f.ticket.runId,
    );
    assert.equal(run?.reject_reason, 'pack_hash_mismatch');
    assert.equal(run?.status, 'rejected');
  }
  // timeline_invalid (wall clock early)
  {
    const { h, flow: f } = await flow();
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.startedAt + 1_000_000,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'timeline_invalid');
  }
  // event_invalid (served gap)
  {
    const { h, flow: f } = await flow();
    const payload = {
      ...f.payload,
      served: [f.payload.served[0], f.payload.served[2]],
      answers: [],
    };
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'event_invalid');
  }
  // Pack-dependent min answer violation -> timeline_invalid
  {
    const { h, flow: f } = await flow();
    const payload = structuredClone(f.payload);
    const item = f.pack.items[0];
    assert.ok(item);
    const answer = payload.answers[0];
    assert.ok(answer);
    answer.atMs = payload.served[0]!.atMs + item.minAnswerMs - 1;
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'timeline_invalid');
  }
});

test('expired, abandoned and voided tickets return terminal status without consuming quota twice', async () => {
  const { h, flow: f } = await flow();
  const abandon = await h.json(
    'POST',
    `/api/lb/v1/tickets/${f.ticket.ticketId}/abandon`,
    {},
    { auth: f.auth },
  );
  assert.equal(abandon.status, 202);
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 409);
  assert.equal(res.body.code, 'abandoned');

  // Expired (never started, past issuedAt + 60s).
  const h2 = await createTestHarness();
  const f2 = await setupPlayerWithTicket(h2, 'JA1ABC', {
    poolCount: 1,
    start: false,
  });
  const expired = await submitPayload(h2, f2.auth, f2.ticket, f2.payload, {
    submitAt: f2.ticket.issuedAt + 70_000,
  });
  assert.equal(expired.status, 410);
  assert.equal(expired.body.code, 'ticket_expired');
  const row2 = await ticketRow(h2, f2.ticket.ticketId);
  assert.equal(row2.status, 'expired');
  assert.equal(row2.consumed_reason, null);

  // Voided ticket.
  const h3 = await createTestHarness();
  const f3 = await setupPlayerWithTicket(h3, 'JA1ABC', { poolCount: 1 });
  await dbRun(
    h3.db,
    `UPDATE tickets SET status = 'voided' WHERE id = ?`,
    f3.ticket.ticketId,
  );
  const voided = await submitPayload(h3, f3.auth, f3.ticket, f3.payload, {
    submitAt: f3.submitAt,
  });
  assert.equal(voided.status, 410);
  assert.equal(voided.body.code, 'ticket_voided');
});

test('wall clock upper bound past expiresAt returns 410 and lazy-expires ticket', async () => {
  const { h, flow: f } = await flow();
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.ticket.expiresAt + 1,
  });
  assert.equal(res.status, 410);
  assert.equal(res.body.code, 'ticket_expired');
  const row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'expired');
});

test('idempotent replay and run payload conflict for the same runId', async () => {
  const { h, flow: f } = await flow();
  const first = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(first.status, 200, JSON.stringify(first.body));
  assert.equal(first.body.duplicate, false);
  assert.equal(first.body.initialStatus, 'verified');
  // Replay identical payload after the ticket is consumed.
  h.clock.advance(50_000);
  const replay = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    f.payload,
    { auth: f.auth },
  );
  assert.equal(replay.status, 200);
  assert.equal(replay.body.duplicate, true);
  assert.equal(replay.body.verifiedScore, first.body.verifiedScore);
  // Different payload same runId -> 409 conflict without changing stored hash.
  const changed = structuredClone(f.payload);
  changed.answers = [];
  const conflict = await h.json(
    'POST',
    `/api/lb/v1/runs/${f.ticket.runId}/result`,
    changed,
    { auth: f.auth },
  );
  assert.equal(conflict.status, 409);
  assert.equal(conflict.body.code, 'run_payload_conflict');
  const runs = await h.db
    .prepare('SELECT * FROM runs WHERE id = ?')
    .bind(f.ticket.runId)
    .all();
  assert.equal(runs.results.length, 1);
});

test('manifest untrusted and pack integrity failures return 503 without consuming the ticket', async () => {
  // Manifest missing from R2.
  {
    const { h, flow: f } = await flow();
    const row = await ticketRow(h, f.ticket.ticketId);
    await h.buckets.packs.delete(`manifests/v${row.manifest_version}.json`);
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'manifest_untrusted');
    const after = await ticketRow(h, f.ticket.ticketId);
    assert.equal(after.status, 'open');
    assert.equal(after.malformed_attempts, 0);
    const runCount = await dbFirst<{ cnt: number }>(
      h.db,
      'SELECT COUNT(*) AS cnt FROM runs',
    );
    assert.equal(runCount?.cnt, 0);
  }
  // Trust policy change after a successful verification must be re-evaluated.
  {
    const { h, flow: f } = await flow();
    const second = await setupPlayerWithTicket(h, 'JA2ABC', {
      seedPool: false,
    });
    assert.ok(second.ticket);
    const firstRes = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(firstRes.status, 200);
    // Revoke the manifest version from trust config (policy, not signature cache).
    const row2 = await ticketRow(h, second.ticket.ticketId);
    assert.ok(row2.manifest_version);
    const trust = JSON.parse(String(h.env.MANIFEST_TRUST)) as {
      minManifestVersion: number;
      versions: Record<string, Record<string, unknown>>;
    };
    const versionEntry = trust.versions[String(row2.manifest_version)];
    assert.ok(versionEntry);
    versionEntry.acceptExisting = false;
    versionEntry.issueNew = false;
    h.setVar('MANIFEST_TRUST', JSON.stringify(trust));
    h.setVar('ISSUE_NEW_MANIFEST_VERSIONS', '[1]');
    const res2 = await submitPayload(
      h,
      second.auth,
      second.ticket,
      second.payload,
      {
        submitAt: second.submitAt,
      },
    );
    assert.equal(res2.status, 503);
    assert.equal(res2.body.code, 'manifest_untrusted');
    const after2 = await ticketRow(h, second.ticket.ticketId);
    assert.equal(after2.status, 'open');
  }
  // Corrupted pack bytes -> pack_integrity_failed, incident recorded.
  {
    const { h, flow: f } = await flow();
    const ticket = await ticketRow(h, f.ticket.ticketId);
    const packKey = String(ticket.pack_object_key);
    const bytes = new Uint8Array([1, 2, 3, 4, 5]);
    await h.buckets.packs.put(packKey, bytes);
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 503);
    assert.equal(res.body.code, 'pack_integrity_failed');
    assert.ok(h.incidents.includes('pack_integrity_failed'));
    const after = await ticketRow(h, f.ticket.ticketId);
    assert.equal(after.status, 'open');
    const incident = await dbFirst<{ kind: string }>(
      h.db,
      `SELECT kind FROM integrity_incidents WHERE kind = 'pack_integrity_failed' LIMIT 1`,
    );
    assert.ok(incident);
  }
});

test('revoked seed_pool rows do not block submission of already-issued tickets', async () => {
  const { h, flow: f } = await flow();
  await dbRun(
    h.db,
    `UPDATE seed_pool SET status = 'revoked' WHERE pack_hash = ?`,
    f.ticket.packHash,
  );
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 200, JSON.stringify(res.body));
  assert.equal(res.body.status, 'verified');
});

test('incident stop submit / readonly freeze blocks in-flight acceptance with 503 not_committed', async () => {
  const { h, flow: f } = await flow();
  const admin = await h.adminHeaders('alice');
  const create = await h.json(
    'POST',
    '/api/lb/v1/admin/approvals',
    {
      action: 'flags',
      target: 'runtime_flags',
      params: { incidentStopSubmit: true },
      reason: 'incident',
    },
    { headers: admin },
  );
  assert.equal(create.status, 201);
  const approve = await h.json(
    'POST',
    `/api/lb/v1/admin/approvals/${create.body.approvalId}/approve`,
    {},
    { headers: await h.adminHeaders('bob') },
  );
  assert.equal(approve.status, 200, JSON.stringify(approve.body));
  const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
    submitAt: f.submitAt,
  });
  assert.equal(res.status, 503);
  assert.equal(res.body.code, 'not_committed');
  const row = await ticketRow(h, f.ticket.ticketId);
  assert.equal(row.status, 'open');
  const runCount = await dbFirst<{ cnt: number }>(
    h.db,
    'SELECT COUNT(*) AS cnt FROM runs',
  );
  assert.equal(runCount?.cnt, 0);
});

test('timeline boundary vectors through the API (first served 65000 vs 65001)', async () => {
  // 65000 allowed
  {
    const { h, flow: f } = await flow();
    const payload = structuredClone(f.payload);
    payload.served = [{ ordinal: 0, atMs: 65_000 }];
    payload.answers = [];
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
  }
  // 65001 rejected timeline_invalid
  {
    const { h, flow: f } = await flow();
    const payload = structuredClone(f.payload);
    payload.served = [{ ordinal: 0, atMs: 65_001 }];
    payload.answers = [];
    const res = await submitPayload(h, f.auth, f.ticket, payload, {
      submitAt: f.submitAt,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'timeline_invalid');
  }
  // exact wall clock tolerance boundary: now = startedAt + 1800000 - 5000 ok
  {
    const { h, flow: f } = await flow();
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.startedAt + 1_800_000 - 5_000,
    });
    assert.equal(res.status, 200, JSON.stringify(res.body));
  }
  // 1ms earlier rejected
  {
    const { h, flow: f } = await flow();
    const res = await submitPayload(h, f.auth, f.ticket, f.payload, {
      submitAt: f.startedAt + 1_800_000 - 5_001,
    });
    assert.equal(res.status, 422);
    assert.equal(res.body.rejectReason, 'timeline_invalid');
  }
});

void buildPayload;
