# uapi release process

What ships, who signs what, where it lands. This document is operator-facing;
the high-level architectural contract lives in `CLAUDE.md`.

## Architecture neutrality

uapi is `PKGARCH:=all` (in `build/openwrt/uapi/Makefile`). The package
contains no compiled code - only ucode scripts and shell glue - so the same
`uapi-<version>-<release>.apk` is consumable by every OpenWrt host
architecture (x86_64, aarch64, arm, mips, etc.) at the same OpenWrt major
version. We do NOT build a separate APK per arch; the OpenWrt apk-tools
install handles arch-neutral packages directly.

The `package` job builds a single APK (against the x86_64 snapshot SDK of
OpenWrt main, because x86_64 is the simplest to host on GitHub runners) and
smoke-tests it in an x86 QEMU VM that boots the snapshot image of OpenWrt main,
and the `release-apk` job attaches that one artifact to the GitHub Release.
uapi 4.x supports OpenWrt main and the release cut from it, and not 25.12, so
no job of the 4.x line uses a 25.12 SDK or image. The `v3` branch keeps its own
`ci.yml`, which builds and tests 3.x on 25.12. The apk feed itself is rebuilt by
`openwrt-iac/openwrt-iac.github.io`'s `publish.yml` workflow, which
pulls the asset of the Release that GitHub marks Latest from each source
repo listed in its `feed.yml`, and of each tag that `feed.yml` lists in
`extra_tags`, such as v3.5.0 for OpenWrt 25.12. uapi no longer owns a gh-pages
feed of its own.

The `verify-arch-build` matrix job cross-compiles against the SDKs for
`aarch64_generic`, `arm_cortex-a7`, and `mips_24kc` on tag push. It does
not prove arch-neutrality, despite what this said until 2.5.0: it
compares no digests and has no x86_64 leg to compare against. It uses
the snapshot SDKs of OpenWrt main, and fails the release, at an SDK
download, on `sha256sums` without a valid signature of the OpenWrt
snapshot key that `build/openwrt-snapshot-usign.pub` pins, on a tarball
that does not match those sums, on a cross-build that breaks under any
of the three, or on a build that produces no `.apk`. The matrix in
`.github/workflows/ci.yml` names the targets, and `tools/openwrt-sdk.sh`
resolves each SDK from the `sha256sums` of its target.

### Pre-tag arch validation

`verify-arch-build` also accepts `workflow_dispatch`, so you can validate
the snapshot SDKs against a candidate without tagging:

```
gh workflow run ci.yml --ref main
```

Use `--ref v3` before a 3.x release, and the name of a maintenance line
before one of its patches. This fires the
`unit + lint + integration + package + verify-arch-build`
chain of a tag push, minus `release-apk`, which publishes, and minus the
signature check of `package`, which runs only on a tag ref.
The snapshot SDKs change daily, so run it on the day of the tag. A run
on `main` also saves the three SDKs in the cache, which a tag can restore
while the snapshot is the same. A tag saves none, because no other ref
can read a cache that a tag saves.

Operators who want a runtime per-arch smoke test (the CI matrix only
verifies compile) can run
`tests/integration/release_apk_smoke.sh <path-to-apk> [<path-to-3.2.0-apk>
[<path-to-4.1.1-apk>]]` against their own arch's QEMU VM or live router. With
the second argument it also upgrades from 3.2.0, the last release whose package
shipped `/etc/config/uapi` before 4.1.2. With the third it also upgrades from
4.1.1, whose package does not own the store, and moves back to it.

## Versioning

`VERSION` at the repo root drives every other version string:

- `PKG_VERSION` in `build/openwrt/uapi/Makefile` repeats it, with
  underscores for hyphens. `tests/unit/package_test.uc` fails when they differ.
- `build/gen_openapi.uc` reads it and stamps `info.version`.
- `src/main.uc` reads it at parent VM startup; `/healthz` returns it.
- CI verifies the tag's signature, not its name: nothing compares the pushed
  tag against the file, so that stays a manual checklist item below.

