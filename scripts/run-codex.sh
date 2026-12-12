#!/usr/bin/env bash
set -euo pipefail

SPEC_FILE=""
SUMMARY_FILE=""
WORK_DIR="$(pwd)"
SANDBOX="workspace-write"
MODEL="gpt-6.3-astra"
REASONING_EFFORT="medium"
RESUME_LAST=0
SKIP_GIT_CHECK=0
IMAGES=()
LOG_FILE=""
DIFF_FILE=""
STREAM_OUTPUT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --spec-file)        SPEC_FILE="$2"; shift 2 ;;
    --summary-file)     SUMMARY_FILE="$2"; shift 2 ;;
    --work-dir)         WORK_DIR="$2"; shift 2 ;;
    --sandbox)          SANDBOX="$2"; shift 2 ;;
    --model)            MODEL="$2"; shift 2 ;;
    --reasoning-effort) REASONING_EFFORT="$2"; shift 2 ;;
    --resume-last)      RESUME_LAST=1; shift ;;
    --skip-git-check)   SKIP_GIT_CHECK=1; shift ;;
    --image)            IMAGES+=("$2"); shift 2 ;;
    --log-file)         LOG_FILE="$2"; shift 2 ;;
    --diff-file)        DIFF_FILE="$2"; shift 2 ;;
    --stream-output)    STREAM_OUTPUT=1; shift ;;
    *)
      echo "[CODEX-WORKER] Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [[ -z "$SPEC_FILE" || -z "$SUMMARY_FILE" ]]; then
  echo "[CODEX-WORKER] --spec-file and --summary-file are required." >&2
  exit 2
fi

derive_companion_path() {
  local base="$1"
  local ext="$2"
  if [[ "$base" == *-summary.md ]]; then
    printf '%s%s' "${base%-summary.md}" "$ext"
  elif [[ "$base" == *.md ]]; then
    printf '%s%s' "${base%.md}" "$ext"
  else
    printf '%s%s' "$base" "$ext"
  fi
}

