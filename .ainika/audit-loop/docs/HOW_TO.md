# How To Run Ainika Audits

This guide covers day-to-day operation of the Ainika audit loop from WSL.

## Quick Start

Run from the repository root:

```bash
cd /mnt/c/Users/alvin/GolandProjects/ainika
.ainika/audit-loop/ainika.sh 20
```

Run from the audit-loop directory:

```bash
cd .ainika/audit-loop
./ainika.sh 20
```

The loop selects the next story in `prd.json` where `passes` is `false`, ordered by `priority`.

## Common Runs

Run one story:

```bash
.ainika/audit-loop/ainika.sh 1
```

Run without web search:

```bash
.ainika/audit-loop/ainika.sh 20 --no-search
```

Run with exhaustive reporting enabled globally:

```bash
.ainika/audit-loop/ainika.sh 20 --document-everything
```

Validate startup without spending a Codex audit call:

```bash
.ainika/audit-loop/ainika.sh 0 --skip-security-check --skip-model-check --no-search
```

Skip preflights only when the surrounding environment is already controlled:

```bash
.ainika/audit-loop/ainika.sh 20 --skip-security-check --skip-model-check
```

## Tail Logs

High-level progress:

```bash
tail -n 200 -f .ainika/audit-loop/events.log
```

Full Codex output:

```bash
tail -n 200 -f .ainika/audit-loop/run.log
```

## Outputs

Audit reports are written under:

```text
.ainika/audit-loop/audit/*.md
```

Progress state is tracked in:

```text
.ainika/audit-loop/progress.txt
```

The PRD state is updated in:

```text
.ainika/audit-loop/prd.json
```

## Customizing The Audit Backlog

Edit `.ainika/audit-loop/prd.json`.

Each story should include:

- `id`: stable story id, usually `AINIKA-AUDIT-###`.
- `title`: human-readable audit name.
- `priority`: lower number runs earlier.
- `passes`: set `false` for pending stories.
- `document_everything`: set `true` for exhaustive reporting.
- `output_file`: must be a relative `audit/*.md` path.
- `scope`: files or globs the auditor should inspect.
- `prompt`: story-specific audit instructions.
- `acceptance_criteria`: what the report must contain.
- `notes`: extra constraints or context.

After changing story IDs or titles, update `.ainika/audit-loop/progress.txt` so the checklist matches.

## Customizing The Agent

Edit `.ainika/audit-loop/CODEX.md`.

Use it for:

- Quality bar.
- Safety rules.
- Web research policy.
- Report format.
- Document-everything behavior.
- Redaction rules.

Do not put story-specific scope in `CODEX.md`; put that in `prd.json`.

## Model Settings

Defaults live in `.ainika/audit-loop/ainika.sh`:

```bash
REQUESTED_MODEL="${REQUESTED_MODEL:-gpt-5.2}"
REASONING_EFFORT="${REASONING_EFFORT:-high}"
```

Override per run:

```bash
REQUESTED_MODEL=gpt-5.2 REASONING_EFFORT=high .ainika/audit-loop/ainika.sh 1
```

## Resetting A Story

Manually set the story back to pending in `prd.json`:

```json
"passes": false
```

Then uncheck it in `progress.txt`:

```text
- [ ] AINIKA-AUDIT-001: Story Title
```

If attempts are blocking the story, edit or remove `.ainika/audit-loop/.story-attempts`.

## WSL Notes

This repo is under `/mnt/c/...`, so filesystem operations cross the WSL/Windows boundary. Expect different permission behavior than a native Linux filesystem.

Do not move artifacts into `.codex`; in this workspace `.codex` is a read-only placeholder.
