# nixautopkgs

This flake provides packages that are not yet in nixpkgs and tracks newer upstream releases.

## Build and CI pattern

Packages live under `packages/<name>/` and are exposed from `flake.nix` for the systems in
their `meta.platforms`. Every Renovate-managed package has a paired set of workflows:

- `<pkg>-checks.yml` validates human PRs, flake bumps, and manual dispatches by building the
  package on the workflow's supported-system matrix.
- `<pkg>-hash-update*.yml` handles Renovate update branches: refresh hashes/locks, build, push
  the branch, report the `update/<pkg>` status, and dispatch `<pkg>-checks.yml`.

ArtCraft is one shared workflow pair covering the 13 apps in `.github/artcraft-packages.txt`.
OpenCode is separate: `opencode-cli-update.yml` and `opencode-desktop-update.yml` run on their
own schedules, maintain their routing, and open/merge their own PRs. `renovate-policy.yml` runs
`check-renovate-mapping.sh` to enforce the package ↔ custom manager ↔ updater ↔ checks mapping.
See `.opencode/references/actions.md` for the complete targeting rules, workflow inventory,
known conformance gaps, and add-a-package checklist.

`cache-warm.yml` is the Cachix pin owner for packages that do not own their caching. Currently
only the flake-pinned `nix-update` maintenance tool remains in its set. It runs on relevant
`master` pushes, every 6 hours, and master-only `workflow_dispatch`. It builds and pushes every
`packages.x86_64-linux` output except the attrs in `EXCLUDE_ATTRS`, verifies each narinfo, then
pins one meta-root closure as `x86_64-linux-master` with `--keep-revisions 1` (used for
`nix-update`).

OpenCode CLI and desktop outputs are published by their update workflows. SolidCraft and the
other package families publish x86_64-linux outputs from their own update and cache workflows,
each pinned under `<family>-x86_64-linux-master`: `agent-browser`, ArtCraft (13 app packages plus
`craft-fonts`), `clamav`, `cleverswitch`, `constructcraft`, `gcs` (`gcs` and `gcs-linux`),
`hyprsaver`, `mekhq`, `solidcraft`, and `television`. Their hash-update workflows prewarm
successful Renovate builds in `nixautopkgs`; their `<family>-cache.yml` workflows build or
substitute outputs after `master` pushes, verify them, and move the pin. None are part of
`x86_64-linux-master`. Workflows that do not publish use `setup-nix` without an auth token
(`skipPush: true`) and only read from `nixautopkgs`. The flake-pinned `nix-update` maintenance
tool (v1.17.0) stays covered by cache-warm and is used by the updater workflows.

Useful commands:

```sh
# evaluate all outputs without building
nix flake check --no-build

# build a package locally
nix build .#<pkg>

# validate the Renovate package/workflow mapping
./.github/scripts/check-renovate-mapping.sh

# manually dispatch checks for a package on master
gh workflow run <pkg>-checks.yml --ref master

# manually warm and pin the cache
gh workflow run cache-warm.yml --ref master
```

A newly added package's workflows do not run on its introducing PR because `pull_request_target`
uses the base branch's workflow list; after the PR merges, dispatch `<pkg>-checks.yml` once as
shown above. The updater activates on the first matching Renovate PR. Any PR that changes
`flake.nix` or `flake.lock` also triggers every checks workflow whose `paths` includes those
files; that fan-out is intentional.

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

`hyprsaver-hash-update.yml` prewarms successful Renovate builds in `nixautopkgs`.
`hyprsaver-cache.yml` builds or substitutes the x86_64-linux output on relevant `master`
pushes, pushes and verifies it, and updates the `hyprsaver-x86_64-linux-master` pin.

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
publishes the validated outputs to the Cachix cache, computes routing, and opens an update PR.
`cache-warm.yml` does not build or pin OpenCode outputs. CLI updates can merge without waiting
for desktop validation.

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

`craft-fonts` is also available as a standalone font package on all three supported systems.
`craft-libs` is not exposed as a user-facing package because it is an upstream Rust build
dependency rather than an application or runtime library.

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
can merge. `solidcraft-hash-update.yml` pushes the x86_64-linux output on successful Renovate
builds to prewarm the cache. `solidcraft-cache.yml` runs on every relevant `master` push,
builds or substitutes that output, pushes it to `nixautopkgs`, verifies it, and updates the
`solidcraft-x86_64-linux-master` pin.

## Agent Browser

`agent-browser` is a headless browser automation CLI for AI agents, built from source from
`vercel-labs/agent-browser` with a Rust CLI, a pnpm frontend, a bundled Chromium on Linux, and
`geist-font` assets. It is exposed by the flake on `aarch64-darwin`, `aarch64-linux`, and
`x86_64-linux`. The checks workflow currently covers `x86_64-linux` and `aarch64-darwin` rather
than the full flake exposure (see Conformance in `.opencode/references/actions.md`).

## ClamAV

`clamav` packages the ClamAV antivirus engine from source using CMake and the bundled Rust
components. The main program is `clamscan`. It is exposed by the flake on `aarch64-darwin`,
`aarch64-linux`, and `x86_64-linux`; the checks workflow currently builds only `x86_64-linux`.

## GCS

`gcs` (GURPS Character Sheet) is a stand-alone interactive character-sheet editor for GURPS 4th
Edition, built from Go source from `richardwilkes/gcs`. It installs the `gcs` CLI plus Linux
desktop entry/icons and a macOS `GCS.app` bundle (with the binary in `bin/gcs`). The flake
exposes `gcs` and the `gcs-linux` override on `aarch64-darwin` and `x86_64-linux` (not
`aarch64-linux`).

## MekHQ

`mekhq` packages the BattleTech MegaMek suite from the official combined upstream release: the
single distribution installs MegaMek, MegaMekLab, and MekHQ Java applications with launchers
`megamek`, `mekhq`, and `megameklab`. All three share one version and mutable state under the
MegaMek suite data directory. It is GPL-3.0-or-later and exposed by the flake on
`aarch64-darwin`, `aarch64-linux`, and `x86_64-linux`; the checks workflow currently covers
`x86_64-linux` and `aarch64-darwin`.

## MLX and MLX-LM

`mlx` packages Apple's MLX array framework from upstream Apple Silicon wheels, and `mlx-lm`
packages the Python LLM tooling built on it from source. Both are limited to `aarch64-darwin`
because upstream MLX is Apple Silicon-only. Their main programs are `mlx.launch` and `mlx_lm`.

## OcriT

`ocrit` is a macOS OCR CLI for images and PDFs using Apple's Vision framework. It is built from
Swift source with `swiftpm2nix` (generated lock files under `packages/ocrit/nix`) and is
`aarch64-darwin` only. The main program is `ocrit`.

## Television

`television` is a general-purpose fuzzy finder TUI written in Rust, built from source from
`alexpasmantier/television`. It exposes the `tv` command on `aarch64-darwin`, `aarch64-linux`,
and `x86_64-linux`; the checks workflow currently covers `x86_64-linux` and `aarch64-darwin`.

## OpenCode V2 compatibility

OpenCode V2 uses the same `opencode` command as V1. Existing supported project configuration,
agents, commands, skills, MCP definitions, and `AGENTS.md` files are intended to continue working.
Plugins and integrations using the server API require migration to the V2 APIs. Terminal settings
move from layered `tui.json` files to the global `cli.json` file.