resolve_git_path() {
  local repo_dir="$1"
  local rel_path="$2"
  local raw
  raw="$(git -C "$repo_dir" rev-parse --git-path "$rel_path" 2>/dev/null || true)"
  if [[ -z "$raw" ]]; then
    return 1
  fi
  if [[ "$raw" == /* ]]; then
    printf '%s' "$raw"
  else
    printf '%s/%s' "$repo_dir" "$raw"
  fi
}

snapshot_workspace_tree() {
  local git_root="$1"
  local tmp_dir="$2"
  local max_bytes="${3:-1048576}"
  local tmp_idx="$tmp_dir/codex-snap-$$-$RANDOM.idx"
  local real_idx=""
  local tree_sha=""

  rm -f "$tmp_idx"
  real_idx="$(resolve_git_path "$git_root" "index" || true)"
  if [[ -n "$real_idx" && -f "$real_idx" ]]; then
    cp "$real_idx" "$tmp_idx"
  fi

  # Stage tracked modifications/deletions into temporary index
  GIT_INDEX_FILE="$tmp_idx" git -C "$git_root" add -u -- >/dev/null 2>&1 || true

  # Stage small untracked non-ignored files (skip large binaries/databases > max_bytes)
  local eligible=()
  local rel full sz
  while IFS= read -r -d '' rel; do
    [[ -z "$rel" ]] && continue
    full="$git_root/$rel"
    if [[ -L "$full" ]]; then
      eligible+=("$rel")
    elif [[ -f "$full" ]]; then
      sz="$(wc -c < "$full" 2>/dev/null | tr -d '[:space:]' || echo 0)"
      if [[ "$sz" =~ ^[0-9]+$ ]] && (( sz <= max_bytes )); then
        eligible+=("$rel")
      fi
    fi
  done < <(git -C "$git_root" -c core.quotepath=false ls-files --others --exclude-standard -z 2>/dev/null || true)

  if (( ${#eligible[@]} > 0 )); then
    printf '%s\0' "${eligible[@]}" | GIT_INDEX_FILE="$tmp_idx" xargs -0 git -C "$git_root" add -- >/dev/null 2>&1 || true
  fi

  tree_sha="$(GIT_INDEX_FILE="$tmp_idx" git -C "$git_root" write-tree 2>/dev/null || true)"
  rm -f "$tmp_idx"

  if [[ -n "$tree_sha" ]]; then
    printf '%s' "$tree_sha"
  fi
}

if command -v codex >/dev/null 2>&1; then
  CODEX_BIN="$(command -v codex)"
elif [[ -x "$HOME/.codex/packages/standalone/current/bin/codex" ]]; then
  CODEX_BIN="$HOME/.codex/packages/standalone/current/bin/codex"
else
  echo "[CODEX-WORKER] Could not locate codex executable in PATH." >&2
  exit 127
fi

if [[ ! -d "$WORK_DIR" ]]; then
  echo "[CODEX-WORKER] Work directory does not exist: $WORK_DIR" >&2
  exit 2
fi
if [[ ! -s "$SPEC_FILE" ]]; then
  echo "[CODEX-WORKER] Spec file missing or empty: $SPEC_FILE" >&2
  exit 2
fi

[[ -z "$LOG_FILE" ]] && LOG_FILE="$(derive_companion_path "$SUMMARY_FILE" ".log")"
[[ -z "$DIFF_FILE" ]] && DIFF_FILE="$(derive_companion_path "$SUMMARY_FILE" ".patch")"

SUMMARY_DIR="$(dirname "$SUMMARY_FILE")"
mkdir -p "$SUMMARY_DIR" "$(dirname "$LOG_FILE")" "$(dirname "$DIFF_FILE")"
rm -f "$SUMMARY_FILE" "$LOG_FILE" "$DIFF_FILE"

GIT_ROOT=""
BEFORE_TREE=""
if command -v git >/dev/null 2>&1; then
  if [[ "$(git -C "$WORK_DIR" rev-parse --is-inside-work-tree 2>/dev/null || true)" == "true" ]]; then
    GIT_ROOT="$(git -C "$WORK_DIR" rev-parse --show-toplevel 2>/dev/null || true)"
  fi
fi

if [[ -n "$GIT_ROOT" ]]; then
  EXCLUDE_FILE="$(resolve_git_path "$GIT_ROOT" "info/exclude" || true)"
  if [[ -n "$EXCLUDE_FILE" ]]; then
    mkdir -p "$(dirname "$EXCLUDE_FILE")"
    if [[ ! -f "$EXCLUDE_FILE" ]] || ! grep -qxF ".codex-tasks/" "$EXCLUDE_FILE"; then
      printf "\n# Antigravity codex-worker task artifacts\n.codex-tasks/\n" >> "$EXCLUDE_FILE"
    fi
  fi

  if [[ "$SANDBOX" != "read-only" ]]; then
    BEFORE_TREE="$(snapshot_workspace_tree "$GIT_ROOT" "$SUMMARY_DIR" || true)"
  fi
fi

ARGS=("exec" "--cd" "$WORK_DIR" "--sandbox" "$SANDBOX" "--color" "never")
if [[ "$RESUME_LAST" -eq 1 ]]; then
  ARGS+=("resume" "--last")
fi
if [[ "$SKIP_GIT_CHECK" -eq 1 ]]; then
  ARGS+=("--skip-git-repo-check")
fi
if [[ -n "$MODEL" ]]; then
  ARGS+=("--model" "$MODEL")
fi
if [[ -n "$REASONING_EFFORT" ]]; then
  ARGS+=("-c" "model_reasoning_effort=\"$REASONING_EFFORT\"")
fi
for img in "${IMAGES[@]}"; do
  ARGS+=("--image" "$img")
done
ARGS+=("--output-last-message" "$SUMMARY_FILE" "-")

START_TS="$(date +%s)"
EXIT_CODE=0
set +e
if [[ "$STREAM_OUTPUT" -eq 1 ]]; then
  (
    cd "$WORK_DIR"
    "$CODEX_BIN" "${ARGS[@]}" < "$SPEC_FILE"
  ) 2>&1 | tee "$LOG_FILE"
  EXIT_CODE="${PIPESTATUS[0]}"
else
  (
    cd "$WORK_DIR"
    "$CODEX_BIN" "${ARGS[@]}" < "$SPEC_FILE"
  ) > "$LOG_FILE" 2>&1
  EXIT_CODE=$?
fi
set -e
ELAPSED=$(( $(date +%s) - START_TS ))

if [[ "$EXIT_CODE" -ne 0 ]]; then
  echo "[CODEX-WORKER] Status  : FAILED (exit $EXIT_CODE, ${ELAPSED}s)"
  echo "[CODEX-WORKER] WorkDir : $WORK_DIR"
  echo "[CODEX-WORKER] Log     : $LOG_FILE"
  if [[ -f "$LOG_FILE" ]]; then
    echo "--- Last 40 Lines of Log ---"
    tail -n 40 "$LOG_FILE"
  fi
  exit "$EXIT_CODE"
fi

echo "[CODEX-WORKER] Status  : OK (exit 0, ${ELAPSED}s)"
echo "[CODEX-WORKER] WorkDir : $WORK_DIR"
echo "[CODEX-WORKER] Sandbox : $SANDBOX | ResumeLast: $RESUME_LAST | Model: ${MODEL:-(default)} | Effort: ${REASONING_EFFORT:-(default)}"
echo "[CODEX-WORKER] Log     : $LOG_FILE"
if [[ -f "$SUMMARY_FILE" ]]; then
  echo "[CODEX-WORKER] Summary : $SUMMARY_FILE"
else
  echo "[CODEX-WORKER] Summary : (warning: file not created at $SUMMARY_FILE)"
fi

if [[ -n "$BEFORE_TREE" && -n "$GIT_ROOT" ]]; then
  AFTER_TREE="$(snapshot_workspace_tree "$GIT_ROOT" "$SUMMARY_DIR" || true)"
  if [[ -n "$AFTER_TREE" ]]; then
    if [[ "$AFTER_TREE" == "$BEFORE_TREE" ]]; then
      echo "[CODEX-WORKER] Diff    : (no workspace changes)"
    else
      git -C "$GIT_ROOT" -c core.quotepath=false diff --no-ext-diff --no-color --output="$DIFF_FILE" "$BEFORE_TREE" "$AFTER_TREE" 2>/dev/null || true
      STAT_LINES=()
      while IFS= read -r line; do
        STAT_LINES+=("$line")
      done < <(git -C "$GIT_ROOT" -c core.quotepath=false diff --no-ext-diff --no-color --stat=100,80 "$BEFORE_TREE" "$AFTER_TREE" 2>/dev/null || true)
      TOTAL_LINES="${#STAT_LINES[@]}"
      if (( TOTAL_LINES > 0 )); then
        SUMMARY_STAT="$(echo "${STAT_LINES[$((TOTAL_LINES - 1))]}" | sed 's/^[[:space:]]*//')"
      else
        SUMMARY_STAT="changes recorded"
      fi
      echo "[CODEX-WORKER] Diff    : $DIFF_FILE ($SUMMARY_STAT)"
      if (( TOTAL_LINES > 0 )); then
        echo "--- Net Delta vs Pre-Run Snapshot ---"
        MAX_STAT_FILES=40
        if (( TOTAL_LINES > MAX_STAT_FILES + 1 )); then
          for (( i=0; i<MAX_STAT_FILES; i++ )); do
            echo "${STAT_LINES[$i]}"
          done
          echo " ... ($((TOTAL_LINES - 1 - MAX_STAT_FILES)) more files; see $DIFF_FILE)"
          echo "${STAT_LINES[$((TOTAL_LINES - 1))]}"
        else
          for line in "${STAT_LINES[@]}"; do
            echo "$line"
          done
        fi
      fi
    fi
  fi
fi

exit 0
