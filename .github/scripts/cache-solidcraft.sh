#!/usr/bin/env bash
# Build SolidCraft for SYSTEM, push its output to Cachix, verify the narinfo,
# and pin the output under a SolidCraft-specific pin for garbage collection.
set -euo pipefail

SYSTEM="${SYSTEM:-x86_64-linux}"
CACHE="${CACHE:-nixautopkgs}"
PIN_NAME="${PIN_NAME:-solidcraft-${SYSTEM}-master}"
ATTR="${ATTR:-solidcraft}"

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

for cmd in nix jq curl cachix; do
	command -v "$cmd" >/dev/null 2>&1 || die "missing required command: $cmd"
done

log "building packages.${SYSTEM}.${ATTR}"
out="$(nix build --no-link --print-out-paths ".#packages.${SYSTEM}.${ATTR}")"

out_count="$(printf '%s\n' "$out" | awk 'NF' | wc -l | tr -d ' ')"
[[ -n "$out" && "$out_count" == "1" ]] || die "expected exactly one output path for ${ATTR}, got: ${out}"
test -x "$out/bin/solidcraft" || die "missing $out/bin/solidcraft"
test -x "$out/bin/solidcraft-cli" || die "missing $out/bin/solidcraft-cli"

log "pushing ${out} to ${CACHE}"
cachix push "$CACHE" "$out"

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

verify_cached "$out" || die "output is not reachable from ${cache_url}"

log "pinning ${PIN_NAME} -> ${out}"
cachix pin "$CACHE" "$PIN_NAME" "$out" --keep-revisions 1

pinned_path=""
pinned_orphaned=""
for _ in 1 2 3 4 5 6; do
	if pin_json="$(curl --silent --show-error --fail --max-time 30 \
		-H "Authorization: Bearer ${CACHIX_AUTH_TOKEN}" "$pin_api" 2>/dev/null)"; then
		pinned_path="$(printf '%s' "$pin_json" | jq -r --arg name "$PIN_NAME" \
			'(map(select(.name == $name)) | first // {}) | .lastRevision.storePath // empty')"
		pinned_orphaned="$(printf '%s' "$pin_json" | jq -r --arg name "$PIN_NAME" \
			'(map(select(.name == $name)) | first // {}) | .lastRevision.orphaned // false')"
		if [[ "$pinned_path" == "$out" && "$pinned_orphaned" != "true" ]]; then
			break
		fi
	fi
	sleep 5
done

[[ "$pinned_path" == "$out" ]] || die "pin ${PIN_NAME} is at '${pinned_path:-<missing>}', expected '${out}'"
[[ "$pinned_orphaned" != "true" ]] || die "pin ${PIN_NAME} reports orphaned revision for ${out}"

log "solidcraft cache complete: ${out} pinned as ${PIN_NAME}"
