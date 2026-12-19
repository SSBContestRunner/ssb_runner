-- Leaderboard v1 initial schema (Protocol v1 / stages 4-13).
-- All timestamps are UTC milliseconds (integers). All state columns use CHECK whitelists.

CREATE TABLE IF NOT EXISTS players (
  id TEXT PRIMARY KEY,
  public_id TEXT NOT NULL UNIQUE,
  hide_callsign INTEGER NOT NULL DEFAULT 0 CHECK (hide_callsign IN (0, 1)),
  claim_only INTEGER NOT NULL DEFAULT 0 CHECK (claim_only IN (0, 1)),
  display_name TEXT,
  name_norm TEXT UNIQUE,
  binding_version INTEGER NOT NULL DEFAULT 1,
  station_callsign TEXT,
  station_continent TEXT CHECK (station_continent IS NULL OR station_continent IN ('AF', 'AS', 'EU', 'NA', 'OC', 'SA')),
  callsign_verified INTEGER NOT NULL DEFAULT 0 CHECK (callsign_verified IN (0, 1)),
  callsign_changed_at INTEGER,
  token_hash TEXT NOT NULL,
  token_expires_at INTEGER NOT NULL,
  token_version INTEGER NOT NULL DEFAULT 1,
  last_seen_at INTEGER NOT NULL,
  recovery_hash TEXT NOT NULL,
  recovery_salt TEXT,
  consent_version TEXT,
  consented_at INTEGER,
  created_at INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'pending_deletion', 'banned')),
  delete_requested_at INTEGER,
  purge_after INTEGER,
  security_version INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS players_status_idx ON players(status);
CREATE INDEX IF NOT EXISTS players_purge_idx ON players(status, purge_after);

