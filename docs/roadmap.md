# Roadmap

Things deliberately not yet shipped. Each entry says why and what shape the
change would take. Update this file when an item moves between sections.

## Shipped

The section of each release in `CHANGELOG.md` is the full record.

- [4.2.0][r420]: every option of the stock firewall rules, masquerading, log and
  schedule fields of the firewall, router advertisement and DHCPv6 settings, DNS
  settings of dnsmasq, 802.11k/v/w, and `leasedir` of odhcpd.
- [4.1.0][r410]: `dhcp/domains` and `dhcp/cnames`, the output of apk and the
  cause of a failed reload kept for the writer and out of syslog.
- [4.0.0][r400]: the `/api/v4` mount, reads that follow the daemons, the
  endpoints of uapi under `/uapi/`.
- [3.5.0][r350]: interrupted writes in diagnostics, request bounds in uci.
- [3.4.0][r340]: the v4 program announced in the spec and the deprecations log.
- [3.3.0][r330]: the kernel view of WireGuard peers, bounded body reads.
- [3.2.0][r320]: reads follow the daemons, and a write they refuse answers 422.
- [3.1.0][r310]: `system/cron_jobs` and `dhcp/hosts.match_tag`.
- [3.0.0][r300]: the removals that 2.5.0 announced, and the `/api/v3` mount.
- [2.5.0][r250]: kernel-apply headers, `disabled` on network resources.
- [2.0.0][r200]: the 35-item consolidation behind the v2 major.
- [1.2.0][r120]: ETags, the schema type check and the per-package locks.

[r420]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#420---2027-01-01
[r410]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#410---2026-12-01
[r400]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#400---2026-11-23
[r350]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#350---2026-11-21
[r340]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#340---2026-11-04
[r330]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#330---2026-11-03
[r320]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#320---2026-10-29
[r310]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#310---2026-10-11
[r300]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#300---2026-08-13
[r250]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#250---2026-08-09
[r200]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#200---2026-06-04
[r120]: https://github.com/openwrt-iac/uapi/blob/main/CHANGELOG.md#120---2026-06-01

## Features (additive, future minor bumps in 4.x)

