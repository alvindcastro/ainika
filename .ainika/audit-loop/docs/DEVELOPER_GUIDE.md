# Developer Guide

This guide is for maintaining the Ainika audit-loop scaffold.

## File Map

- `.ainika/audit-loop/ainika.sh`: Bash runner.
- `.ainika/audit-loop/prd.json`: audit backlog and mutable story state.
- `.ainika/audit-loop/CODEX.md`: standing instructions for the Codex audit agent.
- `.ainika/audit-loop/progress.txt`: operator progress checklist.
- `.ainika/audit-loop/audit/`: generated audit reports.
- `.ainika/audit-loop/events.log`: high-level runtime log, ignored by git.
- `.ainika/audit-loop/run.log`: full Codex output log, ignored by git.
- `.ainika/audit-loop/.story-attempts`: circuit-breaker state, ignored by git.
- `.ainika/audit-loop/.last-story`: last attempted story id, ignored by git.

## Runner Contract

The runner is allowed to write loop artifacts. The Codex agent is not allowed to modify source files.

Intentional wrapper writes:

- `audit/*.md`
- `prd.json`
- `progress.txt`
- `events.log`
- `run.log`
- `.story-attempts`
- `.last-story`
- `.model-check.log`
- `.ainika.lock/`
- temporary `.prompt-*`, `.last-message-*`, `.prd-*`, `.attempts-*`, and `.progress-*` files

## Story Selection

Stories are selected with:

```jq
.stories | sort_by(.priority // 999999) | .[] | select(.passes == false)
```

Lower `priority` runs first. A story is marked passed only after Codex exits successfully and writes a non-empty final message.

## PRD Schema

Required fields:

- `id`
- `title`
- `priority`
- `passes`
- `output_file`
- `prompt`

Recommended fields:

- `description`
- `document_everything`
- `scope.include`
- `scope.exclude`
- `acceptance_criteria`
- `notes`

`output_file` must remain under `audit/*.md`. The runner rejects absolute paths, `..`, and non-Markdown paths.

## Prompt Construction

`ainika.sh` builds a temporary prompt containing:

- Today's date.
- Repository root.
- Current story id and title.
- Target output file.
- Effective document-everything mode.
- Hard no-edit requirements.
- Story prompt and notes.
- Full structured story JSON.
- Contents of `CODEX.md`.

The final answer from Codex is persisted via `--output-last-message`.

## Model Pin

Defaults are in `ainika.sh`:

```bash
REQUESTED_MODEL="${REQUESTED_MODEL:-gpt-5.2}"
REASONING_EFFORT="${REASONING_EFFORT:-high}"
```

Keep these as env-overridable defaults. Do not hard-fail simply because the user exports matching values.

## Security Preflight

The runner checks common sensitive env vars before starting. Add checks here when the repo begins using new providers or secrets.

Current examples:

- `AWS_ACCESS_KEY_ID`
- `AWS_SECRET_ACCESS_KEY`
- `DATABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY`
- `STRIPE_SECRET_KEY`

Do not print secret values.

## WSL Compatibility

Assume WSL as the primary local environment.

Avoid macOS-only shell features such as:

```bash
sed -i ''
```

Prefer portable temp-file writes:

```bash
tmp="$(mktemp "$SCRIPT_DIR/.progress-XXXXXX")"
sed 's|old|new|g' "$file" > "$tmp"
mv "$tmp" "$file"
```

Paths should be quoted and should work under `/mnt/c/...`.

## Change Rules

When changing runtime behavior:

- Update `README.md`.
- Update relevant files under `docs/`.
- Update `prd.json` if audit scope changes.
- Update `progress.txt` if story IDs or titles change.
- Run the checks in `docs/TESTING.md`.

Do not rely on `.codex` for local artifacts in this workspace; it is read-only.