Bump `VERSION` and `PKG_VERSION`, regenerate `build/openapi.json` via
`make openapi`, commit.

## Candidate sweep before a version number is fixed

Once a release number is on the table, sweep for work that belongs in it before
cutting the branch. The point is not to pad the release: it is that the bracket
the number implies is decided at that moment, and something eligible left behind
usually waits a whole cycle, while something ineligible slipped in forces a
retag.

Look at least at the open issues, the open PRs, `docs/roadmap.md`, and whatever
is already sitting under `## [Unreleased]` in `CHANGELOG.md`. Also worth a
glance: `docs/deprecations.md` when a removal window has come due, and anything
previously parked as blocked upstream, since the blocker may have cleared.

Filter each candidate through the bracket in `docs/versioning.md` rather than by
how useful it is. A patch takes bug fixes with no surface change, plus the
carve-out for a tightening whose old behaviour produced state no caller could
rely on. A minor takes anything additive. Field deprecations are additive spec
surface and belong in a minor even when the fix they accompany is a patch.

Two things this catches, both seen in practice. Roadmap entries go stale: the
hardening section once listed four items as outstanding that had all shipped,
one of them a release earlier. And a fix can look patch-sized while carrying a
minor-sized companion, which is how a header meant to report an apply outcome
nearly rode along with the bug fix it belonged to.

Record the outcome even when it is empty. "Swept, nothing eligible" is worth
saying, because the next reader cannot tell a sweep that found nothing from a
sweep that never happened.

## Release lines and calendar

Three kinds of branch carry the releases of 4.x and later:

- **`main` carries the latest minor and its patches.** A PR targets `main`
  when a patch can carry it: a bug fix or a security fix with no surface
  change, docs, tests, or CI that changes no artifact. A patch is tagged on
  `main` when a fix must ship, with no calendar.
- **`next` prepares the next release.** A PR targets `next` when a patch
  cannot carry it: an addition to the wire surface, any other change that
  `docs/versioning.md` puts in a minor, or a refactor. So `main` can take a
  patch at any time. The next release from `next` is a minor, or a major
  when the preparation branch of the major merged into it (see A major).
- **A maintenance line, `release/<major>.<minor>.x`, carries the patches of
  a minor that a release of OpenWrt ships, or of the last minor of the
  previous major.** See the sections below.

The breaking changes of the next major wait on its preparation branch (see A
major).

When a security fix needs a new field, the fix goes to `main` without the
field if it can, and the field goes to `next`. If the fix cannot work without
the field, both ship from `main` as a minor out of the calendar, with the
checks of a minor (see Calendar). Then rebase `next` onto `main`, and the next
minor of the calendar takes the number after it.

`next` has the same required checks as `main`. Its ruleset is a copy of the
one of `main`, named `next: required checks`, with the repository admin role
as bypass actor (`actor_type: "RepositoryRole"`, `actor_id: 5`,
`bypass_mode: "always"`). The checks stay required on pull requests to
`next`, and an admin can push the rebases. Without the bypass, a ruleset on
a branch rejects direct pushes.

After each merge into `main`, rebase `next` onto `main`, then rebase each open
PR on `next` onto it. `CHANGELOG.md` is where the conflicts come: the entries
of a patch stay in its section, and the entries of `next` stay under
`## [Unreleased]`. Git can also move an entry of `next` into the section of a
new patch with no conflict, when the entry sits below the place where that
section starts. So after the rebase, check that each entry of `next` is still
under `## [Unreleased]`. For `next`, `scripts/changelog-missing.sh` counts
only the entries of that section.

### Calendar

A minor ships once a month, at the start of the month, from `next`. If no PR
merged into `next` since the last minor, that month has no minor. The calendar
started with 4.1.0. A major takes the place of the minor of its month.

A few days before, cut the release branch from `next` and open the release PR.
PRs on `next` wait for the tag. Before the tag:

1. Install the APK of the release PR on a test box, and try each change of
   the section there.
2. The maintainers of the Terraform provider and uapi-mcp run their checks
   against that APK.
