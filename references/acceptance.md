# Acceptance and scoped commits

At the first write preflight preserve the original short status, including index and untracked entries, under the root ID. Keep pre-existing paths and both sides of renames across all attempts. Treat ambiguous directory entries conservatively. No Git baseline means no automatic commit. Do not initialize or stage the project implicitly.

After each attempt inspect the worker exit, matching nonempty summary, verification evidence, patch and current status. Keep a union of touched paths across writes, including failed runs, deletions, renames and upgrades. Track the final net change separately. A per-run patch covers only that interval and includes concurrent writes. On failure inspect residuals before retrying. Never discard them blindly.

If committing is authorized, apply [eight gates](commit.md) before staging. Otherwise leave edits unstaged.

## Capability check

Before migration, refactoring, replacement or test changes, note relevant behaviors and their checks in the spec. At verdict compare additions, removals, skips, substitutions and weaker criteria against that baseline. Cite equivalent behavior and failure detection or mark gaps UNVERIFIED. Counts and green exits alone prove no equivalence. Retain failures and distinguish authorized removals. Revisit the Stage 0 review trigger when the diff changes assumptions. Apply [outcomes](outcomes.md).
