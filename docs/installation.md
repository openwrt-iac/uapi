# Installation

## Prerequisites

A router running **OpenWrt main**, or the next OpenWrt release cut from it.
uapi 4.x needs a netifd that carries `e97e36f`, and the package says so with
the dependency `netifd>=2026.07.17` (the date of that commit). OpenWrt 25.12
ships `netifd-2026.02.26~cbb83a18-r2`, so apk does not install 4.x there:

- `apk add` of a 4.x APK, and `apk add uapi` from the project feed, print
  `ERROR: unable to select packages: netifd-2026.02.26~cbb83a18-r2: breaks:
  uapi-<version>-r1[netifd>=2026.07.17]` and change nothing. The project feed
  also serves 3.5.0, but apk-tools 3.0.5, the apk of 25.12, does not fall back
  to an older version on its own.
- On 25.12, install with `apk add 'uapi<4'`. The constraint picks 3.5.0 from
  the feed and stays in `/etc/apk/world`, so `apk upgrade` keeps 3.x.
- A 25.12 router that runs 3.x from the feed, with plain `uapi` in
  `/etc/apk/world`, fails `apk upgrade` as a whole with the same error and
  upgrades no package. Run `apk add 'uapi<4'` once. It installs nothing and
  only writes the constraint.

`docs/migration-v3-to-v4.md` says how to move such a router to 4.x.
Pulled-in dependencies are all in OpenWrt's `base` feed: `uhttpd`,
`uhttpd-mod-ucode`, `ucode`, the `ucode-mod-{ubus,uci,fs,digest,log,io}` mods,
and `rpcd-mod-iwinfo` (for the wireless `runtime` block). The package's
`Depends:` makes apk resolve them automatically.

### Align the uhttpd packages first

The feed of an OpenWrt release is rebuilt after the release, and `uhttpd` and
its plugins (`uhttpd-mod-ubus`, `uhttpd-mod-ucode`, `uhttpd-mod-lua`) do not pin
each other's version. `apk add uapi` installs `uhttpd-mod-ucode` from the
current feed and leaves the `uhttpd` of the image in place. When the two come
from different builds, uhttpd does not start, and neither uapi nor LuCI answers.
On 25.12.6, `uhttpd` 2026.08.24 of the image with `uhttpd-mod-ucode` 2026.11.05
of the feed stops at its start with `Unable to open ucode handler`, and `uhttpd`
2026.11.05 with `uhttpd-mod-ubus` 2026.08.24 segfaults on the first LuCI
request. Upgrade the whole family before installing uapi:

```sh
apk update
apk upgrade uhttpd uhttpd-mod-ubus uhttpd-mod-ucode uhttpd-mod-lua
```

`apk upgrade` skips a name that is not installed, so the line fits any router.
When neither uapi nor LuCI answers after the install, look at uhttpd over SSH:

```sh
/etc/init.d/uhttpd status
logread -e uhttpd
```

If it does not run, run the two `apk` commands above, then
`/etc/init.d/uhttpd restart`.

## Install from the OpenWrt feed

On OpenWrt main (snapshots), the packages feed of OpenWrt builds uapi from
`admin/uapi/` of openwrt/packages, which follows `build/openwrt/uapi/` of this
repository. The image already trusts that feed.

Use SSH for the install, the upgrade and the removal of this package, not LuCI.
From LuCI, the restart of uhttpd kills apk before it writes its database, and
an upgrade leaves uhttpd down. openwrt/openwrt#26470 proposes a fix. If that
happened, run `/etc/init.d/uhttpd start` over SSH, then the `apk` command again.

```sh
apk update
apk upgrade uhttpd uhttpd-mod-ubus uhttpd-mod-ucode uhttpd-mod-lua
apk add uapi
```

The install then does what Install from a local .apk below says, but step 2
never waits for apk. `apk upgrade uapi` takes the next version that the feed
carries. OpenWrt 25.12 does not carry uapi in its feed: use the project feed
there.

openwrt/packages takes each release through a pull request, so its feed gets a
release later than the project feed. A router with both feeds installs the
highest version that either one serves.

## Install from a local .apk

