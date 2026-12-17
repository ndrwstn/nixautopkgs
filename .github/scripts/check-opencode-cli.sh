#!/usr/bin/env bash

# Discover the current stable OpenCode CLI release and prepare an update.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root" || exit 1

assets_file="packages/opencode/cli-assets.json"
cli_version="$(curl --fail --silent --show-error --retry 3 --retry-all-errors https://opencode.ai/update/api/latest/cli/npm | jq -r '.version')"

current_cli_version="$(jq -r '.cliVersion // empty' "$assets_file")"
current_pin_version="$(sed -nE 's/.*opencode-cli\.url = "github:anomalyco\/opencode\/v([^"]+)";.*/\1/p' flake.nix)"

changed=false
if [[ "$cli_version" == "$current_cli_version" && "$cli_version" == "$current_pin_version" ]]; then
	changed=false
else
	changed=true
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
	echo "changed=$changed" >>"$GITHUB_OUTPUT"
fi

if [[ "$changed" == false ]]; then
	echo "OpenCode CLI is already at $cli_version"
	exit 0
fi

./.github/scripts/update-opencode-cli-assets.sh

echo "Updated OpenCode CLI from $current_cli_version to $cli_version"
