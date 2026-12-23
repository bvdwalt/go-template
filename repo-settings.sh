#!/usr/bin/env bash
# Usage: ./repo-settings.sh [--apply] <owner>/<repo> [<check> ...]
# Example: ./repo-settings.sh --apply bvdwalt/mytool "go / test (ubuntu-latest)" "web / build"
set -euo pipefail

RULESET_NAME="protect-main"
DEFAULT_CHECK="go / test (ubuntu-latest)"
REPO_ADMIN_ROLE_ID=5

apply=false
if [ "${1:-}" = "--apply" ]; then
    apply=true
    shift
fi
repo="${1:?Usage: ./repo-settings.sh [--apply] <owner>/<repo> [<check> ...]}"
shift
if [ $# -eq 0 ]; then
    set -- "$DEFAULT_CHECK"
fi

for tool in gh jq; do
    if ! command -v "$tool" >/dev/null; then
        echo "repo-settings: $tool is not installed" >&2
        exit 1
    fi
done

if ! settings=$(gh api "repos/$repo" 2>/dev/null); then
    echo "repo-settings: cannot read $repo; check the name and 'gh auth status'" >&2
    exit 1
fi
if ! rulesets=$(gh api "repos/$repo/rulesets" 2>&1); then
    if grep -q "HTTP 403" <<<"$rulesets"; then
        echo "$repo: skipped. GitHub offers rulesets on a private repo only with a paid plan."
        exit 0
    fi
    echo "repo-settings: cannot read the rulesets of $repo: $rulesets" >&2
    exit 1
fi

wanted_checks=$(printf '%s\n' "$@" | sort)
changes=()

for setting in allow_auto_merge delete_branch_on_merge; do
    if [ "$(jq -r ".$setting" <<<"$settings")" != "true" ]; then
        changes+=("set $setting to true")
    fi
done

ruleset_id=$(jq -r --arg name "$RULESET_NAME" '.[] | select(.name == $name) | .id' <<<"$rulesets")
if [ -z "$ruleset_id" ]; then
    changes+=("create ruleset $RULESET_NAME requiring: $(paste -sd, - <<<"$wanted_checks")")
else
    current_checks=$(gh api "repos/$repo/rulesets/$ruleset_id" \
        --jq '.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' | sort)
    if [ "$current_checks" != "$wanted_checks" ]; then
        changes+=("change the checks that ruleset $RULESET_NAME requires, from [$(paste -sd, - <<<"$current_checks")] to [$(paste -sd, - <<<"$wanted_checks")]")
    fi
fi

default_branch=$(jq -r '.default_branch' <<<"$settings")
other_rulesets=$(jq -r --arg name "$RULESET_NAME" '[.[] | select(.name != $name) | .name] | join(", ")' <<<"$rulesets")
if [ -n "$other_rulesets" ]; then
    echo "$repo: note, other rulesets stay as they are: $other_rulesets"
fi
if [ "$(gh api "repos/$repo/branches/$default_branch" --jq '.protected' 2>/dev/null)" = "true" ] && [ -z "$ruleset_id$other_rulesets" ]; then
    echo "$repo: note, $default_branch already has a classic branch protection rule, which stays as it is"
fi

# A required check that never reports blocks every merge.
recent_checks=$(gh api "repos/$repo/commits/$default_branch/check-runs" --jq '.check_runs[].name' 2>/dev/null || true)
if [ -n "$recent_checks" ]; then
    while IFS= read -r check; do
        if ! grep -qxF -- "$check" <<<"$recent_checks"; then
            echo "$repo: warning, check \"$check\" did not run on the latest $default_branch commit"
        fi
    done <<<"$wanted_checks"
fi

if [ ${#changes[@]} -eq 0 ]; then
    echo "$repo: nothing to change"
    exit 0
fi

if ! $apply; then
    for change in "${changes[@]}"; do
        echo "$repo: would $change"
    done
    echo "$repo: run again with --apply to make these changes"
    exit 0
fi

gh api --method PATCH "repos/$repo" -F allow_auto_merge=true -F delete_branch_on_merge=true >/dev/null

ruleset=$(jq -n --arg name "$RULESET_NAME" --argjson admin "$REPO_ADMIN_ROLE_ID" --arg checks "$wanted_checks" '{
    name: $name,
    target: "branch",
    enforcement: "active",
    bypass_actors: [{actor_id: $admin, actor_type: "RepositoryRole", bypass_mode: "pull_request"}],
    conditions: {ref_name: {include: ["~DEFAULT_BRANCH"], exclude: []}},
    rules: [
        {type: "deletion"},
        {type: "non_fast_forward"},
        {type: "required_linear_history"},
        {type: "pull_request", parameters: {
            allowed_merge_methods: ["merge", "squash", "rebase"],
            dismiss_stale_reviews_on_push: false,
            require_code_owner_review: false,
            require_last_push_approval: false,
            required_approving_review_count: 0,
            required_review_thread_resolution: false
        }},
        {type: "required_status_checks", parameters: {
            required_status_checks: ($checks | split("\n") | map({context: .})),
            strict_required_status_checks_policy: false
        }}
    ]
}')
if [ -z "$ruleset_id" ]; then
    gh api --method POST "repos/$repo/rulesets" --input - <<<"$ruleset" >/dev/null
else
    gh api --method PUT "repos/$repo/rulesets/$ruleset_id" --input - <<<"$ruleset" >/dev/null
fi

for change in "${changes[@]}"; do
    echo "$repo: $change, done"
done
