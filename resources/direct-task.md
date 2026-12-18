[TASK: {{TASK_ID}}] [ROUTE: DIRECT] [ATTEMPT: {{ATTEMPT}}] [EFFORT: {{EFFORT}}]
Title: {{TITLE}}

Start the final summary with the two lines above, copied exactly.
Stay in the assigned checkout. Never switch branches or stage. Report skipped checks as UNVERIFIED and explain any coverage change.

## Goal
{{OBJECTIVE}}. Acceptance: {{ACCEPTANCE}}.

## Boundaries
Start at {{ENTRY_POINTS}}. Edit only {{ALLOWED_PATHS}}. Avoid {{FORBIDDEN_PATHS}}.
Preserve user edits. Never stage, commit, push, discard changes or edit .codex-tasks/.
Before editing, stop on scope growth, public contracts, concurrency, high risk,
design forks or inadequate verification. Return STATUS: NEEDS_ARCHITECT
with reason, paths/symbols, decision needed and any partial changes.

## Verification
Run {{VERIFY_COMMANDS}}. Report exact commands and observed outcomes.

## Summary
After the header give STATUS: DONE, FAILED or NEEDS_ARCHITECT, changed files,
verification evidence, risks and any environment blocker.

End with both lines. Choose one dissent form.
Extra Context Explored: <paths and reasons or None>
[DISSENT: YES] <one material objection> or [DISSENT: NO]
