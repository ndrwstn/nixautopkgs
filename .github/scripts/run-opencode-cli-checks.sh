#!/usr/bin/env bash

# OpenCode CLI build/bin validation.
# Usage: run-opencode-cli-checks.sh <system> <output-json>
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

TIMEOUT_SECONDS=1800

# Run a build with timeout using Python for cross-platform compatibility
# Returns: "success", "failure", or "timeout"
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

smoke_test() {
	local attr_name="$1"
	local out
	if ! out="$(nix path-info ".#packages.${system}.${attr_name}" 2>/dev/null)"; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Could not resolve output path for ${attr_name}" >&2
		return 1
	fi
	if [[ ! -x "$out/bin/opencode" ]]; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Missing executable $out/bin/opencode for ${attr_name}" >&2
		return 1
	fi
	if ! "$out/bin/opencode" --version >/dev/null 2>&1; then
		echo "[$(date '+%Y-%m-%d %H:%M:%S')] Smoke test failed: ${out}/bin/opencode --version" >&2
		return 1
	fi
	echo "[$(date '+%Y-%m-%d %H:%M:%S')] Smoke test passed for ${attr_name}" >&2
	return 0
}

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Running OpenCode CLI checks for ${system}" >&2

cli_build="$(run_build_with_timeout "opencode-cli-build")"
if [[ "$cli_build" == "success" ]] && ! smoke_test "opencode-cli-build"; then
	cli_build="failure"
fi

cli_bin="$(run_build_with_timeout "opencode-cli-bin")"
if [[ "$cli_bin" == "success" ]] && ! smoke_test "opencode-cli-bin"; then
	cli_bin="failure"
fi

jq -n \
	--arg system "$system" \
	--arg cliBuild "$cli_build" \
	--arg cliBin "$cli_bin" \
	'{
    system: $system,
    cli: {
      build: $cliBuild,
      bin: $cliBin
    }
  }' >"$output_json"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Wrote OpenCode CLI check result: $output_json" >&2