- **Upstream: one unresolvable peer endpoint should not take a tunnel down.**
  Filed as
  [openwrt/openwrt#24511](https://github.com/openwrt/openwrt/issues/24511), and
  fixed on OpenWrt main by ecd9120f04 (2026-11-18). `wg syncconf` is all or
  nothing and the proto handler escalates any failure to `proto_setup_failed`,
  so a peer whose endpoint hostname does not resolve stopped the interface
  coming up at all, healthy peers included. Measured: `up=false`, zero peers,
  no addresses, netifd retrying and giving up. The ucode handler of main now
  leaves out the endpoint, preshared key or keepalive line that wg would
  refuse, and the peer of a key that is not a WireGuard key, so the other peers
  come up. An allowed IP that wg refuses still takes the tunnel down, and so
  does an endpoint host of digits and dots that inet_aton does not read, such
  as `10.0.0.256`, which the handler gives wg as an address with no lookup. A
  write refuses such a host. A write to an interface that a peer from another
  writer keeps down keeps its commit and answers `X-Kernel-Status: blocked`,
  with the peer in `X-Kernel-Blocked`.

  25.12, which 4.x does not support, keeps `wireguard.sh`, where the half that
  matters to 3.x remains: the `wg set` apply protects the *write*, not the
  *boot*. A peer whose endpoint resolves when written and stops resolving later
  sits in uci, and the next reboot runs it through the proto handler and drops
  the tunnel. No amount of local code fixes that, because the platform owns the
  boot path.

  The **peer change detection** half needs nothing from us. It was reported
  twice, on the devel list in 2023 and as
  [netifd#66](https://github.com/openwrt/netifd/pull/66) in 2026, and neither
  landed in that form; it is instead solved in master by the ucode proto rewrite
  (`package/network/utils/wireguard-tools/files/wireguard.uc`), whose `config`
  function loads peers so the framework's change detection covers them. That
  rewrite also fixed route metrics
  ([#23199](https://github.com/openwrt/openwrt/issues/23199)) but left
  `proto.setup_failed()` exactly as it was.

  Neither outcome retires `src/lib/wg.uc`. Even with both fixed, a netifd-driven
  apply stays asynchronous, so uapi still could not report whether a write
  reached the kernel, which is what the transaction contract needs. Retiring the
  local code would take netifd applying peer deltas synchronously, which is not
  on anyone's roadmap.

- **Upstream: uhttpd serves its request queue last-in first-out.** When every
  `max_requests` handler slot is taken, uhttpd queues a new request and serves
  the
  newest queued one first, so a client that keeps the slots busy keeps the
  earliest
  queued request waiting the longest, and it needs no token to do so. uapi's 10
  s body
  deadline frees its own slots, but the order of the queue is uhttpd's and no
  ucode
  handler can change it. Found while measuring the body reads of
  [#296](https://github.com/openwrt-iac/uapi/pull/296) and
  [#299](https://github.com/openwrt-iac/uapi/pull/299) on uhttpd 2025.10.03. A
  fix
  belongs to uhttpd, and this is recorded so the question is not re-opened as
  uapi work.

- **Upstream: luci-base reads a request body with no deadline.** LuCI's ucode
  runtime
  reads a POST body with `uhttpd.recv` on the same blocking pipe as uapi and
  sets no
  deadline (`modules/luci-base/ucode/uhttpd.uc`, `luci.http`), so a body that
  stalls
  holds one of the shared `max_requests` slots until the script timeout of
  uhttpd, the
  login included. uapi bounds its own bodies
  ([#299](https://github.com/openwrt-iac/uapi/pull/299)). LuCI's requests share
  the same
  slots and keep their behavior. A fix belongs to luci-base, and this is
  recorded so the
  question is not re-opened as uapi work.

- **Standalone confirm arm, `POST /uapi/confirm`
  ([#324](https://github.com/openwrt-iac/uapi/issues/324)).** Additive, so a
  4.x minor can ship it. It waits for a consumer that asks for it.
  `docs/commit-confirm.md` holds the design, the authz model and the reasons
  for the wait.
- **Webhooks / change notifications.** Push notification to a configured
  URL after a successful write. Needs reliable retry + dead-letter queue;
  likely needs a sidecar. Defer until there's a concrete subscriber.
- **Server-Sent Events / streaming.** Long-lived connections for log
  streaming or change feeds. Fundamentally incompatible with the
  fork-per-request model. Punt.
- **Per-field RBAC.** Granular write permissions like "can edit MTU but not
  IP on `network/interfaces`". Scope-level is enough today, and this is
  enterprise creep. Don't add until requested by a real deployment.
- **Content-Type negotiation (YAML, msgpack).** Single-content-type
  (`application/json`) is correct for IaC. Defer indefinitely.
- **CORS.** Admin UI is LuCI; no browser-direct use case for uapi.
- **More resources.** Curation completeness rule in `docs/adding-a-resource.md`:
  add when a
  typical real configuration sets options the curated layer doesn't
  surface.

## Install the deferred packages in CI

Partly done in 2.5.0. lldpd and vnstat2 are installed by `install_uapi`'s
bootstrap, about
560 KiB together, so `lldpd/config` and `vnstat/config` are exercised by
`tests/integration/49_daemon_gated_resources_test.sh` and included in the
stock-config
round-trip. The install sits in the bootstrap rather than inside a test, which
is what avoids
the QEMU SLIRP failure that cost hours of CI when it was tried inline.

Still outside the image, so still unexercised: snmpd, mwan3, sqm, usteer,
prometheus-node-exporter-lua and the openvpn handler, whose uci storage
`53_interface_proto_scope_test.sh` checks without it. unbound is installed by
`40_unbound_uci_ext_test.sh`
but only while that test runs, which is not a guarantee another test can lean
on.

The cost of leaving it is measurable rather than theoretical:
`vnstat/interfaces` modelled a
section type vnstat never reads and shipped that way, because a resource for an
uninstalled
package is never exercised against real configuration, so a wrong section type
is
indistinguishable from a right one.

## Hardening (next, no new wire surface)

- **Decide whether the perf bench should gate, and on what.** It measures
  per-endpoint p99 on every CI run and gates nothing: the comparison in
  `tests/bench/ci_bench.sh` runs only against a committed `bench/baseline.json`,
  which has never existed, so any size of latency regression has always shipped
  green. The naive fix is to commit a baseline, and it is probably wrong: a p99
  recorded on one GitHub runner class says little on another, so a percentage
  threshold would flake instead of catching anything, and a flaky gate gets
  ignored and then removed. The options worth weighing are an absolute ceiling
  loose enough to survive runner variance while still catching an order-of-
  magnitude regression, or leaving it as measurement and reading the numbers at
  release time. Deciding needs a few runs' worth of variance data across
  runners,
  which nobody has gathered. Until then the tree says measurement, not gate.

- **A request that uhttpd kills after its commit still leaves the write half
  done.** uhttpd
  sends `SIGKILL` to the request process, and to no other, when the client
  closes the
  connection before the response and when `script_timeout` runs out (60 s unless
  set). A
  Terraform interrupt or a client-side timeout does the first. No ucode code
  runs after a
  `SIGKILL`. `transaction()` commits, then reloads, runs the stay-up watch and
  the kernel
  apply, and after a failure restores the snapshot and reloads again, all in
  that process.
  A kill after the commit leaves uci with the new config, runs no check and no
  restore, and
  answers nothing. The reload that the request started runs on, and since the
  lock fds
  close on exec the kill also releases the lock, so the next write can commit
  and reload
  beside it. `multi_transaction()` and the crontab apply in `crontab.uc` have
  the same
  shape. The steps after the commit are not short: the reloads, which uapi waits
  for up to
  20 s in all, the stay-up watch, which waits up to 2 s and again on a restore,
  and the kernel
  apply.
  The write journal reports such a write in `GET /uapi/diagnostics` since
  3.5.0. It does not finish or restore the write: one request may not undo a
  write that is not its own, because the scopes of the request that started the
  write are the only authority over what its revert may touch. Nothing inside
  the request can close the rest, so it needs a design change. The shapes left,
  none chosen:
  - The steps after the commit in a process that uhttpd does not kill. That is
    work that
    outlives the request, which `docs/concurrency.md` rules out, and the client
    still gets
    no answer.
  - A change to uhttpd to send `SIGTERM` and wait before `SIGKILL`, so that a
    request can ignore it with ucode's `signal()` until its recipe ends.
    openwrt/uhttpd#48 proposes it, and
    [#488](https://github.com/openwrt-iac/uapi/issues/488) holds the uapi side.
    The wait bounds how long a recipe may take.
  The details are under Open findings in `docs/lock-state-audit.md`.

- **The restore after a failed reload leaves a package that another writer
  committed to during
  the reload, and the operator repairs it.** LuCI and a shell take no uapi lock,
  so they can commit
  to the package while its daemons reload, into the file that the request
  committed. The restore
  wrote back the snapshot from before both, so it undid that commit too. It now
  compares the file
  with what the request committed, under libuci's flock, leaves a file that
  differs as it is, and
  answers `reload_failed_unrecovered` with the package named in `restore_error`.
  The package then
  keeps the write that the daemon refused beside the other commit. A commit that
  libuci renames
  between the comparison and the rename of the restore is still undone, and so
  is one between the
  rename of the request's own commit and the read of the file that follows it.
  Two ways to recover
  such a package without the operator were not chosen:
  - Undo only the writes of the request: load the file as it is, set back what
    the request wrote
    and commit through libuci. That needs a rule for an option that both wrote,
    puts a section that
    a DELETE removed back at the end of the package with a new name when it was
    anonymous, drops
    the comments of the file, and gives up the check of its own write that the
    restore makes,
    because libuci does not check its write.
  - Hold libuci's flock from the commit to the end of the restore: libuci's own
    load and commit in
    the request would wait on that lock, LuCI would wait for the whole reload,
    and libuci releases
    its flock before its rename anyway.

- **Reporting-surface consumption is the provider's.** `X-Kernel-Status`,
  `management_path` and `?validate=1` are all emitted and documented here, and
  `terraform-provider-uapi` consumes none of them. That is the provider's call,
  not a gap
  in this repo, and it is recorded here only so the question is not re-opened as
  uapi
  work.

- **The idempotent retry of a POST that lost its answer is the provider's.**
  uhttpd can
  kill a request after its commit, which leaves the write applied and no answer
  sent, and
  the idempotency store replays a 2xx answer to the same key and body for 24 h,
  so the
  retry is client work
  ([terraform-provider-uapi#45](https://github.com/openwrt-iac/terraform-provider-uapi/issues/45)).
  Recorded here only so the question is not re-opened as uapi work.

The open defects that the lock-state audit found are under Open findings in
`docs/lock-state-audit.md`.

## Out of scope by design

- **Dropping `managed` and the adopt flow**
  ([#321](https://github.com/openwrt-iac/uapi/issues/321), withdrawn before v4).
  libuci names an anonymous section at each load from its ordinal in the package
  and a hash of its type, so the name moves to another section when an earlier
  one is deleted. A client that stored such a name and wrote or deleted through
  it reached another section with a 2xx. `adopt` is how a client gets a name
  that holds, and `managed` is how it knows that it needs one.
- **An effective value of `dhcp/odhcpd` over several `config odhcpd` sections**
  ([#520](https://github.com/openwrt-iac/uapi/issues/520), decided in
  [#521](https://github.com/openwrt-iac/uapi/pull/521)). The readers of these
  sections do not agree. odhcpd and its init script read each section in order,
  and a value of a later section that odhcpd can convert overrides an earlier
  one. dnsmasq.init reads `maindhcp` of the section named `odhcpd`, and unbound
  of OpenWrt 25.12 reads `leasefile` of `@odhcpd[0]`. A read that merges the
  sections must copy the rule of each reader and the converter of uci. A first
  version of #521 merged them, and its review found wrong reads and refusals of
  writes that took effect. uapi reads and writes the first section, as LuCI's
  first form does, and the validation sweep lists each field that a later
  section sets. A read does not report it in `runtime`, because odhcpd gives no
  ubus call for the config that it uses, and the value of a later section is
  what uci holds, which the sweep reports. A collection with one item for each
  section, as LuCI shows them, is a breaking change, for a config that is not
  the stock one.
- **Localization of error `message` strings.** English-only; codes are
  stable and translatable client-side.
- **Async/parallel ubus.** `conn.call()` only, by design (see
  `docs/concurrency.md`).
- **In-memory caches across requests.** Forked children only; the design
  precludes them. State that must span requests lives in a file or in uci.
- **Multi-tenant scoping.** Single admin namespace. Adding multi-tenancy
  would require a richer auth model than scopes-on-tokens.
