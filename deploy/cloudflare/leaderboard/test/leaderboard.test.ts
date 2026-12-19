import assert from 'node:assert/strict';
import test from 'node:test';
import { dbAll, dbFirst, dbRun } from '../src/db/client.ts';
import {
  rebuildAllBoards,
  reconcileBoards,
} from '../src/leaderboard/recompute.ts';
import { windowKeysForEndedAt } from '../src/protocol/board.ts';
import { createTestHarness, type TestHarness } from './harness/harness.ts';
import {
  canonicalBoardKey,
  insertRunRow,
  recomputeRun,
} from './harness/payloads.ts';

const QUERY_BASE =
  '/api/lb/v1/leaderboards?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1';

const MINE_BASE =
  '/api/lb/v1/leaderboards/mine?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=1&seedPoolVersion=1';

const WEEK_END = 1_767_225_600_000; // 2026-01-01T00:00:00Z (ISO 2026-W01)

async function createPlayer(
  h: TestHarness,
  callsign = 'JA1ABC',
): Promise<{
  playerId: string;
  auth: any;
  recoveryCode: string;
  publicId: string;
}> {
  const reg = await h.register(callsign);
  assert.equal(reg.status, 201, JSON.stringify(reg.body));
  return {
    playerId: reg.body.playerId,
    auth: reg.auth,
    recoveryCode: reg.body.recoveryCode,
    publicId: reg.body.publicId,
  };
}

async function boardRows(
  h: TestHarness,
  playerId: string,
): Promise<Record<string, any>[]> {
  return dbAll<Record<string, any>>(
    h.db,
    'SELECT * FROM player_board_scores WHERE player_id = ? ORDER BY window_key',
    playerId,
  );
}

test('canonical recompute handles 1/2/3/4 runs, top3 totals and same-run best_*', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const player = await createPlayer(h);
  const base = WEEK_END - 3_600_000;
  const specs = [
    { score: 50, qso: 3, endedAt: base + 1000, runId: 'a' },
    { score: 80, qso: 5, endedAt: base + 2000, runId: 'b' },
    { score: 70, qso: 4, endedAt: base + 3000, runId: 'c' },
    { score: 90, qso: 6, endedAt: base + 4000, runId: 'd' },
  ];
  for (let i = 0; i < specs.length; i += 1) {
    const spec = specs[i]!;
    await insertRunRow(h, {
      playerId: player.playerId,
      boardKey,
      verifiedScore: spec.score,
      verifiedQsoCount: spec.qso,
      startedAt: spec.endedAt - 1_800_000,
      endedAt: spec.endedAt,
      durationSeconds: 1800,
    });
    await recomputeRun(h, player.playerId, boardKey, spec.endedAt);
    const rows = await boardRows(h, player.playerId);
    const all = rows.find((r) => r.window_key === 'all');
    assert.ok(all, `run ${i + 1} materialized`);
    assert.equal(all.run_count, i + 1);
    const sorted = specs
      .slice(0, i + 1)
      .sort(
        (a, b) =>
          b.score - a.score ||
          b.qso - a.qso ||
          a.endedAt - b.endedAt ||
          a.runId.localeCompare(b.runId),
      );
    assert.equal(all.top1, sorted[0]?.score);
    assert.equal(all.top2, sorted[1]?.score ?? null);
    assert.equal(all.top3, sorted[2]?.score ?? null);
    const total =
      (sorted[0]?.score ?? 0) +
      (sorted[1]?.score ?? 0) +
      (sorted[2]?.score ?? 0);
    assert.equal(all.board_total, total);
    assert.equal(all.board_score, total / 3);
    // best_* all from rank-1 run
    assert.equal(all.best_qso, sorted[0]?.qso);
    assert.equal(all.best_rate, ((sorted[0]?.qso ?? 0) * 3600) / 1800);
    assert.equal(all.best_end, sorted[0]?.endedAt);
    assert.ok(all.best_run_id);
    // run_count grows beyond 3 but top values stay.
    assert.equal(rows.length, 3);
  }
});