Get the package onto the router (any way you like: scp, USB stick, sysupgrade
overlay), then:

```sh
apk add /path/to/uapi-<version>-r1.apk
```

The install then:

1. Runs `/etc/uci-defaults/99-uapi`, which adds `list ucode_prefix
   '/api/v4=/usr/share/uapi/main.uc'` to `uhttpd.main`, and deletes it.
2. Stops uhttpd, clears the runtime state of uapi, and starts uhttpd, so that
   it loads the new code. When LuCI runs the install, this step comes a few
   seconds after apk ends.

The stop and the start run only when uhttpd is enabled, because on OpenWrt a
start also starts a disabled uhttpd, and an operator disables it when another
web server owns the ports. The token store
`/etc/config/uapi` is not the hook's: the package installs it with mode 0600.
The install prints no bootstrap message. See Create the first token below.

Verify:

```sh
curl -k https://localhost/api/v4/healthz
# { "status": "ok", "version": "<version>",
#   "checks": { "ubus": "ok", "uci": "ok",
#               "lock_dir": "ok", "time_sync": "ok" } }
```

## Install from the project feed

The project hosts an apk feed at <https://openwrt-iac.github.io/feed/>. It
serves OpenWrt 25.12, and each release as soon as it is tagged. Packages
are RSA-4096 signed; the public key is served from the feed root at
<https://openwrt-iac.github.io/feed/uapi-feed.pub.pem> and the key source of
truth lives at `openwrt-iac/openwrt-iac.github.io:keys/uapi-feed.pub.pem`. The
feed aggregates stable releases from every repo under the `openwrt-iac` org
(uapi, unbound-uci-ext, ...), so one `apk` repositories line installs any of
them.

```sh
# Trust the feed's signing key (one-time). uclient-fetch ships with OpenWrt;
# curl does not, so a stock router cannot run a curl-based instruction.
uclient-fetch -qO /etc/apk/keys/uapi-feed.pub.pem \
    https://openwrt-iac.github.io/feed/uapi-feed.pub.pem

# Register the feed
echo 'https://openwrt-iac.github.io/feed/packages/all/uapi/packages.adb' \
    > /etc/apk/repositories.d/uapi.list

apk update
apk add uapi
```

To move an existing install to a newer release, `upgrade` rather than `add`:

```sh
apk update
apk upgrade uapi
```

The package installs the token store `/etc/config/uapi` as a conffile. Once the
store holds a token, each upgrade keeps it and leaves the shipped copy beside it
as `/etc/config/uapi.apk-new`, which uci ignores and which you can delete.
Do not pass `--purge` when you go back to a release before 4.1.2. The store
leaves the package, and apk deletes it with every token.

`apk add uapi` does **not** upgrade a package that is already installed. On
apk-tools 3.0.5, as shipped in OpenWrt 25.12.x, it resolves to the installed
version, reinstalls it, and reports `OK`, so an operator who reaches for `add`
sees success and no new version and is likely to conclude the feed is stale.
`apk list uapi` shows what the feed actually offers, marking a newer one
`upgradable from: <installed>`.

This applies to `apk add <name>`, resolving from a repository. `apk add
<file.apk>`, the local-file form at the top of this page, does upgrade: it
installs the version in that file whether or not an older one is present.

The feed carries **stable releases only**. Release candidates (`-rc`, `-alpha`,
`-beta`, `-pre`) are intentionally excluded so that `apk add uapi` and `apk
upgrade uapi` never resolve to a not-yet-ready build. RC APKs land on the GitHub
Release page (marked Pre-release); to install one, download it manually and `apk
add --allow-untrusted /tmp/uapi-<rc>.apk`.

**Installing from a file pins the package, and nothing tells you.** `apk add
<file>.apk` writes a checksum-pinned entry into `/etc/apk/world`, of the form
`uapi><Q1zxo621V...=`, which holds that exact build. `apk upgrade` then silently
leaves uapi alone: no error, no mention in the output, the version simply never
moves. Restore feed tracking with

```sh
apk add uapi        # replaces the pinned world entry with a plain `uapi`
apk upgrade         # now resolves the feed's current release
```

