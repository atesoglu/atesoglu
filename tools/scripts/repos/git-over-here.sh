#!/usr/bin/env bash

# git-over-here.sh
# Pull all Git repositories in the current directory.
#
# Only fast-forward pulls are allowed.
# Repositories with local changes are skipped.

set -u

echo
echo "🔥 GET OVER HERE! 🔥"
echo

updated=0
current=0
skipped=0
failed=0

printf "%-45s %-25s %-9s %s\n" "REPOSITORY" "BRANCH" "WORKTREE" "RESULT"

for dir in */; do
    [[ -d "${dir}.git" ]] || continue

    repo="${dir%/}"
    branch=$(git -C "$dir" branch --show-current)
    [[ -n "$branch" ]] || branch="(detached $(git -C "$dir" rev-parse --short HEAD))"

    if [[ -n "$(git -C "$dir" status --porcelain)" ]]; then
        printf "%-45s %-25s %-9s %s\n" "$repo" "$branch" "DIRTY" "SKIPPED"
        ((skipped++))
        continue
    fi

    before=$(git -C "$dir" rev-parse HEAD)

    if output=$(git -C "$dir" pull --ff-only --quiet 2>&1); then
        after=$(git -C "$dir" rev-parse HEAD)

        if [[ "$before" == "$after" ]]; then
            result="up to date"
            ((current++))
        else
            short_before=$(git -C "$dir" rev-parse --short "$before")
            short_after=$(git -C "$dir" rev-parse --short "$after")
            result="UPDATED ${short_before}..${short_after}"
            ((updated++))
        fi

        printf "%-45s %-25s %-9s %s\n" "$repo" "$branch" "CLEAN" "$result"
    else
        printf "%-45s %-25s %-9s %s\n" "$repo" "$branch" "CLEAN" "FAILED"
        [[ -z "$output" ]] || printf "%s\n" "$output" | sed 's/^/    /'
        ((failed++))
    fi
done

echo
echo "================================"
echo "🔥 GET OVER HERE! COMPLETE"
echo "================================"
echo
echo "  ⬆️  Updated   : $updated"
echo "  ✅ Up to date: $current"
echo "  ⚠️  Skipped   : $skipped"
echo "  ❌ Failed    : $failed"
echo
