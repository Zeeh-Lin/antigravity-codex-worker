#!/usr/bin/env bash
# Cooperative lease per Git worktree. Run from the selected checkout.
set -euo pipefail
die() { echo "workspace: $*" >&2; exit 1; }
action=${1:?claim|check|release}
id=${2:?root task ID}
[[ $id =~ ^[0-9]{8}-[0-9]{6}-[a-fA-F0-9]{4}$ ]] || die "invalid ID"
bind_tree() {
  cd "$(git rev-parse --show-toplevel)" || die "Git checkout required"
  root=$(pwd -P)
  lock="$(git rev-parse --absolute-git-dir)/codex-worker.lock"
  branch=$(git symbolic-ref --short HEAD) || die "attached branch required"
  head=$(git rev-parse --verify HEAD) || die "commit required"
}
bind_tree
case "$action" in
  claim)
    if ! mkdir "$lock" 2>/dev/null; then
      [[ -d $lock ]] || die "cannot acquire lease"
      [[ -s $lock/id && -s $lock/head ]] || die "incomplete lease, inspect or retry"
      [[ $(cat "$lock/id") != "$id" ]] || die "already claimed, use check"
      # Fork from the owner's immutable baseline, never its mutable index.
      base=$(cat "$lock/head")
      [[ $base =~ ^[0-9a-f]{40,64}$ ]] || die "invalid baseline"
      dest="$(dirname "$root")/codex-$id"
      [[ ! -e $dest ]] || die "inspect existing destination"
      git worktree add -b "codex/$id" "$dest" "$base"
      cd "$dest"
      bind_tree
      mkdir "$lock" || die "new checkout busy"
    fi
    printf '%s\n' "$id" > "$lock/id"
    printf '%s\n' "$root" > "$lock/root"
    printf '%s\n' "$branch" > "$lock/branch"
    git status --porcelain=v1 -zuall > "$lock/status"
    printf '%s\n' "$head" > "$lock/head"
    ;;
  check|release)
    [[ $(cat "$lock/id") == "$id" && $(cat "$lock/root") == "$root" &&
       $(cat "$lock/branch") == "$branch" ]] || die "owner or checkout changed"
    if [[ $action == check ]]; then
      [[ $(cat "$lock/head") == "$head" ]] || die "HEAD changed"
    else
      [[ $head == "${3:?verified final HEAD required}" ]] || die "unexpected final HEAD"
      rm -- "$lock"/{head,status,branch,root,id}
      rmdir "$lock"
    fi
    ;;
  *) die "unknown action" ;;
esac
printf 'workspace=%s\nbranch=%s\nhead=%s\n' "$root" "$branch" "$head"