3. Review the series of PRs since the last minor, and the whole diff of the
   release PR against `main`. A conflict that a rebase of `next` resolved
   reaches `main` through no other PR.

### A minor or a major from `next`

1. Rebase `next` onto `main`.
2. Cut `release/v<version>` from `next`, and follow the release flow below.
   The release PR targets `main`. Its rebase merge puts the commits of `next`
   and the release commit on `main`.
3. After the merge, rebase `next` onto `main`, as after any merge into
   `main`. The rebase merge gave the commits new hashes, and git skips them
   because their patches are already on `main`. Do not reset `next` to
   `main`: a reset drops a PR that merged into `next` after the cut.

### The package in openwrt/packages

`admin/uapi/` of openwrt/packages follows `build/openwrt/uapi/` at the tag,
with two differences: `PKG_HASH` holds the sha256 of the tarball of the tag,
`https://codeload.github.com/openwrt-iac/uapi/tar.gz/v<version>`, in place of
`skip`, and the `postinst`, the `prerm` and `99-uapi` do not wait for apk
(`docs/packaging.md`, One package for both feeds). After a tag, update
openwrt/packages, and check that `diff -r` of the two directories shows only
these differences. A change to the package that a review of openwrt/packages
asks for lands here first.

### The maintenance line of a minor that OpenWrt ships

The `openwrt-XX.YY` branches of openwrt/packages take only bug and security
fixes: no new package, and no major upgrade of a package (Release Branches in
the `CONTRIBUTING.md` of openwrt/packages). When OpenWrt cuts such a branch,
the minor that the master branch of openwrt/packages carries stays in that
release of OpenWrt. Its users never get the next minor, so uapi gives that
minor its patches while OpenWrt supports the release.

- While that minor is the latest, `main` carries its patches.
- When the next minor merges into `main`, cut `release/<major>.<minor>.x`
  from the last commit of the old minor on `main`. That commit is the parent
  of the first commit that the release PR of the next minor put on `main`, so
  the line can also be cut later. Its ruleset is a copy of the one of `main`,
  with no bypass actor.
- The first PR on the line makes its `ci.yml` build and test with the SDK and
  the image of that release of OpenWrt, in place of OpenWrt main, as the
  `ci.yml` of `v3` does for 25.12. Without it, a patch reaches the OpenWrt
  branch with no build and no test on that release.
- A fix lands on `main` first. A second PR carries it to the line when the
  bug is there too, and its entry follows the rule of a carried change (see
  Changelog).
- Tag the patches of the line on the line. After each tag, copy its section
  into the `CHANGELOG.md` of `main`. Unlike for `v3` (below), the entries
  of `main` stay under `## [Unreleased]`: the fix also
  ships in the next patch of `main`, and its notes must name it. Then a PR on
  the `openwrt-XX.YY` branch of openwrt/packages updates uapi to the patch.
- `release-apk` marks a release Latest only when its version is the highest,
  so a patch of the line does not take the mark, and the org feed keeps the
  latest minor. The users of that release of OpenWrt get the patch from the
  feed of OpenWrt.

## A major

A major ships from `next`, as a minor does. Until then, its breaking changes
wait on a preparation branch named after the major (`v5` for 5.x), so that
`main` and `next` keep shipping patches and minors while the major is in
flight.

- A breaking PR targets the preparation branch. Additive PRs keep targeting
  `next`, and fixes `main`.
- Cut the preparation branch from `main`. Its ruleset is a copy of the one of
  `next`, named `<branch>: required checks`, with its
  `conditions.ref_name.include` set to `["refs/heads/<branch>"]`. Its bypass
  actor lets an admin push the rebases.
- Rebase the preparation branch onto `main` after every merge into `main`, so
  breaking PRs start from a current base and conflicts stay small.
- A removal or a rename needs a deprecation in a release of the current major
  (`CLAUDE.md`, API contract). The deprecation targets `next`, and ships in a
  minor before the major.
- Until the release, the preparation branch serves the current API prefix.
  The mount move is its last commit.
