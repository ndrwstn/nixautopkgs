# nixautopkgs

This flake provides packages that are not yet in nixpkgs and tracks newer upstream releases.

## CleverSwitch

`cleverswitch` synchronizes host switching between Logitech keyboards and mice. It is packaged
from source for Apple Silicon Darwin (`aarch64-darwin`) and Linux (`aarch64-linux` and
`x86_64-linux`). Linux users can install the packaged udev rule from
`$out/share/cleverswitch/udev/42-cleverswitch.rules` to grant non-root HID access.

## HyprSaver

`hyprsaver` is a Wayland-native screensaver for Hyprland that renders fractal GLSL shaders on
`wlr-layer-shell` overlays. It is packaged from source for Linux (`aarch64-linux` and
`x86_64-linux`) only; it is not exposed on Darwin. It pairs with `hypridle` to trigger the
screensaver and dismiss it with `hyprsaver --quit`, and with `hyprlock` for authentication.

Because `hyprsaver` dynamically loads Wayland, EGL, and GL libraries, the packaged binary's RPATH
includes `wayland`, `libGL`, `libxkbcommon`, and `mesa`. Example configurations (`hyprsaver.toml`,
`hypridle.conf`, `hyprland.conf`) and palettes are installed under
`$out/share/hyprsaver/examples`. The package is MIT licensed.

## OpenCode

OpenCode's CLI and desktop application are packaged and updated independently:

- `opencode`: OpenCode CLI
- `opencode-desktop`: OpenCode desktop application

Each component prefers a source build from its pinned upstream flake input
(`opencode-cli` or `opencode-desktop`) and falls back to the official prebuilt artifact only when
the source build cannot be validated on a system. Routing is machine-managed per component:

- `packages/opencode/cli-routing.json`
- `packages/opencode/desktop-routing.json`

Explicit package variants are exposed for validation:

- `opencode-cli-build`, `opencode-cli-bin`
- `opencode-desktop-build`, `opencode-desktop-bin`

Supported systems for now are `aarch64-darwin` and `x86_64-linux`. `aarch64-linux` is intentionally
out of scope until there is a system to validate it on.

The desktop binary fallback uses the current Rust/Rune release artifacts: the macOS app zip and
the Linux `.tar.zst` tree. The official macOS artifact remains signed and notarized.

### Validation and maintenance

The CLI and desktop updates run in separate workflows and open separate PRs:

- `.github/workflows/opencode-cli-update.yml` polls the CLI update API every 30 minutes.
- `.github/workflows/opencode-desktop-update.yml` checks the desktop release daily and can be
  dispatched manually.

Each workflow updates its component's assets and upstream input pin, validates build/bin routes,
computes routing, and opens an update PR. CLI updates can merge without waiting for desktop
validation.

Desktop source builds on `aarch64-darwin` are not compiled on GitHub runners. When Darwin routes
to `build`, the desktop PR is not automerged; validate locally on an Apple Silicon Mac before
merging:

```sh
scripts/validate-opencode-desktop-darwin.sh
```

If the local source build succeeds after starting from the `bin` route, promote routing with:

```sh
scripts/validate-opencode-desktop-darwin.sh --promote-routing
```

and commit the resulting `packages/opencode/desktop-routing.json` change to the PR branch. If a
local source build fails, leave or change the Darwin desktop route to `bin`.

Manual update / check commands:

```sh
./.github/scripts/check-opencode-cli.sh
./.github/scripts/check-opencode-desktop.sh
./.github/scripts/run-opencode-cli-checks.sh aarch64-darwin result.json
./.github/scripts/run-opencode-desktop-checks.sh aarch64-darwin result.json
```

## ArtCraft

The ArtCraft cluster packages the open-source Rust applications from the ArtCraft project:

- `photocraft`: raster photo editor
- `vectorcraft`: vector graphics editor
- `filmcraft`: nonlinear video editor
- `lightcraft`: nondestructive photo and RAW editor
- `effectcraft`: motion graphics and compositing tool
- `designcraft`: page layout and publishing editor
- `pdfcraft`: PDF reader and editor
- `deckcraft`: presentation and slide editor
- `gridcraft`: spreadsheet editor
- `cadcraft`: CAD and drafting application
- `soundcraft`: digital audio workstation
- `wordcraft`: word processor
- `figcraft`: interface design and prototyping tool

These packages are built from source for `aarch64-darwin`, `aarch64-linux`, and `x86_64-linux`.
`x86_64-darwin` is intentionally unsupported. Renovate tracks the seven upstream GitHub
repositories as one update cluster; the ArtCraft hash-update workflow refreshes Cargo/source hashes
and builds the affected packages before an update can merge.

The applications' code is MIT/Apache-2.0 licensed. Upstream ArtCraft branding is separately
trademarked and is retained only as part of the corresponding unmodified application.

`craft-fonts` is also available as a standalone font package. `craft-libs` is not exposed as a
user-facing package because it is an upstream Rust build dependency rather than an application or
runtime library.

## ConstructCraft

`constructcraft` packages ConstructCraft, an open-source BIM authoring application written in
Rust by Francis Rebouças. It is unrelated to the ArtCraft project:

- `constructcraft`: desktop BIM authoring application
- `ccad`: command-line and MCP server, with Lua scripting and visual graphs

The package is built from source for `aarch64-darwin`, `aarch64-linux`, and `x86_64-linux`.
It is GPL-3.0-or-later. Icons, fonts, and translations are compiled into the binary; the package
also installs the Linux desktop entry, MIME type, and icons, and a macOS `.app` bundle.

Renovate tracks `francisreboucas/constructcraft`. A dedicated workflow refreshes the pinned
`Cargo.lock` and source hash before an update can merge.

## SolidCraft

`solidcraft` packages SolidCraft (formerly SolveCraft), an open-source parametric 3D CAD
application and clean-room Fusion 360 counterpart written in Rust:

- `solidcraft`: desktop application
- `solidcraft-cli`: headless CLI and MCP server
- `solvecraft-cli`: deprecated compatibility alias for `solidcraft-cli`

The package is built from source for `aarch64-darwin`, `aarch64-linux`, and `x86_64-linux`.
The code is MIT OR Apache-2.0; upstream branding and interface assets have their own terms.
Linux gets the desktop entry, MIME type, icons and AppStream metadata; macOS gets a
`SolidCraft.app` bundle with the CLI inside.

This package tracks the newest stable **or release-candidate** release. Upstream is
stabilizing a new geometry kernel and writes a newer design format in the 0.40 series, so
designs saved by it do not open in 0.30.1. Nightly builds are ignored. The source tree is
large (about 640 MB), so the checks workflow builds it on all three systems before an update
can merge.

## OpenCode V2 compatibility

OpenCode V2 uses the same `opencode` command as V1. Existing supported project configuration,
agents, commands, skills, MCP definitions, and `AGENTS.md` files are intended to continue working.
Plugins and integrations using the server API require migration to the V2 APIs. Terminal settings
move from layered `tui.json` files to the global `cli.json` file.
