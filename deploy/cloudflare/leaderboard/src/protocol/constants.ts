export const PROTOCOL_VERSION = 1;
export const RULESET_VERSION = 1;
export const GENERATOR_VERSION = 1;
export const CONTENT_VERSION = '2026-12-15.v1';
export const SEED_POOL_VERSION = 1;
export const CONTEST_ID = 'CQ-WPX';
export const MODE_ID = 'run';
export const DIFFICULTY_ID = 'standard';
export const DURATION_SECONDS = 1800;
export const DURATION_MS = DURATION_SECONDS * 1000;

export const START_GRACE_MS = 60_000;
export const SUBMIT_GRACE_MS = 30_000;
export const CLOCK_TOLERANCE_MS = 5_000;
export const EXPIRES_AFTER_ISSUE_MS =
  START_GRACE_MS + DURATION_MS + SUBMIT_GRACE_MS;
export const FIRST_SERVED_MAX_MS = 65_000;

export const MALFORMED_ATTEMPT_LIMIT = 3;
export const PAYLOAD_MAX_BYTES = 262_144;
export const RAW_FIELD_MAX_CHARS = 16;
export const DEFAULT_MAX_STRING_CHARS = 256;
export const CONSENT_VERSION = '2026-12-15';

export const CONTINENTS = ['AF', 'AS', 'EU', 'NA', 'OC', 'SA'] as const;
export type Continent = (typeof CONTINENTS)[number];

export const MAX_SAFE_INT = 9_007_199_254_740_991; // 2^53 - 1
export const MIN_SAFE_INT = -9_007_199_254_740_991;

export const PACK_FORMAT = 'lb.pack.v1';
export const LBP1_MAGIC = 'LBP1';

export const DOMAIN_SUBMIT = 'lb:v1:submit\n';
export const DOMAIN_PACK = 'lb:v1:pack\n';
export const DOMAIN_BOARD = 'lb:v1:board\n';
export const DOMAIN_MANIFEST = 'lb:v1:manifest\n';

export const PACK_OBJECT_PREFIX = 'packs/sha256/';
export const MANIFEST_OBJECT_PREFIX = 'manifests/v';

export const TICKET_STATUSES = [
  'open',
  'consumed',
  'expired',
  'frozen',
  'voided',
] as const;
export const CONSUMED_REASONS = ['submitted', 'abandoned', 'rejected'] as const;
export const RUN_STATUSES = ['verified', 'quarantined', 'rejected'] as const;
export const VISIBILITIES = ['public', 'hidden'] as const;
export const PLAYER_STATUSES = [
  'active',
  'pending_deletion',
  'banned',
] as const;
export const REJECT_REASONS = [
  'not_started',
  'pack_hash_mismatch',
  'timeline_invalid',
  'event_invalid',
  'malformed_attempts_exceeded',
] as const;

export const TICKET_ID_RE = /^tkt_[0-9a-f]{32}$/;
export const RUN_ID_RE = /^run_[0-9a-f]{32}$/;
export const PLAYER_ID_RE = /^pl_[0-9a-f]{32}$/;
export const PUBLIC_ID_RE = /^pb_[0-9a-f]{32}$/;
export const HEX32_RE = /^[0-9a-f]{32}$/;
export const HEX64_RE = /^[0-9a-f]{64}$/;
export const CLAIM_ID_RE = /^clm_[0-9a-f]{32}$/;
export const EVENT_ID_RE = /^evt_[0-9a-f]{32}$/;

export const CALLSIGN_RE = /^[A-Z0-9/]{3,12}$/;
export const EXCHANGE_RE = /^[0-9]{1,6}$/;