CREATE TABLE IF NOT EXISTS deleted_callsigns (
  name_hmac TEXT PRIMARY KEY,
  key_version INTEGER NOT NULL,
  source TEXT NOT NULL CHECK (source IN ('change_callsign', 'delete', 'admin', 'claim')),
  deleted_at INTEGER NOT NULL,
  purge_after INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS deleted_callsigns_purge_idx ON deleted_callsigns(purge_after);

CREATE TABLE IF NOT EXISTS seed_pool (
  seed INTEGER NOT NULL,
  pool_epoch INTEGER NOT NULL,
  station_continent TEXT NOT NULL CHECK (station_continent IN ('AF', 'AS', 'EU', 'NA', 'OC', 'SA')),
  variant_nonce TEXT NOT NULL,
  contest_id TEXT NOT NULL,
  mode_id TEXT NOT NULL,
  difficulty_id TEXT NOT NULL,
  ruleset_version INTEGER NOT NULL,
  content_version TEXT NOT NULL,
  generator_version INTEGER NOT NULL,
  seed_pool_version INTEGER NOT NULL,
  manifest_version INTEGER NOT NULL,
  pack_hash TEXT NOT NULL,
  pack_object_key TEXT NOT NULL,
  pack_length INTEGER NOT NULL,
  question_seed INTEGER NOT NULL,
  audio_seed INTEGER NOT NULL,
  quality_json TEXT NOT NULL DEFAULT '{}',
  max_score INTEGER NOT NULL,
  pick_rank INTEGER NOT NULL CHECK (pick_rank <> 0),
  status TEXT NOT NULL DEFAULT 'available' CHECK (status IN ('available', 'issued', 'revoked', 'retired')),
  issued_at INTEGER,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (seed, pool_epoch, station_continent, contest_id, mode_id, difficulty_id, ruleset_version, content_version, generator_version, seed_pool_version)
);

CREATE UNIQUE INDEX IF NOT EXISTS seed_pool_pack_unique ON seed_pool(pack_hash);
CREATE UNIQUE INDEX IF NOT EXISTS seed_pool_pick_rank_unique ON seed_pool(pick_rank);
CREATE INDEX IF NOT EXISTS seed_pool_available ON seed_pool(contest_id, mode_id, difficulty_id, ruleset_version, content_version, generator_version, seed_pool_version, station_continent, status, pick_rank);

CREATE TABLE IF NOT EXISTS seed_pool_batches (
  batch_id TEXT PRIMARY KEY,
  pool_epoch INTEGER NOT NULL,
  manifest_version INTEGER NOT NULL,
  item_count INTEGER NOT NULL,
  digest TEXT NOT NULL,
  actor TEXT,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS tickets (
  id TEXT PRIMARY KEY,
  player_id TEXT NOT NULL,
  run_id TEXT NOT NULL UNIQUE,
  issue_attempt_id TEXT NOT NULL,
  contest_id TEXT NOT NULL,
  mode_id TEXT NOT NULL,
  difficulty_id TEXT NOT NULL,
  duration_seconds INTEGER NOT NULL,
  station_callsign TEXT NOT NULL,
  station_continent TEXT NOT NULL CHECK (station_continent IN ('AF', 'AS', 'EU', 'NA', 'OC', 'SA')),
  question_seed INTEGER NOT NULL,
  audio_seed INTEGER NOT NULL,
  variant_nonce TEXT NOT NULL,
  accent_id TEXT NOT NULL DEFAULT 'auto' CHECK (accent_id = 'auto'),
  binding_version INTEGER NOT NULL,
  consent_version TEXT NOT NULL,
  pack_hash TEXT NOT NULL,
  pack_object_key TEXT NOT NULL,
  pack_length INTEGER NOT NULL,
  max_score INTEGER NOT NULL,
  manifest_version INTEGER NOT NULL,
  ruleset_version INTEGER NOT NULL,
  generator_version INTEGER NOT NULL,
  content_version TEXT NOT NULL,
  seed_pool_version INTEGER NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('open', 'consumed', 'expired', 'frozen', 'voided')),
  malformed_attempts INTEGER NOT NULL DEFAULT 0,
  reserved_at INTEGER NOT NULL,
  quota_day TEXT NOT NULL,
  reservation_expires_at INTEGER NOT NULL,
  ledger_confirmed_at INTEGER,
  issued_at INTEGER,
  started_at INTEGER,
  expires_at INTEGER,
  consumed_at INTEGER,
  consumed_reason TEXT CHECK (consumed_reason IS NULL OR consumed_reason IN ('submitted', 'abandoned', 'rejected')),
  UNIQUE (player_id, issue_attempt_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS tickets_one_open ON tickets(player_id) WHERE status = 'open';
CREATE UNIQUE INDEX IF NOT EXISTS tickets_pack_unique ON tickets(pack_hash);
CREATE INDEX IF NOT EXISTS tickets_quota ON tickets(player_id, quota_day);
CREATE INDEX IF NOT EXISTS tickets_run_idx ON tickets(run_id);
CREATE INDEX IF NOT EXISTS tickets_player_status_idx ON tickets(player_id, status);

CREATE TABLE IF NOT EXISTS runs (
  id TEXT PRIMARY KEY,
  player_id TEXT NOT NULL,
  ticket_id TEXT NOT NULL,
  contest_id TEXT NOT NULL,
  mode_id TEXT NOT NULL,
  difficulty_id TEXT NOT NULL,
  duration_seconds INTEGER NOT NULL,
  station_callsign TEXT NOT NULL,
  station_continent TEXT NOT NULL,
  accent_id TEXT NOT NULL DEFAULT 'auto',
  binding_version INTEGER NOT NULL,
  leaderboard_eligible INTEGER NOT NULL DEFAULT 1 CHECK (leaderboard_eligible IN (0, 1)),
  initial_status TEXT NOT NULL CHECK (initial_status IN ('verified', 'quarantined', 'rejected')),
  status TEXT NOT NULL CHECK (status IN ('verified', 'quarantined', 'rejected')),
  review_reason TEXT,
  review_action TEXT,
  reviewed_by TEXT,
  reviewed_at INTEGER,
  review_note TEXT,
  visibility TEXT NOT NULL DEFAULT 'public' CHECK (visibility IN ('public', 'hidden')),
  finished_at_ms INTEGER,
  verified_score INTEGER,
  verified_qso_count INTEGER,
  raw_score INTEGER,
  normalized_score REAL,
  served_count INTEGER,
  answer_count INTEGER,
  pack_hash TEXT NOT NULL,
  pack_object_key TEXT,
  pack_length INTEGER NOT NULL,
  max_score INTEGER NOT NULL,
  content_version TEXT NOT NULL,
  ruleset_version INTEGER NOT NULL,
  generator_version INTEGER NOT NULL,
  seed_pool_version INTEGER NOT NULL,
  manifest_version INTEGER NOT NULL,
  board_key TEXT NOT NULL,
  reject_reason TEXT,
  risk_score REAL,
  risk_flags TEXT,
  evidence_json TEXT,
  quarantined_at INTEGER,
  hidden_at INTEGER,
  hidden_by TEXT CHECK (hidden_by IS NULL OR hidden_by IN ('self', 'admin')),
  unhidden_at INTEGER,
  consent_version TEXT,
  started_at INTEGER,
  ended_at INTEGER,
  submitted_at INTEGER NOT NULL,
  payload_sha256 TEXT NOT NULL,
  detail_key TEXT,
  detail_expires_at INTEGER
);

CREATE UNIQUE INDEX IF NOT EXISTS runs_player_pack_ranked ON runs(player_id, pack_hash) WHERE status IN ('verified', 'quarantined');
CREATE INDEX IF NOT EXISTS runs_rebuild ON runs(player_id, board_key, status, visibility, ended_at);
CREATE INDEX IF NOT EXISTS runs_board_idx ON runs(board_key, status, visibility, ended_at, verified_score DESC, verified_qso_count DESC);
CREATE INDEX IF NOT EXISTS runs_player_status_idx ON runs(player_id, status, visibility);
CREATE INDEX IF NOT EXISTS runs_detail_expiry_idx ON runs(detail_expires_at);

CREATE TABLE IF NOT EXISTS submission_rejections (
  run_id TEXT PRIMARY KEY,
  ticket_id TEXT NOT NULL UNIQUE,
  reason TEXT NOT NULL,
  attempts INTEGER NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS player_board_scores (
  player_id TEXT NOT NULL,
  board_key TEXT NOT NULL,
  window_key TEXT NOT NULL,
  run_count INTEGER NOT NULL DEFAULT 0,
  top1 INTEGER,
  top2 INTEGER,
  top3 INTEGER,
  board_total INTEGER NOT NULL DEFAULT 0,
  board_score REAL,
  best_qso INTEGER,
  best_rate REAL,
  best_end INTEGER,
  best_run_id TEXT,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (player_id, board_key, window_key)
);

CREATE INDEX IF NOT EXISTS player_board_rank_idx ON player_board_scores(board_key, window_key, board_total DESC, best_qso DESC, best_rate DESC, best_end ASC, best_run_id ASC);

CREATE TABLE IF NOT EXISTS player_quota_high_water (
  player_id TEXT NOT NULL,
  utc_day TEXT NOT NULL,
  count INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (player_id, utc_day)
);

CREATE TABLE IF NOT EXISTS daily_budget_high_water (
  utc_day TEXT NOT NULL,
  scope TEXT NOT NULL,
  partition TEXT NOT NULL,
  count INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (utc_day, scope, partition)
);

CREATE TABLE IF NOT EXISTS daily_budget_counters (
  utc_day TEXT NOT NULL,
  scope TEXT NOT NULL,
  partition TEXT NOT NULL,
  count INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (utc_day, scope, partition)
);

CREATE TABLE IF NOT EXISTS ledger_issued_packs (
  pack_hash TEXT PRIMARY KEY,
  ticket_id TEXT NOT NULL,
  restored_from_ledger INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS ledger_issued_attempts (
  player_id TEXT NOT NULL,
  issue_attempt_id TEXT NOT NULL,
  ticket_id TEXT NOT NULL,
  pack_hash TEXT NOT NULL,
  PRIMARY KEY (player_id, issue_attempt_id)
);

CREATE TABLE IF NOT EXISTS rate_counters (
  day_bucket TEXT NOT NULL,
  scope TEXT NOT NULL,
  subject_hmac TEXT NOT NULL,
  count INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (day_bucket, scope, subject_hmac)
);

CREATE INDEX IF NOT EXISTS rate_counters_expiry ON rate_counters(expires_at);

CREATE TABLE IF NOT EXISTS callsign_claims (
  id TEXT PRIMARY KEY,
  claimant_player_id TEXT NOT NULL,
  target_callsign TEXT NOT NULL,
  target_name_norm TEXT NOT NULL,
  evidence_ref TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'withdrawn', 'failed')),
  proposer TEXT,
  approver TEXT,
  decision_note TEXT,
  claimant_binding_version INTEGER NOT NULL,
  target_holder_player_id TEXT,
  target_holder_binding_version INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  decided_at INTEGER
);

CREATE UNIQUE INDEX IF NOT EXISTS callsign_claims_one_pending ON callsign_claims(target_name_norm) WHERE status = 'pending';

CREATE TABLE IF NOT EXISTS admin_audit (
  id TEXT PRIMARY KEY,
  actor TEXT NOT NULL,
  action TEXT NOT NULL,
  target TEXT NOT NULL,
  before_json TEXT,
  after_json TEXT,
  reason TEXT,
  request_id TEXT,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS admin_audit_target_idx ON admin_audit(target);
CREATE INDEX IF NOT EXISTS admin_audit_created_idx ON admin_audit(created_at);

CREATE TABLE IF NOT EXISTS admin_approvals (
  id TEXT PRIMARY KEY,
  action TEXT NOT NULL,
  target TEXT NOT NULL,
  params_json TEXT NOT NULL,
  proposer TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'failed', 'expired')),
  reason TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  approver TEXT,
  approved_at INTEGER,
  result_json TEXT
);

CREATE INDEX IF NOT EXISTS admin_approvals_status_idx ON admin_approvals(status, created_at);

CREATE TABLE IF NOT EXISTS settlement_outbox (
  run_id TEXT PRIMARY KEY,
  ticket_id TEXT NOT NULL UNIQUE,
  event_id TEXT NOT NULL UNIQUE,
  outcome_digest TEXT NOT NULL,
  encrypted_summary TEXT NOT NULL,
  event_type TEXT NOT NULL CHECK (event_type IN ('accepted', 'semantic_rejected', 'malformed_rejected', 'abandoned')),
  created_at INTEGER NOT NULL,
  confirmed_at INTEGER
);

CREATE INDEX IF NOT EXISTS settlement_outbox_unconfirmed ON settlement_outbox(confirmed_at, created_at);

CREATE TABLE IF NOT EXISTS cache_epoch (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  epoch INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL DEFAULT 0
);

INSERT OR IGNORE INTO cache_epoch(id, epoch, updated_at) VALUES (1, 0, 0);

CREATE TABLE IF NOT EXISTS runtime_flags (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  updated_by TEXT
);

CREATE TABLE IF NOT EXISTS integrity_incidents (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  manifest_version INTEGER,
  pack_hash TEXT,
  detail_json TEXT,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS security_log_repair (
  event_id TEXT PRIMARY KEY,
  payload_json TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_attempt_at INTEGER
);
