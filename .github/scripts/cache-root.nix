{ system, flakePath ? ".", exclude ? "" }:
# Build a single store path whose closure references every package output.
# Pinning this root in Cachix protects the whole current package set.
let
  flake = builtins.getFlake ("path:" + flakePath);
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;
  excluded = lib.filter (name: name != "") (lib.splitString " " exclude);
  packages = builtins.removeAttrs flake.packages.${system} excluded;
  outputs = builtins.attrValues packages;
  # Several flake attrs can point at the same derivation (for example
  # opencode and opencode-cli-build). Deduplicate store paths before making
  # symlinks; a second ln -s for the same basename would follow the existing
  # symlink into the read-only store path and fail with EACCES.
  paths = lib.unique (map toString outputs);
  names = map baseNameOf paths;
in
assert lib.assertMsg (builtins.length (lib.unique names) == builtins.length names)
  "cache-root: multiple package outputs share a store-path basename";
pkgs.runCommand "nixautopkgs-${system}-cache-root" { } ''
  mkdir -p "$out"
  ${lib.concatMapStringsSep "\n" (
    path:
    "ln -s ${lib.escapeShellArg path} \"$out\"/${lib.escapeShellArg (baseNameOf path)}"
  ) paths}
''
