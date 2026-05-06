# Testing Guide

These checks validate the Ainika audit loop without running a full audit.

## Required Local Checks

Run from repo root:

```bash
bash -n .ainika/audit-loop/ainika.sh
jq . .ainika/audit-loop/prd.json >/dev/null
.ainika/audit-loop/ainika.sh 0 --skip-security-check --skip-model-check --no-search
```

Expected result:

- Shell syntax check exits `0`.
- PRD JSON parses.
- Startup smoke prints `No iterations requested. Startup checks passed.`

## PRD And Progress Alignment

Verify progress IDs match PRD story IDs:

```bash
diff \
  <(jq -r '.stories[].id' .ainika/audit-loop/prd.json) \
  <(sed -n 's/^- \[ \] \([^:]*\):.*/\1/p' .ainika/audit-loop/progress.txt)
```

No output means the IDs match.

## Output Path Validation

Find unsafe output paths:

```bash
jq -r '
  .stories[]
  | select(
      (.output_file | startswith("audit/") | not)
      or (.output_file | endswith(".md") | not)
      or (.output_file | contains(".."))
    )
  | .id + " " + .output_file
' .ainika/audit-loop/prd.json
```

Expected result: no output.

## Help Text

Check the operator-facing flags:

```bash
.ainika/audit-loop/ainika.sh --help
```

Confirm it includes:

- `--document-everything`
- `--skip-security-check`
- `--skip-model-check`
- `--search`
- `--no-search`

## Codex CLI Shape

Check that the installed Codex CLI accepts the option ordering used by the runner:

```bash
codex --search -a never -m gpt-5.2 -c 'model_reasoning_effort="high"' exec --help
```

Expected result: Codex prints `exec` help and exits `0`.

## Real Audit Smoke

This consumes a Codex call and may write a report:

```bash
.ainika/audit-loop/ainika.sh 1 --no-search
```

Use this only when you are ready for the loop to mutate:

- `prd.json`
- `progress.txt`
- `audit/*.md`
- `events.log`
- `run.log`
- `.story-attempts`
- `.last-story`

## After A Real Run

Inspect:

```bash
git status --short --ignored .ainika/audit-loop
tail -n 50 .ainika/audit-loop/events.log
```

Confirm:

- Only expected files changed.
- Generated logs/state are ignored.
- The report exists and is non-empty.
- The correct story is marked `passes:true`.
- The matching progress checkbox changed to `[x]`.

## Tests Not Present Yet

There is no automated unit test suite for `ainika.sh` yet. Until that exists, use the checks above as the minimum verification standard for runner changes.
