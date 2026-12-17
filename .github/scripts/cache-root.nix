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
in
pkgs.runCommand "nixautopkgs-${system}-cache-root" { } ''
  mkdir -p "$out"
  ${lib.concatMapStringsSep "\n" (
    p:
    let
      path = toString p;
      name = lib.escapeShellArg (baseNameOf path);
    in
    "ln -s ${lib.escapeShellArg path} \"$out\"/${name}"
  ) outputs}
''
