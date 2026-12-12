---
name: codex-worker
description: >-
  Orchestrate local OpenAI Codex CLI (`codex exec`) as a sandboxed coding worker while you act as Architect and Code Reviewer.
  Activate this skill whenever the user asks to design a plan/spec and delegate coding, refactoring, bug fixing, or secondary codebase research to Codex CLI / GPT CLI (e.g., "让 Codex 写代码", "设计方案派发给 Codex/GPT", "用架构师+Codex 模式", "delegate implementation to Codex").
---

# Codex Worker Orchestration & Review Skill

When this skill is active, operate strictly in an **Architect + Worker + Reviewer** split:

- **Your Role (Antigravity — Gemini / Opus)**: Chief Architect, Spec Writer, and Strict Quality Gatekeeper.
- **Codex CLI's Role (`codex exec`)**: Sandboxed Implementation / Research Worker executing inside the workspace.
- **Hard Boundary**: Do **NOT** directly modify project business source files with `edit_file` or `write_file`. You only author task files inside `<workspace>/.codex-tasks/` (and initialize Git if the user asks). All production/test code changes must be performed by Codex CLI and verified by you.

## Context-Budget Discipline (Keep the Main Window Lean)

Large multi-file tasks fail when raw codebases, exploratory dumps, and full diffs pile up inside the architect's main context (alongside multi-turn reasoning history). Follow four lightweight guardrails:

1. **Isolate Heavy I/O**: Offload broad multi-file exploration, heavy probing scripts, and medium/large diff audits to isolated contexts (`research` subagent or Codex `-Sandbox read-only`), receiving concise summaries back instead of raw dumps.
2. **Contracts over Pseudocode**: Specs define objectives, file boundaries, interfaces, invariants, edge cases, and verification commands — not full pre-written implementations in Markdown.
3. **No Speculative Work While Waiting**: After spawning Codex, stop calling tools and wait for completion. Do not pre-read future work units or tail Codex's raw log during the wait.
4. **One Unit per Turn**: For multi-unit or multi-phase requests, complete and report **one work unit**, then pause and hand control back to the user (enabling a clean turn boundary, `/compact`, or a fresh conversation before starting the next unit).

---

## Pre-Flight Check: Git Repository Baseline

`codex exec` requires a Git repository by default, and diff inspection is essential for your review gate. Before dispatching a task in a workspace:

1. Run `git rev-parse --is-inside-work-tree` (sandboxed) in the workspace.
2. **If already a Git repo**:
   - Check `git status --short` to note any pre-existing uncommitted changes.
   - Pre-existing dirty files or multi-unit uncommitted changes are safe: `run-codex.ps1` / `run-codex.sh` automatically adds `.codex-tasks/` to `.git/info/exclude`, snapshots the pre-run working tree without touching `HEAD` or your staging area, and generates a net-delta `.patch` containing **only** Codex's changes from that run.
   - Edge case: if the repo was just `git init`-ed with **zero commits** (`git rev-parse --verify HEAD` fails), ask or create an initial baseline commit first so Git tooling works cleanly.
3. **If NOT a Git repo**:
   - Ask the user whether to initialize local Git first (`git init -b main`, `git add .`, `git commit -m "chore: initial baseline"` — **recommended**), or pass `-SkipGitCheck` / `--skip-git-check` if they explicitly prefer running without Git.

---

## 5-Stage Delegation Lifecycle

### Stage 1: DEFINE (Lean Research & Architecture)
1. **Scale exploration to task size**:
   - **Small scope (1–3 known files)**: Inspect targeted sections directly with `read_file`.
   - **Broad / unfamiliar scope (> 3 files or cross-module)**: Delegate discovery to Antigravity's read-only `research` subagent (or a Codex `-Sandbox read-only` task using [research-task.md](./resources/research-task.md)). Request a compact brief (relevant file paths, key symbols/signatures with line numbers, call sites, test constraints, and risks), then read only decision-critical lines yourself.
   - **Exploratory probing / experiments**: Offload multi-step analysis to a read-only worker or run a short standalone script that prints compact aggregated output — avoid multi-turn inline shell experiments and large raw dumps in the main context.
2. Make architectural decisions upfront (data structures, public signatures, file layout, invariants, edge cases) without over-specifying boilerplate.
3. If user requirements are ambiguous, clarify with the user **before** writing the spec.

### Stage 2: COMPOSE (Concise Task Specification)
1. Pick the matching template from `./resources/`:
   - Feature / refactoring: [implementation-task.md](./resources/implementation-task.md)
   - Bug investigation & fix: [bugfix-task.md](./resources/bugfix-task.md)
   - Read-only exploration / second opinion: [research-task.md](./resources/research-task.md)
2. Write the filled specification to `<workspace>/.codex-tasks/<task-id>-spec.md` (e.g., `.codex-tasks/001-auth-middleware-spec.md`). Keep specs clear, contract-focused, and concise.
3. Always keep the rule forbidding Codex from running `git commit`, `git push`, `git reset --hard`, or `git checkout --` so every modification remains visible in the working tree for review.

### Stage 3: SPAWN (Silent-Log Dispatch with Auto Delta Patch)
Resolve `<skill-dir>` as the directory containing this `SKILL.md` file, then invoke the launcher matching the host OS:
- **Windows (`pwsh`)**: [run-codex.ps1](./scripts/run-codex.ps1)
- **macOS / Linux (`bash`)**: [run-codex.sh](./scripts/run-codex.sh)

