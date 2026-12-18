#!/usr/bin/env bash
set -euo pipefail
scripts="$(cd "$(dirname "$0")/../scripts" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export HOME="$tmp" PATH="$tmp:/usr/bin:/bin" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=test GIT_COMMITTER_NAME=test
export GIT_AUTHOR_EMAIL=test@example.invalid GIT_COMMITTER_EMAIL=test@example.invalid
git init -q "$tmp/project space"
cd "$tmp/project space"
git commit -qm base --allow-empty
base=$(git rev-parse HEAD)
lease() { bash "$scripts/workspace.sh" "$@"; }
reject() { if "$@" >/dev/null 2>&1; then exit 1; fi; }
a=20261218-120000-aaaa
b=20261218-120000-bbbb
echo user > personal
git add personal
lease claim "$a"
[[ $(git worktree list | wc -l) == 1 ]]
lease claim "$b"
lease check "$a"
reject lease check "$b"
(
  cd "$tmp/codex-$b"
  lease check "$b"
  [[ ! -e personal ]]
  echo task > file
  lease check "$b"
  git add file
  git commit -qm task
  reject lease check "$b"
  lease release "$b" "$(git rev-parse HEAD)"
)
[[ ! -e file && $(git diff --cached --name-only) == personal && $(git rev-parse HEAD) == "$base" ]]
lease release "$a" "$base"
cat > "$tmp/codex" <<'MOCK'
#!/bin/bash
if [[ $1 == --version ]]; then echo 1.0.0; exit; fi
printf '%s\n' "$@" > "$HOME/args"
while [[ $# -gt 0 && $1 != --output-last-message ]]; do shift; done
cat > "$2"
echo '{"type":"thread.started","thread_id":"11111111-1111-4111-8111-111111111111"}'
MOCK
chmod +x "$tmp/codex"
run() { bash "$scripts/run-codex.sh" --work-dir "$PWD" --spec-file "$tmp/spec" --summary-file "$tmp/summary.md" --sandbox read-only "$@" > "$tmp/receipt"; }
echo "[TASK: $a] [ROUTE: RESEARCH] [ATTEMPT: 1] [EFFORT: medium]" > "$tmp/spec"
run
grep -F 'model_reasoning_effort="medium"' "$tmp/args"
reject run --reasoning-effort low
echo legacy > "$tmp/spec"
run --resume-session 11111111-1111-4111-8111-111111111111
grep -F 'model_reasoning_effort="low"' "$tmp/args"
grep -F 'Session: 11111111' "$tmp/receipt"
b=20261218-120000-cccc
# Race two independent claims. Incomplete publication may safely block one.
lease claim "$a" > "$tmp/a" 2>&1 & first=$!
lease claim "$b" > "$tmp/b" 2>&1 & second=$!
ok=0
if wait "$first"; then ok=$((ok+1)); fi
if wait "$second"; then ok=$((ok+1)); fi
[[ $ok -gt 0 ]]
if [[ $ok == 2 ]]; then
  [[ $(grep ^workspace= "$tmp/a") != "$(grep ^workspace= "$tmp/b")" ]]
fi
echo PASS