test('ties sort by qso desc, endedAt asc, runId asc and best_* stays on same run', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const player = await createPlayer(h);
  const base = WEEK_END - 7_200_000;
  const endedA = base + 1000;
  const endedB = base + 2000;
  const runA = await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 60,
    verifiedQsoCount: 5,
    startedAt: endedA - 1_800_000,
    endedAt: endedA,
  });
  const runB = await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 60,
    verifiedQsoCount: 5,
    startedAt: endedB - 1_800_000,
    endedAt: endedB,
  });
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 60,
    verifiedQsoCount: 4,
    startedAt: base + 500,
    endedAt: base + 500 + 1_800_000,
  });
  await recomputeRun(h, player.playerId, boardKey, endedA);
  await recomputeRun(h, player.playerId, boardKey, endedB);
  const all = (await boardRows(h, player.playerId)).find(
    (r) => r.window_key === 'all',
  );
  assert.equal(all?.run_count, 3);
  // runA and runB tie on score/qso; runA has earlier endedAt -> rank 1.
  assert.equal(all?.best_end, endedA);
  assert.equal(all?.best_run_id, runA);
  assert.notEqual(runA, runB);
  assert.equal(all?.top1, 60);
  assert.equal(all?.top2, 60);
  assert.equal(all?.top3, 60);
});

test('eligibility matrix filters 0-qso, quarantined, hidden, ineligible and inactive players', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const player = await createPlayer(h, 'JA1ABC');
  const base = WEEK_END - 3_600_000;
  const ts = (offset: number) => base + offset;
  // eligible verified with qso > 0
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 70,
    verifiedQsoCount: 4,
    endedAt: ts(1000),
    startedAt: ts(1000) - 1_800_000,
  });
  // verified 0 qso -> excluded
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 0,
    verifiedQsoCount: 0,
    endedAt: ts(2000),
    startedAt: ts(2000) - 1_800_000,
  });
  // quarantined -> excluded
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    status: 'quarantined',
    verifiedScore: 90,
    verifiedQsoCount: 6,
    endedAt: ts(3000),
    startedAt: ts(3000) - 1_800_000,
  });
  // hidden -> excluded
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    visibility: 'hidden',
    verifiedScore: 95,
    verifiedQsoCount: 6,
    endedAt: ts(4000),
    startedAt: ts(4000) - 1_800_000,
  });
  // leaderboard_eligible=0 -> excluded
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    leaderboardEligible: 0,
    verifiedScore: 96,
    verifiedQsoCount: 6,
    endedAt: ts(5000),
    startedAt: ts(5000) - 1_800_000,
  });
  await recomputeRun(h, player.playerId, boardKey, ts(1000));
  await recomputeRun(h, player.playerId, boardKey, ts(6000));
  let all = await boardRows(h, player.playerId);
  const allRow = all.find((r) => r.window_key === 'all');
  assert.equal(allRow?.run_count, 1);
  assert.equal(allRow?.top1, 70);
  assert.equal(allRow?.top2, null);

  // Banning player removes materialized rows on recompute.
  await dbRun(
    h.db,
    `UPDATE players SET status = 'banned' WHERE id = ?`,
    player.playerId,
  );
  await recomputeRun(h, player.playerId, boardKey, ts(1000));
  await recomputeRun(h, player.playerId, boardKey, ts(2000));
  await recomputeRun(h, player.playerId, boardKey, ts(3000));
  await recomputeRun(h, player.playerId, boardKey, ts(4000));
  await recomputeRun(h, player.playerId, boardKey, ts(5000));
  all = await boardRows(h, player.playerId);
  assert.equal(all.length, 0);
});