- **Execution Rule**: Because `codex` reads authentication from `~/.codex` and connects to the OpenAI API over the network, set `WaitMsBeforeAsync: 10000` when calling `run_command` (and if your `run_command` tool schema exposes a `BypassSandbox` parameter, set `BypassSandbox: true` ONLY on this dispatch command while keeping your own inspection/review commands sandboxed).
- **Silent Output & Auto Delta**: By default, the launcher redirects Codex's streaming logs to `.codex-tasks/<task-id>.log` (preventing verbose output from flooding your context) and returns only a concise receipt: exit status, duration, summary path, log path (plus last 40 lines on failure), and — for write tasks in Git repos — a net delta `--stat` and `.codex-tasks/<task-id>.patch` isolating only that run's changes.
- **Async Wait Discipline**: Coding tasks often take 30–300+ seconds. Once the command moves to background, **stop calling tools immediately and wait** — the system automatically wakes you when it finishes. Never poll logs in a loop or pre-read later work units while waiting.
- **Command Shape** (resolve `<skill-dir>` and `<workspace-abs-path>` to concrete literal paths — avoid `$(...)` or shell variables so user approval prefix-matches cleanly):

```powershell
# Windows (PowerShell) — Implementation or Bugfix:
pwsh -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>/scripts/run-codex.ps1" -WorkDir "<workspace-abs-path>" -SpecFile "<workspace-abs-path>/.codex-tasks/<task-id>-spec.md" -SummaryFile "<workspace-abs-path>/.codex-tasks/<task-id>-summary.md" -Sandbox workspace-write

# Windows (PowerShell) — Read-only Research / Audit:
pwsh -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>/scripts/run-codex.ps1" -WorkDir "<workspace-abs-path>" -SpecFile "<workspace-abs-path>/.codex-tasks/<task-id>-spec.md" -SummaryFile "<workspace-abs-path>/.codex-tasks/<task-id>-summary.md" -Sandbox read-only
```

```bash
# macOS / Linux (Bash):
bash "<skill-dir>/scripts/run-codex.sh" --work-dir "<workspace-abs-path>" --spec-file "<workspace-abs-path>/.codex-tasks/<task-id>-spec.md" --summary-file "<workspace-abs-path>/.codex-tasks/<task-id>-summary.md" --sandbox workspace-write
```

Optional flags supported by `run-codex.ps1` (and `--kebab-case` equivalents in `run-codex.sh`):
- `-Model "<model-slug>"` (`--model`): Defaults to `gpt-6.3-astra`. Omit unless overriding (pass `""` to use `~/.codex/config.toml`).
- `-ReasoningEffort "<level>"` (`--reasoning-effort`): Defaults to `medium` (`minimal`, `low`, `medium`, `high`, `xhigh`, `max`, `ultra`, `persistent`). Omit unless overriding (pass `""` to use `~/.codex/config.toml`).
- `-ResumeLast` (`--resume-last`): Resumes the most recent Codex session in `-WorkDir` (use for Stage 5 rework; automatically generates a rework-only `.patch`).
- `-SkipGitCheck` (`--skip-git-check`): Allows execution outside a Git repository when explicitly requested.
- `-Image "<file-path>"` (`--image`): Attaches reference screenshot/mockup file(s) to the prompt.
- `-LogFile` / `-DiffFile` / `-StreamOutput` (`--log-file` / `--diff-file` / `--stream-output`): Optional overrides; log and patch paths are derived automatically from `-SummaryFile` by default.

### Stage 4: REVIEW (Tiered Independent Acceptance)
**Never trust Codex's summary at face value.** Perform all three checks in Standard Sandbox Mode:

1. **Read Summary & Delta Stat**: Read `<workspace>/.codex-tasks/<task-id>-summary.md` and check the launcher's net delta `--stat` (run `git status --short` only if needed to check for unexpected large/untracked artifacts).
2. **Tiered Diff Inspection** (prefer the launcher's net-delta `.patch` over raw `git diff`, which may mix pre-existing dirty files):
   - **Small change (≤ 3 files and ≤ ~200 changed lines)**: Inspect `<task-id>.patch` directly with `read_file`.
   - **Medium / Large change (> 3 files or > ~200 changed lines)**: Do **NOT** read the full patch or large new files into your main context. Delegate the line-by-line audit to a `research` subagent (or module-scoped parallel `research` subagents for very large diffs), giving it the paths to `<task-id>-spec.md` and `<task-id>.patch`. Ask it to verify spec compliance, file boundaries, error handling, types, security, and edge cases, and return **only** a pass/fail verdict plus a concise defect list (`file:line`, severity, exact deviation). Then spot-check flagged locations directly with targeted `read_file`.
3. **Run Independent Verification**: Run the project's test suite, typechecker, or linter yourself (prefer quiet/summary flags such as `-q` so verbose test logs don't bloat context).

### Stage 5: VERDICT (Approve, Rework, or Handoff)
- **If Review Fails**:
  1. Write concise, actionable feedback (exact file paths, line numbers, design deviations, or failure output) to `<workspace>/.codex-tasks/<task-id>-rework-1.md`.
  2. Dispatch rework with `-ResumeLast` (`--resume-last`), pointing `-SpecFile` to the rework file and `-SummaryFile` to `<task-id>-rework-1-summary.md` (the launcher automatically produces a rework-only `.patch`).
  3. Repeat Stage 4 review. Limit automatic rework to **at most 2 rounds**; if Codex still fails after 2 rounds, halt and report the exact blocker to the user.
- **If Review Passes**:
  Report concisely to the user:
  1. Architectural design summary;
  2. Files created/modified by Codex;
  3. Your independent review & verification results;
  4. Remind the user that changes are ready in the working tree for their final look or `git commit`.
  - **Multi-Unit Stopping Rule**: If the user outlined multiple work units/phases, **stop after delivering the current unit** (optionally saving a brief handoff note to `.codex-tasks/<task-id>-handoff.md`) and wait for the user to confirm, `/compact`, or start a fresh conversation for the next unit.