- Just before the major, rebase the preparation branch onto `next`, merge it
  into `next` by PR, and delete it and its ruleset. Then cut the release
  branch from `next`, as for a minor.
- The last minor of the old major gets the maintenance line of the section
  above, with the same rules, when a release of OpenWrt ships it or when a
  security fix must reach it (`SECURITY.md`, Supported versions). Cut the
  line from the parent of the first commit that the release PR of the major
  put on `main`.

### `v3`, the line of 3.x

4.0.0 shipped from a preparation branch, `v4`, which merged into `main` on
2026-11-21. `v3` carries 3.x from 3.5.0 on, with the rules of that time. A fix
of 3.x lands on `v3` by PR, and goes to `main` when it applies there. The 3.x
releases are tagged on `v3`. After such a tag, copy the new section of its
`CHANGELOG.md` into the one of `main`, and take out of the `[Unreleased]` of
`main` each entry that the section carries, so the released sections of both
branches carry the same entries. A carried entry keeps the number of its
`main` PR at its end (see Changelog below).

## Release flow

### No release candidate while uapi has few users

uapi cuts no release candidate while it has few declared users. Before a
major, the maintainers of the downstream clients, the Terraform provider and
uapi-mcp, review the migration guide and the spec of `next`. uapi fixes what
they report before the tag. An RC makes sense again when uapi is in the
official OpenWrt package feeds and has outside users.

The RC mechanism stays for that time. The release-apk workflow auto-detects
`-rc/-alpha/-beta/-pre` and marks the GitHub release as a prerelease (its
`case "$TAG" in *-rc*|*-alpha*|*-beta*|*-pre*) PRE=--prerelease ;;` block).

**RCs do NOT publish to the apk feed.** The feed aggregator at
`openwrt-iac/openwrt-iac.github.io` and its site take the GitHub Release
of each source repo that GitHub marks Latest, from `gh release list
--exclude-pre-releases --exclude-drafts`. Until
openwrt-iac/openwrt-iac.github.io#8 they took the newest release of that
list. A prerelease never carries the mark, and the list leaves it out at
the source. `release-apk` marks a stable release Latest only when its
version is the highest, so a 3.x release after 4.0.0 leaves the mark on
4.x. RCs go to the uapi GitHub
Release page only, marked `--prerelease`; operators who want to
install one download the APK from the release page and
`apk add --allow-untrusted /tmp/uapi-<rc>.apk` deliberately. Same
path the maintainer uses to dogfood the RC on the live router.

Per-release steps (operator does these in order). A 3.x release takes the
same steps on `v3`: its PR targets `v3`, its tag goes on `v3`, and each step
that names `main` names `v3` for it. A patch of a maintenance line takes them
on its branch the same way.

1. **Cut a release branch**, `release/v<version>`: from `main` for a patch,
   and from `next` for a minor or a major (see Release lines and calendar).
   For a major, do the downstream review above first.
2. **Update `VERSION`** and `PKG_VERSION` in `build/openwrt/uapi/Makefile` to
   the target value. **Regenerate** the OpenAPI: `make openapi`. Commit.
3. **Close the changelog section.** Run `scripts/changelog-missing.sh
   <previous-tag> <line>`, where `<line>` is the branch that the release is
   tagged on (`main` for 4.x, the maintenance line for one of its patches,
   `v3` for 3.x), and fix whatever it lists. On
   that branch itself the script takes it as the default, and on a topic
   branch it refuses to guess. For a minor, run it again with the tag of the
   previous minor and `next`. Then rename `## [Unreleased]`
   to `## [x.y.z] - <date>`, and put an empty `## [Unreleased]` above it. The
   release PR takes the `changelog-not-needed` label, because it moves
   entries rather than adds one. Commit.
4. **Run the full test suite locally**: `make test coverage`. The CI runs
   `make lint test-unit coverage` plus the integration / soak / bench
   suite, so a green local `make test coverage` is necessary but not
   sufficient.