test('windows assign by ended_at into all/week/month (not submitted_at)', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const player = await createPlayer(h);
  // ended 2025-12-29T00:00Z -> week 2026-W01 (Monday boundary), month 2025-12.
  const endedAt = 1_766_966_400_000;
  const keys = windowKeysForEndedAt(endedAt);
  assert.equal(keys.week, 'week:2026-W01');
  assert.equal(keys.month, 'month:2025-12');
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 40,
    verifiedQsoCount: 4,
    endedAt,
    startedAt: endedAt - 1_800_000,
    submittedAt: Date.UTC(2026, 1, 15),
  });
  await recomputeRun(h, player.playerId, boardKey, endedAt);
  const rows = await boardRows(h, player.playerId);
  const names = rows.map((r) => r.window_key).sort();
  assert.deepEqual(names, ['all', 'month:2025-12', 'week:2026-W01']);
  for (const row of rows) {
    assert.equal(row.run_count, 1);
    assert.equal(row.top1, 40);
  }
  // Query each overlapping window returns the player when ranked (need >=3 runs).
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 41,
    verifiedQsoCount: 4,
    endedAt: endedAt + 1000,
    startedAt: endedAt + 1000 - 1_800_000,
  });
  await insertRunRow(h, {
    playerId: player.playerId,
    boardKey,
    verifiedScore: 42,
    verifiedQsoCount: 4,
    endedAt: endedAt + 2000,
    startedAt: endedAt + 2000 - 1_800_000,
  });
  await recomputeRun(h, player.playerId, boardKey, endedAt + 2000);
  const week = await h.json('GET', `${QUERY_BASE}&window=week:2026-W01`);
  assert.equal(week.status, 200);
  assert.equal(week.body.windowKey, 'week:2026-W01');
  assert.equal(week.body.total, 1);
  assert.equal(week.body.entries[0].runCount, 3);
  const month = await h.json('GET', `${QUERY_BASE}&window=month:2025-12`);
  assert.equal(month.body.total, 1);
  const wrongMonth = await h.json('GET', `${QUERY_BASE}&window=month:2026-01`);
  assert.equal(wrongMonth.body.total, 0);
});

