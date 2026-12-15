#!/usr/bin/env bash
# Shared stage recorder for the coverage gate composite action.
#
# Each step appends one tab-separated line to the job-scoped state file. The
# finalizer reads every expected stage and step outcome, so a missing record
# is just as blocking as an explicit failure.

gate_init() {
  local dir="${1:?gate state directory required}"
  mkdir -p "$dir"
  : > "${dir}/stages.tsv"
}

gate_record() {
  local stage="${1:?stage required}"
  local status="${2:?status required}"
  local detail="${3:-}"
  local dir="${COVERAGE_GATE_DIR:?COVERAGE_GATE_DIR is not set}"
  mkdir -p "$dir"
  detail="${detail//$'\t'/ }"
  detail="${detail//$'\r'/ }"
  detail="${detail//$'\n'/ }"
  printf '%s\t%s\t%s\n' "$stage" "$status" "$detail" >> "${dir}/stages.tsv"
}