5. **Open PR, get CI green**: lint + unit + coverage gate + integration +
   soak (RSS/fd growth thresholds) + bench, and the `package` job, which the
   change of `VERSION` triggers, so the APK and the upgrades from 3.2.0 are
   tested before the tag exists. `package` is a required check, so a red
   `package` blocks the merge. The bench measures and reports per-endpoint
   p99; it does not gate, because no
   baseline is committed. Read the numbers in the run log or the `bench-run`
   artifact if a release is expected to move latency.
6. **Merge** into `main` for 4.x, into the maintenance line for one of its
   patches, or into `v3` for 3.x.
7. **Sign and push the tag**:
   ```
   git tag -s v2.0.0 -m "v2.0.0"
   git push origin v2.0.0
   ```
   The tag MUST be signed with a GPG key whose public block is in
   `.github/release-signers.asc`. Set up once locally:
   ```
   git config --global user.signingkey <YOUR-GPG-FINGERPRINT>
   git config --global tag.gpgsign true
   gpg --armor --export <YOUR-GPG-FINGERPRINT> > .github/release-signers.asc
   git add .github/release-signers.asc && git commit -m "release: trust <fingerprint>"
   git push
   ```
   On a tag, CI's package job runs `git verify-tag` first; an unsigned tag (or a
   tag from a signer not in the allowed list) fails `package` before it
   builds anything, so `release-apk` creates no GitHub Release. Only the
   Release is withheld: `integration` still uploads `bench-run`, and
   `verify-arch-build` still uploads its per-arch APKs as workflow artifacts.
8. **Watch the tag's CI run.** The `package` job runs (in order):
   - tag signature verification
   - resolution of the x86_64 snapshot SDK of OpenWrt main from its
     `sha256sums`
   - on a miss of the SDK cache, SDK download, with the signature of the
     `sha256sums` checked against `build/openwrt-snapshot-usign.pub` and the
     tarball checked against the sums
   - `make source` (the tarball of the tag)
   - `make package/uapi/compile` in the SDK, from that tarball
   - APK and SBOM upload as workflow artifacts
   - VM smoke test (`tests/integration/release_apk_smoke.sh`) on the snapshot
     image of OpenWrt main, including the upgrades from the 3.2.0 and 4.1.1
     APKs

   Once `package` and `integration` pass, `release-apk` creates the GitHub
   Release and attaches the APK and the SBOM (always; RCs get `--prerelease`).
9. **Verify the release** is visible on GitHub Releases. The feed at
   `openwrt-iac.github.io/feed/` picks up the new asset on its next
   `publish.yml` run (nightly schedule or manual
   `gh workflow run publish.yml --repo openwrt-iac/openwrt-iac.github.io`).
10. **After a 3.x release, once 4.0.0 is out, check that 4.x keeps the Latest
    mark.**
    `gh release list` must show `Latest` beside the highest 4.x release. The
    feed and the site serve the release with the mark, so a 3.x release with
    it puts 3.x on the feed in place of 4.x. If the 3.x release took the
    mark, run `gh release edit <4.x-tag> --latest` and then the `publish.yml`
    run above. After a patch of a maintenance line, check the same for the
    latest minor.

## Reproducible builds

A release builds with the snapshot SDK of OpenWrt main of its day, or an
older one from the SDK cache. OpenWrt rebuilds the snapshot SDK daily
under the same name and deletes the previous one, so nobody can download
the SDK of a release again, and the APK bytes cannot be rebuilt from the
same SDK later. `build/openwrt-snapshot-usign.pub` pins the key that signs
the checksums of every snapshot SDK: CI checks that OpenWrt built the SDK,
not which build it was.

What a verifier can rebuild is the content of the package. The SBOM of a
release lists the sha256 of each file that the APK installs. From 4.1.2, the
first release built from the source tarball:

```
git checkout v<version>
make source                               # build/uapi-<version>.tar.gz
# build it in the SDK, as docs/packaging.md says
make sbom ROOT=<tree>                     # build/sbom.spdx.json, without the APK hash
```

`<tree>` is the directory that `Package/uapi/install` filled in the SDK,
`build_dir/target-*/uapi-<version>/.pkgdir/uapi`. The files come from the
tarball and `tools/compact_json.py`, so any SDK gives the same files.

