[TASK: {{TASK_ID}}] [ROUTE: ARCHITECT] [ATTEMPT: {{ATTEMPT}}] [EFFORT: {{EFFORT}}]
Title: {{TITLE}}

Start the final summary with the two lines above, copied exactly.
Stay in the assigned checkout. Never switch branches or stage. Report skipped checks as UNVERIFIED and explain any coverage change.

## Verified Context Anchors
- {{PATH}} → {{SYMBOL}} → {{ROLE}} → {{OPTIONAL_LINES}}

Start here. Expand narrowly if stale or incomplete and explain why.
Allowed edits: {{ALLOWED_PATHS}}. Forbidden: {{FORBIDDEN_PATHS}}.
Stop and report scope conflicts. Preserve user edits. Never stage, commit, push, discard work or edit .codex-tasks/.

# Bugfix Task Specification: {{TASK_ID}}

## 1. Symptom & Reproduction
- **Observed Bug**: <!-- Describe failing behavior, error message, or stack trace -->
- **Expected Behavior**: <!-- Describe exact expected behavior -->
- **Reproduction Command / Scenario**:
  ```text
  {{REPRO_COMMAND}}
  ```

## 2. Root-Cause Hypothesis & Scope
- **Suspected Location(s)**:
  - `path/to/file` (around function/lines ...)
- **Strict Constraints**:
  - Keep the fix minimal, targeted, and surgical — do NOT bundle unrelated refactoring or formatting sweeps.
  - Add or update a regression test covering this exact bug.
  - Do NOT run `git commit`, `git push`, or destructive git commands. Leave changes in the working tree for review.

## 3. Fix Plan
1. Confirm the root cause in code (if the actual root cause differs from the hypothesis above, fix the real root cause and explain clearly in your summary).
2. Apply the minimal fix: ...
3. Add/update regression test in: ...

## 4. Verification
Run and ensure all pass:
```text
{{VERIFY_COMMANDS}}
```

## 5. Required Final Summary Format
After the header include the following.
1. **Confirmed Root Cause**: File, line, and mechanism of the defect.
2. **Fix & Regression Test**: Summary of code changes and test added.
3. **Verification Results**: Output summary of test runs.

End with both lines. Choose one dissent form.
Extra Context Explored: <paths and reasons or None>
[DISSENT: YES] <one material objection> or [DISSENT: NO]
