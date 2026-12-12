# Non-uci state: what uapi covers and what it doesn't

uapi's design contract is "uci is the source of truth". Almost every resource
translates HTTP REST verbs into `uci_set` / `uci_commit` followed by a daemon
reload. That model covers most of OpenWrt's configuration surface, but not all
of it. This document inventories the small set of state that lives outside uci,
in two categories:

1. **In-scope, non-uci resources.** Things uapi exposes anyway, with
   deliberately documented deviations from the standard transaction recipe.
2. **Out-of-scope state.** Things uapi explicitly does NOT cover, with the
   recommended out-of-band path for each.

The bar for adding to category 1 is high. New non-uci resources should justify
themselves against three questions: is the underlying daemon's uci surface
genuinely missing this? would the right long-term fix be to add a uci option
upstream rather than carry workaround state in uapi? does the resource fit a
curated CRUD shape, or is it a one-shot action better handled by an operator
tool?

## In-scope non-uci resources

| Resource | Source of truth | Lock | Reload | Notes |
|---|---|---|---|---|
| `packages/installed` | apk DB (`apk add`/`del` shell-out) | `with_lock` on global | none | postinst runs as root; package's responsibility to wire its own uci/init scripts |
| `packages/feeds` | `/etc/apk/repositories.d/*.list` + `apk update` | `with_lock` on global | none | url-validated, name-validated |
| `dhcp/leases` | `/tmp/dhcp.leases` (v4), `ubus call dhcp ipv6leases` of odhcpd (v6, via `?family=v6`) | none (read-only) | n/a | dnsmasq IPv4 and odhcpd IPv6 leases |
| `network/wireguard_kernel_peers` | `wg show <iface> dump` (parse) | none (read-only) | n/a | kernel wg peers that no uci section claims |
| `system/password` | `/bin/busybox passwd <user>` (stdin pipe) | `with_lock` on global | none | write-only; audit logs token+user, never the password |
| `system/authorized_keys` | `/etc/dropbear/authorized_keys` (mode 0600) | `with_lock` on global for writes; reads lock-free | none | dropbear re-reads the file per connection |
| `system/cron_jobs` | `/etc/crontabs/root` (mode 0600) | `with_lock` on global for writes; reads lock-free | `cron` | one entry per line; other lines stay byte for byte |

Each entry below expands on its lock semantics, audit shape, the file/process it
touches, and why the standard uci-transaction recipe doesn't apply.

