# Ainika Audit Loop (OpenAI Codex)

This is Ainika's autonomous code-audit loop wired to the OpenAI Codex CLI. It runs long-lived audit passes where the Codex agent inspects the repository in read-only mode and returns a Markdown report for each PRD story.

The agent itself is run with `codex exec -s read-only`; the wrapper still writes loop artifacts such as reports, logs, and `prd.json` status updates.

## Prerequisites

- `codex` CLI on your `PATH` and authenticated
- `jq`
- Bash
- WSL is the assumed local environment for this repo

## Run

From this directory:

```bash
./ainika.sh 20
```

Web research is enabled by default:

```bash
./ainika.sh 20 --no-search
```

Skip preflights only when the surrounding environment is already controlled:

```bash
./ainika.sh 20 --skip-security-check --skip-model-check
```

Enable exhaustive reporting for every story in the run:

```bash
./ainika.sh 20 --document-everything
```

The loop audits the repository root inferred from this location:

```text
.ainika/audit-loop/../..
```

Override it when needed:

```bash
REPO_ROOT=/path/to/repo ./ainika.sh 20
```

## Logs

- `events.log`: high-level loop progress
- `run.log`: full Codex CLI output
- `.model-check.log`: Codex model preflight output
- `.story-attempts`: per-story circuit-breaker state
- `.last-story`: last attempted story id

```bash
tail -n 200 -f events.log
tail -n 200 -f run.log
```

## Output

Reports land in `audit/*.md` relative to this directory. Each story in `prd.json` declares its report target with `output_file`.

Stories are selected by `passes:false`, sorted by `priority` when present. A story is marked passed only after Codex exits successfully and produces a non-empty final message.

Set `"document_everything": true` on a story to make that story exhaustive even when the run was not started with `--document-everything`.

## Safety

The wrapper checks for common credential environment variables before running. If credentials are present, it asks for confirmation unless `--skip-security-check` or `SKIP_SECURITY_CHECK=true` is used.

The Codex agent is invoked with `-s read-only` and `-a never`. The wrapper itself still writes reports, logs, attempt state, progress state, and PRD status updates.

## Customize

- Edit `prd.json` to define the audits Ainika should run.
- Edit `CODEX.md` to set the audit quality bar and safety rules.
- Set `REQUESTED_MODEL` to change the default model pin. Default: `gpt-5.2`.
- Set `REASONING_EFFORT` to change the default reasoning effort. Default: `high`.
- Set `MAX_ATTEMPTS_PER_STORY` to change the circuit-breaker threshold. Default: `5`.
- Set `DOCUMENT_EVERYTHING=true` or pass `--document-everything` to report every evidence-backed issue and every known instance in scope.

This template intentionally does not set `CODEX_INTERNAL_ORIGINATOR_OVERRIDE`; the loop should not mislabel CLI execution as a desktop-app session.

## Documentation

- [How To Run Audits](docs/HOW_TO.md)
- [Developer Guide](docs/DEVELOPER_GUIDE.md)
- [Testing Guide](docs/TESTING.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Nice To Knows](docs/NICE_TO_KNOWS.md)
