#!/usr/bin/env bash

# Compute per-system build/bin routing for one OpenCode component.
# Usage: compute-opencode-routing.sh <cli|desktop> <results-dir> <routing-file>
set -euo pipefail

if [[ $# -ne 3 ]]; then
	echo "Usage: $0 <cli|desktop> <results-dir> <routing-file>" >&2
	exit 1
fi

component="$1"
results_dir="$2"
routing_file="$3"

case "$component" in
cli | desktop) ;;
*)
	echo "Unsupported OpenCode component: $component" >&2
	exit 1
	;;
esac

if [[ ! -f "$routing_file" ]]; then
	echo "Routing file not found: $routing_file" >&2
	exit 1
fi

systems=("aarch64-darwin" "x86_64-linux")
updated_routing="$(jq -c -S . "$routing_file")"
unresolved_count=0

for system in "${systems[@]}"; do
	result_file="${results_dir}/${system}.json"
	previous_route="$(jq -r --arg system "$system" '.[$system] // empty' "$routing_file")"
	if [[ -z "$previous_route" ]]; then
		echo "Missing previous route for ${component}.${system}" >&2
		exit 1
	fi

	build_status="failure"
	bin_status="failure"
	if [[ -f "$result_file" ]]; then
		build_status="$(jq -r --arg component "$component" '.[$component].build // "failure"' "$result_file")"
		bin_status="$(jq -r --arg component "$component" '.[$component].bin // "failure"' "$result_file")"
	else
		echo "Missing result file for ${system}; holding previous route" >&2
	fi

	if [[ "$component" == "desktop" && "$system" == "aarch64-darwin" ]]; then
		# Source builds on Darwin are validated locally, not on GitHub runners.
		# An "unverified" build preserves the current route; an actual eval
		# failure falls back to the binary route. The binary fallback must
		# still validate so the fallback remains trustworthy.
		if [[ "$build_status" == "failure" ]]; then
			if [[ "$bin_status" == "success" ]]; then
				next_route="bin"
			else
				next_route="$previous_route"
				unresolved_count=$((unresolved_count + 1))
				echo "No viable Darwin desktop route for ${system}; preserving previous route (${previous_route})" >&2
			fi
		elif [[ "$build_status" == "success" ]]; then
			next_route="build"
		elif [[ "$bin_status" == "success" ]]; then
			next_route="$previous_route"
		else
			next_route="$previous_route"
			unresolved_count=$((unresolved_count + 1))
			echo "No viable Darwin desktop fallback for ${system}; preserving previous route (${previous_route})" >&2
		fi
	elif [[ "$build_status" == "success" ]]; then
		next_route="build"
	elif [[ "$bin_status" == "success" ]]; then
		next_route="bin"
	else
		next_route="$previous_route"
		unresolved_count=$((unresolved_count + 1))
		echo "No viable route for ${component}.${system}; preserving previous route (${previous_route})" >&2
	fi

	updated_routing="$(jq -c --arg system "$system" --arg route "$next_route" '.[$system] = $route' <<<"$updated_routing")"
done

tmp_routing="$(mktemp "$(dirname "$routing_file")/routing.json.tmp.XXXXXX")"
trap 'rm -f "$tmp_routing"' EXIT
printf '%s\n' "$updated_routing" | jq -S . >"$tmp_routing"
mv "$tmp_routing" "$routing_file"
trap - EXIT

printf '%s\n' "$unresolved_count"
