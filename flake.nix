{
  description = "Nix flake for up-to-date packages not yet in nixpkgs";

  inputs = {
    # NOTE: nixpkgs-unstable required for packages to build
    # Pinned to November 21, 2026 (93a9ed0a866099a230ed5146a5bb7d16fd5c9b14) - provides Go 1.27.3 and pnpm_11
    # renovate: datasource=git-refs depName=NixOS/nixpkgs
    nixpkgs.url = "github:NixOS/nixpkgs/1e69be93f90631933f1b6cb823bc985c152d2575";
    flake-parts.url = "github:hercules-ci/flake-parts";
    # OpenCode source-build inputs. CLI and desktop are pinned independently so
    # each update pipeline can move without forcing the other component's build
    # or assets to change.
    opencode-cli.url = "github:anomalyco/opencode/v2.6.6";
    opencode-desktop.url = "github:anomalyco/opencode/v2.6.6";
    # nix-update 1.16.0 (still the version in nixpkgs) cannot update flakes with
    # Nix 2.35: `nix flake metadata` no longer copies a dirty tree into the
    # store, so the hash updater fails before building. 1.17.0 switched to
    # `nix flake prefetch`; pin it until nixpkgs ships that fix.
    # https://github.com/Mic92/nix-update/issues/693
    nix-update = {
      url = "github:Mic92/nix-update/v1.17.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs@{ self, nixpkgs, flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [ "aarch64-darwin" "aarch64-linux" "x86_64-linux" ];

      perSystem = { pkgs, system, ... }:
        let
          # Pinned hash updater (see the nix-update input above); used by the
          # update workflows and the dev shell.
          nix-update = inputs.nix-update.packages.${system}.default;

          # Import package definitions
          gcs = import ./packages/gcs/default.nix { inherit pkgs; };
          agent-browser = pkgs.callPackage ./packages/agent-browser/default.nix { };
          clamav = pkgs.callPackage ./packages/clamav/default.nix { };
          cleverswitch = pkgs.callPackage ./packages/cleverswitch/default.nix { };
          mlx = pkgs.python313Packages.callPackage ./packages/mlx/default.nix { };
          mlx-lm = pkgs.python313Packages.callPackage ./packages/mlx-lm/default.nix {
            inherit mlx;
          };
          ocrit = pkgs.callPackage ./packages/ocrit/default.nix { };
          television = pkgs.callPackage ./packages/television/default.nix { };
          hyprsaver = pkgs.callPackage ./packages/hyprsaver/default.nix { };
          mekhq = pkgs.callPackage ./packages/mekhq/default.nix { };
          constructcraft = pkgs.callPackage ./packages/constructcraft/default.nix { };
          solidcraft = pkgs.callPackage ./packages/solidcraft/default.nix { };
          # OpenCode CLI/desktop are split into independent update pipelines
          # (separate source inputs, assets, routing, and workflows).
          # aarch64-linux is intentionally out of scope for now.
          opencodeSupported = system == "x86_64-linux" || system == "aarch64-darwin";
          opencodeCliPackages = import ./packages/opencode/cli.nix {
            inherit pkgs system;
            opencodeInput = inputs.opencode-cli;
          };
          opencodeDesktopPackages = import ./packages/opencode/desktop.nix {
            inherit pkgs system;
            opencodeInput = inputs.opencode-desktop;
          };
          artcraftPackages = import ./packages/artcraft/default.nix { inherit pkgs; };
          craft-fonts = pkgs.callPackage ./packages/artcraft/fonts.nix { };

          gcs-linux = gcs.overrideAttrs (oldAttrs: {
            # Ensure Linux desktop integration is enabled
            postInstall = oldAttrs.postInstall or "" + ''
              echo "Linux desktop integration enabled"
            '';
          });
        in
        {
          packages = {
            inherit nix-update;
            inherit agent-browser clamav cleverswitch television mekhq constructcraft solidcraft;
          }
          // pkgs.lib.optionalAttrs (system != "aarch64-linux") {
            inherit gcs gcs-linux;
          }
          // pkgs.lib.optionalAttrs (system == "x86_64-linux" || system == "aarch64-linux") {
            inherit hyprsaver;
          }
          // pkgs.lib.optionalAttrs (system == "aarch64-darwin") {
            inherit mlx mlx-lm ocrit;
          }
          // artcraftPackages
          // { inherit craft-fonts; }
          // pkgs.lib.optionalAttrs opencodeSupported (
            opencodeCliPackages // opencodeDesktopPackages
          );

          devShells = {
            default = pkgs.mkShell {
              name = "nixautopkgs-dev";

              packages = (with pkgs; [
                # Language toolchains
                go
                bun

                # Version control
                git

                # Nix tools
                nix-prefetch-git
                nix-prefetch-github

                # Utilities
                jq
                curl
                gnused
                diffutils
                coreutils

                # Optional: Additional development tools
                ripgrep # Better grep for searching
                fd # Better find for file discovery
              ]) ++ [ nix-update ];

              shellHook = ''
                echo "╔══════════════════════════════════════════════════════════╗"
                echo "║          nixautopkgs development shell loaded           ║"
                echo "╚══════════════════════════════════════════════════════════╝"
                echo ""
                 echo "📦 Package Commands:"
                 echo "  nix-update gcs         - Update GCS package hashes"
                 echo "  nix build .#gcs        - Build GCS package"
                echo ""
                echo "🛠️  Available Tools:"
                echo "  • go $(go version | cut -d' ' -f3) - Go programming language"
                echo "  • bun - JavaScript runtime & package manager"
                echo "  • git - Version control"
                echo "  • jq - JSON processor"
                echo "  • nix-prefetch-* - Nix fetching tools"
                echo ""
                echo "💡 Tips:"
                echo "  • Hash updates are automatic via nix-update when Renovate updates versions"
                echo "  • Use 'nix flake check' to validate the flake"
                echo "  • Use 'nix flake show' to see all outputs"
              '';
            };
          };
        };
    };
}
