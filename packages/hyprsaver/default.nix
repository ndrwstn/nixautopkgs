{ lib
, rustPlatform
, fetchFromGitHub
, pkg-config
, cmake
, patchelf
, wayland
, wayland-protocols
, libGL
, libxkbcommon
, mesa
, nix-update-script
}:

let
  runtimeLibs = [
    wayland
    libGL
    libxkbcommon
    mesa
  ];
in
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "hyprsaver";
  version = "0.4.8";

  src = fetchFromGitHub {
    owner = "maravexa";
    repo = "hyprsaver";
    rev = "v${finalAttrs.version}";
    hash = "sha256-13B9r5UC49UpvwhIZKohjfgoz9YXErzVRhBKDEa5RBw=";
  };

  cargoHash = "sha256-mHEzEhdOMtTvs/gDrxheualc+kfD9AYapZtgFqb8Em0=";

  nativeBuildInputs = [
    pkg-config
    cmake
    patchelf
  ];

  buildInputs = [
    wayland
    wayland-protocols
    libGL
    libxkbcommon
    mesa
  ];

  PKG_CONFIG_PATH = lib.makeSearchPathOutput "dev" "lib/pkgconfig" [
    wayland
    mesa
    libxkbcommon
  ];

  # Upstream tests are CPU-only unit tests (cargo test --all-targets) and do
  # not initialise Wayland or a GL context; keep them enabled.
  doCheck = true;

  postInstall = ''
    install -dm755 "$out/share/hyprsaver/examples"
    cp -r examples/palettes "$out/share/hyprsaver/examples/"
    install -m644 examples/hyprsaver.toml examples/hypridle.conf examples/hyprland.conf \
      "$out/share/hyprsaver/examples/"

    if [ -f doc/hyprsaver.1 ]; then
      install -Dm644 doc/hyprsaver.1 "$out/share/man/man1/hyprsaver.1"
    fi
  '';

  # hyprsaver dlopen()s libwayland-client, EGL, and GL libraries; those are
  # not all represented as ELF NEEDED entries, so add their paths to RPATH.
  postFixup = ''
    patchelf --add-rpath "${lib.makeLibraryPath runtimeLibs}" "$out/bin/hyprsaver"
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Wayland-native screensaver for Hyprland — fractal shaders on wlr-layer-shell overlays";
    homepage = "https://github.com/maravexa/hyprsaver";
    changelog = "https://github.com/maravexa/hyprsaver/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    sourceProvenance = with lib.sourceTypes; [ fromSource ];
    mainProgram = "hyprsaver";
    platforms = [ "x86_64-linux" "aarch64-linux" ];
    nixautopkgs.upstream = "maravexa/hyprsaver";
  };
})
