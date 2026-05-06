#!/usr/bin/env bash
# Ainika Audit Loop (OpenAI Codex) - long-running autonomous read-only audit loop.
# Usage: ./ainika.sh [max_iterations] [--document-everything] [--skip-security-check] [--skip-model-check] [--search|--no-search]
#
# Writes loop artifacts under `.ainika/audit-loop/`:
# PRD state, logs, attempts, progress, and audit reports.

set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="${REPO_ROOT:-$(cd -- "$SCRIPT_DIR/../.." && pwd)}"

PRD_FILE="${PRD_FILE:-$SCRIPT_DIR/prd.json}"
CODEX_PROMPT_FILE="${CODEX_PROMPT_FILE:-$SCRIPT_DIR/CODEX.md}"
RUN_LOG="${RUN_LOG:-$SCRIPT_DIR/run.log}"
EVENT_LOG="${EVENT_LOG:-$SCRIPT_DIR/events.log}"
MODEL_CHECK_LOG="${MODEL_CHECK_LOG:-$SCRIPT_DIR/.model-check.log}"
PROGRESS_FILE="${PROGRESS_FILE:-$SCRIPT_DIR/progress.txt}"
ATTEMPTS_FILE="${ATTEMPTS_FILE:-$SCRIPT_DIR/.story-attempts}"
LAST_STORY_FILE="${LAST_STORY_FILE:-$SCRIPT_DIR/.last-story}"
LOCK_DIR="${LOCK_DIR:-$SCRIPT_DIR/.ainika.lock}"

MAX_ITERATIONS=20
MAX_ATTEMPTS_PER_STORY="${MAX_ATTEMPTS_PER_STORY:-5}"
SKIP_SECURITY="${SKIP_SECURITY_CHECK:-false}"
SKIP_MODEL_CHECK="${SKIP_MODEL_CHECK:-false}"
ENABLE_SEARCH="true"
DOCUMENT_EVERYTHING="${DOCUMENT_EVERYTHING:-false}"
TAIL_N="${TAIL_N:-200}"
REQUESTED_MODEL="${REQUESTED_MODEL:-gpt-5.2}"
REASONING_EFFORT="${REASONING_EFFORT:-high}"
APPROVAL_POLICY="${APPROVAL_POLICY:-never}"

usage() {
  cat <<'USAGE'
Usage: ./ainika.sh [max_iterations] [--document-everything] [--skip-security-check] [--skip-model-check] [--search|--no-search]

Runs Ainika audit stories from prd.json with Codex in read-only mode.

Environment overrides:
  REPO_ROOT                 Repository to audit. Defaults to ../.. from this script.
  PRD_FILE                  PRD JSON file. Defaults to ./prd.json.
  REQUESTED_MODEL           Codex model pin. Defaults to gpt-5.2.
  REASONING_EFFORT          model_reasoning_effort config value. Defaults to high.
  MAX_ATTEMPTS_PER_STORY    Circuit-breaker attempts per story. Defaults to 5.
  DOCUMENT_EVERYTHING       Set true to document every evidence-backed issue in scope.
  SKIP_SECURITY_CHECK       Set true to skip credential preflight.
  SKIP_MODEL_CHECK          Set true to skip Codex model preflight.
  APPROVAL_POLICY           Codex approval policy. Defaults to never.
USAGE
}

ts() {
  date '+%Y-%m-%dT%H:%M:%S%z'
}

log_event() {
  printf '[%s] %s\n' "$(ts)" "$*" >> "$EVENT_LOG"
}

