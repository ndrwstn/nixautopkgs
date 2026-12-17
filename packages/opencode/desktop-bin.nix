# OpenCode Desktop — prebuilt binary fallback.
#
# OpenCode Desktop moved from Electron to a native Rust/Rune application in
# OpenCode 2.6.0. Upstream publishes a macOS .app zip, a Linux .tar.zst tree,
# and Electron-era .deb/.dmg artifacts. We use the zip/tar.zst artifacts here:
# they preserve the exact upstream app layout without DMG or Electron-specific
# assumptions.
{ pkgs
, system
, assets ? builtins.fromJSON (builtins.readFile ./desktop-assets.json)
}:

let
  lib = pkgs.lib;

  desktopVersion = assets.desktopVersion
    or (throw "opencode-desktop-bin: missing `desktopVersion` in packages/opencode/desktop-assets.json");

  desktopAssetBySystem = assets.desktop
    or (throw "opencode-desktop-bin: missing `desktop` map in packages/opencode/desktop-assets.json");

  desktopAsset = desktopAssetBySystem.${system}
    or (throw "opencode-desktop-bin: unsupported system ${system}");

  desktopSrc = pkgs.fetchurl {
    url = desktopAsset.url;
    hash = desktopAsset.hash;
  };

  mkDarwinPackage = pkgs.stdenvNoCC.mkDerivation {
    pname = "opencode-desktop";
    version = desktopVersion;
    src = desktopSrc;

    nativeBuildInputs = [ pkgs.unzip ];

    dontUnpack = true;
    dontStrip = true;

    installPhase = ''
      runHook preInstall

      mkdir -p "$out/Applications" "$out/bin" "$TMPDIR/opencode-desktop"
      unzip -q "$src" -d "$TMPDIR/opencode-desktop"

      app_path="$(find "$TMPDIR/opencode-desktop" -maxdepth 2 -type d -name 'OpenCode*.app' -print -quit)"
      if [ -z "$app_path" ]; then
        echo "ERROR: could not find OpenCode.app in $src" >&2
        exit 1
      fi
      app_name="$(basename "$app_path")"
      cp -R "$app_path" "$out/Applications/$app_name"

      app_exe="$(find "$out/Applications/$app_name/Contents/MacOS" -maxdepth 1 -type f -perm -u+x -print -quit)"
      if [ -z "$app_exe" ]; then
        echo "ERROR: could not find executable in $app_name" >&2
        exit 1
      fi
      ln -s "$app_exe" "$out/bin/opencode-desktop"

      runHook postInstall
    '';

    meta = with lib; {
      description = "OpenCode Desktop binary package";
      homepage = "https://opencode.ai/";
      license = licenses.mit;
      sourceProvenance = [ sourceTypes.binaryNativeCode ];
      mainProgram = "opencode-desktop";
      platforms = [ "aarch64-darwin" ];
    };
  };

  mkLinuxPackage = pkgs.stdenvNoCC.mkDerivation {
    pname = "opencode-desktop";
    version = desktopVersion;
    src = desktopSrc;

    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.zstd
      pkgs.autoPatchelfHook
      pkgs.patchelf
    ];

    buildInputs = [
      pkgs.alsa-lib
      pkgs.dbus
      pkgs.fontconfig
      pkgs.libGL
      pkgs.libx11
      pkgs.libxcb
      pkgs.libxcursor
      pkgs.libxext
      pkgs.libxi
      pkgs.libxkbcommon
      pkgs.libxrandr
      pkgs.openssl
      pkgs.sqlite
      pkgs.vulkan-loader
      pkgs.wayland
      pkgs.zstd
    ];

    dontUnpack = true;
    dontStrip = true;

    installPhase = ''
      runHook preInstall

      mkdir -p "$out" "$TMPDIR/opencode-desktop"
      zstd -dc "$src" | tar -xf - -C "$TMPDIR/opencode-desktop"

      if [ ! -d "$TMPDIR/opencode-desktop/share" ]; then
        echo "ERROR: $src did not contain a share/ directory" >&2
        exit 1
      fi
      cp -R "$TMPDIR/opencode-desktop/share" "$out/share"

      mkdir -p "$out/bin"
      if [ ! -x "$TMPDIR/opencode-desktop/bin/opencode" ]; then
        echo "ERROR: $src did not contain bin/opencode" >&2
        exit 1
      fi
      # The official Linux archive calls the desktop executable `opencode`.
      # Rename it so installing both opencode and opencode-desktop into a
      # profile cannot collide on bin/opencode.
      cp -a "$TMPDIR/opencode-desktop/bin/opencode" "$out/bin/opencode-desktop"

      # Point desktop entries at the package wrapper name rather than /usr/bin.
      for desktop_file in "$out/share/applications/"*.desktop; do
        if [ -f "$desktop_file" ]; then
          substituteInPlace "$desktop_file" \
            --replace-fail 'Exec=/usr/bin/opencode ' 'Exec=opencode-desktop '
        fi
      done

      runHook postInstall
    '';

    postFixup = ''
      # Keep dlopen'd runtime libraries reachable for child terminals instead
      # of relying on LD_LIBRARY_PATH inheritance.
      patchelf --add-rpath "${lib.makeLibraryPath [
        pkgs.alsa-lib
        pkgs.dbus
        pkgs.fontconfig
        pkgs.libGL
        pkgs.libx11
        pkgs.libxcb
        pkgs.libxcursor
        pkgs.libxext
        pkgs.libxi
        pkgs.libxkbcommon
        pkgs.libxrandr
        pkgs.openssl
        pkgs.sqlite
        pkgs.vulkan-loader
        pkgs.wayland
        pkgs.zstd
      ]}" "$out/bin/opencode-desktop"
    '';

    meta = with lib; {
      description = "OpenCode Desktop binary package";
      homepage = "https://opencode.ai/";
      license = licenses.mit;
      sourceProvenance = [ sourceTypes.binaryNativeCode ];
      mainProgram = "opencode-desktop";
      platforms = [ "x86_64-linux" ];
    };
  };
in
if desktopAsset.archiveType == "zip" && system == "aarch64-darwin" then
  mkDarwinPackage
else if desktopAsset.archiveType == "tar.zst" && system == "x86_64-linux" then
  mkLinuxPackage
else
  throw "opencode-desktop-bin: unsupported archive type `${desktopAsset.archiveType or "unknown"}` for ${system}"
