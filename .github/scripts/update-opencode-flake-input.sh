#!/usr/bin/env bash

# Update one OpenCode source input tag in flake.nix and refresh its lock entry.
# Usage: update-opencode-flake-input.sh <opencode-cli|opencode-desktop> <version>
set -euo pipefail

if [[ $# -ne 2 ]]; then
	echo "Usage: $0 <opencode-cli|opencode-desktop> <version>" >&2
	exit 1
fi

input="$1"
version="$2"

case "$input" in
opencode-cli | opencode-desktop) ;;
*)
	echo "Unsupported OpenCode input: $input" >&2
	exit 1
	;;
esac

[[ "$version" =~ ^[0-9]+(\.[0-9]+){2}([.-][0-9A-Za-z.-]+)?$ ]] || {
	echo "Invalid OpenCode version: $version" >&2
	exit 1
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$repo_root"

python3 - "$input" "$version" <<'PY'
import re
import sys
from pathlib import Path

input_name, version = sys.argv[1], sys.argv[2]
path = Path("flake.nix")
text = path.read_text()
pattern = re.compile(
    rf'^(\s*{re.escape(input_name)}\.url = "github:anomalyco/opencode/)v[^"]+(";.*)$',
    re.MULTILINE,
)
updated, count = pattern.subn(rf"\g<1>v{version}\g<2>", text)
if count != 1:
    raise SystemExit(
        f"Expected exactly one {input_name}.url entry in flake.nix, found {count}"
    )
path.write_text(updated)
PY

nix flake update "$input"
