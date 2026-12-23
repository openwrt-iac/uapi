# Building the uapi APK

The `VERSION` file at the repo root holds the version (semver, e.g.
`1.0.0-rc1`). `PKG_VERSION` in `build/openwrt/uapi/Makefile` repeats it, with
underscores for hyphens as apk wants, and `tests/unit/package_test.uc` fails
when the two differ. The package installs `VERSION` as
`/usr/share/uapi/VERSION`, so `main.uc` and `/healthz` report the same string.

This document walks through producing `uapi-<version>-r1.apk` for OpenWrt main
using the snapshot SDK of OpenWrt main. Substitute the actual version from the
`VERSION` file (or the release page) wherever you see `<version>` below.

## Package contract

**No daemon of our own.** The package's job is (a) drop files, (b) wire our
handler into uhttpd's config, (c) clean up that wiring on removal. There is no
`uapi` process, no `procd` service definition, no init script.

**Wires only to the `main` uhttpd instance.** Operators running multiple uhttpd
instances who want the API on another instance configure it manually.

**No conflicts.** Coexists with rpcd, LuCI, and anything else hosted on uhttpd.

**No default token shipped.** Operators mint the first token via `uapi-token
create` after install. Shipping a default would be a security hole.

**Distribution.** The package ships on the project-owned OpenWrt feed at
`openwrt-iac.github.io/feed/`, and since 2026-12-11 in the `packages` feed of
OpenWrt main.

**One package for both feeds.** `build/openwrt/uapi/` holds what `admin/uapi/`
of openwrt/packages holds: the Makefile, `files/`, `test.sh` and
`test-version.sh`. Both build from a source tarball of uapi. Only `PKG_HASH`
differs: `skip` here, because CI builds the tarball of the commit under test,
and the sha256 of the tarball of the tag there. A change to the package lands
here first, and goes to openwrt/packages with the next release
(`docs/release-process.md`, The package in openwrt/packages).

## What gets installed

```
/usr/share/uapi/main.uc                  uhttpd ucode-prefix entry point
/usr/share/uapi/raw.uc                   generic /raw/<package>/<id> handler
/usr/share/uapi/VERSION                  package version (one line)
/usr/share/uapi/lib/*.uc                 every module in src/lib (the install globs
                                          the directory, so this needs no list here)
/usr/share/uapi/resources/*.uc           curated resource modules
/usr/share/uapi/openapi.json             generated OpenAPI 3.1 spec, without whitespace
/usr/bin/uapi-token                      token CLI
/etc/uci-defaults/99-uapi                one-shot install hook
/etc/config/uapi                         token store, a conffile of mode 0600
```

uapi creates its runtime files under `/var/run` and `/var/lock` on first use.
They are on tmpfs, so a reboot resets them. `docs/architecture.md` § Where state
lives lists each of them with its mode and lifetime.

Dependencies (pulled in automatically):

```
uhttpd uhttpd-mod-ucode ucode
ucode-mod-ubus ucode-mod-uci ucode-mod-fs ucode-mod-digest ucode-mod-log ucode-mod-io
rpcd-mod-iwinfo
```

`main.uc` uses `ucode-mod-io` to make the stdin of a request non-blocking, so
that a request body that does not arrive answers 400 after 10 s instead of
holding the request until the script timeout of uhttpd (`docs/security.md`,
Public endpoints). It installs `/usr/lib/ucode/io.so`, 20 KB on x86_64 (a 7 KB
apk). A package built without the dependency still runs, but has no deadline:
uapi then reads a body from the blocking pipe, and logs one `uapi-body-deadline`
line when uhttpd starts.

## The netifd floor

uapi 4.x supports OpenWrt main and the release that OpenWrt cuts from it, and
not OpenWrt 25.12. Routers on 25.12 stay on uapi 3.5.0. The package tells apk
with a versioned dependency in `build/openwrt/uapi/Makefile`:

```
EXTRA_DEPENDS:=netifd (>=2026.07.17)
```

The build writes it into the metadata of the APK as `netifd>=2026.07.17`, as it
writes `ucode>=2022.03.22` for the `EXTRA_DEPENDS` of `firewall4`. The APK
smoke test checks that the installed package carries it.

