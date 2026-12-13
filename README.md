# antigravity-codex-worker

**Use Gemini / Claude Opus in Google Antigravity as your Chief Architect & Code Reviewer, while delegating sandboxed implementation to your local OpenAI Codex CLI (`codex exec`) — lightweight, context-efficient, and zero MCP bridges or third-party middleware required.**

**无需任何第三方桥接插件或 MCP Server：在 Google Antigravity 中用 Gemini / Claude Opus 担任架构师与代码审查员，通过轻量化文件契约指挥本地 OpenAI Codex CLI 在沙盒中写代码，并自动完成低噪音增量验收闭环。**

---

## English Guide

### Why This Skill?
Different frontier models excel at different stages of software engineering, and large tasks easily overflow the orchestrator's context window if raw codebases, streaming CLI logs, and full diffs pile up in the main thread. `antigravity-codex-worker` establishes a clean, context-lean **Architect + Worker + Reviewer** separation inside Antigravity using only native Agent Skills and `codex exec` headless mode:

1. **DEFINE** — Antigravity scopes exploration to task size (delegating broad codebase discovery to read-only subagents or `codex --sandbox read-only`) and resolves architectural contracts upfront.
2. **COMPOSE** — Antigravity writes a concise, contract-driven specification (`.codex-tasks/<id>-spec.md`) using strict scope templates.
3. **SPAWN** — `run-codex.ps1` (Windows) or `run-codex.sh` (macOS/Linux) captures a zero-commit pre-run workspace tree snapshot, pipes the spec via UTF-8 `stdin` into `codex exec --sandbox workspace-write`, offloads streaming logs to `.codex-tasks/<id>.log`, captures Codex's report via `--output-last-message`, and automatically emits a net-delta `.codex-tasks/<id>.patch` + compact `--stat`.
4. **REVIEW** — Antigravity runs tiered independent acceptance: reading small diffs directly, delegating medium/large `.patch` audits to isolated read-only subagents, and running local test/build suites independently.
5. **VERDICT** — Approves changes with a safe, task-scoped local `git commit` (pausing cleanly between multi-unit milestones; skips commit and warns if task files overlap with pre-existing uncommitted edits) or triggers up to 2 targeted rework rounds via `codex exec resume --last` (each with its own rework-only `.patch`).

```text
Antigravity (Architect / Reviewer)      Workspace (.codex-tasks/)           OpenAI Codex CLI
──────────────────────────────────      ─────────────────────────           ────────────────
1. Lean Research (subagent if broad)
   + Contract Spec Design        ────>  001-feature-spec.md
2. Invoke run-codex.ps1/.sh      ────   UTF-8 stdin pipe   ──────────────>  codex exec (workspace-write)
   ├─ Zero-commit pre-run tree                                                ├─ Edits files in workspace
   ├─ Offload stdout/stderr      ────>  001-feature.log                       └─ Writes structured summary
   ├─ Capture final report       <───   001-feature-summary.md <── (-o) ──
   └─ Emit net delta patch       ────>  001-feature.patch (+ compact --stat)
3. Tiered Independent Review Gate:
   ├─ Read summary + delta stat
   ├─ Small diff: read .patch | Large diff: delegate .patch audit to read-only subagent
   ├─ Run tests / typecheck / linter independently
   └─ Pass -> Scoped git commit & pause per unit | Fail -> `codex exec resume --last` rework
```

