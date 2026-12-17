# OpenCode CLI — source-build preferred, binary fallback via cli-routing.json.
{ pkgs
, system
, opencodeInput
}:

let
  lib = pkgs.lib;
  opencodeRouting = builtins.fromJSON (builtins.readFile ./cli-routing.json);
  route = opencodeRouting.${system}
    or (throw "opencode-cli routing: unsupported system ${system}");

  opencodeRuntimePath = lib.makeBinPath (
    [ pkgs.ripgrep ]
    ++ lib.optional pkgs.stdenvNoCC.hostPlatform.isDarwin pkgs.sysctl
  );
  runtimeLibraryPath =
    if pkgs.stdenvNoCC.hostPlatform.isLinux then
      lib.makeLibraryPath [ pkgs.wayland pkgs.stdenv.cc.cc ]
    else
      "";

  upstreamBuild = opencodeInput.packages.${system}.opencode;

  # Upstream wraps opencode with makeBinaryWrapper, leaving tmux on macOS
  # showing the hidden `.opencode-wrapped` basename because it ignores argv[0]
  # and uses the actual exec path. Move the real executable to libexec/opencode
  # and keep a small launcher in bin/opencode so both tmux and ps see "opencode"
  # cross-platform. Keep the wrapper's runtime library path on Linux.
  opencodeCliBuild = upstreamBuild.overrideAttrs (oldAttrs: {
    postFixup = (oldAttrs.postFixup or "") + ''
      if [ -f "$out/bin/.opencode-wrapped" ]; then
        mkdir -p "$out/libexec"
        mv "$out/bin/.opencode-wrapped" "$out/libexec/opencode"
        rm -f "$out/bin/opencode"
        cat > "$out/bin/opencode" <<EOF
      #!${pkgs.runtimeShell}
      export PATH="${opencodeRuntimePath}:\$PATH"
      ${lib.optionalString pkgs.stdenvNoCC.hostPlatform.isLinux ''
        export LD_LIBRARY_PATH="${runtimeLibraryPath}''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
      ''}
      exec -a opencode "$out/libexec/opencode" "\$@"
      EOF
        chmod 755 "$out/bin/opencode"
      fi
    '';
  });

  opencodeCliBin = import ./cli-bin.nix {
    inherit pkgs system;
  };
in
{
  opencode-cli-build = opencodeCliBuild;
  opencode-cli-bin = opencodeCliBin;

  opencode =
    if route == "build" then
      opencodeCliBuild
    else if route == "bin" then
      opencodeCliBin
    else
      throw "opencode-cli routing: invalid route `${toString route}` for ${system}";
}
