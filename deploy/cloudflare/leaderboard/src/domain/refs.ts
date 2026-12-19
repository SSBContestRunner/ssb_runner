// Opaque external references and cohort helpers.

import type { AppConfig } from '../config.ts';
import { dayKey } from '../protocol/board.ts';
import { hmacSha256Hex } from '../protocol/crypto.ts';
import type { PlayerRow } from './models.ts';

export async function playerRefHmac(
  config: AppConfig,
  playerId: string,
): Promise<string> {
  return hmacSha256Hex(
    config.serverSecret,
    `lb:v1:playerref:v${config.tombstoneKeyVersion}\n${playerId}`,
  );
}

export function issueCohort(
  player: PlayerRow,
  quotaDay: string,
): 'new' | 'old' | 'whitelist' {
  const createdDay = dayKey(player.created_at);
  return createdDay === quotaDay ? 'new' : 'old';
}