test('public leaderboard ordering, fields, pagination and Anonymous privacy', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = WEEK_END - 3_600_000;
  const players: Array<{
    playerId: string;
    auth: any;
    publicId: string;
    recoveryCode: string;
  }> = [];
  const scores = [100, 100, 95, 90, 80];
  for (let i = 0; i < scores.length; i += 1) {
    const p = await createPlayer(h, `JA${i + 1}ABC`);
    players.push(p);
    const score = scores[i] ?? 0;
    // 3 runs per player, best score as given.
    for (let r = 0; r < 3; r += 1) {
      const endedAt = base + i * 1000 + r * 100;
      await insertRunRow(h, {
        playerId: p.playerId,
        boardKey,
        verifiedScore: r === 0 ? score : score - 10,
        verifiedQsoCount: 5,
        startedAt: endedAt - 1_800_000,
        endedAt,
        stationCallsign: `JA${i + 1}ABC`,
      });
    }
    await recomputeRun(h, p.playerId, boardKey, base + i * 1000);
  }
  const first = await h.json('GET', `${QUERY_BASE}&window=all&limit=2`);
  assert.equal(first.status, 200);
  assert.equal(first.response.headers.get('cache-control'), 'no-store');
  assert.equal(first.body.boardKey, boardKey);
  assert.equal(first.body.windowKey, 'all');
  assert.equal(first.body.total, 5);
  assert.equal(first.body.entries.length, 2);
  assert.equal(first.body.entries[0].rank, 1);
  assert.equal(first.body.entries[0].boardTotal, 100 + 90 + 90);
  assert.ok(first.body.nextCursor);
  for (const entry of first.body.entries) {
    assert.equal(entry.playerId, undefined);
    assert.equal(entry.bestRunId, undefined);
    assert.equal(entry.best_run_id, undefined);
    assert.ok(entry.publicId.startsWith('pb_'));
    assert.equal(entry.callsignVerified, false);
    assert.equal(entry.continent, 'AS');
    assert.equal(entry.runCount, 3);
    assert.equal(typeof entry.boardScore, 'number');
    assert.equal(typeof entry.bestRate, 'number');
  }
  // Second page continues keyset without duplicates.
  const second = await h.json(
    'GET',
    `${QUERY_BASE}&window=all&limit=2&cursor=${encodeURIComponent(first.body.nextCursor)}`,
  );
  assert.equal(second.status, 200);
  assert.equal(second.body.entries[0].rank, 3);
  const seen = new Set<string>();
  for (const e of [...first.body.entries, ...second.body.entries]) {
    assert.equal(seen.has(e.publicId), false);
    seen.add(e.publicId);
  }
  const third = await h.json(
    'GET',
    `${QUERY_BASE}&window=all&limit=2&cursor=${encodeURIComponent(second.body.nextCursor)}`,
  );
  assert.equal(third.body.entries.length, 1);
  assert.equal(third.body.nextCursor, null);

  // Invalid params -> 400 invalid_query.
  assert.equal(
    (await h.json('GET', `${QUERY_BASE}&window=week:2026-W99`)).status,
    400,
  );
  assert.equal((await h.json('GET', `${QUERY_BASE}&limit=0`)).status, 400);
  assert.equal((await h.json('GET', `${QUERY_BASE}&limit=101`)).status, 400);
  assert.equal(
    (await h.json('GET', `${QUERY_BASE}&window=all&foo=bar`)).status,
    400,
  );
  assert.equal(
    (await h.json('GET', '/api/lb/v1/leaderboards?window=all')).status,
    400,
  );
  assert.equal(
    (await h.json('GET', `${QUERY_BASE}&cursor=not-a-cursor`)).status,
    400,
  );

  // Hide callsign -> Anonymous (null callsign + null displayName) with publicId.
  const target = players[0]!;
  const hidden = await h.json(
    'POST',
    '/api/lb/v1/me/privacy',
    { hideCallsign: true, recoveryCode: target.recoveryCode },
    { auth: target.auth },
  );
  assert.equal(hidden.status, 200);
  const afterHide = await h.json('GET', `${QUERY_BASE}&window=all&limit=100`);
  const entry = afterHide.body.entries.find(
    (e: any) => e.publicId === target.publicId,
  );
  assert.ok(entry);
  assert.equal(entry.callsign, null);
  assert.equal(entry.displayName, null);
  assert.equal(JSON.stringify(afterHide.body).includes('JA1ABC'), false);
});

test('cache epoch invalidates public reads after privacy/delete changes', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = WEEK_END - 3_600_000;
  const p = await createPlayer(h, 'JA1ABC');
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    await insertRunRow(h, {
      playerId: p.playerId,
      boardKey,
      verifiedScore: 70 + r,
      verifiedQsoCount: 4,
      startedAt: endedAt - 1_800_000,
      endedAt,
    });
  }
  await recomputeRun(h, p.playerId, boardKey, base + 2000);
  const first = await h.json('GET', `${QUERY_BASE}&window=all`);
  assert.equal(first.body.entries[0].callsign, 'JA1ABC');
  // Privacy toggle bumps epoch; next read sees Anonymous immediately.
  const privacy = await h.json(
    'POST',
    '/api/lb/v1/me/privacy',
    { hideCallsign: true, recoveryCode: p.recoveryCode },
    { auth: p.auth },
  );
  assert.equal(privacy.status, 200);
  const second = await h.json('GET', `${QUERY_BASE}&window=all`);
  assert.equal(second.body.entries[0].callsign, null);
  assert.equal(second.body.entries[0].displayName, null);
  // Delete request (pending_deletion) removes player from public board immediately.
  const del = await h.json(
    'DELETE',
    '/api/lb/v1/me',
    { recoveryCode: p.recoveryCode },
    { auth: p.auth },
  );
  assert.equal(del.status, 202);
  const third = await h.json('GET', `${QUERY_BASE}&window=all`);
  assert.equal(third.body.total, 0);
  assert.equal(third.body.entries.length, 0);
});

