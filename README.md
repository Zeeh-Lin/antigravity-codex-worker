# antigravity-codex-worker

Antigravity (agy) is the front end. It can answer repository questions, edit small changes locally or delegate implementation to Codex. One risk-based independent review can precede or follow execution. [SKILL.md](SKILL.md) is the routing entry point.

### Prerequisites
- [Google Antigravity](https://antigravity.google/) IDE / CLI
- [OpenAI Codex](https://github.com/openai/codex) CLI installed and signed in (`codex login` or via the OpenAI Codex desktop app)
- `git` initialized in your target project (with at least one baseline commit recommended)

Write goals use [cooperative leases](references/workspace.md) via Bash or PowerShell 7. Standalone legacy launchers do not acquire leases. See [delivery rules](references/outcomes.md). Run bash tests/smoke.sh in a disposable test environment.

### Installation

#### Option A: Global Install (Recommended — available in all projects)
```powershell
# Windows (PowerShell)
git clone https://github.com/Zeeh-Lin/antigravity-codex-worker.git "$HOME\.gemini\config\skills\codex-worker"
```
```bash
# macOS / Linux
git clone https://github.com/Zeeh-Lin/antigravity-codex-worker.git ~/.gemini/config/skills/codex-worker
chmod +x ~/.gemini/config/skills/codex-worker/scripts/run-codex.sh
```

#### Option B: Workspace-Only Install
```bash
git clone https://github.com/Zeeh-Lin/antigravity-codex-worker.git .agents/skills/codex-worker
```


## Route by engineering risk

Enable collaboration for the project or explicitly invoke `codex-worker`. General knowledge questions stay outside the workflow. Honor user constraints first. Choose review separately, then classify factual requests before evaluating write risk. No usage quotas enter the decision.

| Mode | When | Owner and acceptance |
| --- | --- | --- |
| [RESEARCH](resources/research-task.md) | Trace actual code or answer factual questions | Read-only Codex returns citations |
| [ARCHITECT](references/architect.md) | High-risk writes, significant ambiguity or fallback | agy defines contracts, Codex implements, agy reviews and tests. Up to two reworks |
| LOCAL | Small, known, low-risk edits cheaper to do locally | agy edits and verifies |
| [DIRECT](references/direct.md) | Bounded low-risk implementation with cheap verification | Codex explores, agy checks key changes and independently verifies. One rework |
| [PEER_REVIEW](references/peer-review.md) | Risk-based before, after or alone | One fresh read-only session. Independent hides the initial answer. Adversarial tests a proposal |

## 中文使用说明

全局安装或项目安装任选上方一种。在 agy 中明确启用协作模式，观察首次路由声明。技能触发取决于宿主。未出现声明时可直接点名 `codex-worker`。只读请求不会自动进入写入流程。

| 请求示例 | 期望行为 |
| --- | --- |
| 只查清这个函数的调用链，给出源码位置 | RESEARCH |
| 把 README 里指定的两处拼写改掉 | LOCAL |
| 让 Codex 给解析器补边界测试，运行指定测试 | DIRECT |
| 修改一行锁释放顺序 | ARCHITECT，风险优先于行数 |
| 两边独立分析同一个性能异常，先别改代码 | PEER_REVIEW Independent |
| 合入前检查现有 Patch 的边界反例 | PEER_REVIEW Adversarial |

DIRECT 派单前最多看一次短状态、定位两次路径。发现范围、设计或验证条件不成立，Worker 在改码前报告 `STATUS: NEEDS_ARCHITECT`。升级沿用原任务、基线和补丁。环境故障单独记录。

## Launcher reference / 启动脚本

See [the launch examples](SKILL.md#task-identity-and-boundaries). Pass the explicit sandbox. Defaults are `workspace-write` and `gpt-6.3-astra`. An effort in the task header sets the default. Without it a first-line `[ROUTE: PEER_REVIEW]` task header selects `medium`. All other calls, including legacy specs, default to `low`. Explicit CLI settings must match any declared effort. Both launchers retain model, reasoning effort, image, skip-Git-check, log file, diff file and streaming options. Existing specs without a header still run.

- [Bash](scripts/run-codex.sh) adds `--resume-session <uuid>`. [PowerShell](scripts/run-codex.ps1) adds `-ResumeSession <uuid>`. Use the original coding UUID. Legacy `--resume-last` / `-ResumeLast` remains mutually exclusive with explicit binding.
- Codex `--json` provides the `thread.started` event. Logs and streamed output now contain JSONL and CLI diagnostics. A missing event yields `Session: UNKNOWN`. Never substitute a guessed UUID. Keep a separate summary path per attempt. The reported seconds cover the worker process only.
- `Worker: OK` or `FAIL(code)` reports process exit. After failure inspect `Residual` paths and the patch. An incomplete scan falls back to current status, which can include earlier edits.
- `Delta: OK` describes a completed Git snapshot comparison. `UNKNOWN` covers non-Git workspaces, errors and omitted untracked files over 1 MiB. Read-only dispatch skips snapshots and reports `SKIPPED(read-only)`. The launcher can still create task outputs and update `.git/info/exclude`.
- `AutoCommitEligible: YES` is a per-attempt precheck. The launcher never commits. The controller applies the [eight gates](references/commit.md) across all attempts. Snapshots cannot identify concurrent writers. A later overlap may be prior task work. Verify ownership against the original baseline. If uncertain, preserve edits and skip the commit.

每轮用独立的 `<id>-<n>-summary.md`，对应日志与补丁为 `<id>-<n>.log`、`<id>-<n>.patch`。验收与提交分别输出 Task、Verification、AutoCommit。无法确认来源的并发改动、原有暂存、初始脏文件重叠或差异不完整都会阻止自动提交。脚本不会自动推送。

## AgentsView / 复盘

```text
[TASK: 20261217-143205-a7f2] [ROUTE: DIRECT] [ATTEMPT: 1] [EFFORT: low]
Title: Correct parser boundary handling
Extra Context Explored: parser.py — check delimiter handling
[DISSENT: NO]
[RESULT] task=20261217-143205-a7f2 route=DIRECT>ARCHITECT outcome=PASS retries=0 escalations=1 verify=PASS commit=SKIPPED dispatches=2 reworks=0 peer_reviews=0 review_verdict=NA implementation=PASS delivery=PASS workspace=/repo branch=main
```

先检索裸 ID 串起两端会话。按 `[RESULT]` 去重计交付目标，按 `[ROUTE: DIRECT]` 抽查派单，按 `[DISSENT: YES]` 找异议。排除模板、引用和重复回执，核对实际摘要。`Extra Context Explored` 在 DIRECT 可能是必要探索，在 ARCHITECT 可能提示锚点遗漏。先确认本机两端均已索引，缺失字段记 N/A。

1. 连续记录十个真实目标，含失败、升级和放弃，单标实验性审阅。人工表每个根 ID 一行，记录首末路由、端到端墙钟时间、人工纠偏次数、首验结果、返工、升级、重复阅读、有效发现及合入后返修。分别记 agy 与 Codex 的输入、输出和缓存消耗。
2. 另选三例，保持初始版本、需求与验收一致，使用独立上下文及独立 worktree。局部 Bug 比 LOCAL 和 DIRECT，中等功能比 DIRECT 和 ARCHITECT，根因或架构分析比同模型新窗口与异构 Independent。给对照组单独 ID 并关联原目标，不混入连续样本。
3. PEER_REVIEW 和 ARCHITECT 分别计算“发现至少一个经证实新问题的审查数 / 完成独立审查数”。分母为零记 N/A。另记严重度、方案改变、独立收敛和排除错路。按组件调整，样本不足时保留判断。

## Artifact hygiene / 任务文件

Keep `.codex-tasks/` private. Specs, JSONL, patches and summaries may contain source, paths and command output. Omit credentials and redact sensitive evidence before dispatch or sharing. Git exclusion does not protect previously tracked files or remove indexed history. After review, archive only needed artifacts privately, check for active sessions, then delete only completed ID prefixes. Review AgentsView retention separately.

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