### Key Features
- **Zero Middleware & Drop-In Lightweight**: Pure `SKILL.md` + 2 native launcher scripts (`run-codex.ps1` / `run-codex.sh`) over official `codex exec` — no daemons, MCP servers, or extra CLI tools.
- **Silent Log Offloading**: Streams verbose Codex output to `.codex-tasks/<id>.log` by default (printing only a compact status receipt, or tailing the last 40 lines on error) so background task completions never flood the main context. Pass `-StreamOutput` / `--stream-output` when live console streaming is desired.
- **Zero-Commit Net Delta Patch**: Uses a temporary Git index (`GIT_INDEX_FILE` + `git write-tree`, never touching `HEAD`, staging area, or commits) to isolate **only** Codex's changes from each run into `.codex-tasks/<id>.patch` — even on dirty working trees, untracked source files, rework rounds, or multi-unit workflows.
- **Context-Lean Subagent Research & Tiered Diff Review**: Keeps the architect's context window clean by isolating broad codebase discovery and large diff audits in read-only subagents, and enforces a one-unit-per-turn stopping rule for multi-phase projects.
- **Per-Task Model & Thinking Effort Control**: Defaults to `gpt-6.3-astra` with `medium` reasoning effort, and supports per-task overrides via `-Model` and `-ReasoningEffort` (`minimal` | `low` | `medium` | `high` | `xhigh` | `max` | `ultra` | `persistent`) without mutating `~/.codex/config.toml`.
- **Clean Git Hygiene & Safe Post-Review Auto-Commit**: Automatically registers `.codex-tasks/` in local `.git/info/exclude` (supporting standard repos and Git worktrees), keeps Codex forbidden from committing during execution, and performs a task-scoped local `git commit` only after Stage 4 review passes (automatically pausing if any modified file overlaps with pre-existing dirty/staged edits; never auto-pushes).

