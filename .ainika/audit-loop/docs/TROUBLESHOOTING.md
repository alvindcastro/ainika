# Troubleshooting

## `.codex` Is Read-Only

In this WSL workspace, `.codex` is a read-only placeholder. Do not put Ainika artifacts there.

Use:

```text
.ainika/audit-loop/
```

## Another Loop Appears To Be Running

Error:

```text
Another Ainika audit loop appears to be running: .ainika/audit-loop/.ainika.lock
```

Check for a running process first:

```bash
ps aux | rg 'ainika.sh|codex'
```

If no run is active, remove the stale lock:

```bash
rmdir .ainika/audit-loop/.ainika.lock
```

## Model Preflight Fails

Check:

```bash
cat .ainika/audit-loop/.model-check.log
```

Common causes:

- Codex CLI is not authenticated.
- The account does not have access to `REQUESTED_MODEL`.
- The model name changed.
- Network/auth state is unavailable from WSL.

Try:

```bash
codex login
```

Or override:

```bash
REQUESTED_MODEL=<available-model> .ainika/audit-loop/ainika.sh 1
```

Use `--skip-model-check` only when you intentionally want to bypass the preflight.

## Credential Warning Blocks The Run

The runner prompts if sensitive env vars are set.

Preferred fix:

```bash
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY DATABASE_URL SUPABASE_SERVICE_ROLE_KEY STRIPE_SECRET_KEY
```

Bypass only in a controlled environment:

```bash
.ainika/audit-loop/ainika.sh 20 --skip-security-check
```

## Codex Produces No Final Message

Check:

```bash
tail -n 200 .ainika/audit-loop/run.log
```

Likely causes:

- Codex exited nonzero.
- The model call failed.
- The prompt exceeded practical limits.
- The story scope is too broad.
- Authentication expired.

The story should not be marked passed unless Codex exits successfully and produces a non-empty final message.

## Story Keeps Retrying

Check attempts:

```bash
cat .ainika/audit-loop/.story-attempts
```

If a story hit the circuit breaker, inspect `prd.json` for:

```json
"skipped": true
```

To retry manually:

1. Set `passes` back to `false`.
2. Remove `skipped` and `last_skipped_at` if present.
3. Reset or edit `.story-attempts`.
4. Uncheck the story in `progress.txt`.

## Progress Is Out Of Sync

Verify PRD and progress IDs:

```bash
diff \
  <(jq -r '.stories[].id' .ainika/audit-loop/prd.json) \
  <(sed -n 's/^- \[[ x]\] \([^:]*\):.*/\1/p' .ainika/audit-loop/progress.txt)
```

If story titles changed, update `progress.txt` manually.

## Web Search Is Unwanted

Disable it:

```bash
.ainika/audit-loop/ainika.sh 20 --no-search
```

For private code or sensitive audits, prefer `--no-search` unless the story specifically needs current external docs.

## WSL Permission Oddities

Because the repo is under `/mnt/c/...`, Windows filesystem behavior can differ from native Linux.

Symptoms:

- Unexpected executable bits.
- Read-only mounted placeholders.
- Slower file scans.
- Case sensitivity surprises.

If this becomes disruptive, move the repo under the WSL filesystem, such as:

```text
~/projects/ainika
```

Only do that intentionally; do not move the repo as part of an audit run.

## Invalid PRD JSON

Validate:

```bash
jq . .ainika/audit-loop/prd.json
```

If it fails, fix JSON syntax before running the loop.

## Unsafe Output File Error

The runner only accepts relative Markdown paths under `audit/`.

Valid:

```json
"output_file": "audit/03-runner-shell-safety.md"
```

Invalid:

```json
"output_file": "../outside.md"
```

```json
"output_file": "/tmp/report.md"
```

```json
"output_file": "reports/report.txt"
```
