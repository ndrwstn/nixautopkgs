#!/usr/bin/env bash

# Discover the current stable OpenCode desktop release and prepare an update.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root" || exit 1

assets_file="packages/opencode/desktop-assets.json"
desktop_version="$(curl --fail --silent --show-error --retry 3 --retry-all-errors https://opencode.ai/update/api/latest/desktop | jq -r '.artifacts[0].version')"

current_desktop_version="$(jq -r '.desktopVersion // empty' "$assets_file")"
current_pin_version="$(sed -nE 's/.*opencode-desktop\.url = "github:anomalyco\/opencode\/v([^"]+)";.*/\1/p' flake.nix)"

changed=false
if [[ "$desktop_version" == "$current_desktop_version" && "$desktop_version" == "$current_pin_version" ]]; then
	changed=false
else
	changed=true
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	echo "changed=$changed" >>"$GITHUB_OUTPUT"
fi

if [[ "$changed" == false ]]; then
	echo "OpenCode desktop is already at $desktop_version"
	exit 0
fi

./.github/scripts/update-opencode-desktop-assets.sh

echo "Updated OpenCode desktop from $current_desktop_version to $desktop_version"