Adding a non-uci resource means adding a row above. The bar is high: prefer
driving the underlying daemon's uci surface if the option exists, or upstreaming
the option to OpenWrt uci if it doesn't, before adding non-uci state to uapi.
Each item that it answers holds `runtime`, `{}` when it reads no live state, and
its schema requires it (#322). `make_collection` adds `{}` to each item of a
read-only collection, and a writable one puts it in its item view.

### `packages/installed`

- **Source of truth.** The apk database. Reads enumerate via `apk info`
  (apk-tools 3.x returns nothing for `--installed`); writes shell out to `apk
  add <name>` and `apk del <name>` via `fs.popen`. A single package's version
  comes from `apk query --from installed --format json`, because the
  `<name>-<version>` line of `apk info` cannot be split right for a name that
  ends in a dash and digits.
- **Index refresh.** `apk add` refreshes a feed index only when its cached copy
  is older than 4 hours, or missing, as after a reboot (the cache is under
  `/var/cache/apk`, on tmpfs). Inside that window a feed can rebuild a package
  in place (`-r2` to `-r3`) and drop the old file, so the cached index names a
  download that 404s, or it can add a package the cached index does not list.
  When `apk add` fails, uapi runs `apk update` and tries `apk add` once more,
  and the second result is the one reported. The retry runs even when `apk
  update` fails, because it exits with the number of feeds it could not refresh:
  one unreachable feed makes it fail after it has refreshed all the others. A
  refresh that uapi killed at its bound skips the retry: the feed that held it
  is still stale, so the retry would wait on it as long again. A successful
  install costs nothing extra. A failure that a refresh cannot fix, such as a
  bad name, pays for one refresh before it is reported. Read-only apk commands
  (`apk search`, `apk fetch`, any `--simulate`) never refresh, so they can show
  a stale index that `apk add` would refresh.
- **Time bound.** apk gives up on a fetch that makes no progress after 60 s by
  default, which is also when uhttpd kills a request. One feed that did not
  answer then left the client with no answer, and the apk that ran on kept its
  database lock, so the next apk write answered 500. uapi passes
  `reload_budget_s` of `config limits` (20 s unless set) to `apk add`, `apk del`
  and `apk update` as `--timeout`, and kills `apk update` when it runs longer
  than that. A kill frees the apk lock, which apk opens with `O_CLOEXEC`, and
  keeps the previous index, which apk replaces through a temporary file. uapi
  does not kill `apk add` or `apk del`, because a kill in the middle of an
  install leaves a package half done. Their time stays unbounded: each stale
  index and each package is a fetch that can stall for up to the bound, a name
  lookup takes as long as the resolver allows, and the scripts of a package run
  as long as they run. GNU wget, which `wget-ssl` or `wget-nossl` puts in place
  of `uclient-fetch`, tries a fetch that times out up to 20 times, so
  `--timeout` then bounds each try only.
- **Lock.** `transaction.with_lock` on `/var/lock/uapi.lock`. apk has its own DB
  lock; the uapi flock serialises concurrent uapi requests so they don't race
  apk-vs-apk and surface as nondeterministic `5xx`s. Contention returns `423
  locked` with `Retry-After: 1`.
- **Reload.** None at the uapi layer. Each package's postinst runs as root and
  is responsible for wiring whatever the package installs (uci defaults, init
  scripts, etc.).
- **Validation.** Package name must match `^[A-Za-z0-9_+][A-Za-z0-9_+.-]*$`.
  Names starting with `-` or `.` are rejected to prevent apk-flag injection
  (`--allow-untrusted`, `--repository=...`); the shell-out also uses `apk add --
  <name>` as a defense-in-depth separator.
- **Audit.** On failure, the `internal_error` carries the message `apk add
  failed (exit N)` and the output of apk in `command_output`. Syslog gets only
  the action, the name and the exit code (`uapi-pkg-failure <request_id>
  action=install name=... exit=<n>`). The output holds what the scripts of a
  package print, which can be any value, and syslog can go off-box. A token
  that can install a package already has root, so its client can read it.
- **Why not uci.** apk's installed-package set is a runtime database
  (`/var/lib/apk/...`), not a uci config. The right place to drive it is apk
  itself.

### `packages/feeds`

- **Source of truth.** Files under `/etc/apk/repositories.d/*.list`.
- **Lock.** Same as `packages/installed`. After every write, `apk update` is
  invoked so the new feed is immediately available.
- **Reload.** None; `apk update` IS the reload. It runs under the time bound of
  `packages/installed`, and the feed file stays written when it fails. A
  create reports the result in `update_status`: `ok`, `apk update failed (exit
  N)`, or `apk update did not finish within N s and was killed`. When it is not
  `ok`, `update_output` holds the lines that apk printed and that name no URL
  or only the new feed, and syslog gets only the exit code. apk prints the URL
  of every feed, with a token in its path or query, and a feed read gives only
  the first line of a feed file. A remove answers 204 whatever `apk update`
  returns.
- **Validation.** Feed name must match `^[A-Za-z0-9_][A-Za-z0-9_.-]*$` (no
  leading dot, no leading dash). URL must be `http://` or `https://`. `file://`
  and other schemes are rejected.
- **Why not uci.** apk reads `/etc/apk/repositories.d/` directly. There is no
  uci wrapper for it upstream.

### `dhcp/leases` (read-only)

- **Source of truth.** `/tmp/dhcp.leases` (the dnsmasq lease dump) for IPv4.
  `?family=v6` reads the IPv6 leases of odhcpd, see below (merged in v4, #320).
- **Lock.** None; reads only.
- **Format.** Space-separated lines `<expires_at> <mac> <ip> <hostname>
  <client id>`. dnsmasq writes `*` for a missing host name or client id, and
  each reads null. A client id reads as `duid`. dnsmasq writes 0 for a lease
  that does not expire, and `expires_at` reads null for it, as for an IPv6
  lease and as rpcd-mod-luci reads it.
- **Why not uci.** Active leases are runtime state, by definition not in
  `/etc/config/`.

### `dhcp/leases?family=v6` (read-only)

- **Source of truth.** `ubus call dhcp ipv6leases` of odhcpd, as rpcd-mod-luci
  reads it for LuCI since f6eea3082e. odhcpd can change or drop its lease file,
  and writes it from a timer, up to one second after a change. When odhcpd does
  not run, the list is empty.
- **Lock.** None; reads only.
- **Format.** odhcpd gives the leases of each interface on which it serves
  DHCPv6. It keys them by the device, as in OpenWrt 25.12, or by the uci
  interface with the device inside, since openwrt/odhcpd d81c530c, which OpenWrt
  main took on 2026-12-05. The read takes both, and gives the device as
  `interface`. An address that two interfaces on one device both give reads
  once, since `ip` is the id. Each lease has an `ipv6-addr` list for an address
  lease (`IA_NA`) and an `ipv6-prefix` list for a delegated prefix (`IA_PD`).
  The read keeps the leases with the flag `bound`, as LuCI and the lease file
  do, and gives one entry for each address or prefix. As in LuCI, the list also
  holds the addresses that hosts registered with odhcpd (RFC 9686, flag
  `self-generated`), as `IA_NA` with `iaid` `0`, since such an entry has no
  identity association. `self_generated` is true for them, as rpcd-mod-luci
  marks them since 08e411711b, and false for a lease. Each one has the end of
  its own `valid-lifetime` as `expires_at`, because the `valid` of the entry is
  the longest lifetime of all addresses of the host. They have the name that
  odhcpd picks as `hostname`: the name of its static lease, the name that the
  host sent, the name of its DHCPv4 lease, or `dyn-` and the DUID in hex. A
  lease that odhcpd takes back (flag `removing`) stays in the list until the
  client answers or odhcpd stops sending it Reconfigure messages.
  `prefix_length` is null for an address. `iaid` is the hex of the number, as
  the lease file wrote it. For a lease, `expires_at` is the time of the read
  plus `valid`, or null for 4294967295. `hostname` is the name that the client
  sent, null for the empty one, with a control byte, the backslash and each byte
  that is not part of valid UTF-8 escaped as `\xNN` in lowercase hex, as
  rpcd-mod-luci escapes it, so the JSON stays valid. The v4 read escapes the
  hostnames of dnsmasq the same way. `interface` is the device that odhcpd
  names, for example `br-lan`. `dhcp/servers` counts the leases of its
  interface, a lease of several addresses once, through the `l3_device` that
  netifd reports for it. A registered address is not a lease that odhcpd
  assigned, and does not count. Two uci interfaces on one device count each
  other's leases.
- **Pagination.** The cursor of a page is the `ip` of its last entry, for the
  IPv4 leases too: dnsmasq can hold two leases for one MAC, and holds one lease
  for each address. The `Link` to the next page keeps the `family`.
- **Why not uci.** Same as the IPv4 leases; runtime state.

### `network/wireguard_kernel_peers` (read-only)

- **Source of truth.** The kernel, read with one `wg show <interface> dump` per
  up interface whose uci section has proto=wireguard. The dump is cached on the
  connection for the request, so a read of `network/wireguard_peers` and a read
  of this collection in one request share it. An interface that netifd does not
  report up holds no peer and lists nothing. An up interface whose `wg show`
  fails, or prints a dump in a shape that uapi does not read, lists nothing too,
  and the response names it in `X-Kernel-Unread`, so that a failed read never
  looks like a kernel that holds no drift.
- **Lock.** None; reads only. The `wg show` runs outside every transaction, as
  the `runtime` read does.
- **Claim check.** A peer is listed when no section of `wireguard_<interface>`
  claims its key. The key is read as wg reads the stored `public_key`, the later
  `PublicKey=` lines of one value included. A disabled section claims too: the
  `runtime` of a disabled section already reports a peer that the kernel holds
  under its key, so listing it would report the drift twice.
- **Why not uci.** A peer that only the kernel holds is runtime state: a hand
  `wg set` added it, or a failed apply left it behind. Before this collection it
  was the only wireguard state that no read showed, because the `runtime` of
  `network/wireguard_peers` annotates each section and lists nothing on its own.

### `system/password` (write-only)

- **Source of truth.** `/etc/shadow`, via `passwd(1)`.
- **Lock.** `transaction.with_lock`.
- **Mechanism.** Shells out to `/bin/busybox passwd <user>` and pipes
  `<pw>\n<pw>\n` through stdin (the same recipe LuCI uses for its "Router
  Password" page).
- **Validation.** `user` must match `^(root|[a-z][a-z0-9_-]*)$`. `password` must
  be at least 8 characters. A user that `/etc/passwd` does not hold answers
  `422 conflict` on `user`, and passwd does not run. busybox passwd finds the
  user with `getpwnam` and exits 1 for an unknown one. `/etc/shadow` need not
  hold the user: passwd then writes the hash into `/etc/passwd`. LuCI does no
  such check, but its page only sets the password of `root`.
- **Audit.** Successful sets emit `uapi-passwd-set <request_id> user="..."`.
  Failures emit `uapi-passwd-failure <request_id> user="..." exit=<n>`. The
  password VALUE is never logged.
- **HTTP shape.** `POST /api/v4/system/password` returns `204`. There is no
  `GET` (password hashes don't leak through the API at all).
- **Why not uci.** OpenWrt has no uci wrapper for local user credentials.
  Cloud-init / image-bake (uci-defaults dropping a `passwd -d root` line, etc.)
  is the alternative for purely offline provisioning.

### `system/authorized_keys`

- **Source of truth.** `/etc/dropbear/authorized_keys` (mode 0600).
- **Lock.** `transaction.with_lock` for writes; reads are lock-free.
- **Mechanism.** Direct file I/O. dropbear re-reads the file on every connection
  so no reload is needed. A file that exists but cannot be read fails the
  request with `500`: reading it as empty would let an add or a remove rewrite
  it with only its own keys, and lock root out of SSH.
- **Validation.** Server-side parse of each key line as `<type> <base64-blob>
  [comment]`. Allowed types: `ssh-rsa`, `ssh-ed25519`,
  `ecdsa-sha2-nistp{256,384,521}`, `sk-ssh-ed25519@openssh.com`,
  `sk-ecdsa-sha2-nistp256@openssh.com`. Options blocks (`command="..."`,
  `no-pty`, etc.) before the key type are stripped from the canonical form.
- **Stable id.** The first 12 hex characters of the blob's sha256, matching
  `^[a-f0-9]{12}$`. Same key always gets the same id, idempotent across re-adds.
- **HTTP shape.** `GET` lists; `POST` adds one; `PUT` replaces wholesale
  (dedup); `DELETE /<id>` removes one.
- **Why not uci.** OpenWrt has no uci wrapper for SSH authorized keys. LuCI also
  writes the file directly via its rpcd `fs` plugin.

### `system/cron_jobs`

- **Source of truth.** `/etc/crontabs/root`, read by busybox crond. Other users'
  crontabs are out of scope.
- **Lock.** `transaction.with_lock` for writes. Reads are lock-free.
- **Mechanism.** The write reads the file, adds or removes its own line, and
  puts the result in place with the same 0600 temp-file-and-rename as
  `authorized_keys`. Every other line stays byte for byte: entries from
  packages, comments, and `MAILTO=`, `SHELL=` and `PATH=` lines. An appended
  entry goes at the end, so an environment line earlier in the file applies to
  it. A crontab that exists but cannot be read fails the request with `500`,
  because treating it as empty would let the write replace every line in it.
- **Line continuation.** crond joins a line that ends in `\` with the next one,
  and drops the backslash, before it looks for `#`. Measured on the device:
  `touch /tmp/c1 \` followed by `/tmp/c2` ran `touch /tmp/c1 /tmp/c2`, and a
  comment that ends in `\` hid the entry below it. uapi reads the file in the
  same groups. A delete removes every physical line of its entry, and an append
  after a trailing backslash first adds a blank line, which ends the
  continuation without changing what crond reads for the line before.
- **Reload.** `/etc/init.d/cron reload`. The init script registers each crontab
  with procd as a watched file, so the reload restarts crond only when the
  content changed. It is also what starts crond on a stock image: there is no
  crontab there, and the init script does not start crond while `/etc/crontabs/`
  is empty. A failed reload puts the old file back and reloads again, and the
  request answers `reload_failed_restored` or `reload_failed_unrecovered`, as a
  curated write does. uapi waits for the reload and the one of the restore for
  20 s in all, as for a curated write, and does not kill them: a reload still
  running then keeps the new file, and the write answers 200 with
  `X-Reload-Status: unverified`, which a cron write carries in that case only, a
  syslog warning `uapi-cron-reload-unverified` whose `note` names the reload,
  and `crond_running` as procd reports it at that moment. Removing the last
  entry leaves an empty file, so crond keeps running with nothing to do.
- **Effect.** `runtime.crond_running` asks procd whether crond runs, on every
  read and after every write, delete included. The reload exit status cannot
  tell: with an invalid `system.cronloglevel` the init script prints "validation
  failed", exits 0, and procd stops crond. A write in that state answers 200
  with `crond_running: false`. uapi does not know whether a job ran, and does
  not claim to.
- **Reads list what crond runs.** A line is parsed the way busybox crond reads
  it on OpenWrt: continuations are joined, `#` ends the line wherever it
  appears, environment lines and lines short of five fields plus a command are
  skipped, and field spacing collapses. A line from another writer therefore
  shows up as crond sees it, which is not always how it looks. Where its
  schedule is one crond misreads, such as minute `75` or weekday `7`, the entry
  says so with `runtime.runs_as_written: false`.
- **Validation.** Writes accept only what crond runs as written, and refuse an
  undeclared body field with `unknown_field`. busybox crond does not refuse a
  bad field: it logs a parse error and keeps the line with a half-filled
  schedule, so minute `75` runs every minute and weekday `7` runs every day. The
  schedule is five fields separated by single spaces, each a list of values,
  ranges (wrapping ones such as `22-2` included) and `*`, with a `/step` after
  `*` or a range. Ranges: minute 0-59, hour 0-23, day 1-31, month 1-12 or
  `jan`-`dec`, weekday 0-6 or `sun`-`sat`. Refused, each for a reason crond
  gives:
  - `@daily`, `@reboot` and the other special schedules. OpenWrt builds busybox
    without `FEATURE_CROND_SPECIAL_TIMES`: crond skips a short `@daily` line and
    misreads a long one.
  - A step on a single value. busybox reads `5/10` as 5 alone, and other crons
    read it as `5-59/10` or refuse it.
  - `*/N` in the day field. busybox fills `*` for days from day 0, so `*/2` runs
    on days 2 to 30 where other crons run on days 1 to 31, and it ORs such a day
    with a restricted weekday where other crons AND them. `1-31/N` means the
    same everywhere.
  - `#` in the command. crond cuts the line there: `touch /tmp/a#b` runs `touch
    /tmp/a`.
  - A command that ends in `\`, which joins the next line into it.
  - Control characters in the command, and whitespace at either end, which crond
    strips.
- **`%`.** busybox crond gives it no special meaning, so it passes through to
  the shell unchanged.
- **Stable id.** The first 12 hex characters of `sha256("<schedule>
  <command>")`. A change to either field gives a new id, so an update is a
  delete plus a create. Identical lines share an id: a read lists them once, and
  a delete removes them all.
- **HTTP shape.** `GET` lists, `POST` adds one, and `DELETE /<id>` removes one
  and answers `200` with the removed entry and crond's state after the reload.
  There is no `PUT` for the whole file, although that is how LuCI edits it (one
  textarea, saved whole). Packages write to the same file: `acme` adds `0 0 * *
  * /etc/init.d/acme renew` each time it starts, and `safe-search` and
  `wg-installer` add their own lines. A client that owned the whole file would
  delete those lines, and the packages would add them back on their next start.
- **Read exposure.** A read returns every command in full, to any token with
  `system:cron_jobs:ro` or a scope above it, `*:ro` included. A command can
  carry a credential, so keep secrets in a 0600 file that the command reads. The
  command stays readable because a client cannot adopt or compare an entry it
  cannot see.
- **Audit.** A create emits `uapi-cron-job-add <request_id> id=<id>`, which ties
  the generic write line to the entry it made. The command is not logged, since
  commands can carry credentials.
- **Why not uci.** OpenWrt has no uci surface for cron entries. The only cron
  option in uci is `system.cronloglevel`, and busybox crond reads only crontab
  files. LuCI writes the file directly too.

## Out-of-scope state

The following items are real configuration concerns that uapi deliberately does
NOT cover. For each, the recommended out-of-band path is listed. An IaC
orchestrator typically wires these once at image-bake time (cloud-init /
`/etc/uci-defaults/`) rather than reaching for them on every reconcile.

### Serial console / inittab

- **Why excluded.** `/etc/inittab` is not uci.
- **Recommended path.** Bake the inittab edit into the image, or scp the desired
  `/etc/inittab` at first boot.

### Wake-on-LAN packets

- **Why excluded.** WoL is a runtime action (send a magic packet), not state.
- **Recommended path.** Install `etherwake` via `packages/installed` and run it
  from a script over SSH or via a separate orchestration tool. The MAC +
  interface map is operator memory.

### Certificate regeneration via `px5g_x509`

- **Why excluded.** `uhttpd/certs` curates the px5g cert-generation PARAMETERS
  (days, bits, CN, etc.), but the actual one-shot regeneration is an action. uci
  doesn't model it.
- **Recommended path.** Run `px5g_x509` (or `acme.sh` / `luci-app-acme` for real
  certs) out-of-band. For production, an ACME workflow keyed off a `cron` or
  systemd timer is the standard approach.

### FreeBSD `sysctl` tunables from an OPNsense-style migration

- **Why excluded.** They don't map to OpenWrt's Linux kernel.
- **Recommended path.** Identify the Linux equivalent (typically a `sysctl`
  parameter) and drop it into `/etc/sysctl.d/` at image-bake time.

### RRD / NetFlow history

- **Why excluded.** Historical timeseries data is not uci-state. uapi exposes
  `vnstat/config` (including its `interfaces` list) for configuring the
  collector; the database itself stays where vnstat puts it.

## When you find a new gap

If your real-world configuration needs something uapi can't currently express,
the first question to ask is: does the underlying OpenWrt package expose this
via uci? If yes, the curated resource is undercurated; file an issue. If no, the
right fix is usually to upstream a uci option, not to add another non-uci
resource to uapi.

If, after weighing those, a new non-uci resource really IS the right answer, it
needs to ship together with:

- A row in the registry table at the top of this document.
- A subsection in this doc describing source-of-truth, lock semantics, audit
  shape, validation, and the "why not uci" rationale.
- Integration test coverage of the read AND write paths.
- A scope-tree entry (`<domain>:<resource>:rw` / `:ro`).
- An explicit security review of the shell-out / file-write surface.
