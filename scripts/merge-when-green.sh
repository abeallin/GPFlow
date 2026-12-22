#!/usr/bin/env bash
# merge-when-green.sh: merge a pull request only when CI is green on a head
# that already contains everything on its base branch. "Green" covers both
# kinds of CI report: check runs and commit statuses.
#
# usage: scripts/merge-when-green.sh <pr-number> [--dry-run] [--method squash|merge|rebase]
#
# If the base has moved on since the PR's head, it first merges the base into
# the PR branch (GitHub's "Update branch": a merge, no rebase, no force-push)
# and waits for CI on that new head, then checks again. So two PRs that each
# pass CI on their own can't reach the base untested together. Branch
# protection's "require branches to be up to date before merging" does this
# on paid plans; this script does it on any plan.
#
# Every update and merge is pinned to the head commit it checked, so a push
# in between makes GitHub refuse rather than merge something untested. A
# conflict, a red check, or CI that doesn't finish stops it with "NOT
# MERGED" and a reason; nothing is merged then.
#
# Needs: gh (signed in), run from a clone of the repository (or set
# GH_REPO=owner/name). Exit status 0 only when merged (or already merged).
set -u

pr=${1:?usage: merge-when-green.sh <pr-number> [--dry-run] [--method squash|merge|rebase]}
shift
dry=""
method=squash
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --method) method=${2:?--method needs squash, merge or rebase}; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

repo=${GH_REPO:-$(git remote get-url origin 2>/dev/null | sed -E 's#(\.git)?/*$##; s#^.*[:/]([^/:]+/[^/]+)$#\1#')}
if [ -z "$repo" ]; then echo "cannot tell the repository: run from a clone or set GH_REPO=owner/name" >&2; exit 2; fi

max_updates=5    # how many times the base may move before giving up
polls=120        # 30s apart: CI gets an hour per head
min_checks=${MIN_CHECKS:-1}  # a head with fewer checks is never "green" (set MIN_CHECKS to how many the repo always runs)

# wait_green SHA: prints the checks; returns 0 all green, 1 one failed,
# 2 still pending or none reported.
wait_green() {
  local sha=$1 out n pending i
  for i in $(seq 1 $polls); do
    # Checks (GitHub Actions and apps) and commit statuses (Netlify, Vercel,
    # Railway and scripts that post one) alike, as "name|status|conclusion".
    out=$(gh api "repos/$repo/commits/$sha/check-runs?per_page=100" \
      --jq '.check_runs[] | "\(.name)|\(.status)|\(.conclusion)"'
      gh api "repos/$repo/commits/$sha/status?per_page=100" \
      --jq '.statuses[] | "\(.context)|\(if .state == "pending" then "in_progress|null" else "completed|\(.state)" end)"')
    n=$(printf '%s\n' "$out" | grep -c '|')
    pending=$(printf '%s\n' "$out" | grep '|' | grep -vc '|completed|')
    # Checks appear one by one after a push: never trust the first two polls.
    if [ "$n" -ge "$min_checks" ] && [ "$pending" -eq 0 ] && [ "$i" -gt 2 ]; then break; fi
    [ -n "$dry" ] && break
    sleep 30
  done
  printf '%s\n' "$out"
  if [ "$n" -lt "$min_checks" ] || [ "$pending" -ne 0 ]; then
    echo "checks pending or missing (reported=$n pending=$pending)"
    return 2
  fi
  if printf '%s\n' "$out" | grep '|' | grep -vqE '\|completed\|(success|skipped|neutral)$'; then return 1; fi
  return 0
}

for round in $(seq 0 $max_updates); do
  read -r state merged sha base head < <(gh api "repos/$repo/pulls/$pr" \
    --jq '"\(.state) \(.merged) \(.head.sha) \(.base.ref) \(.head.ref)"')
  if [ "$merged" = true ]; then echo "ALREADY MERGED"; exit 0; fi
  if [ "$state" != open ]; then echo "NOT MERGED: the PR is $state"; exit 1; fi
  echo "== $repo#$pr round $round: $head @ ${sha:0:9} -> $base"

  wait_green "$sha"; rc=$?
  if [ $rc -eq 1 ]; then echo "NOT MERGED: a check failed on ${sha:0:9}"; exit 1; fi
  if [ $rc -eq 2 ] && [ -z "$dry" ]; then echo "NOT MERGED: CI did not finish on ${sha:0:9}"; exit 1; fi

  behind=$(gh api "repos/$repo/compare/$base...$sha" --jq .behind_by)
  echo "behind $base by $behind commit(s)"
  if [ "$behind" -gt 0 ]; then
    if [ -n "$dry" ]; then echo "DRY RUN: would merge $base into $head and wait for CI again"; exit 0; fi
    if [ "$round" -eq $max_updates ]; then echo "NOT MERGED: $base kept moving ($max_updates updates)"; exit 1; fi
    if ! gh api -X PUT "repos/$repo/pulls/$pr/update-branch" -f expected_head_sha="$sha" --jq .message; then
      echo "NOT MERGED: could not merge $base into $head (a conflict, or the head moved); bring it up to date by hand"
      exit 1
    fi
    new=$sha
    for _ in $(seq 1 20); do
      new=$(gh api "repos/$repo/pulls/$pr" --jq .head.sha)
      [ "$new" != "$sha" ] && break
      sleep 6
    done
    echo "updated: ${sha:0:9} -> ${new:0:9}"
    sleep 60
    continue
  fi

  st=$(gh api "repos/$repo/pulls/$pr" --jq .mergeable_state)
  echo "mergeable_state=$st"
  if [ -n "$dry" ]; then echo "DRY RUN: would $method-merge ${sha:0:9}"; exit 0; fi
  case "$st" in
    clean|unstable|has_hooks)
      gh api -X PUT "repos/$repo/pulls/$pr/merge" -f merge_method="$method" -f sha="$sha" \
        --jq '"MERGED \(.merged) \(.sha)"'
      exit $? ;;
    *) echo "NOT MERGED: mergeable_state is $st"; exit 1 ;;
  esac
done