The `files` of that SBOM must match the `files` of the SBOM attached to
the release. Only the creation time and the hash and size of the APK
differ. For a release before 4.1.2, use the recipe in `docs/release-process.md`
of its tag: with it, all 80 files of 3.5.0 match.

## SBOM

`make sbom` emits SPDX 2.3 JSON at `build/sbom.spdx.json`. The CI release
workflow generates the SBOM and attaches it to the GitHub Release
alongside the APK:

```
make sbom ROOT=$(echo build/sdk/build_dir/target-*/uapi-<version>/.pkgdir/uapi) \
  APK=$(find build/sdk/bin -name 'uapi-*.apk' | head -1)
gh release upload v2.0.0 build/sbom.spdx.json --clobber
```

The SBOM lists every shipped file's sha256, every package dependency
(`uhttpd`, `uhttpd-mod-ucode`, etc.), and the package itself with the
built APK's verification sha256. Operators using SBOM-aware deployment
tooling (cosign, syft, etc.) can consume it directly.

## Changelog

`CHANGELOG.md` follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/):
an
`## [Unreleased]` section at the top, and one section per release below it. The
process is the
one Grafana Mimir uses: each PR writes its own entry, and CI checks that it did.

**Every PR records its change in the same PR.** It adds an entry under `##
[Unreleased]`, in the
heading that fits: `Added`, `Changed`, `Deprecated`, `Removed`, `Fixed`,
`Security`, or
`Internal` for release and build machinery. The entry ends with the PR number in
parentheses,
for example `(#193)`. `.github/workflows/changelog.yml` runs
`scripts/changelog-has-entry.sh`
and fails the PR when no entry under `## [Unreleased]` carries its number.

**An entry is needed for every change that someone outside the repo can see:**
the wire
surface, the behavior on the router, the package, or the release artifacts (APK,
SBOM, GitHub
Release). A PR that changes none of these takes the `changelog-not-needed` label
instead. The
`entry` job still runs on that PR, reads the label from the API and passes. That
covers docs,
tests, CI that changes no artifact, refactors, and release PRs.

**The entry says why, not only what.** It names the defect or the need, what
changed on the
wire, and what a client must do, if anything. A breaking change opens with
`BREAKING:`. A
tightening under a carve-out in `docs/versioning.md` names the carve-out and
says how loudly it
fails. This is why entries are not generated from PR titles, as release-please
does in Grafana
Loki and Alloy: a title cannot carry that.

**The PR number exists only once the PR does.** Either open the PR and then push
the entry, or
predict the number with `scripts/next-pr-number.sh` before you open it. Issues
and PRs share one
counter, so the guess is wrong if an issue opens in between, and the check then
fails until the
entry carries the real number.

**At release time,** `scripts/changelog-missing.sh <previous-tag> <line>`
lists every PR merged into `<line>` since that tag that has neither an entry
nor the label: `main` for 4.x, plus `next` for a minor, `release/X.Y.x` for a
maintenance line, and `v3` for 3.x. It must print nothing. Step 3
above then turns `## [Unreleased]` into the release section, and
`scripts/release-notes.sh` makes that section the GitHub Release body.

**A change carried between `main` and a maintenance line** (`v3`, or a line
such as `release/4.1.x`) has a PR on each branch, and its entry keeps the
number of the `main` PR at its end: `(#<line PR>) (#<main PR>)`. When the PR of
the line merges first, the `main` number joins the entry where the section of
the line is copied into `main`. The sweep of each
branch then finds its own PR, and the sweep of `main` still finds it after the
copied section replaces the entry in its `[Unreleased]`.

Before this process, entries were written at release time from memory. Between
3.0.0 and the
first PR the check covered, nine PRs merged and none of them added an entry.

## Pre-release verification checklist

Before tagging:

- [ ] Candidate sweep done for this version number (see above), and its
  outcome noted even if nothing was eligible.
- [ ] For a major: the maintainers of the Terraform provider and uapi-mcp
  reviewed the migration guide and the spec of `next`, and what they reported
  is fixed.
