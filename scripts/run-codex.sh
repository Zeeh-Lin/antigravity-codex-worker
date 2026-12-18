#!/usr/bin/env bash
set -euo pipefail

SPEC_FILE=""; SUMMARY_FILE=""; WORK_DIR="$(pwd)"; SANDBOX="workspace-write"
MODEL="gpt-6.3-astra"; REASONING_EFFORT="low"; EFFORT_SET=0
RESUME_SESSION=""; RESUME_LAST=0; SKIP_GIT_CHECK=0; IMAGES=(); LOG_FILE=""; DIFF_FILE=""; STREAM_OUTPUT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --spec-file)        SPEC_FILE="$2"; shift 2 ;;
    --summary-file)     SUMMARY_FILE="$2"; shift 2 ;;
    --work-dir)         WORK_DIR="$2"; shift 2 ;;
    --sandbox)          SANDBOX="$2"; shift 2 ;;
    --model)            MODEL="$2"; shift 2 ;;
    --reasoning-effort) REASONING_EFFORT="$2"; EFFORT_SET=1; shift 2 ;;
    --resume-session)   RESUME_SESSION="${2:?missing session ID}"; shift 2 ;;
    --resume-last)      RESUME_LAST=1; shift ;;
    --skip-git-check)   SKIP_GIT_CHECK=1; shift ;;
    --image)            IMAGES+=("$2"); shift 2 ;;
    --log-file)         LOG_FILE="$2"; shift 2 ;;
    --diff-file)        DIFF_FILE="$2"; shift 2 ;;
    --stream-output)    STREAM_OUTPUT=1; shift ;;
    *) echo "[CODEX-WORKER] Unknown option: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$SPEC_FILE" && -n "$SUMMARY_FILE" ]] || { echo "[CODEX-WORKER] --spec-file and --summary-file are required." >&2; exit 2; }

companion_path() {
  case "$1" in
    *-summary.md) printf '%s%s' "${1%-summary.md}" "$2" ;;
    *.md)         printf '%s%s' "${1%.md}" "$2" ;;
    *)            printf '%s%s' "$1" "$2" ;;
  esac
}


uuid='[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
if [[ -n "$RESUME_SESSION" && ( "$RESUME_LAST" == 1 || ! "$RESUME_SESSION" =~ ^$uuid$ ) ]]; then
  echo "Use one resume option and a session UUID" >&2
  exit 2
fi

# Use an isolated copy of the real index, even for staged or deleted files.
snapshot_tree() (
  export GIT_INDEX_FILE="$tmp/index"
  rm -f "$GIT_INDEX_FILE" || exit 1
  if [[ -f "$real_index" ]]; then cp "$real_index" "$GIT_INDEX_FILE" || exit 1; fi
  git add -u -- || exit 1
  git ls-files --others --exclude-standard -z > "$tmp/untracked" || exit 1
  : > "$tmp/eligible" || exit 1
  while IFS= read -r -d '' rel; do
    if [[ ! -L "$rel" ]]; then
      [[ -f "$rel" ]] || { printf 'Unsupported path: %q\n' "$rel" >&2; exit 1; }
      size="$(wc -c < "$rel")" || exit 1
      if (( size > 1048576 )); then
        printf 'Warning: omitted untracked file > 1 MiB: %q\n' "$rel" >&2
        touch "$tmp/incomplete" || exit 1
        continue
      fi
    fi
    printf '%s\0' "$rel" >> "$tmp/eligible" || exit 1
  done < "$tmp/untracked"
  if [[ -s "$tmp/eligible" ]]; then
    xargs -0 git --literal-pathspecs add -- < "$tmp/eligible" || exit 1
  fi
  git write-tree
)