test('/mine requires auth, returns consistent rank and unranked for <3 runs', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = WEEK_END - 3_600_000;
  const unauth = await h.json('GET', `${MINE_BASE}&window=all`);
  assert.equal(unauth.status, 401);
  const p1 = await createPlayer(h, 'JA1ABC');
  const p2 = await createPlayer(h, 'JA2ABC');
  for (let r = 0; r < 3; r += 1) {
    const endedAt = base + r * 1000;
    await insertRunRow(h, {
      playerId: p1.playerId,
      boardKey,
      verifiedScore: 80,
      verifiedQsoCount: 5,
      startedAt: endedAt - 1_800_000,
      endedAt,
    });
    await insertRunRow(h, {
      playerId: p2.playerId,
      boardKey,
      verifiedScore: 60,
      verifiedQsoCount: 4,
      startedAt: endedAt - 1_800_000,
      endedAt: endedAt + 100,
    });
  }
  await recomputeRun(h, p1.playerId, boardKey, base + 2000);
  await recomputeRun(h, p2.playerId, boardKey, base + 2100);
  const mine1 = await h.json('GET', `${MINE_BASE}&window=all`, undefined, {
    auth: p1.auth,
  });
  assert.equal(mine1.status, 200);
  assert.equal(mine1.response.headers.get('cache-control'), 'no-store');
  assert.equal(mine1.body.ranked, true);
  assert.equal(mine1.body.rank, 1);
  assert.equal(mine1.body.total, 2);
  assert.equal(mine1.body.runCount, 3);
  assert.equal(mine1.body.boardTotal, 240);
  const mine2 = await h.json('GET', `${MINE_BASE}&window=all`, undefined, {
    auth: p2.auth,
  });
  assert.equal(mine2.body.rank, 2);

  // Under 3 runs -> unranked, rank null.
  const p3 = await createPlayer(h, 'JA3ABC');
  await insertRunRow(h, {
    playerId: p3.playerId,
    boardKey,
    verifiedScore: 90,
    verifiedQsoCount: 6,
    startedAt: base - 1_800_000,
    endedAt: base,
  });
  await recomputeRun(h, p3.playerId, boardKey, base);
  const mine3 = await h.json('GET', `${MINE_BASE}&window=all`, undefined, {
    auth: p3.auth,
  });
  assert.equal(mine3.body.ranked, false);
  assert.equal(mine3.body.rank, null);
  assert.equal(mine3.body.runCount, 1);
});

