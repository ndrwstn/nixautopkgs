# Action targeting

Reference for `.github/workflows/*.yml` in this repository.

A workflow's trigger, path filter, guard, checkout ref, and build target all have
to describe the same commit and the same package. When they drift, CI reports on
code that will never be merged: red on a commit that has already been superseded,
or green on nothing at all. Both have happened here (see [Precedents](#precedents)).

Rules are ordered the way a run reads: placement → trigger → paths → guards →
checkout → mutate → build → report → bounds → verify. Reviewing a workflow is one
pass down the list; stop at the first rule that does not hold.

Each rule carries four fields:

| Field        | Job                                                             |
| ------------ | --------------------------------------------------------------- |
| **Rule**     | Imperative, one sentence, independently checkable               |
| **Why**      | The mechanism, not the opinion                                  |
| **Prevents** | A failure this repo has actually hit, or the named failure mode |
| **Check**    | A command or a specific thing to read in the YAML               |

A rule with no concrete failure behind it does not belong in this list. House
style lives in [Preferences](#preferences).

---

## How GitHub decides what runs

Verified against GitHub's docs; do not re-derive these from intuition.

| Event                            | Workflow file used         | `GITHUB_SHA`                   | Token                                                             |
| -------------------------------- | -------------------------- | ------------------------------ | ----------------------------------------------------------------- |
| `pull_request`                   | The PR head's copy         | Merge commit                   | Read-only for forks; write for same-repo when the job requests it |
| `pull_request_target`            | The **base branch's** copy | Last commit on the base branch | Write, including from forks                                       |
| `schedule` / `workflow_dispatch` | The default branch's copy  | Branch head                    | Write when requested                                              |

Consequences that drive every rule below:

1. **`paths` and `branches` filters match the PR's changed files** for both PR
   events. They are an input manifest, not a build graph.
2. **A push made with `GITHUB_TOKEN` starts no workflows.** The exceptions are
   `workflow_dispatch` and `repository_dispatch`, which always run.
3. **A `GITHUB_TOKEN` push that updates a PR creates `pull_request` runs in
   approval-required state.** They never execute, and they hold the PR pending,
   so Renovate will not merge. `pull_request_target` runs are fully suppressed
   for the same push, which is why every PR/updater workflow here uses that event.
4. Therefore **workflow B cannot validate workflow A's push** — not with a
   different event, not with a shared concurrency group, not with `paths`. The
   only ways across are a non-`GITHUB_TOKEN` credential, a `workflow_dispatch`,
   or doing the work in the same run.
5. A `pull_request_target` run uses the base branch's copy of the workflow, so
   edits to that file in a PR are not exercised until after merge.
6. `pull_request` does not run on a conflicted PR; `pull_request_target` does.
7. This repo sets `default_workflow_permissions: write`, has no rulesets, and has
   no branch protection. Nothing _requires_ a check; a missing check is a silent
   stall, not a hard block.

---

## Model

A package family is one derivation plus the inputs it reads. Renovate-managed
packages under `packages/<pkg>/` get a paired set of workflows, split by branch
class:

| Shape         | Workflow                                    | Trigger                                      | Covers                                     | Does                                                          |
| ------------- | ------------------------------------------- | -------------------------------------------- | ------------------------------------------ | ------------------------------------------------------------- |
| A — updater   | `<pkg>-hash-update*.yml`                    | `pull_request_target`                        | that package's `update/<owner>-<pkg>*` PRs | refresh hashes/locks → build → push branch → status → dispatch checks |
| B — checks    | `<pkg>-checks.yml`                          | `pull_request_target` + `workflow_dispatch`  | human PRs, flake bumps, manual validation  | build declared outputs on the workflow matrix                 |

Only Shape A may write to a PR branch. Only Shape A reports on `update/*`. Only
Shape B reports on human branches and flake bumps. Neither reports on the
other's class. Shape A and Shape B both set `skipPush: true`. Standard workflows
carry no `CACHIX_AUTH_TOKEN` and are read-only consumers of `nixautopkgs`;
migrated package families pass a token to `setup-nix` in their hash-update
workflows and push explicitly, and their `<family>-cache.yml` workflows publish
and pin on master pushes (see [Inventory](#inventory)).

Two families are special:

- **ArtCraft** is one shared A/B pair (`artcraft-hash-update.yml` /
  `artcraft-checks.yml`) covering the 13 apps in `.github/artcraft-packages.txt`.
- **OpenCode** has no Shape A/B pair. `opencode-cli-update.yml` and
  `opencode-desktop-update.yml` run on schedules/workflow_dispatch, create and
  merge their own PRs, maintain component routing, and publish their validated
  outputs to `nixautopkgs` (see [Exceptions](#exceptions)).

Two maintenance workflows sit outside the package shapes:

- `renovate-policy.yml` runs `.github/scripts/check-renovate-mapping.sh` on PRs
  touching the mapped paths and on `workflow_dispatch`; it enforces the
  package ↔ custom manager ↔ updater ↔ checks mapping.
- `cache-warm.yml` is the Cachix publisher and pin owner for packages that do not own their
  caching (currently only `nix-update`). It runs on relevant `master` pushes, every 6 hours, and
  master-only `workflow_dispatch`; it builds every `packages.x86_64-linux` output minus
  `EXCLUDE_ATTRS`, pushes each output to `nixautopkgs`, verifies narinfos, builds one meta-root
  closure, and moves the `x86_64-linux-master` pin with `--keep-revisions 1` only after all
  outputs verify. OpenCode outputs are published and managed by the OpenCode update workflows.
  Every other package family publishes and pins its x86_64-linux outputs through its own
  `<family>-cache.yml` workflow and `<family>-x86_64-linux-master` pin, prewarming from its
  hash-update workflow (see [Inventory](#inventory)). See [Exceptions](#exceptions).

Both package shapes use `pull_request_target`. On `pull_request`, a bot push
would park an approval-required run that never executes and keeps the PR
pending; the `update/*` skip in Shape B does not help, because the run object is
created before any `if:` is evaluated.

Shape B is also triggered by Renovate's first push, on the unfixed commit. It
skips `update/*` so it never reports on an intermediate state; Shape A dispatches
it once the branch is fixed. `workflow_dispatch` is exempt from the
`GITHUB_TOKEN` suppression, so that dispatch executes.

The matrix in each checks workflow currently covers the platforms listed in
[Inventory](#inventory); some packages are narrower than their flake exposure,
as recorded in [Conformance](#conformance). Pushing to `master` and touching
`flake.nix`/`flake.lock` also fires every checks workflow whose `paths` includes
those files (R4) — adding a package therefore fans out to all existing checks.

### Merging belongs to Renovate

The workflow never merges a Renovate PR. `automerge` in `renovate.json` is the
switch:

- `false` — the fixer still refreshes, builds, and pushes; a human verifies and
  merges once the branch is green.
- `true` — the fixer refreshes, builds, pushes, and posts its status plus the
  checks dispatch; Renovate merges once the branch satisfies the repository's
  checks/status policy.

Current `renovate.json` sets `platformAutomerge: false`, and sets
`automerge: true`, `automergeType: "pr"`, and `automergeStrategy: "squash"` for
every package rule (all Renovate-managed dependencies, including `NixOS/nixpkgs`).
Changing a rule to `false` is a deliberate `renovate.json` change, never a
runtime decision.

Renovate does not read the PR's `statusCheckRollup`. Its GitHub platform calls
`GET /commits/<ref>/check-runs` and requires every run to be
`success`/`skipped`/`neutral`, so the checks a fixer dispatches on the pushed
head do gate automerge — even though GitHub's PR rollup omits
`workflow_dispatch` check suites (verified on #618, #619 and #621, whose rollups
contain only the fixer's status).

### The status is what makes this work

Renovate merges a branch that is green. A `GITHUB_TOKEN` push produces a commit
with no checks at all, so a fixer that only pushes leaves a branch Renovate will
never touch. The fixer must therefore leave a verdict on the SHA Renovate reads:

```sh
gh api "repos/$GITHUB_REPOSITORY/statuses/$sha" \
  -f state=success \
  -f context="update/<pkg>" \
  -f description="built <targets> on <platforms>"
```

Post `success` only for a tree that was actually built, on every platform.
Post `failure` on the evaluated head when the refresh or build fails, so an
unfixed version bump cannot sit on a clean-looking PR.

### When a rule opts out of automerge

No Renovate-managed package currently sets `automerge: false`. If a rule is
changed to `false`, this is expected and not a defect to repair:

- The PR's pushed head has no check runs. The human is approving the content the
  fixer just built; that is the validation period.
- Do not "fix" it by moving the fixer to `pull_request_target`. That changes
  which commit the run reports on; it does not make the push trigger anything.
- The posted commit status is the record. If it is missing, the fixer did not
  finish.

---

## Rules

### R1 — One reporting owner per branch class

**Rule.** For each package family and each branch class, exactly one workflow
produces the verdict. Two workflows must never both report on the same branch.

**Why.** Two reports means one of them evaluated a different commit or a
different set of targets. The failing one gates nothing and the passing one
proves nothing.

**Prevents.** #602: `solidcraft-checks` built the pre-hash-update commit and went
red while `solidcraft-hash-update` was still running. The PR head was never
evaluated by either.

**Check.** For each package, list the workflows whose `paths` match it and whose
job `if:` can be true for the same head ref. More than one per class is a
violation.

---

### R2 — One merge owner per PR

**Rule.** Exactly one actor merges a PR. For Renovate PRs that actor is Renovate
via `automerge`; the workflow must not call `gh pr merge`.

**Why.** Two merge owners means the faster one wins regardless of validation
state.

**Prevents.** A workflow merging a commit while `automerge: false` is meant to
hold it for review.

**Check.** `grep -n 'pr merge' .github/workflows/*.yml`. A hit is allowed only
where the workflow creates its own PR and is listed under
[Exceptions](#exceptions).

---

### R3a — Updaters run on `pull_request_target`

**Rule.** A workflow that pushes to a PR branch uses `pull_request_target`, not
`pull_request`.

**Why.** `pull_request` re-triggers itself on the bot's own push, and that run is
created in approval-required state: it never executes, and it keeps the PR
pending so Renovate will not merge. `pull_request_target` runs are suppressed for
the same push, so the branch is left with exactly the verdict the updater chose
to post.

**Prevents.** P7: #604 and #605 sat in `action_required` after their hash fix was
pushed, with the PR `UNSTABLE` and no way to merge without a human clicking
approve.

**Check.** `grep -n 'pull_request:' .github/workflows/*.yml` returns nothing.
`pull_request_target:` is expected on every workflow.

---

### R3b — Checks never report on a branch an updater owns

**Rule.** A checks workflow skips exactly the Renovate branches that have a hash
updater for its family, and that updater dispatches the checks after pushing.

**Why.** The checks are triggered by Renovate's first push, which is the unfixed
commit — broken by construction. Reporting on it produces a red check that
describes code nobody will merge, and the fixed commit never gets a run.

Skip the family's branches, not every `update/*` branch: `update/nixpkgs` has no
updater, and is exactly the PR that needs the checks.

**Prevents.** P1: #602's red hash-mismatch check on the pre-fix commit.

**Check.** Each checks workflow has `workflow_dispatch:` and an `if:` that
excludes its own updater's branches; each updater dispatches it with
`gh workflow run <checks>.yml --ref "$GITHUB_HEAD_REF"`.

---

### R3c — `workflow_dispatch` is the only bridge between workflows

**Rule.** When one workflow must trigger another, use `workflow_dispatch` and
grant `actions: write`.

**Why.** It is the only event a `GITHUB_TOKEN` push can cause to execute. `push`,
`pull_request`, and `pull_request_target` are all suppressed or parked.

**Prevents.** Believing a dispatch can be replaced by `paths`, `concurrency`, or
a `workflow_run` trigger that reports on the wrong commit.

**Check.** Cross-workflow triggers are `gh workflow run ... --ref "$GITHUB_HEAD_REF"`
with `actions: write` on the caller.

---

### R3d — `schedule`/`workflow_dispatch` only for discovery

**Rule.** Scheduled or dispatched workflows that are not checks exist only to
discover an update, cut their own branch, and open their own PR. They must not
depend on `github.head_ref` or on path filters.

**Why.** A scheduled run has no PR context; filters and guards are meaningless
there.

**Prevents.** Treating a scheduled updater as if it were a PR check.

**Check.** Every `schedule:` workflow has a `git switch -c`/`git push` of its own
branch and no `head_ref` guard. The one exception is `cache-warm`, which only
publishes and pins cache contents for `master`; see [Exceptions](#exceptions).

---

### R4 — Paths are an input manifest

**Rule.** `paths` lists every input whose change alters the result: the
derivation, `locks/*`, `patches/*`, shared includes such as
`packages/artcraft/common.nix`, `flake.nix`/`flake.lock` where the package is
nixpkgs-sensitive, and the workflow plus any script it runs.

**Why.** A filter that misses an input means the workflow silently does not run,
and the PR looks clean.

**Prevents.** `artcraft-hash-update` ignoring lock-only changes; and no updater or
check firing on `flake.lock` for `gcs`, `clamav`, `television`, `mlx`, `ocrit`,
`agent-browser`.

**Check.** Compare the `paths:` block against what the derivation reads
(`rg 'readFile|\./locks/|\.patch|callPackage' packages/<name>/`).

---

### R5 — Guards are asserted twice

**Rule.** Every writing workflow asserts its preconditions twice: the job-level
`if:` expression, and an `[[ ... ]]` assertion in the first step.

**Why.** A job-level `if` is easy to delete in a refactor and fails silently
open, with write access.

**Prevents.** A fixer acting on a fork PR, or on a branch whose name no longer
matches the intended prefix.

**Check.** One `startsWith(github.head_ref` in `if:` and one matching `[[` per
workflow that pushes.

---

### R6 — Checkout is explicit

**Rule.** A workflow that pushes or diffs checks out an explicit ref —
`ref: ${{ github.event.pull_request.head.ref }}` — with `fetch-depth: 0` and
`token: ${{ secrets.GITHUB_TOKEN }}`.

**Why.** `pull_request` defaults to the merge commit and `pull_request_target`
defaults to the base branch. Neither is the branch being pushed.

**Prevents.** Pushing the hash fix to the wrong ref, or diffing against a base
commit that is not the one being updated.

**Check.** Every pushing workflow has explicit `ref`, `fetch-depth: 0`, `token`.

---

### R7 — Build every target the derivation installs

**Rule.** Enumerate the binaries from `installPhase` and assert each one with
`test -x "$out/bin/<name>"`. A successful `nix build` is not evidence the package
is complete.

**Why.** `buildRustPackage` succeeds as long as the install phase exits 0; an
individual target can silently stop being produced.

**Prevents.** `artcraft-checks` building 7 of 14 exposed packages; `ccad` and
`solidcraft-cli` never being proven to exist.

**Check.** `grep -A6 installPhase packages/*/default.nix`, then confirm one
`nix build --no-link --print-out-paths` plus one `test -x` per binary.

---

### R8 — Matrix equals `meta.platforms`

**Rule.** The check matrix enumerates exactly the systems in `meta.platforms`.

**Why.** A platform in `meta` that is never built is an untested claim; a
platform in the matrix that is not in `meta` will fail `nix flake check`.
`meta.platforms` may be narrower than the flake's `systems` list — upstream
artifacts are not always published for every system, and claiming support for one
we cannot build is a lie.

**Prevents.** The updaters building one platform while the checks claimed three,
so "validated" meant different things in different workflows; and
`opencode-desktop` claiming Linux support while its aarch64-linux build pulled
WebKit from source and never finished.

**Check.** Compare the matrix `include:` list with `meta.platforms`; confirm
`nix eval .#packages.<unsupported>.$pkg` fails with "does not provide attribute".

---

### R9 — Validate before mutating

**Rule.** Order is refresh → build → push. Nothing is pushed that has not been
built on every platform.

**Why.** A push is permanent; a failure after it leaves an unvalidated head that
looks mergeable.

**Prevents.** Pushing a hash that later fails to build, leaving a green-looking
PR for `automerge` to pick up under R2.

**Check.** Step order in each writing workflow, and that the build step has no
`continue-on-error`.

---

### R10 — Leave a verdict on the SHA being read

**Rule.** Every run that evaluates a family ends with a status on the head it
evaluated: `success` on the pushed SHA, `failure` on the evaluated SHA.

**Why.** `GITHUB_TOKEN` pushes trigger nothing, so the new head has no checks and
Renovate never sees a passing branch.

**Prevents.** #601 and #603: `CLEAN`, mergeable, `automerge: true`,
`autoMergeRequest: null`, empty `statusCheckRollup` — stuck because nothing had
ever reported on the pushed commit.

**Check.** Each writing workflow ends with `.github/scripts/report-status.sh
success <context> <description>` after a green build, and
`.github/scripts/report-status.sh failure ...` under `if: failure()`, and declares
`statuses: write`.

---

### R11 — Bounded runtime, and timeout is failure

**Rule.** Every build has an explicit timeout sized for the worst cold build, and
a timeout is reported as failure.

**Why.** The default job timeout is six hours; a hung fetch stalls the family,
and a timeout treated as a pass is a lie about what was validated.

**Prevents.** `run-opencode-checks.sh` failing the whole update on a 1800s
desktop build, and the reverse hazard of a timeout reading as success.

**Check.** A timeout per build step or per helper; the helper maps its timeout
branch to `failure`, never to `success`.

---

### R12 — Concurrency cancels, never orders

**Rule.** Concurrency groups are scoped per family and per head ref, and no
sequencing logic relies on them. `cancel-in-progress: true` is only allowed when a
run reliably finishes inside its trigger interval.

**Why.** A shared group cancels in-flight runs. It cannot make workflow B wait for
workflow A. And if the interval is shorter than the run, every run is killed by
the next tick and nothing ever reports.

**Prevents.** P1, the assumption that `*-checks` would run after `*-hash-update`
finished fixing the branch; P8, `opencode-update` cancelling itself every 30
minutes because a validate run takes longer than that.

**Check.** No workflow's correctness depends on another workflow's completion;
`group:` includes `github.head_ref`; for scheduled workflows, compare the cron
interval with the observed run duration.

---

### R13 — Package lists have one home

**Rule.** A set of packages that must stay in sync is stored once and read by
every workflow that needs it.

**Why.** Hand-maintained copies drift, and the drift is invisible until a package
is quietly unvalidated.

**Prevents.** P3: the ArtCraft list existed separately in
`artcraft-hash-update.yml`, `artcraft-checks.yml`, and `README.md`, and the first
two disagreed about how many packages to build.

**Check.** The list lives in `.github/artcraft-packages.txt` (currently 13
apps); both ArtCraft workflows read it, and it is listed under `paths` so
editing it re-runs them.

---

### R14 — Verify against the head SHA

**Rule.** A green result only counts if it is attached to the current PR head.

**Why.** A green check on a superseded commit is worse than no check, because it
looks like coverage.

**Prevents.** Reading a workflow's success as validation of a branch it never
evaluated.

**Check.** `gh pr view <n> --json headRefOid,statusCheckRollup` and confirm at
least one run or status on `headRefOid`.

---

## Precedents

Append-only. Rules cite these; do not edit history, add entries.

| ID  | Date       | Incident                                                                                                                                                                          | Rules         |
| --- | ---------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------- |
| P1  | 2026-11-14 | #602 `solidcraft` 0.41.0: checks failed with a source hash mismatch while the hash updater was still running. Both workflows were triggered by the same event on the same branch. | R1, R12, R14  |
| P2  | 2026-11-14 | #601, #603: after the bot pushed hashes, `statusCheckRollup` was empty and `autoMergeRequest` was `null`. Renovate never merged them.                                             | R10           |
| P3  | 2026-11-14 | `artcraft-checks` built 7 of 14 exposed packages; `artcraft-hash-update` built 14.                                                                                                | R7, R13       |
| P4  | 2026-11-14 | `constructcraft-checks` never proved `ccad` exists; `solidcraft-checks` never proved `solidcraft-cli` exists.                                                                     | R7            |
| P5  | 2026-11-14 | `mlx-hash-update-darwin` and `renovate-hash-update-darwin` used `pull_request` while every sibling used `pull_request_target`.                                                    | R3a           |
| P6  | 2026-11-14 | OpenCode `aarch64-linux` desktop builds timed out at 1800s; the timeout was reported as a package failure, failing every scheduled run.                                           | R11           |
| P7  | 2026-11-15 | #604, #605: after the hash fix was pushed, the follow-up `pull_request` checks run sat in `action_required` and the PR stayed `UNSTABLE` with nothing validating the head.        | R3a, R3c, R10 |
| P8  | 2026-11-15 | `opencode-update` ran on a 30 minute schedule with `cancel-in-progress: true`, but a validate run needs longer than 30 minutes, so every run was cancelled by the next tick.      | R11, R12      |
| P9  | 2026-11-15 | `opencode-desktop` listed Linux in `meta.platforms` and pulled `webkitgtk_4_1`, so the aarch64-linux check built WebKit from source and could never finish.                       | R8, R11       |
| P10 | 2026-12-05 | `cleverswitch` v2.2.13 declared a Linux-only `jeepney` runtime dependency, but the derivation omitted it and no checks workflow built the Linux platforms.                        | R8            |

---

## Inventory

Current mapping. Regenerate this table whenever a workflow's trigger, `paths`,
targets, or reporting changes. A full check should find exactly the 40 workflow
files under `.github/workflows/`.

| Workflow                      | Event                                                  | Guard                                                                 | Paths                                                             | Builds                                                           | Reports via                       | Merge owner                         |
| ----------------------------- | ------------------------------------------------------ | --------------------------------------------------------------------- | ----------------------------------------------------------------- | ---------------------------------------------------------------- | --------------------------------- | ----------------------------------- |
| `agent-browser-cache`         | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/agent-browser/**`, `flake.*`, cache scripts, setup-nix, self | `agent-browser` on `x86_64-linux`; Cachix push + pin              | none (Cachix pin)                 | —                                   |
| `agent-browser-checks`        | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/vercel-labs-agent-browser`                     | `packages/agent-browser/**`, `flake.*`, setup-nix, self           | `agent-browser` × 2 (`x86_64-linux`, `aarch64-darwin`)            | check runs                        | —                                   |
| `agent-browser-hash-update`   | `pull_request_target`                                   | `update/vercel-labs-agent-browser` + same repo                         | derivation, updater script, `report-status.sh`, setup-nix, self   | `agent-browser` on `x86_64-linux`; Cachix prewarm                                | status + dispatched checks        | Renovate                            |
| `artcraft-cache`              | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/artcraft/**`, list, `flake.*`, cache scripts, setup-nix, self | 13 attrs + `craft-fonts` on `x86_64-linux`; Cachix push + pin    | none (Cachix pin)                 | —                                   |
| `artcraft-checks`             | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/artcraft-suite` or `update/storytold-`          | `packages/artcraft/**`, `.github/artcraft-packages.txt`, `flake.*`, setup-nix, self | 13 attrs × 3 systems                                             | check runs                        | —                                   |
| `artcraft-hash-update`        | `pull_request_target`                                   | `update/artcraft-suite` or `update/storytold-` + same repo             | `packages/artcraft/**`, list, `report-status.sh`, setup-nix, self | 13 attrs + `craft-fonts` on `x86_64-linux`; Cachix prewarm      | status + dispatched checks        | Renovate                            |
| `cache-warm`                  | `push` (master paths), `schedule` (6h), `workflow_dispatch` | `master` ref only (job `if` + assertion)                          | workflow, scripts, `flake.*`, `packages/**`                       | remaining `packages.x86_64-linux` outputs not owned by package cache workflows (`nix-update`) | none (Cachix pin)                 | —                                   |
| `clamav-cache`                | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/clamav/**`, `flake.*`, cache scripts, setup-nix, self    | `clamav` on `x86_64-linux`; Cachix push + pin                     | none (Cachix pin)                 | —                                   |
| `clamav-checks`               | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/clamav-`                                        | `packages/clamav/**`, `flake.*`, setup-nix, self                  | `clamav` × 1 (`x86_64-linux`)                                     | check runs                        | —                                   |
| `clamav-hash-update`          | `pull_request_target`                                   | `update/clamav-` + same repo                                           | derivation, `report-status.sh`, setup-nix, self                   | `clamav` on `x86_64-linux`; Cachix prewarm                                        | status + dispatched checks        | Renovate                            |
| `cleverswitch-cache`          | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/cleverswitch/**`, `flake.*`, cache scripts, setup-nix, self | `cleverswitch` on `x86_64-linux`; Cachix push + pin            | none (Cachix pin)                 | —                                   |
| `cleverswitch-checks`         | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/mikalaibarysevich-cleverswitch`                 | `packages/cleverswitch/**`, `flake.*`, setup-nix, self            | `cleverswitch` × 3 systems                                       | check runs                        | —                                   |
| `cleverswitch-hash-update`    | `pull_request_target`                                   | `update/mikalaibarysevich-cleverswitch` + same repo                    | derivation, `report-status.sh`, setup-nix, self                   | `cleverswitch` on `x86_64-linux`; Cachix prewarm                                  | status + dispatched checks        | Renovate                            |
| `constructcraft-cache`        | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/constructcraft/**`, `flake.*`, cache scripts, setup-nix, self | `constructcraft` on `x86_64-linux`; Cachix push + pin          | none (Cachix pin)                 | —                                   |
| `constructcraft-checks`       | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/francisreboucas-constructcraft`                 | `packages/constructcraft/**`, `flake.*`, setup-nix, self          | `constructcraft` + `ccad` × 3 systems                            | check runs                        | —                                   |
| `constructcraft-hash-update`  | `pull_request_target`                                   | `update/francisreboucas-constructcraft` + same repo                    | `packages/constructcraft/**`, `report-status.sh`, setup-nix, self | `constructcraft` + `ccad` on `x86_64-linux`; Cachix prewarm                      | status + dispatched checks        | Renovate                            |
| `gcs-cache`                   | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/gcs/**`, `flake.*`, cache scripts, setup-nix, self       | `gcs` + `gcs-linux` on `x86_64-linux`; Cachix push + pin          | none (Cachix pin)                 | —                                   |
| `gcs-checks`                  | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/richardwilkes-gcs`                              | `packages/gcs/default.nix`, setup-nix, self                       | `gcs` × 2 (`x86_64-linux`, `aarch64-darwin`)                     | check runs                        | —                                   |
| `gcs-hash-update`             | `pull_request_target`                                   | `update/richardwilkes-gcs` + same repo                                 | derivation, `report-status.sh`, setup-nix, self                   | `gcs` on `x86_64-linux`; Cachix prewarm                                          | status + dispatched checks        | Renovate                            |
| `hyprsaver-checks`            | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/maravexa-hyprsaver`                             | `packages/hyprsaver/**`, `flake.*`, setup-nix, self               | `hyprsaver` × 2 Linux systems                                    | check runs                        | —                                   |
| `hyprsaver-hash-update`       | `pull_request_target`                                   | `update/maravexa-hyprsaver` + same repo                                | derivation, `report-status.sh`, setup-nix, self                   | `hyprsaver` on `x86_64-linux`; Cachix prewarm                     | status + dispatched checks        | Renovate                            |
| `hyprsaver-cache`             | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/hyprsaver/**`, `flake.*`, cache scripts, setup-nix, self | `hyprsaver` on `x86_64-linux`; Cachix push + pin                  | none (Cachix pin)                 | —                                   |
| `mekhq-cache`                 | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/mekhq/**`, `flake.*`, cache scripts, setup-nix, self     | `mekhq` on `x86_64-linux`; Cachix push + pin                      | none (Cachix pin)                 | —                                   |
| `mekhq-checks`                | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/mekhq-`                                         | `packages/mekhq/**`, `flake.*`, setup-nix, self                   | `mekhq` × 2 (`x86_64-linux`, `aarch64-darwin`)                    | check runs                        | —                                   |
| `mekhq-hash-update`           | `pull_request_target`                                   | `update/mekhq-` + same repo                                            | derivation, `report-status.sh`, setup-nix, self                   | `mekhq` on `x86_64-linux`; Cachix prewarm                                         | status + dispatched checks        | Renovate                            |
| `mlx-checks`                  | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/mlx-` (excluding `update/mlx-lm-`)               | `packages/mlx/**`, `flake.*`, setup-nix, self                     | `mlx` × 1 (`aarch64-darwin`)                                     | check runs                        | —                                   |
| `mlx-hash-update-darwin`      | `pull_request_target`                                   | `update/mlx-` (not `update/mlx-lm-`) + same repo                       | derivation, `report-status.sh`, setup-nix, self                   | `mlx` on `aarch64-darwin`                                         | status + dispatched checks        | Renovate                            |
| `mlx-lm-checks`               | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/mlx-lm-`                                        | `packages/mlx-lm/**`, `flake.*`, setup-nix, self                  | `mlx-lm` × 1 (`aarch64-darwin`)                                  | check runs                        | —                                   |
| `mlx-lm-hash-update-darwin`   | `pull_request_target`                                   | `update/mlx-lm-` + same repo                                           | derivation, `report-status.sh`, setup-nix, self                   | `mlx-lm` on `aarch64-darwin`                                      | status + dispatched checks        | Renovate                            |
| `ocrit-checks`                | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/insidegui-ocrit`                                | `packages/ocrit/**`, `flake.*`, setup-nix, self                   | `ocrit` × 1 (`aarch64-darwin`)                                    | check runs                        | —                                   |
| `ocrit-hash-update-darwin`    | `pull_request_target`                                   | `update/insidegui-ocrit` + same repo                                   | derivation, `report-status.sh`, setup-nix, self                   | `ocrit` on `aarch64-darwin`                                       | status + dispatched checks        | Renovate                            |
| `opencode-cli-update`         | `schedule` (30m), `workflow_dispatch`                  | discover `changed == true`                                             | n/a                                                               | CLI build/bin × 2 systems (`aarch64-darwin`, `x86_64-linux`)      | own PR; commit checks             | self (exception)                    |
| `opencode-desktop-update`     | `schedule` (daily), `workflow_dispatch`                | discover `changed == true`; local gate when Darwin route is `build`    | n/a                                                               | desktop build/bin × 2 systems (`aarch64-darwin`, `x86_64-linux`)  | own PR; local gate                | self (exception)                    |
| `renovate-policy`             | `pull_request_target`, `workflow_dispatch`              | same repo or dispatch                                                  | `renovate.json`, `packages/**`, setup-nix, policy script, workflows | policy validation only                                           | check runs                        | —                                   |
| `solidcraft-checks`           | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/tangency-labs-solidcraft`                       | `packages/solidcraft/**`, `flake.*`, setup-nix, self              | `solidcraft` + `solidcraft-cli` × 3 systems                      | check runs                        | —                                   |
| `solidcraft-hash-update`      | `pull_request_target`                                   | `update/tangency-labs-solidcraft` + same repo                          | `packages/solidcraft/**`, `report-status.sh`, setup-nix, self     | `solidcraft` + `solidcraft-cli` on `x86_64-linux`                | status + dispatched checks        | Renovate                            |
| `solidcraft-cache`            | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/solidcraft/**`, `flake.*`, cache script, self           | `solidcraft` + `solidcraft-cli` on `x86_64-linux`; Cachix push + pin | none (Cachix pin)              | —                                   |
| `television-cache`            | `push` (master paths), `workflow_dispatch`              | `master` ref only (job `if` + assertion)                               | `packages/television/**`, `flake.*`, cache scripts, setup-nix, self | `television` on `x86_64-linux`; Cachix push + pin                | none (Cachix pin)                 | —                                   |
| `television-checks`           | `pull_request_target`, `workflow_dispatch`              | same repo, not `update/alexpasmantier-television`                      | `packages/television/**`, `flake.*`, setup-nix, self              | `television` × 2 (`x86_64-linux`, `aarch64-darwin`)               | check runs                        | —                                   |
| `television-hash-update`      | `pull_request_target`                                   | `update/alexpasmantier-television` + same repo                         | derivation, `report-status.sh`, setup-nix, self                   | `television` on `x86_64-linux`; Cachix prewarm                                    | status + dispatched checks        | Renovate                            |

Every Renovate-managed package has its own checks/updater pair except the shared
13-app ArtCraft pair and the OpenCode self-updaters. `craft-fonts` has no
dedicated workflow pair. Checks matrices are intentionally per-package; see
[Conformance](#conformance) for where they are narrower than flake exposure.
`setup-nix` in the Paths column is `.github/actions/setup-nix/action.yml`.

---

## Conformance

Gap between the inventory and the model. This section is allowed to shrink; it is
the migration list, not a permanent record.

| Gap                                                                 | Target                                                                                     | Rule  |
| ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------ | ----- |
| `clamav-checks` builds only `x86_64-linux`; `agent-browser`, `mekhq`, and `television` omit `aarch64-linux` | align checks matrices with `meta.platforms` / flake exposure, or document the supported subset | R8    |
| `gcs-checks` paths omit `flake.nix` and `flake.lock`                | add them so flake bumps validate `gcs` (or accept the gap explicitly)                        | R4    |
| Updaters build only their runner platform (single platform each)    | accept as updater-side evidence, or build all platforms before reporting the update status   | R8, R9 |
| `craft-fonts` has no dedicated checks/updater pair                  | add a pair or document it as intentionally uncovered                                        | R1    |
| `opencode-cli-update` / `opencode-desktop-update` merge own PRs     | gate merge steps during validation; desktop requires local Darwin validation when routed to `build` | R2    |
| `actions.md` inventory can drift from `.github/workflows/*.yml`     | regenerate the inventory when workflows change; run the inventory check in [Verify](#verify) | —     |

---

## Exceptions

Each exception names the guard that makes it safe.

- **`opencode-cli-update` and `opencode-desktop-update` merge their own PRs.** They
  create their branches and PRs themselves, so there is no Renovate PR for
  `automerge` to govern. Today the guard is `needs.discover.outputs.changed == 'true'`
  plus a green validate matrix / resolved routing; it does not assert that the
  candidate SHA still equals the PR head before merging. During the validation
  period, gate the merge step directly instead of relying on `renovate.json`. The
  desktop workflow additionally withholds automerge when `aarch64-darwin` routes to
  `build`, requiring local source-build validation.

- **`cache-warm` runs on a schedule, `master` pushes, and `workflow_dispatch`.**
  `workflow_dispatch` is accepted only on `refs/heads/master` (job-level `if`
  plus assertion), and it never touches a PR branch or reports a PR verdict. It
  caches the remaining `packages.x86_64-linux` outputs not owned by package
  cache workflows (currently only `nix-update`) and moves the single Cachix pin
  after all outputs are built, pushed, and verified reachable. `EXCLUDE_ATTRS` excludes OpenCode and every package family that owns its
  cache: `agent-browser`, ArtCraft (`craft-fonts` and the 13 app packages),
  `clamav`, `cleverswitch`, `constructcraft`, `gcs`/`gcs-linux`, `hyprsaver`,
  `mekhq`, `solidcraft`, and `television`. Each hash-update workflow prewarms
  successful Renovate builds and each `<family>-cache.yml` workflow
  builds/substitutes, pushes, verifies, and pins the family's
  `<family>-x86_64-linux-master`. Only `nix-update` remains owned by
  cache-warm. The atomic pin is an accepted tradeoff:
  if one package is broken on
  master, the previous pin stays frozen (and new outputs remain unpinned until a
  later successful run) rather than partially updating. The failed workflow run
  is the visibility backstop; the step summary is best-effort because a job
  timeout can stop remaining steps before it runs. The package can be fixed or
  temporarily excluded via `EXCLUDE_ATTRS`. A cold run can also exceed the
  default runner's disk capacity; successful outputs are pushed incrementally,
  so a larger runner (or a retry) is the fallback. Failures during the post-pin
  API readback exit non-zero even though the pin has already moved.

---

## Adding or changing a package

Use this checklist when adding a package or materially changing its build:

1. Add `packages/<pkg>/default.nix` with `meta.platforms` matching the systems
   we can actually build; expose it in `flake.nix` for those systems only, and
   add a `README.md` section with build/platform notes.
2. Add `<pkg>-checks.yml` with the standard `pull_request_target` +
   `workflow_dispatch` triggers, paths (`packages/<pkg>/**`, `flake.nix`,
   `flake.lock`, setup-nix, self; add grouped lists such as
   `.github/artcraft-packages.txt` where applicable), same-repo/updater-branch
   guard, `setup-nix`, and a matrix matching the declared platforms. Build the
   package and assert every installed binary/file (R7).
3. Add `<pkg>-hash-update*.yml` with the standard `pull_request_target` paths
   and guard, branch refresh/build, commit/push, dispatcher call for
   `<pkg>-checks.yml`, and `update/<pkg>` success/failure statuses. Use the
   single runner platform the updater builds on and make its `startsWith`
   guard match the Renovate branch topic (`update/<depNameSanitized>-*`).
4. Add the Renovate custom manager (`managerFilePatterns`, version regex,
   datasource/depName/extractVersion) and a matching `packageRules` entry in
   `renovate.json`. Update `.github/artcraft-packages.txt` for ArtCraft apps.
5. Run the validation commands in [Verify](#verify), including
   `./.github/scripts/check-renovate-mapping.sh`.
6. **New workflows do not run on their introducing PR.** `pull_request_target`
   uses the base branch's workflow list, so after the PR merges dispatch the new
   checks once (`gh workflow run <pkg>-checks.yml --ref master`). The updater
   workflow becomes active on the first matching Renovate PR. Because the PR
   modifies `flake.nix`, every existing checks workflow that lists
   `flake.nix`/`flake.lock` will also run on it — expected per R4.
7. Update the [Inventory](#inventory) table in this file (and README if
   behavior changed).

---

## Preferences

House style. Violating these is untidy, not incorrect.

- Invoke `nix run .#nix-update -- ...` (the flake-pinned 1.17.0) rather than a
  `nix-update` on `PATH` or `nix run nixpkgs#nix-update`: the runner's `nixpkgs`
  registry still ships 1.16.0, which cannot update flakes with Nix 2.35.
- Prefer `nix build --no-link --print-out-paths` plus assertions over a bare
  `nix build`.
- Keep helper scripts in `.github/scripts/` and list them under `paths`.
- `ubuntu-26.04` and `macos-26` are valid runner labels; actionlint's bundled
  label list lags and will report them as unknown. Do not add an `actionlint.yaml`
  just to silence that.

---

## Verify

After changing any workflow:

```sh
# syntax and expressions
actionlint
ruby -e 'require "yaml"; Dir[".github/workflows/*.yml"].each { |f| YAML.load_file(f); puts f }'

# helpers and Renovate mapping policy
shellcheck .github/scripts/*.sh
bash -n .github/scripts/*.sh
./.github/scripts/check-renovate-mapping.sh

# inventory names match the workflow files
comm -3 \
  <(find .github/workflows -maxdepth 1 -name '*.yml' -exec basename {} .yml \; | sort) \
  <(sed -n '/^## Inventory/,/^## Conformance/p' .opencode/references/actions.md | grep -E '^\| `' | sed -E 's/^\| `([^`]+)`.*/\1/' | sort)

# flake still evaluates
nix flake check --no-build
```

After a run lands on a PR:

```sh
gh pr view <n> --json headRefOid,mergeStateStatus,statusCheckRollup
# expect: at least one entry whose run is on headRefOid, and the status posted
# by the fixer for the pushed SHA

gh run list --workflow <file> --limit 5 --json conclusion,headSha,event
# expect: no run whose headSha is a superseded commit being read as a verdict
```

Reviewing a new or edited workflow: walk R1 → R14 in order and stop at the first
rule that does not hold.