### Prerequisites
- [Google Antigravity](https://antigravity.google/) IDE / CLI
- [OpenAI Codex](https://github.com/openai/codex) CLI installed and signed in (`codex login` or via the OpenAI Codex desktop app)
- `git` initialized in your target project (with at least one baseline commit recommended)

### Installation

#### Option A: Global Install (Recommended — available in all projects)
```powershell
# Windows (PowerShell)
git clone https://github.com/lbc9168/antigravity-codex-worker.git "$HOME\.gemini\config\skills\codex-worker"
```
```bash
# macOS / Linux
git clone https://github.com/lbc9168/antigravity-codex-worker.git ~/.gemini/config/skills/codex-worker
chmod +x ~/.gemini/config/skills/codex-worker/scripts/run-codex.sh
```

#### Option B: Workspace-Only Install
```bash
git clone https://github.com/lbc9168/antigravity-codex-worker.git .agents/skills/codex-worker
```

### Usage Examples
Start a new conversation in Antigravity and prompt naturally:
- *"Use `codex-worker`: design the pagination refactor for `src/api/users.ts`, confirm the plan with me, delegate coding to Codex, and review the diff + unit tests."*
- *"Use `codex-worker` to fix this bug; dispatch to Codex with `low` reasoning effort since the fix is straightforward."*
- *"Design the concurrency scheduler and dispatch to Codex with `xhigh` reasoning effort."*

---

## 中文说明

### 核心设计思路
利用 Antigravity 原生 Skill 机制，将 **顶层架构设计/验收（Gemini / Claude Opus）** 与 **底层代码施工（OpenAI Codex CLI）** 解耦，并在不引入任何中间件的前提下保持主对话上下文轻量高效：

1. **文件契约交接（防转义与乱码）**：主模型将精简的架构契约、文件边界、禁止事项（严禁自动 `git commit`）写入 `.codex-tasks/<id>-spec.md`，脚本通过 UTF-8 无 BOM 标准输入流喂给 `codex exec`，彻底规避 Windows/Shell 长文本参数截断与中文乱码问题。
2. **静默日志分流（防止主上下文被过程输出淹没）**：脚本默认将 Codex 实时流式输出静默写入 `.codex-tasks/<id>.log`，仅向主对话返回几行结构化回执（状态、耗时、Summary/Log/Patch 路径与精简 `--stat`；仅失败时附带最后 40 行错误日志）。如需实时看终端流输出，可加 `-StreamOutput` / `--stream-output`。
3. **零提交增量快照（脏工作区与多单元同样精准隔离 Diff）**：在派发前后通过临时 Git 索引（不改 `HEAD`、不动暂存区、不产生提交）快照工作树，自动生成仅包含**本轮 Codex 净改动**的 `.codex-tasks/<id>.patch`。即便仓库原本有未提交改动、未跟踪源码或处于多轮返工，审查视图依然干净精准。
4. **分层隔离调研与分级审查**：小任务直接速读直审，保持零心智负担；中大型多文件任务自动通过只读子代理（`research` / `codex --sandbox read-only`）隔离重型代码探索与全量 `.patch` 逐行审计，并遵循“每单元独立验收后收口暂停”的纪律，避免大工程冲爆主上下文窗口。
5. **默认与按需指定模型及思考强度**：默认采用 `gpt-6.3-astra` 与 `medium` 思考强度，也可每次派发单独通过 `-Model` 与 `-ReasoningEffort`（`minimal` / `low` / `medium` / `high` / `xhigh` / `max` / `ultra` / `persistent`）覆盖，不影响 `~/.codex/config.toml` 配置。
6. **验收通过后安全自动提交**：Codex 执行期间仍严禁提交，确保返工不产生脏历史；待 Stage 4 独立审查与测试全部通过后，由主 Agent 仅针对本轮改动文件执行本地 `git commit`（若与原有未提交/已暂存文件重叠则自动跳过并提醒，且绝不自动 `git push`）。

### 快速安装（全局生效）
```powershell
# Windows (PowerShell)
git clone https://github.com/lbc9168/antigravity-codex-worker.git "$HOME\.gemini\config\skills\codex-worker"
```
```bash
# macOS / Linux
git clone https://github.com/lbc9168/antigravity-codex-worker.git ~/.gemini/config/skills/codex-worker
chmod +x ~/.gemini/config/skills/codex-worker/scripts/run-codex.sh
```

### 日常对话示例
新开一个 Antigravity 对话即可触发：
- *“用 `codex-worker` 模式：先帮我设计鉴权中间件的方案，确认后交给 Codex 实现，改完你来审 diff 并跑测试验收。”*
- *“这个小改动方案写简明一点，让 Codex 用 `low` 思考强度去改就行，省点额度。”*
- *“这块并发逻辑比较复杂，派发给 Codex 时把思考强度开到 `xhigh`。”*

---

## Repository Structure
```text
codex-worker/
├── SKILL.md                        # Orchestration, context-hygiene & 5-stage review protocol
├── scripts/
│   ├── run-codex.ps1               # Windows PowerShell launcher (silent log + net delta patch)
│   └── run-codex.sh                # macOS / Linux Bash launcher (silent log + net delta patch)
├── resources/
│   ├── implementation-task.md      # Feature & refactoring spec template
│   ├── bugfix-task.md              # Root-cause & surgical bugfix template
│   └── research-task.md            # Read-only audit & exploration template
└── LICENSE                         # MIT License
```

## Credits
Delegation lifecycle inspired by [khanhbkqt/spawn-agent](https://github.com/khanhbkqt/spawn-agent), redesigned natively for Google Antigravity + modern `codex exec` workflows.

---

## Changelog

### v1.2 (2026-12-12) — Default `gpt-6.3-astra`, Safe Post-Review Auto-Commit & Streamlined Footprint
- **Default Model & Reasoning Effort**: Updated default settings in `run-codex.ps1` and `run-codex.sh` to `gpt-6.3-astra` with `medium` reasoning effort (plus `persistent` effort support), without modifying `~/.codex/config.toml`; per-task overrides remain fully supported.
- **Safe Post-Review Scoped Auto-Commit**: After Stage 4 review and verification pass, the orchestrator automatically runs a task-scoped local `git commit` (never `git push`) over only the files changed in that task. Launchers detect overlap with pre-existing dirty/untracked files (`[CODEX-WORKER] Overlap`), and auto-commit is safely skipped with a warning whenever overlap or unrelated pre-staged changes exist.
- **Streamlined Scripts & Leaner Skill Prompt**: Consolidated boilerplate in both launchers and tightened `SKILL.md` to keep execution and context overhead minimal.

### v1.1 (2026-12-11) — Context-Lean & Auto Delta Diff Upgrade
- **Silent Log Offloading**: `run-codex.ps1` and `run-codex.sh` now redirect streaming Codex output to `.codex-tasks/<id>.log` by default, returning only a compact status receipt (plus the last 40 log lines on failure) to prevent main-context bloat; pass `-StreamOutput` / `--stream-output` for live console output.
- **Zero-Commit Pre-Run Snapshot & Net Delta Patch**: Captures pre- and post-run workspace tree snapshots via a temporary `GIT_INDEX_FILE` (without touching `HEAD`, staging area, or commits; skips untracked files > 1 MB and supports Git worktrees) to emit a clean `.codex-tasks/<id>.patch` and compact `--stat` containing only that run's changes—even on dirty repos, untracked files, or rework rounds.
- **Tiered Subagent Research & Review**: Added size-tiered rules in `SKILL.md`—small tasks stay direct and fast, while broad discovery and medium/large `.patch` audits are isolated in read-only subagents.
- **Multi-Unit Context Hygiene**: Established contract-over-pseudocode specs, wait-time discipline (no pre-reading or log polling), and one-unit-per-turn stopping rules while preserving the 7-file layout and 100% backward-compatible flags.

### v1.0 (2026-11-22) — Initial Release
- Initial release establishing the 5-stage **Architect + Worker + Reviewer** delegation lifecycle (`SKILL.md`, `run-codex.ps1`, `run-codex.sh`, and 3 task templates), with per-task model/effort overrides, automatic `.git/info/exclude` hygiene, and `-ResumeLast` rework sessions.

---

## 更新记录

### v1.2 (2026-12-12) — 默认 `gpt-6.3-astra`、验收后安全自动提交与代码精简
- **默认模型与思考强度**：`run-codex.ps1` 与 `run-codex.sh` 默认模型调整为 `gpt-6.3-astra`、默认思考强度为 `medium`（同时补全 `persistent` 档位支持），不修改 `~/.codex/config.toml`，单次派发仍可随时覆盖。
- **验收通过后安全自动提交**：Stage 5 验收通过后由主 Agent 自动仅 `git add` 本轮任务改动文件并执行本地 `git commit`（不自动 `git push`）；启动器在脏工作区下自动检测与原有未提交改动的重叠文件并输出 `[CODEX-WORKER] Overlap` 提示，存在重叠或预暂存无关文件时自动跳过提交并提醒用户，避免误提交。
- **脚本与技能瘦身**：合并双端启动器重复样板并精简 `SKILL.md` 篇幅，在零功能削减下进一步降低维护与上下文开销。

### v1.1 (2026-12-11) — 轻量上下文与自动净增量 Diff 升级
- **静默日志分流**：`run-codex.ps1` 与 `run-codex.sh` 默认将 Codex 流式过程输出重定向至 `.codex-tasks/<id>.log`，仅返回精简状态回执（失败时自动附带最后 40 行日志），大幅降低主对话上下文污染；可选 `-StreamOutput` / `--stream-output` 恢复终端实时流输出。
- **零提交工作区基线快照与净增量补丁**：派发前后通过临时 `GIT_INDEX_FILE` 自动快照工作树（不动 `HEAD`、暂存区与提交历史，跳过 >1 MB 未跟踪大文件，支持 Git worktree），自动输出仅包含本轮 Codex 净改动的 `.codex-tasks/<id>.patch` 与精简 `--stat`，彻底隔离脏工作区、未跟踪文件与多轮返工 diff。
- **分层子代理调研与审查**：`SKILL.md` 新增按规模分层策略——小任务保持直读直审零负担，大范围探索与中大型 `.patch` 审计委托给只读子代理隔离上下文。
- **多单元上下文纪律**：明确“契约优先于伪代码”“等待期禁预读/翻日志”“多单元逐一收口暂停”规范，保持原有 7 文件轻量化结构与 100% 调用参数向后兼容。

### v1.0 (2026-11-22) — 初始版本
- 初始版本：确立 **Architect + Worker + Reviewer** 5 阶段委托闭环（`SKILL.md`、`run-codex.ps1`、`run-codex.sh` 及 3 套任务模板），支持按任务动态指定模型与思考强度、自动 `.git/info/exclude` 排除与 `-ResumeLast` 返工续接。