OpenWrt names a package that it builds from a git commit
`<date>~<commit>-r<release>`, from `PKG_SOURCE_DATE` and `PKG_SOURCE_VERSION` in
its Makefile (`include/download.mk` of OpenWrt). The date is the commit date in
netifd. netifd commit e97e36f ("config: accept 'true' for the interface disabled
option", which #311 needs) has the commit date 2026-07-17, and the floor is that
date:

| OpenWrt                                 | netifd                            | apk      |
|-----------------------------------------|-----------------------------------|----------|
| 25.12.6, and the `openwrt-25.12` branch | `2026.02.26~cbb83a18-r2`          | refuses  |
| main before 2026-09-13                  | `2026.07.08~6088f7b3-rN` or older | refuses  |
| main from 2026-09-13                    | `2026.09.11~06d06c86-r1`          | installs |
| main on 2026-11-22                      | `2026.10.28~a1e39a45-r1`          | installs |

apk compares the dotted date first. It sorts `2026.07.17~<commit>-r1` after
`2026.07.17`, so a netifd built from e97e36f itself passes too. `apk version -t`
of apk-tools 3.0.5, the apk of 25.12, gives these results.

On 25.12, apk refuses the package before it changes a file or runs a script:

- `apk add` of the APK file, or `apk add 'uapi>=4'`, stops with exit status 3:

  ```
  ERROR: unable to select packages:
    netifd-2026.02.26~cbb83a18-r2:
      breaks: uapi-<version>-r1[netifd>=2026.07.17]
      satisfies: world[netifd]
                 base-files-1718~981c978eff[netifd]
  ```

  On a router with 3.x, 3.x stays installed and keeps its token store.
- `apk upgrade` and `apk upgrade uapi`, with a feed that serves 4.x, fail with
  the same error on a router whose `/etc/apk/world` holds plain `uapi`, and
  upgrade no package. 3.x stays installed.
- `apk add uapi` on a router without uapi fails with the same error, also when
  the feed serves 3.5.0 beside 4.x. apk does not fall back to an older version.
- `apk add 'uapi<4'` installs 3.5.0 from the feed, and the constraint in
  `/etc/apk/world` makes `apk upgrade` keep 3.x. On a router with 3.x, it only
  writes the constraint.

The floor is a date, not a commit. If a later 25.12 release takes a netifd of
the `openwrt-25.12` branch with a commit date after 2026-07-17, that netifd
passes the floor without e97e36f. Before each 4.x release, read
`package/network/config/netifd/Makefile` on the `openwrt-25.12` branch of
OpenWrt, and raise the floor above its date if needed.

## Build steps

### 1. Get the OpenWrt SDK

```sh
tools/openwrt-sdk.sh fetch x86/64 build/sdk
```

The script downloads the snapshot SDK of OpenWrt main for the target. OpenWrt
rebuilds it daily under the same name and deletes the previous one, so the
repository cannot pin its checksum. The script checks the signature of the
`sha256sums` published beside the SDK against
`build/openwrt-snapshot-usign.pub`, the usign key of the OpenWrt snapshot builds
(`usign/b5043e70f9a75cde` of the OpenWrt keyring), then the tarball against
those sums. It needs `signify-openbsd`, or `SIGNIFY=usign` where usign is
installed.

Give another target, such as `armsr/armv8`, if cross-compiling for something
other than x86_64. uapi is pure ucode (`PKGARCH:=all`), so the resulting `.apk`
is architecture-independent.

### 2. Write the source tarball

```sh
make openapi   # regenerate build/openapi.json
make source    # write build/uapi-<version>.tar.gz
```

`make source` writes a `git archive` of HEAD, so commit a change before you
build it: it refuses an uncommitted change in `src/`, `cli/`, `tools/` or the
spec. The SDK unpacks that tarball, as openwrt/packages unpacks the tarball
of the tag. `Build/Compile` runs `tools/compact_json.py`, which writes the spec
into the APK without whitespace, and fails unless that copy parses to the same
JSON value as `build/openapi.json`, with the keys in the same order.
`make source` runs the tool too, so a broken tool fails without the SDK. Both
need `python3`, which the OpenWrt SDK requires on the host too. `main.uc` reads
the file whole into every request process that serves
`GET /api/v4/openapi.json`, and uhttpd does not compress it. The compact copy
is about 30% smaller. `build/openapi.json` stays indented in the repository,
because reviews read its diffs.

### 3. Build inside the SDK

```sh
cd build/sdk
./scripts/feeds update -a

# The Makefile installs the token store and the hook from ./files beside it,
# so link the package directory, and give the SDK the tarball. Link it before
# `feeds install`, or the SDK builds the uapi of openwrt/packages instead.
ln -s ../../openwrt/uapi package/uapi
./scripts/feeds install -a
cp ../uapi-*.tar.gz dl/

make defconfig
make package/uapi/clean
make package/uapi/compile V=s
```

`make package/uapi/clean` removes the sources of an earlier build of the same
version, which the SDK does not unpack again.

The output `.apk` lands under `bin/packages/<arch>/base/`, where `<arch>` is
the architecture of the SDK, such as
`bin/packages/x86_64/base/uapi-<version>-r1.apk`. The package itself is
`PKGARCH:=all`.

### 4. Install on a router

```sh
scp bin/packages/*/base/uapi-*.apk root@<router>:/tmp/
ssh root@<router> 'apk add /tmp/uapi-<version>-r1.apk'
ssh root@<router> 'uapi-token create --name first --scope "*:rw"'
```

The CLI prints the cleartext bearer to stdout exactly once. Save it.

## Post-install behavior

On OpenWrt 25.12, apk refuses the package before it runs a script (see The
netifd floor), so nothing below runs there.

On a live install, `default_postinst` of OpenWrt runs
`/etc/uci-defaults/99-uapi` and deletes it, before the `postinst` of the
package. In an image, the script runs at first boot instead. That single run:

1. Strips any older mount (`/api/v3=`, `/api/v2=`, `/api/v1=`) from
   `uhttpd.main.ucode_prefix`, so an upgraded box does not serve the same
   `main.uc` under a prefix whose surface no longer exists.
2. Adds `/api/v4=/usr/share/uapi/main.uc` unless it is already listed.
3. If step 1 or 2 changed something, commits the uhttpd config. It does not
   reload uhttpd: a request of the new version would run before the stop, and
   the removal of the runtime state would delete what it wrote.

`postinst` then stops uhttpd, removes the runtime state of uapi, and starts
uhttpd again. uhttpd-mod-ucode caches the compiled VM at parent startup, so a
reload would keep serving the previous version's code.

The removal covers each directory `/var/run/uapi-*` and `/tmp/uapi-*` that root
owns: `/var/run/uapi-idempotency`, `/var/run/uapi-metrics`,
`/var/run/uapi-ratelimit`, `/var/run/uapi-error-ring`,
`/var/run/uapi-token-update` and `/var/run/uapi-interrupted-writes`, and the
four that an older uapi kept in `/tmp` with mode 0755 and files 0644. They hold
the 24 h replay window of the idempotency cache and state that a reboot clears
too, so each starts empty in a directory that uapi creates 0700: the counters
start again from zero, which Prometheus reads as a reset, every token has a full
burst, `recent_errors` and `interrupted_writes` are empty, and the idempotency
cache replays nothing from before. The removal comes after the stop, because the
previous version keeps writing those directories until uhttpd stops it. It comes
before the start, so that it deletes no state of a request of the new version,
such as the reply that the idempotency cache keeps for a retry. A request of the
previous version still in flight at the stop can write one again, and that one
stays until a reboot.

One second after the start, `postinst` asks procd whether every uhttpd
instance runs. A uhttpd that cannot load a plugin exits within that second. When
one does not run, `postinst` prints that neither uapi nor LuCI answers, and the
commands that align `uhttpd` and its `uhttpd-mod-*` on the feed (see
`docs/installation.md`, Align the uhttpd packages first), which is the cause on
an image whose feed was rebuilt after it. It reports and does not
upgrade them itself. The install still ends with status 0, because the package
files are in place.

LuCI and `POST /packages/installed` run apk under uhttpd. When uhttpd stops,
procd kills every process of its cgroup, so apk and the `postinst` ended before
the start, and uhttpd stayed down. A `postinst` in that cgroup now leaves the
rest to a background process in the root cgroup. It looks every 2 s, which
leaves the time for the answer to the browser, and starts once no apk runs. It
holds the lock of apk until uhttpd runs again, so an apk that starts meanwhile
fails on the lock and changes nothing. The report of a uhttpd that does not run
goes to syslog there. The `prerm` does the same with its reload.

The postinst leaves a disabled uhttpd stopped. On OpenWrt, `start` also starts
a disabled service, and an operator can disable uhttpd on purpose, for
example because another web server uses its ports. That operator starts uhttpd
when they want the API.

After that, `https://<router>/api/v4/healthz` is reachable if uhttpd is enabled.

The package prints no bootstrap message. `docs/installation.md` gives the
first token and the project feed.

## Removal

`apk remove uapi` triggers the `prerm` hook, which:

1. Removes each `ucode_prefix` entry of `uhttpd.main` that points at
   `/usr/share/uapi/main.uc`.
2. Commits uhttpd.
3. Reloads uhttpd, if it is enabled. When uhttpd runs apk, the reload comes a
   few seconds after the removal (see Post-install behavior), and a request to
   `/api/v4` between them can answer 500.

On a router that has uhttpd only as a dependency of uapi, apk removes uhttpd
too, and the package of uhttpd stops it. LuCI or uapi must not remove uapi
there, because the stop kills apk in the middle: run `apk del uapi` over SSH, or
`apk add uhttpd` first.

Steps 1 and 2 run BEFORE the handler file is deleted. Order matters: if the
prefix entry survived past handler removal, uhttpd would dispatch `/api/v4/*` to
a missing `main.uc` and every request would 500 until the operator manually
fixed the uhttpd config. Reorder only with care.

The token store at `/etc/config/uapi` is a conffile. `apk del` keeps it when it
differs from the shipped file, as it does once it holds a token, and deletes it
when it still equals the shipped file. `apk del --purge` deletes it in both
cases. A sysupgrade after a removal keeps a store that apk kept, because
base-files lists all of `/etc/config/` in `/lib/upgrade/keep.d/base-files`. To
wipe the tokens: `apk del --purge uapi`, or `rm /etc/config/uapi` after the
removal.

## Upgrade contract

The token store at `/etc/config/uapi` is precious user state. The package
installs it as a conffile, with mode 0600, as OpenWrt packages install their uci
config, and libuci keeps that mode at each commit. apk-tools 3 protects `/etc`:
at an upgrade or a reinstall it keeps a store that differs from the shipped
file, and writes the shipped copy beside it as `/etc/config/uapi.apk-new`. A
store that holds a token always differs, so each upgrade leaves that file, as it
does for every package whose config the operator changed. uci ignores it, and
it holds only the comments of the shipped store, so an operator can delete it.
`apk upgrade --purge` keeps the store too: apk-tools 3 deletes a changed
conffile with `--purge` only when the file leaves the package. That happens at
a removal, and at a move back to a release before 4.1.2, which does not ship
the store. Do such a move without `--purge`, else every token is lost.

3.3.0 to 4.1.1 shipped no store: their install hook created it, so no package
owned it. At the upgrade from one of them, apk finds the store on disk, keeps it
as it keeps a changed conffile, and the package owns it from then on. Up to
3.2.0, `uapi-token create` made a missing store with mode 0644, and the hook of
3.3.0 to 4.1.1 set it to 0600. The package no longer sets that mode, so on a
store that comes straight from 3.2.0 or earlier, run
`chmod 600 /etc/config/uapi`.

An upgrade from 3.x to 4.x happens on OpenWrt main only. The APK smoke test
upgrades from 3.2.0 on the main snapshot. On 25.12, apk refuses the upgrade as
a whole before it changes a file (see The netifd floor), so the router keeps
3.x, its `/api/v3` mount and its token store.

sysupgrade keeps a conffile that a package ships when it differs from the
shipped file, by the checksum in `/lib/apk/packages/*.conffiles_static`, and it
keeps every file that `/etc/sysupgrade.conf` and `/lib/upgrade/keep.d/*` name.
base-files lists all of `/etc/config/` in `/lib/upgrade/keep.d/base-files`, so a
sysupgrade keeps the store in every case. `tests/unit/package_test.uc` fails
when the package does not install the store with `INSTALL_CONF` or drops it
from `Package/uapi/conffiles`.

Files under `/usr/share/uapi/` are package-owned and freely overwritten by the
upgrade; never add conffile markers to handler or library files there or
upgrades will stop replacing them.

## Release artifacts

Tag-pushed releases produce more than just the APK:

- **APK** at `bin/packages/<arch>/base/uapi-<version>-r<N>.apk` in the SDK.
  `PKGARCH:=all` means a single APK works on every OpenWrt arch.
- **SPDX 2.3 SBOM** at `build/sbom.spdx.json` (via
  `make sbom ROOT=<tree> APK=<apk>`, where `<tree>` is the directory that
  `Package/uapi/install` filled in the SDK,
  `build_dir/target-*/uapi-<version>/.pkgdir/uapi`). Carries every shipped
  file's sha256, package dependencies, and the built APK's verification hash.
- **Multi-arch verification**: CI's `verify-arch-build` matrix cross-compiles
  against `aarch64_generic`, `arm_cortex-a7`, and `mips_24kc` SDKs. It does NOT
  prove arch-neutrality: it compares no digests and has no x86_64 leg to compare
  against. What it hard-fails on is, at an SDK download, `sha256sums` without a
  valid signature of the snapshot key, a tarball that does not match those sums,
  a cross-build that breaks, and a build that yields no `.apk`. See the comment
  on the job itself.
- **Signed tag**: required for the `release-apk` job to run; verified against
  `.github/release-signers.asc`.
- **SDK signing key**: `build/openwrt-snapshot-usign.pub` pins the key that
  signs the checksums of the snapshot SDKs of every target. It pins who built
  the SDK, not its bytes, and the SDK of a release cannot be downloaded again
  after the next snapshot. `docs/release-process.md`, Reproducible builds, says
  what a verifier checks instead.

See `docs/release-process.md` for the full release flow, signed-tag setup, and
pre-tag checklist.
