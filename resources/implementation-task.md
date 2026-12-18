[TASK: {{TASK_ID}}] [ROUTE: ARCHITECT] [ATTEMPT: {{ATTEMPT}}] [EFFORT: {{EFFORT}}]
Title: {{TITLE}}

Start the final summary with the two lines above, copied exactly.
Stay in the assigned checkout. Never switch branches or stage. Report skipped checks as UNVERIFIED and explain any coverage change.

## Verified Context Anchors
- {{PATH}} → {{SYMBOL}} → {{ROLE}} → {{OPTIONAL_LINES}}

Start here. Expand narrowly if stale or incomplete and explain why.
Allowed edits: {{ALLOWED_PATHS}}. Forbidden: {{FORBIDDEN_PATHS}}.
Stop and report scope conflicts. Preserve user edits. Never stage, commit, push, discard work or edit .codex-tasks/.

# Implementation Task Specification: {{TASK_ID}}

## 1. Objective
<!-- State clearly in 1-3 sentences what feature or refactoring is being built and why. -->

## 2. Scope & File Boundaries
- **Files to Create / Modify**:
  - `path/to/target_file` — purpose of changes
- **Read-Only Reference Files** (inspect for types/conventions, do NOT modify):
  - `path/to/reference_file`
- **Strict Constraints (Forbidden Actions)**:
  - Stay within scope even if compilation requires an additional file. Report that blocker.
  - Do NOT run `git commit`, `git push`, `git reset --hard`, or `git checkout --`. Leave all edits unstaged in the working tree for architectural review.
  - Do NOT touch `.codex-tasks/`.

## 3. Architectural Design & Implementation Plan
<!-- Specify concrete contracts: data models, function/method signatures, invariants, error handling, and edge cases. Avoid writing full boilerplate code. -->
1. **Step 1**: ...
2. **Step 2**: ...
3. **Edge Cases & Error Handling**: ...

## 4. Self-Verification Requirements
Run the following command(s) inside the workspace before finishing and fix any errors introduced by your changes:
```text
{{VERIFY_COMMANDS}}
```

## 5. Required Final Summary Format
After the header include the following.
In your final response message, provide a concise structured report with:
1. **Changed Files**: List of every created/modified file and a 1-line summary of each change.
2. **Verification Output**: Exact command(s) run and pass/fail status.
3. **Deviations / Risks**: Any assumptions made or edge cases requiring the architect's attention.

End with both lines. Choose one dissent form.
Extra Context Explored: <paths and reasons or None>
[DISSENT: YES] <one material objection> or [DISSENT: NO]
