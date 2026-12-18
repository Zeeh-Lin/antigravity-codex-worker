---
name: codex-worker
description: >-
  Route engineering work through Antigravity (agy) and Codex CLI. Use for every engineering task when collaboration is enabled, including local edits, investigation, implementation, bug fixes and architecture or patch reviews. Also trigger on explicit delegation or peer review (让 Codex 写代码, 协作模式, 独立审阅, 找盲区). Skip general knowledge Q&A.
---

# Codex Worker

agy owns user interaction, routing, acceptance and the final report. Apply Stage 0 again for each new delivery goal. Load only the selected instructions. Never route by usage or remaining quota.

## Stage 0: TRIAGE & ROUTE

Before reading business source, use the request and existing context in this order.

1. Honor explicit executor, read-only, scope, approval and no-commit constraints throughout. Never select LOCAL when Codex was requested. Resolve incompatible constraints before acting.
2. Default to one fresh read-only [PEER_REVIEW](references/peer-review.md) for material correctness or acceptance changes (critical algorithms, protocols, state machines, disputed diagnoses, golden values, tolerances or weakened checks). Honor explicit requests. Reuse a relevant review, verify fixes independently. Review alone authorizes no writes.
3. For factual repository questions, use RESEARCH with [research-task](resources/research-task.md), a fresh read-only session and cited evidence. Verify key claims and report gaps. Stop without edits. A read-only request never enters a write mode.
4. **Risk veto → ARCHITECT**, regardless of size or prior context. Includes auth, secrets, security boundaries, concurrency, locks, atomics, lifetime, migrations, persistence, irreversible effects, cross-module public contracts, protocol semantics, critical algorithms, numerical correctness, complex state machines, material ambiguity, or expensive failure without credible verification.
5. LOCAL for tiny known low-risk edits cheaper for agy to make and verify. Reclassify on new risk.
6. Prefer [DIRECT](references/direct.md) for bounded low-risk docs, mechanical or established-pattern changes with cheap checks. Pre-read status and paths only. Otherwise [ARCHITECT](references/architect.md). Delegate discovery once. Send goals, constraints, anchors and checks, reuse current evidence and independently verify critical claims.

Before editing or dispatching writes (including LOCAL or branch operations), follow [workspace](references/workspace.md) and [acceptance](references/acceptance.md). Reuse both across attempts.

## Task identity and boundaries

One timestamp + four random hex digits per goal. Announce each dispatch/local step with reason. Increment attempt from 1 across routes.

```text
[TASK: YYYYMMDD-HHMMSS-<4hex>] [ROUTE: <mode>] [ATTEMPT: <n>] [EFFORT: <level>]
Title: <short task name>
```

Default gpt-6.3-astra, low (PEER_REVIEW medium, LOCAL none/no call). RESEARCH/ARCHITECT may use medium for hard diagnoses, risky correctness, cross-module reasoning or retries needing new reasoning. Honor explicit effort. Match spec and CLI. Only Codex edits business files in DIRECT/ARCHITECT.
- For RESEARCH and PEER_REVIEW both parties are read-only on project files. Always pass `read-only` explicitly. Never let workers stage, commit, push, discard user changes or edit task artifacts.
- Put filled specs and distinct outputs under `<workspace>/.codex-tasks/<id>-<n>-{spec,summary}.md`. Keep the first two lines identical in spec and worker summary. Use absolute paths. Write workers use `workspace-write`. Keep raw logs out of chat.

```bash
bash "<skill>/scripts/run-codex.sh" --work-dir "<workspace>" --spec-file "<spec>" --summary-file "<summary>" --sandbox "<sandbox>" --reasoning-effort "<level>"
```

```powershell
pwsh -NoProfile -File "<skill>/scripts/run-codex.ps1" -WorkDir "<workspace>" -SpecFile "<spec>" -SummaryFile "<summary>" -Sandbox "<sandbox>" -ReasoningEffort "<level>"
```

Check receipt, UUID, exit and summary. Resume only the coding UUID via `--resume-session <uuid>` or `-ResumeSession <uuid>`. Never guess latest. If unavailable restart with verified cumulative context. Stop on mismatch and inspect residuals.

## Close the root task

Report evidence, limits and commit hash/skip reason without repeating summaries. Apply [outcomes](references/outcomes.md) for writes or incomplete results. For read-only report answer delivery, implementation=NA, verify evidence, commit=SKIPPED. End once even on failure.

```text
[RESULT] task=<id> route=<initial>[><final>] outcome=<status> retries=<n> escalations=<n> verify=<v> commit=YES|SKIPPED dispatches=<n> reworks=<n> peer_reviews=<n> review_verdict=<verdict|NA> implementation=<i> delivery=<d> workspace=<escaped> branch=<escaped>
```
