## Eight gates

All must pass for agy to auto-commit a nonempty final delta.

1. User authorization covers committing.
2. Write workers exited zero with matching summaries. A failed write attempt blocks automatic submission for this goal.
3. Every write delta is OK. Inspect every launcher block. A read-only skip needs no delta. A later overlap is safe to resolve only with proof it is exclusively the task's earlier reviewed edit. A no-change attempt contributes no files.
4. Index empty at task start and immediately before staging. Check `git diff --cached --quiet --` and require exit 0.
5. No cumulative touched path overlaps the original user dirty set.
6. No unexplained concurrent edits or HEAD drift. Compare status, patches and worker reports. If sole ownership cannot be established, skip.
7. Every change is within the explicit allowed set and outside forbidden paths. Inspect new files, modes and both rename endpoints.
8. Independent verification passed on the reviewed content. Recheck the exact bytes and modes against the reviewed diff before staging and again in the staged diff. Stop on any drift.

Only stage explicit final task paths using `git --literal-pathspecs add -- <paths>`. Check `git diff --cached --name-status --no-renames` and `git diff --cached --binary` against the reviewed set and content. Commit only those paths with a concise conventional message. Never push. If anything fails, preserve edits, report any staged paths and explain the block. Never use blanket staging or destructive cleanup.
