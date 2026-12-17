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
2. Decide whether to add one optional [PEER_REVIEW](references/peer-review.md) before or after execution. Use Independent for design forks or persistent unexplained failures, Adversarial for a proposed design or critical pre-merge patch. Honor explicit requests. Review alone can end the task. Only continue to implementation if authorized.
3. For factual repository questions, use RESEARCH with [research-task](resources/research-task.md), a fresh read-only session and cited evidence. Verify key claims and report gaps. Stop without edits. A read-only request never enters a write mode.
4. **Risk veto → ARCHITECT**, regardless of size or prior context. Includes auth, secrets, security boundaries, concurrency, locks, atomics, lifetime, migrations, persistence, irreversible effects, cross-module public contracts, protocol semantics, critical algorithms, numerical correctness, complex state machines, material ambiguity, or expensive failure without credible verification.
5. **LOCAL** only for low-risk, tiny work with known goal and location where direct editing and verification are clearly cheaper. One or two files and under 20 added plus deleted lines are hints. Context alone never qualifies. agy may edit, inspect the diff, verify and handle commits per user instructions. Protect existing edits. Reclassify before proceeding if risk emerges.
6. **[DIRECT](references/direct.md)** for clear, bounded low-risk work a worker can explore and implement independently with cheap credible acceptance and no architecture decision. Before dispatch allow only `git status --short` and up to two path lookups, no business source. Otherwise use **[ARCHITECT](references/architect.md)**.

## Task identity and boundaries

Generate one timestamp plus four random hex digits per goal. Announce each step with the following header, title and one short engineering reason. Replace placeholders. Start attempt at 1 and increment for each new dispatch or local step, including review, research, retry and escalation. Preserve the root ID.

```text
[TASK: YYYYMMDD-HHMMSS-<4hex>] [ROUTE: <mode>] [ATTEMPT: <n>] [EFFORT: <level>]
Title: <short task name>
```

Default to `gpt-6.3-astra` for every Codex call. Use `medium` only for PEER_REVIEW (both modes). Use `low` for DIRECT, RESEARCH and ARCHITECT, including debugging, retries and escalations. LOCAL uses `none` and never invokes Codex. Match the header to the actual effort.

- During DIRECT and ARCHITECT only Codex edits business files. agy may write task artifacts, verify and perform gated commits. Read [acceptance](references/acceptance.md) **before the first write dispatch** and again at verdict. Keep the initial baseline across attempts.
- For RESEARCH and PEER_REVIEW both parties are read-only on project files. Always pass `read-only` explicitly. Never let workers stage, commit, push, discard user changes or edit task artifacts.
- Put filled specs and distinct outputs under `<workspace>/.codex-tasks/<id>-<n>-{spec,summary}.md`. Keep the first two lines identical in spec and worker summary. Use absolute paths. Write workers use `workspace-write`. Keep raw logs out of chat.

```bash
bash "<skill>/scripts/run-codex.sh" --work-dir "<workspace>" --spec-file "<spec>" --summary-file "<summary>" --sandbox "<sandbox>" --reasoning-effort "<level>"
```

```powershell
pwsh -NoProfile -File "<skill>/scripts/run-codex.ps1" -WorkDir "<workspace>" -SpecFile "<spec>" -SummaryFile "<summary>" -Sandbox "<sandbox>" -ReasoningEffort "<level>"
```

Wait for completion. Match the receipt, session UUID, exit code and summary to this attempt. Bind rework to the original coding session via `--resume-session <uuid>` or `-ResumeSession <uuid>`. Never guess from the latest session. If unavailable, start fresh with verified context and cumulative changes. Stop on a mismatched session and inspect residuals.

## Close the root task

Report evidence, limitations and commit hash or skip reason. Count actual implementation retries and route escalations separately. Record optional peer review in its own header. Use the execution route (peer alone if review-only), appending `>ARCHITECT` on escalation. Include failed or abandoned goals. End once with a filled line.

```text
[RESULT] task=<id> route=<initial>[><final>] outcome=PASS|FAIL retries=<n> escalations=<n> verify=PASS|FAIL|SKIPPED commit=YES|SKIPPED
```
