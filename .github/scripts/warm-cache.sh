#!/usr/bin/env bash
# Build every package for SYSTEM, push outputs to Cachix, and pin a single
# meta-root that protects the whole current set from garbage collection.
#
# The pin is updated only after every package output has been built, pushed,
# verified reachable, and the root closure has been checked. Any failure before
# the pin command leaves the previous pin untouched; a failure during the
# post-pin API readback still exits non-zero even though the pin has moved.
set -uo pipefail

SYSTEM="${SYSTEM:-x86_64-linux}"
CACHE="${CACHE:-nixautopkgs}"
PIN_NAME="${PIN_NAME:-${SYSTEM}-master}"
BUILD_TIMEOUT="${BUILD_TIMEOUT:-0}"

# Cache every packages.${SYSTEM} attribute except names listed in
# EXCLUDE_ATTRS. The flake exposes maintenance utilities (nix-update, used by
# update workflows) and package variants (gcs-linux) as packages, and CI/users
# may consume any of them. cache-warm.yml excludes OpenCode, SolidCraft,
# HyprSaver, and every package family whose cache workflow owns its outputs;
# set EXCLUDE_ATTRS to a space-separated list in the workflow or environment
# to change the exclusions.
EXCLUDE_ATTRS="${EXCLUDE_ATTRS:-}"

repo_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$repo_root" || exit 1

cache_url="https://${CACHE}.cachix.org"
pin_api="https://app.cachix.org/api/v1/cache/${CACHE}/pin"

log() {
	printf '==> %s\n' "$*" >&2
}

die() {
	printf 'error: %s\n' "$*" >&2
	exit 1
}

if [[ -z "${CACHIX_AUTH_TOKEN:-}" ]]; then
	die "CACHIX_AUTH_TOKEN is required to push and pin"
fi

if [[ "$BUILD_TIMEOUT" != "0" && ! "$BUILD_TIMEOUT" =~ ^[0-9]+$ ]]; then
	die "BUILD_TIMEOUT must be an integer number of seconds (0 disables)"
fi

for cmd in nix jq curl cachix; do
	command -v "$cmd" >/dev/null 2>&1 || die "missing required command: $cmd"
done

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
build_log="$workdir/build.log"
push_log="$workdir/push.log"
results="$workdir/results.tsv"
: >"$results"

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

is_excluded() {
	local attr="$1" excluded
	for excluded in $EXCLUDE_ATTRS; do
		if [[ "$attr" == "$excluded" ]]; then
			return 0
		fi
	done
	return 1
}

run_nix_build() {
	local attr="$1" timeout_bin
	local target=".#packages.${SYSTEM}.${attr}.out"

	if [[ "$BUILD_TIMEOUT" == "0" ]]; then
		nix build --no-link --print-out-paths --option max-jobs 1 "$target"
		return
	fi

	timeout_bin="$(command -v timeout || command -v gtimeout || true)"
	if [[ -z "$timeout_bin" ]]; then
		log "warning: BUILD_TIMEOUT=${BUILD_TIMEOUT} set but no timeout command found; building without timeout"
		nix build --no-link --print-out-paths --option max-jobs 1 "$target"
		return
	fi

	"$timeout_bin" --kill-after=60 "$BUILD_TIMEOUT" \
		nix build --no-link --print-out-paths --option max-jobs 1 "$target"
}

attrs="$(nix eval --json ".#packages.${SYSTEM}" --apply builtins.attrNames 2>>"$build_log" | jq -r '.[]' | sort)" ||
	die "could not enumerate packages.${SYSTEM} (see build log)"
[[ -n "$attrs" ]] || die "no packages found for ${SYSTEM}"

failures=()
verified=0

while IFS= read -r attr; do
	[[ -n "$attr" ]] || continue
	if is_excluded "$attr"; then
		log "skipping excluded attr ${attr}"
		continue
	fi

	log "building ${attr} (${SYSTEM})"
	if ! out="$(run_nix_build "$attr" 2>>"$build_log")"; then
		log "BUILD FAILED: ${attr}"
		tail -n 80 "$build_log" >&2 || true
		failures+=("${attr} (build failed)")
		continue
	fi

	out_count="$(printf '%s\n' "$out" | awk 'NF' | wc -l | tr -d ' ')"
	if [[ -z "$out" || "$out_count" != "1" ]]; then
		log "UNEXPECTED OUTPUT for ${attr}: expected exactly one path, got: ${out}"
		failures+=("${attr} (unexpected output)")
		continue
	fi

	log "pushing ${attr} -> ${out}"
	if ! cachix push "$CACHE" "$out" >>"$push_log" 2>&1; then
		log "PUSH FAILED: ${attr}"
		tail -n 40 "$push_log" >&2 || true
		failures+=("${attr} (push failed)")
		continue
	fi

	if ! verify_cached "$out"; then
		log "CACHE VERIFY FAILED: ${attr}"
		failures+=("${attr} (not cached)")
		continue
	fi

	printf '%s\t%s\n' "$attr" "$out" >>"$results"
	verified=$((verified + 1))
done <<<"$attrs"

if ((${#failures[@]} > 0)); then
	log "not updating pin ${PIN_NAME}; failures:"
	printf '  %s\n' "${failures[@]}" >&2
	exit 1
fi

log "building cache root"
if ! root="$(nix build --impure --no-link --print-out-paths --option max-jobs 1 \
	-f .github/scripts/cache-root.nix \
	--argstr system "$SYSTEM" \
	--argstr flakePath "$repo_root" \
	--argstr exclude "$EXCLUDE_ATTRS" 2>>"$build_log")"; then
	tail -n 80 "$build_log" >&2 || true
	die "failed to build cache root"
fi

closure="$(nix-store --query --requisites "$root")" || die "could not inspect cache root closure"
while IFS=$'\t' read -r attr path; do
	if ! grep -qxF "$path" <<<"$closure"; then
		die "cache root closure is missing ${attr} (${path})"
	fi
done <"$results"

log "pushing cache root -> ${root}"
if ! cachix push "$CACHE" "$root" >>"$push_log" 2>&1; then
	tail -n 40 "$push_log" >&2 || true
	die "failed to push cache root"
fi
verify_cached "$root" || die "cache root is not reachable from ${cache_url}"

# Re-verify every output immediately before moving the pin. If GC evicted an
# unpinned output while later packages were pushed, keep the old pin and fail.
while IFS=$'\t' read -r attr path; do
	verify_cached "$path" || die "verification before pin failed for ${attr}"
done <"$results"

log "pinning ${PIN_NAME} -> ${root} (keep-revisions 1)"
if ! cachix pin "$CACHE" "$PIN_NAME" "$root" --keep-revisions 1 >>"$push_log" 2>&1; then
	tail -n 40 "$push_log" >&2 || true
	die "failed to update pin ${PIN_NAME}"
fi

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

if [[ "$pinned_path" != "$root" ]]; then
	die "pin ${PIN_NAME} is at '${pinned_path:-<missing>}', expected '${root}'"
fi
if [[ "$pinned_orphaned" == "true" ]]; then
	die "pin ${PIN_NAME} reports orphaned revision for ${root}"
fi

log "cache warm complete: ${verified} packages verified, pin ${PIN_NAME} -> ${root}"
