// Runtime Worker entrypoint for the online leaderboard.

import { createWorker } from './app.ts';
import type { ExecutionContext, LeaderboardEnv } from './types.ts';

const worker = createWorker();

export default {
  fetch(
    request: Request,
    env: LeaderboardEnv,
    ctx: ExecutionContext,
  ): Promise<Response> {
    return worker.fetch(request, env, ctx);
  },
  scheduled(
    event: { scheduledTime: number; cron: string },
    env: LeaderboardEnv,
    ctx: ExecutionContext,
  ): Promise<void> {
    return worker.scheduled
      ? worker.scheduled(event, env, ctx)
      : Promise.resolve();
  },
};