test('reconcile and full rebuild from runs match independent oracle', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const base = WEEK_END - 3_600_000;
  const players: string[] = [];
  for (let i = 0; i < 3; i += 1) {
    const p = await createPlayer(h, `JA${i + 1}ABC`);
    players.push(p.playerId);
    for (let r = 0; r < 4; r += 1) {
      const endedAt = base + i * 1000 + r * 10;
      const score = (i + 1) * 20 + r * 5;
      await insertRunRow(h, {
        playerId: p.playerId,
        boardKey,
        verifiedScore: score,
        verifiedQsoCount: r + 1,
        startedAt: endedAt - 1_800_000,
        endedAt,
        status: r === 3 ? 'quarantined' : 'verified',
        visibility: r === 2 ? 'hidden' : 'public',
      });
    }
  }
  await rebuildAllBoards(h.db, h.clock.now(), { wipe: true });
  const before = await dbAll<Record<string, any>>(
    h.db,
    `SELECT player_id, board_key, window_key, run_count, top1, top2, top3, board_total, board_score, best_qso, best_rate, best_end, best_run_id
     FROM player_board_scores ORDER BY player_id, window_key`,
  );
  assert.ok(before.length > 0);
  // Oracle: per player, eligible = verified/public; 0 qso excluded; top3.
  for (const playerId of players) {
    const runs = await dbAll<any>(
      h.db,
      `SELECT * FROM runs WHERE player_id = ? AND status = 'verified' AND visibility = 'public' AND leaderboard_eligible = 1 AND verified_qso_count > 0`,
      playerId,
    );
    const sorted = runs.sort(
      (a, b) =>
        b.verified_score - a.verified_score ||
        b.verified_qso_count - a.verified_qso_count ||
        a.ended_at - b.ended_at ||
        (a.id < b.id ? -1 : 1),
    );
    const allRow = before.find(
      (r) => r.player_id === playerId && r.window_key === 'all',
    );
    assert.ok(allRow);
    assert.equal(allRow.run_count, sorted.length);
    assert.equal(allRow.top1, sorted[0]?.verified_score ?? null);
    assert.equal(allRow.top2, sorted[1]?.verified_score ?? null);
    assert.equal(allRow.top3, sorted[2]?.verified_score ?? null);
    const total =
      (sorted[0]?.verified_score ?? 0) +
      (sorted[1]?.verified_score ?? 0) +
      (sorted[2]?.verified_score ?? 0);
    assert.equal(allRow.board_total, total);
    assert.equal(allRow.best_run_id, sorted[0]?.id);
    assert.equal(allRow.best_end, sorted[0]?.ended_at);
  }
  // Wipe and reconcile rebuilds identical rows.
  await dbRun(h.db, 'DELETE FROM player_board_scores');
  const report = await reconcileBoards(h.db, h.clock.now());
  const after = await dbAll<Record<string, any>>(
    h.db,
    `SELECT player_id, board_key, window_key, run_count, top1, top2, top3, board_total, board_score, best_qso, best_rate, best_end, best_run_id
     FROM player_board_scores ORDER BY player_id, window_key`,
  );
  assert.deepEqual(after, before);
  assert.equal(report.diffs.length, before.length);
  // Second reconcile with no changes reports zero diffs.
  const second = await reconcileBoards(h.db, h.clock.now());
  assert.equal(second.diffs.length, 0);
});

test('leaderboard cache does not cross board/window dimensions', async () => {
  const h = await createTestHarness();
  const boardKey = await canonicalBoardKey();
  const p = await createPlayer(h);
  const base = WEEK_END + 1000;
  for (let r = 0; r < 3; r += 1) {
    await insertRunRow(h, {
      playerId: p.playerId,
      boardKey,
      verifiedScore: 75,
      verifiedQsoCount: 4,
      startedAt: base + r * 100 - 1_800_000,
      endedAt: base + r * 100,
    });
  }
  await recomputeRun(h, p.playerId, boardKey, base + 200);
  const all = await h.json('GET', `${QUERY_BASE}&window=all`);
  const month = await h.json('GET', `${QUERY_BASE}&window=month:2026-01`);
  const week = await h.json('GET', `${QUERY_BASE}&window=week:2026-W01`);
  assert.equal(all.body.windowKey, 'all');
  assert.equal(month.body.windowKey, 'month:2026-01');
  assert.equal(week.body.windowKey, 'week:2026-W01');
  assert.equal(all.body.total, 1);
  assert.equal(month.body.total, 1);
  assert.equal(week.body.total, 1);
  // A different board dimension has zero entries and a different boardKey.
  const otherBoard = await h.json(
    'GET',
    '/api/lb/v1/leaderboards?contestId=CQ-WPX&modeId=run&difficultyId=standard&durationBucket=1800s&rulesetVersion=1&contentVersion=2026-12-15.v1&generatorVersion=2&seedPoolVersion=1&window=all',
  );
  assert.equal(otherBoard.status, 200);
  assert.notEqual(otherBoard.body.boardKey, boardKey);
  assert.equal(otherBoard.body.total, 0);
  void boardRows;
  void dbFirst;
});
