#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: ./sync-upstream.sh [--no-push]

Merge ghostty-org/ghostty main into caption-dylan/ghostty main.
By default, push the merged main to origin. Use --no-push to review locally.
Requires a clean working tree on main and GitHub SSH access.
HELP
}

fail() {
    echo "Error: $*" >&2
    exit 1
}

push=true
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-push) push=false ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown argument: $1 (see --help)" ;;
    esac
    shift
done

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
cd "$repo_dir"
[[ $(git rev-parse --show-toplevel) == "$repo_dir" ]] || fail 'Run this script from the repository root'
[[ $(git symbolic-ref --quiet --short HEAD) == main ]] || fail 'Switch to main before syncing'
for state in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply sequencer; do
    [[ ! -e $(git rev-parse --git-path "$state") ]] || fail 'Finish or abort the current Git operation first'
done
[[ -z $(git status --porcelain --untracked-files=all --ignore-submodules=none) ]] || fail 'Commit or stash local changes first'

check_remote() {
    case "$2" in
        "git@github.com:$1.git"|"ssh://git@github.com/$1.git"|"https://github.com/$1.git"|"https://github.com/$1") ;;
        *) fail "Unexpected remote URL for $1: $2" ;;
    esac
}

check_remote caption-dylan/ghostty "$(git remote get-url --all origin)"
if [[ $push == true ]]; then
    check_remote caption-dylan/ghostty "$(git remote get-url --push --all origin)"
fi
if ! git remote get-url upstream >/dev/null 2>&1; then
    git remote add upstream git@github.com:ghostty-org/ghostty.git
fi
check_remote ghostty-org/ghostty "$(git remote get-url --all upstream)"

echo 'Fetching origin/main and upstream/main...'
git fetch --no-tags origin refs/heads/main
origin_head=$(git rev-parse --verify FETCH_HEAD)
git fetch --no-tags upstream refs/heads/main
upstream_head=$(git rev-parse --verify FETCH_HEAD)

if ! git merge-base --is-ancestor "$origin_head" HEAD; then
    git merge --ff-only "$origin_head" || fail 'Local and origin main have diverged; reconcile them first'
fi
git merge-base HEAD "$upstream_head" >/dev/null || fail 'No shared history with upstream; refusing unrelated merge'

echo 'Merging upstream/main...'
if ! git merge --ff --no-squash --no-autostash --no-edit "$upstream_head"; then
    echo 'Merge stopped. Inspect git status; resolve conflicts and run git merge --continue, or git merge --abort.' >&2
    echo 'After resolving, rerun this script to finish syncing. Nothing was pushed.' >&2
    exit 1
fi

if [[ $push == true ]]; then
    git push origin refs/heads/main:refs/heads/main
    echo 'Sync complete: origin/main updated.'
else
    echo 'Sync complete locally. Review changes, then run git push origin main if desired.'
fi