`grep uapi /etc/apk/world` shows which state a box is in: a bare `uapi` tracks
the feed, anything with a `><Q1...` suffix is pinned to one build. This is why a
router that dogfooded an RC keeps reporting the RC long after a stable release
exists.

The feed carries the **current stable release only**: each publish rebuilds the
index from the release that GitHub marks Latest, which is the highest stable
version, so the previous version's APK stops resolving the moment a new one
ships. A fix of an older major, such as a 3.x release after 4.0.0, is on the
GitHub Releases page only and never reaches the feed.
`apk add uapi=<version>-r1` therefore pins an exact build only while that build
is the current one, and a constraint like `apk add 'uapi<3.0.0'` will not find
an older release once it has rolled off.
Older releases stay on the GitHub Releases page permanently, and installing one
from there is the supported way back, subject to the pinning note above.
`CHANGELOG.md` and the GitHub Releases page are the sources of truth for what
the current line is; this page deliberately does not name it, because a version
written here goes stale the moment the next one ships.

## Create the first token

The package ships no token. Create the first one on the router:

```sh
uapi-token create --name <label> --scope '*:rw'
```

The command prints the bearer once. Keep it, then check that it works:

```sh
uclient-fetch -qO - --no-check-certificate \
    --header="Authorization: Bearer <token>" https://127.0.0.1/api/v4/system
```

`docs/tokens.md` gives the scopes and the other commands. The OpenAPI spec is
at `/usr/share/uapi/openapi.json`, and the API serves it at
`GET /api/v4/openapi.json`.

## TLS

uapi inherits TLS from the `main` uhttpd instance. By default OpenWrt ships a
self-signed certificate (regenerated at first boot via `px5g`); browsers and
curl complain, and over a real network this is **not adequate**. Two
well-trodden options on OpenWrt:

- **`acme.sh` + `luci-app-acme`**: ACME (Let's Encrypt) on the router itself.
  Requires the router to be reachable from the internet on port 80 (or DNS-01
  challenge support).
- **Front the API with a reverse proxy** holding a real certificate (nginx,
  Caddy, traefik) on a different machine. Useful when the router lives behind
  double-NAT.

### Mutual TLS (client certificate auth)

`uhttpd` supports verifying client certificates if you set `option
tls_client_cert_file` (path to a CA cert in PEM form) and `option
tls_require_client_cert '1'` on the listener:

```sh
uci set uhttpd.main.tls_client_cert_file='/etc/uapi/clients-ca.pem'
uci set uhttpd.main.tls_require_client_cert='1'
uci commit uhttpd
/etc/init.d/uhttpd restart
```

After that, every request must present a certificate signed by the CA at
`/etc/uapi/clients-ca.pem`. Combine this with a bearer-token scoped to read-only
and you have two-factor service-account auth: the cert proves the caller is
approved infrastructure; the token proves what scope it is allowed to exercise.
uapi does not look at the client certificate fields itself; uhttpd terminates
and validates them.

uapi enforces TLS by default for any request whose `REMOTE_ADDR` is not
loopback:

```
HTTP/1.1 403 Forbidden
{ "code": "tls_required", ... }
```

To bypass during testing on a closed network, create the marker file:

```sh
touch /etc/uapi.insecure
```

That **is** a security hole; don't leave it on a production router.

## Multiple uhttpd instances

The package wires only the `uhttpd.main` instance. If you run additional
instances (e.g. a separate admin port), add the prefix manually:

```sh
uci add_list uhttpd.<instance>.ucode_prefix='/api/v4=/usr/share/uapi/main.uc'
uci commit uhttpd
/etc/init.d/uhttpd reload
```

## Removal

```sh
apk del uapi
```

The pre-remove hook removes the `ucode_prefix` entry from `uhttpd.main` and
reloads uhttpd if it is enabled. `apk del` keeps `/etc/config/uapi` (the token
store) once it holds a token, and `apk del --purge` deletes it. A sysupgrade
keeps a store that apk kept, also after a removal, because base-files lists all
of `/etc/config/` in `/lib/upgrade/keep.d/base-files`. To wipe the tokens:
`apk del --purge uapi`, or `rm /etc/config/uapi` after the removal.
