-- Additional operational indexes (forward-only migration; safe on existing data).

CREATE INDEX IF NOT EXISTS admin_approvals_action_idx ON admin_approvals(action, status);
CREATE INDEX IF NOT EXISTS runs_review_queue_idx ON runs(status, quarantined_at, risk_score);
CREATE INDEX IF NOT EXISTS callsign_claims_claimant_idx ON callsign_claims(claimant_player_id, status);
CREATE INDEX IF NOT EXISTS tickets_player_run_idx ON tickets(player_id, run_id);
