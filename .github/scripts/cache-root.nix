{ system, flakePath ? ".", exclude ? "", attrs ? "" }:
# Build a single store path whose closure references the selected package
# outputs. Pinning this root in Cachix protects those outputs from garbage
# collection. With no `attrs` argument it selects every package minus
# `exclude`.
let
  flake = builtins.getFlake ("path:" + flakePath);
  pkgs = flake.inputs.nixpkgs.legacyPackages.${system};
  lib = pkgs.lib;
  allPackages = flake.packages.${system};
  excluded = lib.filter (name: name != "") (lib.splitString " " exclude);
  selected = lib.filter (name: name != "") (lib.splitString " " attrs);
  missing = builtins.filter (name: !(builtins.hasAttr name allPackages)) selected;
  packages =
    if selected == [ ] then
      builtins.removeAttrs allPackages excluded
    else
      lib.getAttrs selected allPackages;
  outputs = builtins.attrValues packages;
  # Several flake attrs can point at the same derivation (for example
  # opencode and opencode-cli-build). Deduplicate store paths before making
  # symlinks; a second ln -s for the same basename would follow the existing
  # symlink into the read-only store path and fail with EACCES.
  paths = lib.unique (map toString outputs);
  names = map baseNameOf paths;
in
assert lib.assertMsg (missing == [ ])
  "cache-root: unknown package attrs: ${lib.concatStringsSep ", " missing}";
assert lib.assertMsg (paths != [ ])
  "cache-root: no package outputs selected";
assert lib.assertMsg (builtins.length (lib.unique names) == builtins.length names)
  "cache-root: multiple package outputs share a store-path basename";
pkgs.runCommand "nixautopkgs-${system}-cache-root" { } ''
  mkdir -p "$out"
  ${lib.concatMapStringsSep "\n" (
    path:
    "ln -s ${lib.escapeShellArg path} \"$out\"/${lib.escapeShellArg (baseNameOf path)}"
  ) paths}
''