version_gt() {
  local IFS=. a b i
  read -r -a a <<< "${1:-0.0.0}"
  read -r -a b <<< "${2:-0.0.0}"
  for i in 0 1 2 3; do
    local ai="${a[i]:-0}" bi="${b[i]:-0}"
    (( 10#$ai > 10#$bi )) && return 0
    (( 10#$ai < 10#$bi )) && return 1
  done
  return 1
}

resolve_codex_bin() {
  local cands=() c p best="" best_ver="0.0.0" out ver
  while IFS= read -r c; do [[ -n "$c" && -x "$c" ]] && cands+=("$c"); done < <(type -aP codex 2>/dev/null || true)
  for p in "$HOME/.codex/packages/app-server-daemon/current/bin/codex" "$HOME/.codex/packages/standalone/current/bin/codex"; do
    [[ -x "$p" ]] && cands+=("$p")
  done
  (( ${#cands[@]} > 0 )) || return 1
  best="${cands[0]}"
  for c in "${cands[@]}"; do
    out="$("$c" --version 2>/dev/null || true)"
    ver="$(printf '%s' "$out" | sed -nE 's/^[^0-9]*([0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?).*/\1/p' | head -n 1)"
    ver="${ver:-0.0.0}"
    if version_gt "$ver" "$best_ver"; then
      best_ver="$ver"
      best="$c"
    fi
  done
  printf '%s' "$best"
}

CODEX_BIN="$(resolve_codex_bin || true)"
[[ -n "$CODEX_BIN" ]] || { echo "[CODEX-WORKER] Could not locate codex executable in PATH." >&2; exit 127; }

[[ -d "$WORK_DIR" ]]  || { echo "[CODEX-WORKER] WorkDir not found: $WORK_DIR" >&2; exit 2; }
[[ -s "$SPEC_FILE" ]] || { echo "[CODEX-WORKER] SpecFile missing or empty: $SPEC_FILE" >&2; exit 2; }

header="$(head -n 1 "$SPEC_FILE" | tr -d '\r')"
header="${header#$'\xef\xbb\xbf'}"
if [[ "$header" =~ ^\[TASK:\ .*\[EFFORT:\ ([a-z]+)\] ]]; then
  declared="${BASH_REMATCH[1]}"
  if [[ $EFFORT_SET == 1 && $declared != "$REASONING_EFFORT" ]]; then
    echo "Effort mismatch" >&2
    exit 2
  fi
  REASONING_EFFORT="$declared"
elif [[ "$EFFORT_SET" == 0 && "$header" =~ ^\[TASK:\ [a-zA-Z0-9_-]+\]\ \[ROUTE:\ PEER_REVIEW\] ]]; then
  REASONING_EFFORT="medium"
fi

for var in SPEC_FILE SUMMARY_FILE LOG_FILE DIFF_FILE WORK_DIR; do
  if [[ -n "${!var}" && "${!var}" != /* ]]; then printf -v "$var" '%s/%s' "$PWD" "${!var}"; fi
done
[[ -z "$LOG_FILE" ]]  && LOG_FILE="$(companion_path "$SUMMARY_FILE" ".log")"
[[ -z "$DIFF_FILE" ]] && DIFF_FILE="$(companion_path "$SUMMARY_FILE" ".patch")"
SUMMARY_DIR="$(dirname "$SUMMARY_FILE")"
mkdir -p "$SUMMARY_DIR" "$(dirname "$LOG_FILE")" "$(dirname "$DIFF_FILE")"
rm -f "$SUMMARY_FILE" "$LOG_FILE" "$DIFF_FILE"

before=""; reason=""; delta=UNKNOWN; tmp=""; dirty=()
block() { if [[ -z "$reason" ]]; then reason="$1"; fi; }
cleanup() { if [[ -n "$tmp" ]]; then rm -rf -- "$tmp"; fi; }
trap cleanup EXIT

prepare() {
  cd "$root" || return 1
  local excl entry
  excl="$(git rev-parse --git-path info/exclude)" || return 1
  mkdir -p "$(dirname "$excl")" || return 1
  if [[ ! -f "$excl" ]] || ! grep -qxF '.codex-tasks/' "$excl"; then
    printf '\n# Antigravity codex-worker task artifacts\n.codex-tasks/\n' >> "$excl" || return 1
  fi
  [[ "$SANDBOX" != read-only ]] || return 0
  tmp="$(mktemp -d)" || return 1
  real_index="$(git rev-parse --git-path index)" || return 1
  git status --porcelain --no-renames -uall -z > "$tmp/status" || return 1
  while IFS= read -r -d '' entry; do
    dirty+=("${entry:3}")
  done < "$tmp/status"
  head_before="$(git rev-parse --verify HEAD)" || block no-head
  git diff --cached --quiet -- || block staged
  before="$(snapshot_tree)" || { before=""; return 1; }
}
if root="$(git -C "$WORK_DIR" rev-parse --show-toplevel 2>/dev/null)"; then
  prepare || { echo "Git preflight incomplete" >&2; block preflight; }
else
  block no-repo
fi

ARGS=("exec" "--cd" "$WORK_DIR" "--sandbox" "$SANDBOX" "--color" "never")
[[ "$RESUME_LAST" -eq 1 ]]    && ARGS+=("resume" "--last")
[[ -n "$RESUME_SESSION" ]] && ARGS+=("resume" "$RESUME_SESSION")
ARGS+=("--json")
[[ "$SKIP_GIT_CHECK" -eq 1 ]] && ARGS+=("--skip-git-repo-check")
[[ -n "$MODEL" ]]             && ARGS+=("--model" "$MODEL")
[[ -n "$REASONING_EFFORT" ]]  && ARGS+=("-c" "model_reasoning_effort=\"$REASONING_EFFORT\"")
for img in "${IMAGES[@]}"; do ARGS+=("--image" "$img"); done
ARGS+=("--output-last-message" "$SUMMARY_FILE" "-")

START_TS="$(date +%s)"; EXIT_CODE=0
set +e
if [[ "$STREAM_OUTPUT" -eq 1 ]]; then
  (cd "$WORK_DIR" && "$CODEX_BIN" "${ARGS[@]}" < "$SPEC_FILE") 2>&1 | tee "$LOG_FILE"
  pipe_codes=("${PIPESTATUS[@]}"); EXIT_CODE="${pipe_codes[0]}"
  if (( pipe_codes[1] )); then block log-failed; fi
else
  (cd "$WORK_DIR" && "$CODEX_BIN" "${ARGS[@]}" < "$SPEC_FILE") > "$LOG_FILE" 2>&1
  EXIT_CODE=$?
fi
set -e
ELAPSED=$(( $(date +%s) - START_TS ))

collect_delta() {
  local after path d
  after="$(snapshot_tree)" || return 1
  git diff --cached --quiet -- || block staged
  [[ "$(git rev-parse --verify HEAD)" == "$head_before" ]] || block head-changed
  if [[ "$before" == "$after" ]]; then
    echo "[CODEX-WORKER] Diff    : (no captured changes)"
    block no-changes
  else
    git diff --no-ext-diff --no-color --output="$DIFF_FILE" "$before" "$after" || return 1
    git diff --no-ext-diff --no-renames --name-only -z "$before" "$after" > "$tmp/paths" || return 1
    echo "[CODEX-WORKER] Diff    : $DIFF_FILE"
    while IFS= read -r -d '' path; do
      if (( EXIT_CODE )); then printf 'Residual: %q\n' "$path"; fi
      for d in "${dirty[@]+"${dirty[@]}"}"; do
        if [[ "$d" == "$path" ]]; then
          printf '[CODEX-WORKER] Overlap : %q\n' "$path"
          block overlap
        fi
      done
    done < "$tmp/paths"
    git diff --no-ext-diff --no-color --stat=100,80,40 "$before" "$after" || return 1
  fi
  [[ ! -f "$tmp/incomplete" ]]
}

worker=OK
if (( EXIT_CODE )); then worker="FAIL($EXIT_CODE)"; reason=worker-failed; fi
if [[ "$SANDBOX" == read-only ]]; then
  delta='SKIPPED(read-only)'
  block read-only
elif [[ -n "$before" ]] && collect_delta; then
  delta=OK
else
  if [[ "$reason" == no-changes ]]; then reason=""; fi
  block delta-unknown
  echo 'Incomplete delta. Current status (may include pre-existing files):' >&2
  git -C "$WORK_DIR" status --short -uall || echo 'Status unavailable' >&2
fi
[[ -s "$SUMMARY_FILE" ]] || block missing-summary
session="$(sed -nE 's/^\{"type":"thread\.started","thread_id":"([^"]+)".*/\1/p' "$LOG_FILE" | sed -n '1p')" || block log-failed
[[ "$session" =~ ^$uuid$ ]] || session=UNKNOWN
if [[ -n "$RESUME_SESSION" && "$session" != "$RESUME_SESSION" ]]; then block session-mismatch; fi
if [[ "$header" =~ ^\[TASK:\ [a-zA-Z0-9_-]+\]\ \[ROUTE:\ [A-Z_]+\](\ \[ATTEMPT:\ [0-9]+\]\ \[EFFORT:\ [a-z]+\])? ]]; then
  echo "${BASH_REMATCH[0]}"
  sed -n '2{ /^Title: /p; q; }' "$SPEC_FILE"
fi
eligible=YES
if [[ -n "$reason" ]]; then eligible="BLOCKED($reason)"; fi
status=OK
if (( EXIT_CODE )); then status=FAILED; fi
echo "[CODEX-WORKER] Status  : $status (exit $EXIT_CODE, ${ELAPSED}s)"
echo "[CODEX-WORKER] Worker: $worker | Delta: $delta | AutoCommitEligible: $eligible"
echo "[CODEX-WORKER] Session: $session | Elapsed: ${ELAPSED}s"
echo "[CODEX-WORKER] WorkDir : $WORK_DIR"
echo "[CODEX-WORKER] Sandbox : $SANDBOX | ResumeLast: $RESUME_LAST | Model: $MODEL | Effort: $REASONING_EFFORT"
echo "[CODEX-WORKER] Log     : $LOG_FILE"
echo "[CODEX-WORKER] Summary : $SUMMARY_FILE"
if (( EXIT_CODE )) && [[ -f "$LOG_FILE" ]]; then tail -n 40 "$LOG_FILE" | tail -c 4096; fi
exit "$EXIT_CODE"
