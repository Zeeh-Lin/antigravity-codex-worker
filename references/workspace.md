# Write lease

From the target checkout run `bash <skill>/scripts/workspace.sh claim <id>` once (Windows: pwsh -File <skill>/scripts/workspace.ps1 claim <id>, same actions throughout). Record returned path, branch and HEAD. A busy tree forks a sibling from the owner's starting commit. Confirm that base fits the request. For a requested new branch use a fresh worktree from a verified commit and claim there. Never switch an occupied checkout.

Use only the returned root for specs, commands, patches, verification and commits. Run `check <id>` there via the same script before each dispatch, edit, verdict and staging/commit. Reuse on Resume. Compare status with the original, exclude user paths from writes. Stop on drift or missing dependencies. Serialize shared outputs and external resources. Convert Git Bash paths for native tools.

After workers stop and final HEAD is verified (baseline or own commit), run `release <id> <final-sha>` there. Retain worktrees. On error inspect git-dir/codex-worker.lock and worktree list. Never steal leases. Resume only a confirmed inactive same goal. Require owner confirmation for stale cleanup. Without a safe lease (including non-Git), limit to reads until exclusive access is established. Never auto-commit outside Git.
