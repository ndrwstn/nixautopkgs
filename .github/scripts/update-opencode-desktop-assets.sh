#!/usr/bin/env bash

# Refresh OpenCode desktop release assets and the opencode-desktop flake input.
# Uses the current Rust/Rune artifacts: a macOS app zip and a Linux tar.zst tree.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"

assets_file="packages/opencode/desktop-assets.json"
tmp_assets_file="$(mktemp "$(dirname "$assets_file")/desktop-assets.json.tmp.XXXXXX")"
trap 'rm -f "$tmp_assets_file"' EXIT

desktop_json="$(curl -fsSL --retry 3 --retry-all-errors \
	https://opencode.ai/update/api/latest/desktop)"
desktop_version="$(jq -r '.artifacts[0].version' <<<"$desktop_json")"

[[ "$desktop_version" =~ ^[0-9]+(\.[0-9]+){2}([.-][0-9A-Za-z.-]+)?$ ]] || {
	echo "Failed to resolve the current OpenCode desktop release" >&2
	exit 1
}

desktop_asset() {
	local name="$1"
	jq -e --arg name "$name" '
		.artifacts[0].metadata.files[$name].url
		| type == "string" and length > 0 and startswith("https://")
	' <<<"$desktop_json" >/dev/null || {
		echo "Missing desktop asset URL for $name" >&2
		exit 1
	}
	jq -e --arg name "$name" '
		.artifacts[0].metadata.files[$name].sha256
		| type == "string" and test("^[A-Fa-f0-9]{64}$")
	' <<<"$desktop_json" >/dev/null || {
		echo "Missing desktop SHA-256 for $name" >&2
		exit 1
	}
	jq -c --arg name "$name" \
		'.artifacts[0].metadata.files[$name] |
     {archiveType:(if ($name|endswith(".zip")) then "zip" else "tar.zst" end),
      hash:.sha256, name:$name, url:.url}' <<<"$desktop_json" |
		python3 -c '
import base64, json, sys
asset = json.load(sys.stdin)
asset["hash"] = "sha256-" + base64.b64encode(bytes.fromhex(asset["hash"])).decode()
print(json.dumps(asset, separators=(",", ":")))
'
}

jq -n \
	--arg desktopVersion "$desktop_version" \
	--argjson desktopDarwin "$(desktop_asset opencode-desktop-mac-arm64.zip)" \
	--argjson desktopLinuxX64 "$(desktop_asset opencode-desktop-linux-x86_64.tar.zst)" \
	'{desktop:{"aarch64-darwin":$desktopDarwin,"x86_64-linux":$desktopLinuxX64},
    desktopVersion:$desktopVersion}' >"$tmp_assets_file"

jq -e '
	(.desktopVersion | type == "string" and length > 0)
	and all(.desktop[];
		((.url | type == "string" and length > 0 and startswith("https://"))
		and (.hash | type == "string" and test("^sha256-[A-Za-z0-9+/=]+$"))
		and (.archiveType == "zip" or .archiveType == "tar.zst")))
' "$tmp_assets_file" >/dev/null

mv "$tmp_assets_file" "$assets_file"
trap - EXIT

./.github/scripts/update-opencode-flake-input.sh opencode-desktop "$desktop_version"

echo "Updated $assets_file and opencode-desktop input for OpenCode desktop v$desktop_version"