die() {
  log_event "ERROR $*"
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

security_preflight() {
  if [[ "$SKIP_SECURITY" == "true" ]]; then
    return 0
  fi

  echo ""
  echo "==============================================================="
  echo "  Ainika Security Pre-Flight Check"
  echo "==============================================================="
  echo ""

  local warnings=()

  if [[ -n "${AWS_ACCESS_KEY_ID:-}" ]]; then
    warnings+=("AWS_ACCESS_KEY_ID is set - production credentials may be exposed")
  fi

  if [[ -n "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
    warnings+=("AWS_SECRET_ACCESS_KEY is set - production credentials may be exposed")
  fi

  if [[ -n "${DATABASE_URL:-}" ]]; then
    warnings+=("DATABASE_URL is set - database credentials may be exposed")
  fi

  if [[ -n "${SUPABASE_SERVICE_ROLE_KEY:-}" ]]; then
    warnings+=("SUPABASE_SERVICE_ROLE_KEY is set - service-role credentials may be exposed")
  fi

  if [[ -n "${STRIPE_SECRET_KEY:-}" ]]; then
    warnings+=("STRIPE_SECRET_KEY is set - payment credentials may be exposed")
  fi

  if [[ ${#warnings[@]} -eq 0 ]]; then
    echo "No credential exposure risks detected."
    echo ""
    return 0
  fi

  echo "WARNING: Potential credential exposure detected:"
  echo ""
  local warning
  for warning in "${warnings[@]}"; do
    echo "  - $warning"
  done
  echo ""
  echo "Running an autonomous audit with these credentials set can expose"
  echo "them in logs, report text, shell output, or external tool calls."
  echo ""
  if ! read -r -n 1 -p "Continue anyway? (y/N) " reply; then
    echo ""
    die "Aborted because credential warning could not be confirmed interactively. Unset credentials or use --skip-security-check to bypass."
  fi
  echo ""

  if [[ ! "$reply" =~ ^[Yy]$ ]]; then
    die "Aborted. Unset credentials or use --skip-security-check to bypass."
  fi
}

validate_prd() {
  [[ -f "$PRD_FILE" ]] || die "Missing PRD file: $PRD_FILE"
  [[ -f "$CODEX_PROMPT_FILE" ]] || die "Missing Codex prompt file: $CODEX_PROMPT_FILE"
  [[ -d "$REPO_ROOT" ]] || die "Missing repository root: $REPO_ROOT"

  jq -e '.stories and (.stories | type == "array")' "$PRD_FILE" >/dev/null \
    || die "PRD must contain a stories array: $PRD_FILE"
}

validate_output_file() {
  local output_file="$1"

  [[ -n "$output_file" ]] || return 1
  [[ "$output_file" != /* ]] || return 1
  [[ "$output_file" != *".."* ]] || return 1
  [[ "$output_file" == audit/*.md ]] || return 1
  [[ "$output_file" =~ ^[A-Za-z0-9._/-]+\.md$ ]] || return 1
}

get_next_story() {
  jq -c '
    first(
      .stories
      | sort_by(.priority // 999999)
      | .[]
      | select(.passes == false)
    ) // empty
  ' "$PRD_FILE"
}

get_story_attempts() {
  local story_id="$1"
  jq -r --arg id "$story_id" '.[$id] // 0' "$ATTEMPTS_FILE" 2>/dev/null || echo "0"
}

set_story_attempts() {
  local story_id="$1"
  local count="$2"
  local tmp_attempts="$3"

  jq --arg id "$story_id" --argjson count "$count" '.[$id] = $count' "$ATTEMPTS_FILE" > "$tmp_attempts"
  mv "$tmp_attempts" "$ATTEMPTS_FILE"
}

increment_story_attempts() {
  local story_id="$1"
  local tmp_attempts
  local current
  local next

  tmp_attempts="$(mktemp "$SCRIPT_DIR/.attempts-XXXXXX")"
  current="$(get_story_attempts "$story_id")"
  next=$((current + 1))
  set_story_attempts "$story_id" "$next" "$tmp_attempts"
  echo "$next"
}

mark_story_skipped() {
  local story_id="$1"
  local max_attempts="$2"
  local tmp_prd
  local now
  local note

  tmp_prd="$(mktemp "$SCRIPT_DIR/.prd-XXXXXX")"
  now="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  note="Skipped: exceeded $max_attempts attempts without passing"

  jq --arg id "$story_id" --arg note "$note" --arg now "$now" '
    (.stories[] | select(.id == $id) | .notes) = $note |
    (.stories[] | select(.id == $id) | .passes) = true |
    (.stories[] | select(.id == $id) | .skipped) = true |
    (.stories[] | select(.id == $id) | .last_skipped_at) = $now
  ' "$PRD_FILE" > "$tmp_prd"
  mv "$tmp_prd" "$PRD_FILE"

  log_event "STORY SKIPPED id=$story_id max_attempts=$max_attempts"
  echo "Circuit breaker: marked story $story_id as skipped after $max_attempts attempts"
}

mark_story_passed() {
  local story_id="$1"
  local tmp_prd="$2"
  local now

  now="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
  jq --arg id "$story_id" --arg now "$now" '
    (.stories[] | select(.id == $id) | .passes) = true |
    (.stories[] | select(.id == $id) | .last_passed_at) = $now
  ' "$PRD_FILE" > "$tmp_prd"
  mv "$tmp_prd" "$PRD_FILE"
}

mark_progress_checked() {
  local story_id="$1"
  local tmp_progress

  if [[ ! -f "$PROGRESS_FILE" ]]; then
    return 0
  fi

  tmp_progress="$(mktemp "$SCRIPT_DIR/.progress-XXXXXX")"
  sed "s|^- \\[ \\] ${story_id}:|- [x] ${story_id}:|g" "$PROGRESS_FILE" > "$tmp_progress"
  mv "$tmp_progress" "$PROGRESS_FILE"
}

model_preflight() {
  if [[ "$SKIP_MODEL_CHECK" == "true" || "$MAX_ITERATIONS" == "0" ]]; then
    return 0
  fi

  local model_check_cmd=(
    codex
    -a "$APPROVAL_POLICY"
    -m "$REQUESTED_MODEL"
    -c "model_reasoning_effort=\"$REASONING_EFFORT\""
    exec
    --ephemeral
    -C "$REPO_ROOT"
    -s read-only
    "Respond with exactly: OK"
  )

  if ! "${model_check_cmd[@]}" > "$MODEL_CHECK_LOG" 2>&1; then
    echo "ERROR: Model preflight failed for '$REQUESTED_MODEL'. See: $MODEL_CHECK_LOG"
    echo "Fix options:"
    echo "  1) Re-auth with an API key that has access:"
    echo "     printenv OPENAI_API_KEY | codex login --with-api-key"
    echo "  2) Set REQUESTED_MODEL to a model available to your account."
    exit 1
  fi
}

build_prompt() {
  local story_json="$1"
  local output_file="$2"
  local prompt_file="$3"
  local story_id
  local title
  local prompt
  local notes
  local story_document_everything
  local effective_document_everything

  story_id="$(jq -r '.id' <<<"$story_json")"
  title="$(jq -r '.title' <<<"$story_json")"
  prompt="$(jq -r '.prompt // .description // empty' <<<"$story_json")"
  notes="$(jq -r '.notes // empty' <<<"$story_json")"
  story_document_everything="$(jq -r '.document_everything // false' <<<"$story_json")"
  effective_document_everything="$DOCUMENT_EVERYTHING"

  if [[ "$story_document_everything" == "true" ]]; then
    effective_document_everything="true"
  fi

  {
    printf -- '# Ainika Audit (OpenAI Codex)\n\n'
    printf -- "Today's date: %s\n\n" "$(date +%Y-%m-%d)"
    printf -- 'Repository root: `%s`\n\n' "$REPO_ROOT"
    printf -- 'Current story: %s - %s\n' "$story_id" "$title"
    printf -- 'Target output file, relative to `.ainika/audit-loop/`: `%s`\n\n' "$output_file"
    printf -- 'Document everything mode: `%s`\n\n' "$effective_document_everything"
    printf -- 'Hard requirements:\n'
    printf -- '- Do NOT modify any files in the repo.\n'
    printf -- '- Your final response MUST be ONLY the Markdown report contents for `%s`.\n' "$output_file"
    printf -- '- Do not include wrapper commentary, progress notes, or completion signals.\n\n'
    printf -- 'Story prompt:\n%s\n\n' "$prompt"
    if [[ -n "$notes" ]]; then
      printf -- 'Story notes:\n%s\n\n' "$notes"
    fi
    printf -- 'Structured story data:\n\n'
    jq '.' <<<"$story_json"
    printf -- '\n---\n\n'
    cat "$CODEX_PROMPT_FILE"
  } > "$prompt_file"
}

run_story() {
  local story_json="$1"
  local story_id
  local title
  local output_file
  local output_path
  local prompt_file
  local last_message
  local tmp_prd
  local attempts
  local codex_args

  story_id="$(jq -r '.id' <<<"$story_json")"
  title="$(jq -r '.title' <<<"$story_json")"
  output_file="$(jq -r '.output_file // empty' <<<"$story_json")"

  validate_output_file "$output_file" || die "Story $story_id has unsafe output_file: $output_file"

  attempts="$(get_story_attempts "$story_id")"
  if [[ "$attempts" -ge "$MAX_ATTEMPTS_PER_STORY" ]]; then
    echo "Circuit breaker: story $story_id reached max attempts ($attempts/$MAX_ATTEMPTS_PER_STORY)"
    mark_story_skipped "$story_id" "$MAX_ATTEMPTS_PER_STORY"
    return 0
  fi

  attempts="$(increment_story_attempts "$story_id")"

  output_path="$SCRIPT_DIR/$output_file"
  mkdir -p "$(dirname -- "$output_path")"

  prompt_file="$(mktemp "$SCRIPT_DIR/.prompt-XXXXXX")"
  last_message="$(mktemp "$SCRIPT_DIR/.last-message-XXXXXX")"
  tmp_prd="$(mktemp "$SCRIPT_DIR/.prd-XXXXXX")"

  build_prompt "$story_json" "$output_file" "$prompt_file"

  codex_args=()
  if [[ "$ENABLE_SEARCH" == "true" ]]; then
    codex_args+=(--search)
  fi

  codex_args+=(
    -a "$APPROVAL_POLICY"
    -m "$REQUESTED_MODEL"
    -c "model_reasoning_effort=\"$REASONING_EFFORT\""
    exec
    --ephemeral
    -C "$REPO_ROOT"
    -s read-only
    --output-last-message "$last_message"
    -
  )

  echo "Starting story: $story_id (attempt $attempts/$MAX_ATTEMPTS_PER_STORY)"
  log_event "STORY START id=$story_id attempt=$attempts out=$output_file title=$(printf '%s' "$title" | tr '\n' ' ')"

  if ! codex "${codex_args[@]}" < "$prompt_file" >> "$RUN_LOG" 2>&1; then
    rm -f "$prompt_file" "$last_message" "$tmp_prd"
    log_event "ERROR story=$story_id codex-exit-nonzero"
    echo "ERROR: Codex failed for story $story_id. See: $RUN_LOG"
    echo "Iteration failed. Continuing..."
    return 0
  fi

  if [[ ! -s "$last_message" ]]; then
    rm -f "$prompt_file" "$last_message" "$tmp_prd"
    log_event "ERROR story=$story_id codex-empty-last-message"
    echo "ERROR: Codex produced an empty final report for story $story_id. See: $RUN_LOG"
    echo "Iteration failed. Continuing..."
    return 0
  fi

  mv "$last_message" "$output_path"
  mark_story_passed "$story_id" "$tmp_prd"
  mark_progress_checked "$story_id"
  rm -f "$prompt_file" "$tmp_prd"

  local bytes
  bytes="$(wc -c < "$output_path" | tr -d ' ')"
  log_event "STORY COMPLETE id=$story_id wrote=$output_file bytes=$bytes"
  echo "Story complete: $story_id wrote $output_file ($bytes bytes)"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-security-check)
      SKIP_SECURITY="true"
      shift
      ;;
    --skip-model-check)
      SKIP_MODEL_CHECK="true"
      shift
      ;;
    --document-everything)
      DOCUMENT_EVERYTHING="true"
      shift
      ;;
    --search)
      ENABLE_SEARCH="true"
      shift
      ;;
    --no-search)
      ENABLE_SEARCH="false"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      if [[ "$1" =~ ^[0-9]+$ ]]; then
        MAX_ITERATIONS="$1"
        shift
      else
        usage
        exit 2
      fi
      ;;
  esac
done

[[ "$MAX_ITERATIONS" =~ ^[0-9]+$ ]] || die "max_iterations must be a non-negative integer"
[[ "$MAX_ATTEMPTS_PER_STORY" =~ ^[1-9][0-9]*$ ]] || die "MAX_ATTEMPTS_PER_STORY must be a positive integer"

require_command codex
require_command jq
validate_prd

if [[ -n "${CODEX_MODEL:-}" && "${CODEX_MODEL}" != "$REQUESTED_MODEL" ]]; then
  die "This loop is pinned to REQUESTED_MODEL=$REQUESTED_MODEL. Unset CODEX_MODEL or set REQUESTED_MODEL to match."
fi

if [[ -n "${CODEX_REASONING_EFFORT:-}" && "${CODEX_REASONING_EFFORT}" != "$REASONING_EFFORT" ]]; then
  die "This loop is pinned to REASONING_EFFORT=$REASONING_EFFORT. Unset CODEX_REASONING_EFFORT or set REASONING_EFFORT to match."
fi

if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  die "Another Ainika audit loop appears to be running: $LOCK_DIR"
fi

cleanup_lock() {
  rmdir "$LOCK_DIR" 2>/dev/null || true
}
trap cleanup_lock EXIT

mkdir -p "$SCRIPT_DIR/audit"
touch "$RUN_LOG" "$EVENT_LOG"

if [[ ! -f "$ATTEMPTS_FILE" ]]; then
  printf '{}\n' > "$ATTEMPTS_FILE"
fi

security_preflight
model_preflight

echo "Starting Ainika Audit (OpenAI Codex)"
echo "  Max iterations: $MAX_ITERATIONS"
echo "  Max attempts per story: $MAX_ATTEMPTS_PER_STORY"
echo "  Model: $REQUESTED_MODEL (reasoning_effort=$REASONING_EFFORT)"
echo "  Search: $ENABLE_SEARCH"
echo "  Document everything: $DOCUMENT_EVERYTHING"
echo "  Repository: $REPO_ROOT"
echo "  Logs:"
echo "    - events: $EVENT_LOG"
echo "    - full:   $RUN_LOG"
echo "  Tail:"
echo "    tail -n $TAIL_N -f $EVENT_LOG"
echo "    tail -n $TAIL_N -f $RUN_LOG"

log_event "RUN START max_iterations=$MAX_ITERATIONS max_attempts_per_story=$MAX_ATTEMPTS_PER_STORY search=$ENABLE_SEARCH document_everything=$DOCUMENT_EVERYTHING model=$REQUESTED_MODEL reasoning_effort=$REASONING_EFFORT repo=$REPO_ROOT"

if [[ "$MAX_ITERATIONS" == "0" ]]; then
  log_event "RUN COMPLETE zero-iterations-requested"
  echo "No iterations requested. Startup checks passed."
  exit 0
fi

for ((i = 1; i <= MAX_ITERATIONS; i++)); do
  echo ""
  echo "==============================================================="
  echo "  Ainika Audit Iteration $i of $MAX_ITERATIONS"
  echo "==============================================================="

  {
    echo ""
    echo "==============================================================="
    echo "Ainika Audit Iteration $i of $MAX_ITERATIONS - $(date)"
    echo "==============================================================="
  } >> "$RUN_LOG"

  log_event "ITERATION START $i/$MAX_ITERATIONS"

  current_story="$(get_next_story)"
  if [[ -z "$current_story" ]]; then
    log_event "RUN COMPLETE no-incomplete-stories"
    echo "No incomplete stories found."
    echo ""
    echo "Ainika audit completed all tasks."
    echo "<promise>COMPLETE</promise>"
    exit 0
  fi

  story_id="$(jq -r '.id' <<<"$current_story")"
  printf '%s\n' "$story_id" > "$LAST_STORY_FILE"

  run_story "$current_story"

  remaining="$(get_next_story)"
  if [[ -z "$remaining" ]]; then
    log_event "RUN COMPLETE all-stories-passed"
    echo ""
    echo "All audit tasks are marked passes:true."
    echo "Ainika audit completed all tasks."
    echo "<promise>COMPLETE</promise>"
    exit 0
  fi

  echo "Iteration $i complete. Continuing..."
  sleep 2
done

echo ""
echo "Ainika reached max iterations ($MAX_ITERATIONS) without completing all tasks."
echo "Tail log: tail -f $RUN_LOG"
log_event "RUN STOPPED reached-max-iterations"
exit 1
