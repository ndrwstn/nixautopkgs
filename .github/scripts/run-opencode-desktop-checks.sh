#!/usr/bin/env bash

# OpenCode desktop build/bin validation.
# Usage: run-opencode-desktop-checks.sh <system> <output-json>
set -uo pipefail

if [[ $# -lt 2 ]]; then
	echo "Usage: $0 <system> <output-json>" >&2
	exit 1
fi

system="$1"
output_json="$2"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root" || exit 1

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

# Building the Rust/Rune desktop app from source is substantially slower than
# the CLI. A timeout is still treated as an unavailable build route, allowing
# the binary fallback to take over.
TIMEOUT_SECONDS=5400

run_build_with_timeout() {
	local attr_name="$1"
	local log_file="$tmp_dir/${attr_name}.log"
	local start_time end_time elapsed

	start_time=$(date +%s)
	echo "[$(date '+%Y-%m-%d %H:%M:%S')] Starting ${attr_name} for ${system}..." >&2

	python3 -c "
import sys
import subprocess

cmd = ['nix', 'build', '--no-link', '.#packages.${system}.${attr_name}']
log_path = '${log_file}'
timeout = ${TIMEOUT_SECONDS}

try:
    with open(log_path, 'w') as log_f:
        proc = subprocess.Popen(cmd, stdout=log_f, stderr=subprocess.STDOUT)
        try:
            proc.wait(timeout=timeout)
            sys.exit(proc.returncode)
        except subprocess.TimeoutExpired:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.wait()
            sys.exit(124)
except Exception as e:
    with open(log_path, 'a') as log_f:
        log_f.write(f'Runner error: {e}\\n')
    sys.exit(1)
"

	local exit_code=$?
	end_time=$(date +%s)
	elapsed=$((end_time - start_time))

	if [[ $exit_code -eq 0 ]]; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Succeeded ${attr_name} for ${system} in ${elapsed}s" >&2
		echo "success"
		return 0
	elif [[ $exit_code -eq 124 ]]; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] TIMED OUT ${attr_name} for ${system} after ${TIMEOUT_SECONDS}s" >&2
		echo "--- ${system} ${attr_name} timed out (last 120 lines) ---" >&2
		tail -n 120 "$log_file" >&2
		echo "--- end log excerpt ---" >&2
		echo "timeout"
		return 0
	else
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Failed ${attr_name} for ${system} after ${elapsed}s (exit ${exit_code})" >&2
		echo "--- ${system} ${attr_name} failed (last 120 lines) ---" >&2
		tail -n 120 "$log_file" >&2
		echo "--- end log excerpt ---" >&2
		echo "failure"
		return 0
	fi
}

smoke_test_bin() {
	local out
	if ! out="$(nix path-info ".#packages.${system}.opencode-desktop-bin" 2>/dev/null)"; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Could not resolve output path for opencode-desktop-bin" >&2
		return 1
	fi
	if [[ ! -x "$out/bin/opencode-desktop" ]]; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Missing executable $out/bin/opencode-desktop" >&2
		return 1
	fi
	if ! "$out/bin/opencode-desktop" --version >/dev/null 2>&1; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Smoke test failed: ${out}/bin/opencode-desktop --version" >&2
		return 1
	fi

	if [[ "$system" == aarch64-darwin ]]; then
		local desktop_app
		desktop_app="$(find "$out/Applications" -maxdepth 1 -type d -name 'OpenCode*.app' -print -quit 2>/dev/null || true)"
		if [[ -z "$desktop_app" ]]; then
			echo "[$(date '+%Y-%m-%d %H:%M:%S')] Darwin desktop-bin app bundle missing" >&2
			return 1
		fi
		if ! spctl --assess --type execute --verbose=4 "$desktop_app" >/dev/null 2>&1; then
			echo "[$(date '+%Y-%m-%d %H:%M:%S')] Darwin desktop-bin Gatekeeper assessment failed for ${system}" >&2
			return 1
		fi
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Darwin desktop-bin Gatekeeper assessment passed for ${system}" >&2
	else
		if [[ ! -x "$out/share/opencode/opencode-cli" ]]; then
			echo "[$(date '+%Y-%m-%d %H:%M:%S')] Linux desktop-bin bundled CLI missing" >&2
			return 1
		fi
		if ! grep -Rqs '^Exec=opencode-desktop ' "$out/share/applications"; then
			echo "[$(date '+%Y-%m-%d %H:%M:%S')] Linux desktop-bin desktop entry was not patched" >&2
			return 1
		fi
	fi

	echo "[$(date '+%Y-%m-%d %H:%M:%S')] Smoke test passed for opencode-desktop-bin" >&2
	return 0
}

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Running OpenCode desktop checks for ${system}" >&2

if [[ "$system" == aarch64-darwin ]]; then
	# The Rust/Rune desktop source build is not compiled on GitHub macOS runners.
	# Evaluate it to catch flake/derivation errors; local validation is required
	# before Darwin is routed to build.
	if nix eval --raw ".#packages.${system}.opencode-desktop-build.drvPath" >/dev/null 2>&1; then
		desktop_build="unverified"
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Evaluated opencode-desktop-build for ${system}; local source build validation required" >&2
	else
		desktop_build="failure"
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Failed to evaluate opencode-desktop-build for ${system}" >&2
	fi
else
	desktop_build="$(run_build_with_timeout "opencode-desktop-build")"
fi

desktop_bin="$(run_build_with_timeout "opencode-desktop-bin")"
if [[ "$desktop_bin" == "success" ]] && ! smoke_test_bin; then
	desktop_bin="failure"
fi

jq -n \
	--arg system "$system" \
	--arg desktopBuild "$desktop_build" \
	--arg desktopBin "$desktop_bin" \
	'{
    system: $system,
    desktop: {
      build: $desktopBuild,
      bin: $desktopBin
    }
  }' >"$output_json"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Wrote OpenCode desktop check result: $output_json" >&2
