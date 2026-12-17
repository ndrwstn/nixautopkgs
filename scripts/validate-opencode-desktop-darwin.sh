#!/usr/bin/env bash

# Validate the OpenCode desktop route for aarch64-darwin locally.
#
# Usage:
#   scripts/validate-opencode-desktop-darwin.sh
#   scripts/validate-opencode-desktop-darwin.sh --promote-routing
#
# Run this on an aarch64-darwin machine after checking out an OpenCode desktop
# update PR. --promote-routing attempts the source build and, on success, sets
# aarch64-darwin in desktop-routing.json to "build" without committing.
set -euo pipefail

promote=false
for arg in "$@"; do
	case "$arg" in
	--promote-routing) promote=true ;;
	*)
		echo "Unknown argument: $arg" >&2
		exit 1
		;;
	esac
done

if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
	echo "This script must run on aarch64-darwin." >&2
	exit 1
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

routing_file="packages/opencode/desktop-routing.json"
system="aarch64-darwin"
route="$(jq -r --arg s "$system" '.[$s]' "$routing_file")"
if [[ -z "$route" || "$route" == "null" ]]; then
	echo "Missing route for $system in $routing_file" >&2
	exit 1
fi

if [[ "$promote" == true ]]; then
	attr="opencode-desktop-build"
else
	if [[ "$route" == "build" ]]; then
		attr="opencode-desktop-build"
	elif [[ "$route" == "bin" ]]; then
		attr="opencode-desktop-bin"
	else
		echo "Invalid route '$route' for $system in $routing_file" >&2
		exit 1
	fi
fi

echo "Building packages.$system.$attr ..."
nix build --no-link ".#packages.${system}.${attr}" -L

out="$(nix path-info ".#packages.${system}.${attr}")"
if [[ ! -x "$out/bin/opencode-desktop" ]]; then
	echo "ERROR: missing executable $out/bin/opencode-desktop" >&2
	exit 1
fi
"$out/bin/opencode-desktop" --version

app_path="$(find "$out/Applications" -maxdepth 1 -type d -name 'OpenCode*.app' -print -quit 2>/dev/null || true)"
if [[ -z "$app_path" ]]; then
	echo "ERROR: missing OpenCode*.app under $out/Applications" >&2
	exit 1
fi
echo "App bundle: $app_path"

if [[ "$attr" == "opencode-desktop-bin" ]]; then
	if ! spctl --assess --type execute --verbose=4 "$app_path"; then
		echo "ERROR: Gatekeeper assessment failed for binary fallback app" >&2
		exit 1
	fi
fi

if [[ "$promote" == true ]]; then
	tmp_routing="$(mktemp "$(dirname "$routing_file")/desktop-routing.json.tmp.XXXXXX")"
	trap 'rm -f "$tmp_routing"' EXIT
	jq --arg system "$system" '.[$system] = "build"' "$routing_file" >"$tmp_routing"
	mv "$tmp_routing" "$routing_file"
	trap - EXIT
	echo "Source build passed; set $system route to \"build\" in $routing_file."
	echo "Review, commit, and push the routing change to the PR branch."
else
	echo "Validation passed for $system desktop route \"$route\"."
fi
