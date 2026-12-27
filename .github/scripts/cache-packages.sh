#!/usr/bin/env bash
# Build selected package outputs for SYSTEM, push them to Cachix, verify their
# narinfos, build a meta-root over just those outputs, and pin the root.
set -euo pipefail

SYSTEM="${SYSTEM:-x86_64-linux}"
CACHE="${CACHE:-nixautopkgs}"
ATTRIBUTES="${ATTRS:-}"
PIN_NAME="${PIN_NAME:-}"

repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$repo_root"

cache_url="https://${CACHE}.cachix.org"
pin_api="https://app.cachix.org/api/v1/cache/${CACHE}/pin"

log() {
	printf '==> %s\n' "$*" >&2
}

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

[[ -n "${CACHIX_AUTH_TOKEN:-}" ]] || die "CACHIX_AUTH_TOKEN is required to push and pin"
[[ -n "$ATTRIBUTES" ]] || die "ATTRS is required (space-separated package attribute names)"
[[ -n "$PIN_NAME" ]] || die "PIN_NAME is required"

for cmd in nix jq curl cachix; do
	command -v "$cmd" >/dev/null 2>&1 || die "missing required command: $cmd"
done

read -r -a attr_list <<<"$ATTRIBUTES"
outputs=()

for attr in "${attr_list[@]}"; do
	log "building packages.${SYSTEM}.${attr}"
	out="$(nix build --no-link --print-out-paths ".#packages.${SYSTEM}.${attr}")"
	out_count="$(printf '%s\n' "$out" | awk 'NF' | wc -l | tr -d ' ')"
	[[ -n "$out" && "$out_count" == "1" ]] || die "expected exactly one output path for ${attr}, got: ${out}"
	outputs+=("$out")
done

narinfo_hash() {
	local base
	base="$(basename "$1")"
	printf '%s\n' "${base%%-*}"
}

verify_cached() {
	local path="$1" hash code
	hash="$(narinfo_hash "$path")"
	for _ in 1 2 3 4 5 6; do
		code="$(curl --silent --show-error --output /dev/null --write-out '%{http_code}' \
			--max-time 30 "${cache_url}/${hash}.narinfo" 2>/dev/null || true)"
		if [[ "$code" == "200" ]]; then
			return 0
		fi
		sleep 5
	done
	printf 'narinfo for %s returned %s\n' "$path" "${code:-000}" >&2
	return 1
}

for out in "${outputs[@]}"; do
	log "pushing ${out} to ${CACHE}"
	cachix push "$CACHE" "$out"
	verify_cached "$out" || die "output ${out} is not reachable from ${cache_url}"
done

log "building cache root for: ${ATTRIBUTES}"
root="$(nix build --impure --no-link --print-out-paths --option max-jobs 1 \
	-f .github/scripts/cache-root.nix \
	--argstr system "$SYSTEM" \
	--argstr flakePath "$repo_root" \
	--argstr attrs "$ATTRIBUTES")"

closure="$(nix-store --query --requisites "$root")" || die "could not inspect cache root closure"
for out in "${outputs[@]}"; do
	grep -qxF "$out" <<<"$closure" || die "cache root closure is missing ${out}"
done

log "pushing cache root ${root}"
cachix push "$CACHE" "$root"
verify_cached "$root" || die "cache root is not reachable from ${cache_url}"

log "pinning ${PIN_NAME} -> ${root}"
cachix pin "$CACHE" "$PIN_NAME" "$root" --keep-revisions 1

pinned_path=""
pinned_orphaned=""
for _ in 1 2 3 4 5 6; do
	if pin_json="$(curl --silent --show-error --fail --max-time 30 \
		-H "Authorization: Bearer ${CACHIX_AUTH_TOKEN}" "$pin_api" 2>/dev/null)"; then
		pinned_path="$(printf '%s' "$pin_json" | jq -r --arg name "$PIN_NAME" \
			'(map(select(.name == $name)) | first // {}) | .lastRevision.storePath // empty')"
		pinned_orphaned="$(printf '%s' "$pin_json" | jq -r --arg name "$PIN_NAME" \
			'(map(select(.name == $name)) | first // {}) | .lastRevision.orphaned // false')"
		if [[ "$pinned_path" == "$root" && "$pinned_orphaned" != "true" ]]; then
			break
		fi
	fi
	sleep 5
done

[[ "$pinned_path" == "$root" ]] || die "pin ${PIN_NAME} is at '${pinned_path:-<missing>}', expected '${root}'"
[[ "$pinned_orphaned" != "true" ]] || die "pin ${PIN_NAME} reports orphaned revision for ${root}"

log "package cache complete: ${PIN_NAME} -> ${root}"
