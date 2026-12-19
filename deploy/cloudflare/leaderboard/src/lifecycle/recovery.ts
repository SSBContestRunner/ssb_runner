// Recovery code verification with uniform failure and per-player/IP counters.

import type { PlayerRow } from '../domain/models.ts';
import { ProblemError } from '../http/problem.ts';
import { incrementDailyCounter } from '../http/rateLimit.ts';
import type { AppRuntime } from '../http/runtime.ts';
import { sha256Hex, timingSafeEqualString } from '../protocol/crypto.ts';

export async function recoveryCodeMatches(
  player: PlayerRow,
  recoveryCode: string,
): Promise<boolean> {
  const hash = await sha256Hex(recoveryCode);
  return timingSafeEqualString(hash, player.recovery_hash);
}

export async function recordRecoveryFailure(
  runtime: AppRuntime,
  playerId: string,
): Promise<void> {
  try {
    await incrementDailyCounter(
      runtime.db,
      runtime.config,
      'recovery_fail_player',
      playerId,
      runtime.now,
    );
    if (runtime.ctx.ip) {
      await incrementDailyCounter(
        runtime.db,
        runtime.config,
        'recovery_fail_ip',
        runtime.ctx.ip,
        runtime.now,
      );
    }
  } catch {
    // Failure counters are best effort and must not change the error response.
  }
}

export async function verifyRecoveryCodeOrThrow(
  runtime: AppRuntime,
  player: PlayerRow,
  recoveryCode: unknown,
  options: { uniformCode?: string } = {},
): Promise<void> {
  if (typeof recoveryCode !== 'string' || recoveryCode.length === 0) {
    await recordRecoveryFailure(runtime, player.id);
    throw new ProblemError(403, options.uniformCode ?? 'recovery_code_invalid');
  }
  const ok = await recoveryCodeMatches(player, recoveryCode);
  if (!ok) {
    await recordRecoveryFailure(runtime, player.id);
    throw new ProblemError(403, options.uniformCode ?? 'recovery_code_invalid');
  }
}
