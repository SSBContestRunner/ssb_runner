// Row shapes for D1 tables used across domain modules.

export interface PlayerRow {
  id: string;
  public_id: string;
  hide_callsign: number;
  claim_only: number;
  display_name: string | null;
  name_norm: string | null;
  binding_version: number;
  station_callsign: string | null;
  station_continent: string | null;
  callsign_verified: number;
  callsign_changed_at: number | null;
  token_hash: string;
  token_expires_at: number;
  token_version: number;
  last_seen_at: number;
  recovery_hash: string;
  recovery_salt: string | null;
  consent_version: string | null;
  consented_at: number | null;
  created_at: number;
  status: string;
  delete_requested_at: number | null;
  purge_after: number | null;
  security_version: number;
}

export interface SeedPoolRow {
  seed: number;
  pool_epoch: number;
  station_continent: string;
  variant_nonce: string;
  contest_id: string;
  mode_id: string;
  difficulty_id: string;
  ruleset_version: number;
  content_version: string;
  generator_version: number;
  seed_pool_version: number;
  manifest_version: number;
  pack_hash: string;
  pack_object_key: string;
  pack_length: number;
  question_seed: number;
  audio_seed: number;
  quality_json: string;
  max_score: number;
  pick_rank: number;
  status: string;
  issued_at: number | null;
  created_at: number;
  manifest_version_migrated_to: number | null;
}

export interface TicketRow {
  id: string;
  player_id: string;
  run_id: string;
  issue_attempt_id: string;
  contest_id: string;
  mode_id: string;
  difficulty_id: string;
  duration_seconds: number;
  station_callsign: string;
  station_continent: string;
  question_seed: number;
  audio_seed: number;
  variant_nonce: string;
  accent_id: string;
  binding_version: number;
  consent_version: string;
  pack_hash: string;
  pack_object_key: string;
  pack_length: number;
  max_score: number;
  manifest_version: number;
  ruleset_version: number;
  generator_version: number;
  content_version: string;
  seed_pool_version: number;
  status: string;
  malformed_attempts: number;
  reserved_at: number;
  quota_day: string;
  reservation_expires_at: number;
  ledger_confirmed_at: number | null;
  issued_at: number | null;
  started_at: number | null;
  expires_at: number | null;
  consumed_at: number | null;
  consumed_reason: string | null;
}

export interface RunRow {
  id: string;
  player_id: string;
  ticket_id: string;
  contest_id: string;
  mode_id: string;
  difficulty_id: string;
  duration_seconds: number;
  station_callsign: string;
  station_continent: string;
  accent_id: string;
  binding_version: number;
  leaderboard_eligible: number;
  initial_status: string;
  status: string;
  review_reason: string | null;
  review_action: string | null;
  reviewed_by: string | null;
  reviewed_at: number | null;
  review_note: string | null;
  visibility: string;
  finished_at_ms: number | null;
  verified_score: number | null;
  verified_qso_count: number | null;
  raw_score: number | null;
  normalized_score: number | null;
  served_count: number | null;
  answer_count: number | null;
  pack_hash: string;
  pack_object_key: string | null;
  pack_length: number;
  max_score: number;
  content_version: string;
  ruleset_version: number;
  generator_version: number;
  seed_pool_version: number;
  manifest_version: number;
  board_key: string;
  reject_reason: string | null;
  risk_score: number | null;
  risk_flags: string | null;
  evidence_json: string | null;
  quarantined_at: number | null;
  hidden_at: number | null;
  hidden_by: string | null;
  unhidden_at: number | null;
  consent_version: string | null;
  started_at: number | null;
  ended_at: number | null;
  submitted_at: number;
  payload_sha256: string;
  detail_key: string | null;
  detail_expires_at: number | null;
}

export interface SubmissionRejectionRow {
  run_id: string;
  ticket_id: string;
  reason: string;
  attempts: number;
  created_at: number;
}

export interface OutboxRow {
  run_id: string;
  ticket_id: string;
  event_id: string;
  outcome_digest: string;
  encrypted_summary: string;
  event_type: string;
  created_at: number;
  confirmed_at: number | null;
}

export interface BoardScoreRow {
  player_id: string;
  board_key: string;
  window_key: string;
  run_count: number;
  top1: number | null;
  top2: number | null;
  top3: number | null;
  board_total: number;
  board_score: number | null;
  best_qso: number | null;
  best_rate: number | null;
  best_end: number | null;
  best_run_id: string | null;
  updated_at: number;
}

export interface ClaimRow {
  id: string;
  claimant_player_id: string;
  target_callsign: string;
  target_name_norm: string;
  evidence_ref: string;
  status: string;
  proposer: string | null;
  approver: string | null;
  decision_note: string | null;
  claimant_binding_version: number;
  target_holder_player_id: string | null;
  target_holder_binding_version: number | null;
  created_at: number;
  updated_at: number;
  decided_at: number | null;
}

export interface ApprovalRow {
  id: string;
  action: string;
  target: string;
  params_json: string;
  proposer: string;
  status: string;
  reason: string | null;
  created_at: number;
  expires_at: number;
  approver: string | null;
  approved_at: number | null;
  result_json: string | null;
}
