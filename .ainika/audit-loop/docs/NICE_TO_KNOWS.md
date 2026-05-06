# Nice To Knows

## Ainika Is Ralph-Inspired, Not Ralph-Copied

This loop keeps the Ralph pattern:

- Long-running autonomous audit.
- PRD-backed story queue.
- Read-only Codex agent.
- Markdown reports.
- Progress logs.
- Circuit breaker.

It intentionally differs where the local repo requires it:

- Uses `.ainika/audit-loop`, not `.codex/ralph-audit`.
- Uses `stories`, not `userStories`.
- Uses explicit `output_file`, not parsing `Created ...` acceptance criteria.
- Does not set `CODEX_INTERNAL_ORIGINATOR_OVERRIDE`.
- Assumes WSL.

## Read-Only Means Agent Read-Only

`codex exec -s read-only` constrains the agent. The wrapper still writes operational artifacts.

That distinction matters when documenting safety guarantees.

## Document-Everything Mode

There are two ways to enable exhaustive reporting:

```bash
.ainika/audit-loop/ainika.sh 20 --document-everything
```

Or per story:

```json
"document_everything": true
```

This mode means every evidence-backed issue should be documented, including low-severity issues and repeated instances. It does not allow speculation or secret leakage.

## Web Search Default

Web search is enabled by default because some audits may involve fast-moving Codex/OpenAI behavior.

Disable it for sensitive/private-code audits:

```bash
.ainika/audit-loop/ainika.sh 20 --no-search
```

## Final Index Story

`AINIKA-AUDIT-020` creates `audit/00-INDEX.md`.

It depends on prior audit reports existing. If earlier reports are missing, the index should say consolidation is incomplete instead of inventing findings.

## Generated Files

These are expected during operation and ignored by git:

- `events.log`
- `run.log`
- `.model-check.log`
- `.story-attempts`
- `.last-story`
- `.ainika.lock/`
- `.prompt-*`
- `.last-message-*`
- `.prd-*`
- `.attempts-*`
- `.progress-*`

Audit reports under `audit/*.md` are not ignored by the loop-level `.gitignore`; they are intended outputs.

## Current Repo Shape

At the time this loop was created, the repo was mostly the audit-loop scaffold plus IDE files. The PRD is therefore focused on auditing the scaffold, not a production application.

When application code is added, update `prd.json` to match the real layout and the audits that matter.

## WSL Assumption

The operator has stated this is running in WSL. Prefer Linux command behavior and avoid macOS-only command forms.

The path `/mnt/c/Users/alvin/GolandProjects/ainika` crosses into the Windows filesystem. That can affect permissions, speed, executable bits, and case sensitivity.

## When To Reset State

Reset loop state when:

- A report was bad and should be regenerated.
- The agent failed repeatedly because of a temporary issue.
- `prd.json` changed substantially.
- You changed story IDs.

State files to inspect:

- `.story-attempts`
- `.last-story`
- `progress.txt`
- `prd.json`

Do not blindly delete audit reports unless you intentionally want to regenerate them.
