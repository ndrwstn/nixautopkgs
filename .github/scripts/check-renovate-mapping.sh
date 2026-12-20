#!/usr/bin/env bash

# Check the one-to-one mapping between Renovate-managed packages, their hash
# updater workflow, and their checks workflow.
#
# opencode is intentionally excluded: it is self-updating and opens its own PRs.

set -euo pipefail
shopt -s nullglob

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root" || exit 1

fail=0
fail_msg() {
	echo "::error::$*" >&2
	fail=1
}

if ! jq -e '.platformAutomerge == false' renovate.json >/dev/null; then
	fail_msg "renovate.json: platformAutomerge must be false so Renovate waits for checks before merging"
fi

if ! jq -e '[.packageRules[] | select(.automerge != true or .automergeType != "pr" or .automergeStrategy != "squash")] | length == 0' renovate.json >/dev/null; then
	fail_msg "renovate.json: every packageRule must automerge with squash via pr"
fi

manager_paths="$(jq -r '.customManagers[].managerFilePatterns[]? | gsub("\\\\"; "")' renovate.json)"

for dir in packages/*/; do
	pkg="$(basename "$dir")"
	[[ "$pkg" == "opencode" ]] && continue

	if ! printf '%s\n' "$manager_paths" | grep -Fq "packages/$pkg/"; then
		fail_msg "renovate.json: no custom manager covers packages/$pkg"
	fi

	updaters=(.github/workflows/"${pkg}"-hash-update*.yml)
	if (( ${#updaters[@]} == 0 )); then
		fail_msg "missing hash updater for package '$pkg' (.github/workflows/$pkg-hash-update.yml)"
	elif (( ${#updaters[@]} > 1 )); then
		fail_msg "multiple hash updaters for package '$pkg': ${updaters[*]}"
	else
		updater="${updaters[0]}"
		if ! grep -Fq "\"update/$pkg\"" "$updater"; then
			fail_msg "$updater does not report the 'update/$pkg' status context"
		fi
		if ! grep -Fq "$pkg-checks.yml" "$updater"; then
			fail_msg "$updater does not dispatch $pkg-checks.yml"
		fi
	fi

	if [[ ! -f ".github/workflows/$pkg-checks.yml" ]]; then
		fail_msg "missing checks workflow for package '$pkg' (.github/workflows/$pkg-checks.yml)"
	fi
done

if ((fail)); then
	echo "renovate mapping policy failed" >&2
	exit 1
fi

echo "renovate mapping policy passed"
