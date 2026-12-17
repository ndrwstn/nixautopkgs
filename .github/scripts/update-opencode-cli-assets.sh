#!/usr/bin/env bash

# Refresh OpenCode CLI npm assets and the opencode-cli flake input.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"

assets_file="packages/opencode/cli-assets.json"
tmp_assets_file="$(mktemp "$(dirname "$assets_file")/cli-assets.json.tmp.XXXXXX")"
trap 'rm -f "$tmp_assets_file"' EXIT

cli_version="$(curl -fsSL --retry 3 --retry-all-errors \
	https://opencode.ai/update/api/latest/cli/npm | jq -r '.version')"

[[ "$cli_version" =~ ^[0-9]+(\.[0-9]+){2}([.-][0-9A-Za-z.-]+)?$ ]] || {
	echo "Failed to resolve the current OpenCode CLI release" >&2
	exit 1
}

npm_asset() {
	local package="$1"
	local metadata
	metadata="$(curl -fsSL --retry 3 --retry-all-errors "https://registry.npmjs.org/${package}/${cli_version}")"
	jq -e '
		.dist.tarball | type == "string" and length > 0
		and startswith("https://")
	' <<<"$metadata" >/dev/null || {
		echo "Missing npm tarball URL for $package@$cli_version" >&2
		exit 1
	}
	jq -e '
		.dist.integrity | type == "string" and test("^sha512-[A-Za-z0-9+/=]+$")
	' <<<"$metadata" >/dev/null || {
		echo "Missing npm integrity hash for $package@$cli_version" >&2
		exit 1
	}
	jq -cn \
		--arg url "$(jq -r '.dist.tarball' <<<"$metadata")" \
		--arg hash "$(jq -r '.dist.integrity' <<<"$metadata")" \
		--arg name "$(jq -r '.dist.tarball | split("/") | last' <<<"$metadata")" \
		--arg package "$package" \
		'{archiveType:"tar.gz",hash:$hash,name:$name,package:$package,url:$url}'
}

jq -n \
	--arg cliVersion "$cli_version" \
	--argjson darwinArm "$(npm_asset @opencode/cli-darwin-arm64)" \
	--argjson linuxX64 "$(npm_asset @opencode/cli-linux-x64)" \
	'{cli:{"aarch64-darwin":$darwinArm,"x86_64-linux":$linuxX64},
    cliVersion:$cliVersion}' >"$tmp_assets_file"

jq -e '
	(.cliVersion | type == "string" and length > 0)
	and all(.cli[];
		((.url | type == "string" and length > 0 and startswith("https://"))
		and (.hash | type == "string" and test("^sha512-[A-Za-z0-9+/=]+$"))))
' "$tmp_assets_file" >/dev/null

mv "$tmp_assets_file" "$assets_file"
trap - EXIT

./.github/scripts/update-opencode-flake-input.sh opencode-cli "$cli_version"

echo "Updated $assets_file and opencode-cli input for OpenCode CLI v$cli_version"
