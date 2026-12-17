# OpenCode CLI — prebuilt npm binary fallback.
#
# The CLI is distributed as platform-specific npm packages containing a
# Bun-compiled executable. This package is the fallback route when the source
# build in ./cli.nix cannot build (or fails validation) on a system.
{ pkgs
, system
, assets ? builtins.fromJSON (builtins.readFile ./cli-assets.json)
}:

let
  lib = pkgs.lib;
  opencodeRuntimePath = lib.makeBinPath ([ pkgs.ripgrep ] ++ lib.optional pkgs.stdenvNoCC.hostPlatform.isDarwin pkgs.sysctl);

  opencodeCliVersion = assets.cliVersion
    or (throw "opencode-cli-bin: missing `cliVersion` in packages/opencode/cli-assets.json");

  cliAssetBySystem = assets.cli
    or (throw "opencode-cli-bin: missing `cli` map in packages/opencode/cli-assets.json");

  cliAsset = cliAssetBySystem.${system}
    or (throw "opencode-cli-bin: unsupported system ${system}");

  cliSrc = pkgs.fetchurl {
    url = cliAsset.url;
    hash = cliAsset.hash;
  };
in
pkgs.stdenvNoCC.mkDerivation {
  pname = "opencode-cli";
  version = opencodeCliVersion;
  src = cliSrc;

  nativeBuildInputs = [ pkgs.gnutar pkgs.gzip ];

  dontUnpack = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/libexec" "$TMPDIR/opencode-cli"

    tar -xzf "$src" -C "$TMPDIR/opencode-cli"

    cli_binary="$(find "$TMPDIR/opencode-cli/package/bin" -type f -perm -u+x ! -name '*.map' -print -quit)"
    if [ -z "$cli_binary" ]; then
      echo "ERROR: could not find executable in the CLI archive" >&2
      exit 1
    fi
    install -Dm755 "$cli_binary" "$out/libexec/opencode"

    cat > "$out/bin/opencode" <<EOF
    #!${pkgs.runtimeShell}
    export PATH="${opencodeRuntimePath}:\$PATH"
    exec -a opencode "$out/libexec/opencode" "\$@"
    EOF
    chmod 755 "$out/bin/opencode"

    runHook postInstall
  '';

  meta = with lib; {
    description = "OpenCode CLI binary package";
    homepage = "https://opencode.ai/";
    license = licenses.mit;
    sourceProvenance = [ sourceTypes.binaryNativeCode ];
    mainProgram = "opencode";
    platforms = platforms.linux ++ platforms.darwin;
  };
}