- [ ] `VERSION` and `PKG_VERSION` match the target tag.
- [ ] `build/openapi.json`'s `info.version` matches (`make openapi-check`).
- [ ] `scripts/changelog-missing.sh <previous-tag> <line>` prints nothing
  (`main` for 4.x, the maintenance line for one of its patches, `v3` for
  3.x). For a minor, it also prints nothing with the tag of the previous minor
  and `next`. `## [Unreleased]` is renamed to this version.
- [ ] Any version number a doc announced ahead of time now matches reality.
  `docs/deprecations.md` carries a target release in its "Deprecated since"
  column before that release exists, and the roadmap names target versions
  too. Both go stale the moment a number moves or a scope slips, which is how
  the commit-confirm plan ended up still naming 2.4.0 after 2.4.0 shipped
  without it. Grep the docs for the version being cut and for the one before
  it.
- [ ] `make test coverage` green.
- [ ] CI green on the branch being tagged, for the exact commit that will be
  tagged.
  `main` for 4.x, `release/<major>.<minor>.x` for a patch of a maintenance
  line, `v3` for 3.x. All three are built on push, and `next` too.
- [ ] `.github/release-signers.asc` contains your GPG public key block.
- [ ] For 4.x: the netifd floor in `build/openwrt/uapi/Makefile` is above
  the netifd of the `openwrt-25.12` branch of OpenWrt (`docs/packaging.md`,
  The netifd floor).
- [ ] `gh workflow run ci.yml --ref main` green (`--ref v3` for 3.x, the
  maintenance line for one of its patches) -
  validates the per-arch SDKs via `verify-arch-build` without consuming a
  tag.

After tagging, before announcing:

- [ ] package and release-apk jobs completed.
- [ ] verify-arch-build matrix completed (all three non-x86 arches green).
- [ ] APK attached to the GitHub Release.
- [ ] **Stable releases only**: trigger `gh workflow run publish.yml --repo
      openwrt-iac/openwrt-iac.github.io` (or wait for the nightly schedule) and
      confirm
      `apk update` against `openwrt-iac.github.io/feed/...` finds the new
      version. For an RC, a 3.x release after 4.0.0, or a patch of a
      maintenance line,
      confirm the opposite instead, that `apk policy uapi` still offers the
      release that the feed served before (step 10 above). The aggregator
      takes only the stable release marked Latest, so an RC or a 3.x release
      on the feed is the bug.
- [ ] Smoke install on a real router works.
- [ ] SBOM attached.

## Rollback

If a tagged release is broken in the field:

1. Identify the breakage; file an issue.
2. Mark the GitHub Release as "Pre-release" via
   `gh release edit <tag> --prerelease` to demote it in the UI. Then mark the
   highest good release of the same major Latest, such as
   `gh release edit v4.0.0 --latest` when 4.0.1 is broken, also when a 3.x
   release came after 4.0.1. The aggregator takes the release marked Latest
   on its next run.
3. Ship a `vX.Y.(Z+1)` patch with the fix. `release-apk` marks it Latest
   when it is the highest version, and the next aggregator run then picks it
   up and signs a fresh `packages.adb`.
4. The broken APK doesn't necessarily get re-served (it's only on
   GitHub Releases at that point); operators who already installed
   the broken version aren't auto-downgraded, but `apk upgrade uapi`
   resolves to the patched version once the feed updates.

## If uapi ever grows compiled code

The current arch-neutrality contract depends on `PKGARCH:=all` in
`build/openwrt/uapi/Makefile` (pure ucode + shell). If a future change
adds a C component:

1. Drop `PKGARCH:=all` from the package Makefile.
2. Convert `package` from a single job into a matrix over arch (same
   matrix `verify-arch-build` uses today), and have `release-apk` attach
   every APK.
3. The smoke test still only runs on x86_64 (the QEMU image we host); add
   per-arch QEMU images if real runtime coverage matters.
4. Plan for ~4x package runtime.

This is documented in case the principle is ever revisited; the
architectural intent is that it should not be.
