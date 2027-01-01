# Changelog

All notable changes to this project will be documented in this file. Format
follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **`wireless/interfaces` models 802.1X.** An access point has the RADIUS
  servers (`auth_server`, `auth_port`, `auth_secret`, `acct_server`,
  `acct_port`, `acct_secret`), `dynamic_vlan`, and `dae_client`, `dae_port` and
  `dae_secret`. A station has `eap_type`, `auth`, `identity`,
  `anonymous_identity`, `password`, `ca_cert`, `ca_cert_usesystem`,
  `client_cert`, `private_key`, `private_key_passwd`, `subject_match`,
  `altsubject_match`, `domain_match` and `domain_suffix_match`. The three
  secrets, `password` and `private_key_passwd` are write-only, with `has_*`
  flags. A write that changes a server without its secret removes the stored
  secret, and so does one that changes `mode`, `ssid`, `eap_type`, `auth`, an
  identity or a certificate check, or turns EAP on, without `password` for the
  stored password. A write that sets an EAP encryption no longer needs `key`
  when the section holds `auth_secret` or, on a station, `eap_type`. (#538)

### Changed

- **`wireless/interfaces` refuses a RADIUS setup that takes the radio down.**
  Under the broken-state carve-out of `docs/versioning.md`, a write that leaves
  an enabled EAP access point without `auth_server` now answers 422 `required`,
  where 4.2 took it with a `key` alone. A section that already had none still
  takes other writes. An access point on which uci holds a host name for
  `auth_server`, `acct_server` or `dae_client` answers 422 `invalid_format` to a
  write that keeps it. hostapd refuses its whole config in each case. (#538)

## [4.2.0] - 2027-01-01

The API models more of what LuCI shows for the firewall, DHCP, DNS and Wi-Fi. A
PUT of the read of a stock firewall rule no longer removes its `icmp_type` or
its `limit`.

### Added

- **`dhcp/odhcpd` models `leasedir`**, the directory where odhcpd of OpenWrt
  main writes one lease file for each interface that it serves, in place of
  `leasefile` and `leasetrigger`, as LuCI's `Lease directory` field. The
  upgrade of odhcpd sets `/tmp/odhcpd/leases`. odhcpd of OpenWrt 25.12 ignores
  it. (#511) (#519)
- **The v6 entries of `dhcp/leases` carry `self_generated`**, true for an
  address that a host registered with odhcpd (RFC 9686), as LuCI marks it, and
  false for a lease. Such an address has the `iaid` `0`, which a lease can also
  have. (#511) (#519)
- **`firewall/rules` models `match.icmp_type`**, a list of type names of
  firewall4 or of numbers, such as `echo-request` or `130/0`. OpenWrt sets it on
  its own rules, such as Allow-Ping and Allow-MLD. Until now a read did not show
  it, and a PUT removed it, so that the rule then matched every ICMP type. A PUT
  that leaves the field out still removes it. A write refuses a list without a
  type of each family that the rule matches, since fw4 then matches every type
  of that family. (#539) (#544)
- **`firewall/rules`, `firewall/redirects` and `firewall/nat` model `limit` and
  `limit_burst`**, the rate up to which a section matches packets, such as
  `1000/sec`. OpenWrt sets `limit` on its rules Allow-ICMPv6-Input and
  Allow-ICMPv6-Forward, and until now a PUT of the read removed it. A PUT of the
  read of each stock rule now keeps every option. (#539)
- **`firewall/zones` models `masq6`, `masq_src`, `masq_dest` and
  `masq_allow_invalid`**, as LuCI's fields. `masq_src` and `masq_dest` are lists
  that limit the masquerading, and a leading `!` negates an entry. A write
  refuses an entry that fw4 cannot resolve, since fw4 then skips the whole zone.
  (#540)
- **The log fields of the firewall**: `log` on `firewall/zones`,
  `firewall/rules`, `firewall/redirects` and `firewall/nat`, and `log_limit` on
  the first three. On a zone `log` is a number, 1 for the packets that the zone
  refuses, 2 for those that `mtu_fix` changes. On the others it is a string, `1`
  to log with the name as the prefix, or a prefix. A write refuses a prefix or a
  rate for which nft would load no ruleset. (#541)
- **`firewall/rules`, `firewall/redirects` and `firewall/nat` model the
  schedule** in `match`: `start_date`, `stop_date`, `start_time`, `stop_time`,
  `weekdays` and `utc_time`. A write refuses a value for which fw4 skips the
  section, and a `stop_date` before the `start_date`. (#542)
- **`dhcp/servers` models the router advertisement and DHCPv6 settings of
  odhcpd** that LuCI's interface page shows: `ra_preference`, `ra_lifetime`,
  `ra_maxinterval`, `ra_mininterval`, `ra_mtu`, `ra_hoplimit`,
  `ra_reachabletime`, `ra_retranstime`, `ra_pref64`, `max_preferred_lifetime`,
  `max_valid_lifetime`, `dhcpv6_pd`, `dhcpv6_pd_min_len`, `master`,
  `ndproxy_routing`, `ndproxy_slave`, `dns_service`, `dnr`, `ntp` and
  `ipv6_only_preferred`. A write refuses an `ntp` entry of `0.0.0.0` or `::`,
  for which odhcpd drops the whole interface, and the intervals and lifetimes
  with which odhcpd stops its periodic router advertisements. (#534) (#544)
- **`dhcp/dnsmasq` models more DNS settings of LuCI's form**: `strictorder`,
  `allservers`, `min_cache_ttl`, `max_cache_ttl`, `nonegcache`,
  `rebind_domain`, `rebind_localhost`, `localservice`, `localise_queries`,
  `filter_a`, `filter_aaaa`, `bogusnxdomain`, `logqueries`, `dnsforwardmax`,
  `ednspacket_max`, `queryport`, `addnhosts`, `nohosts`, `interface`,
  `notinterface` and `listen_address`. A write refuses a value with which
  dnsmasq does not start or crashes. (#535)
- **`wireless/interfaces` models the 802.11k, 802.11v and 802.11w options of
  LuCI**: `ieee80211k`, `rrm_neighbor_report`, `rrm_beacon_report`,
  `bss_transition`, `wnm_sleep_mode`, `wnm_sleep_mode_no_keys`,
  `time_advertisement`, `time_zone`, `proxy_arp`, `ieee80211w`,
  `ieee80211w_max_timeout`, `ieee80211w_retry_timeout` and `ocv`. A PUT that
  leaves one out removes it, as it did before. A write that turns on an option
  that the installed hostapd or wpa_supplicant is built without answers 422
  `conflict`, and so does one that enables an SSID or a radio which holds such
  an option, or that puts such an SSID on another enabled radio. An enabled SSID
  on which uci holds one of the two timeouts outside 1 to 4294967295, for which
  wifi-scripts stops the radio, answers 422 `out_of_range` to a write that keeps
  it, under the broken-state carve-out of `docs/versioning.md`. (#537) (#544)
  (#545)
- **The new fields that take one value and read null when unset carry
  `x-uapi-clear-on-omit`**, so a Terraform user who removes one from the
  configuration removes it from the router. Two stock rules, Allow-ICMPv6-Input
  and Allow-ICMPv6-Forward, hold a `limit`, so a configuration that manages them
  must state it to keep it. `leasedir` of `dhcp/odhcpd` does not carry the flag.
  (#544)

### Removed

- **The install no longer checks that uhttpd runs after its restart**, and
  prints no message when it does not. `docs/installation.md` has the check and
  the commands that align the uhttpd packages. (#529)

### Fixed

- **LuCI and the `/packages/installed` endpoints have 2 s to answer before
  uhttpd restarts**, after an install, an upgrade or a removal of uapi. The restart
  came between 0 and 2 s after the end of apk, so it could cut off the answer
  to an operation that had succeeded. (#529)
- **The `expires_at` of an address that a host registered with odhcpd is the end
  of the valid lifetime of that address.** It was the end of the longest
  lifetime of all addresses of the host, which odhcpd gives as the `valid` of
  the entry. (#511) (#519)
- **`active_leases_v6_iface` of `dhcp/servers` no longer counts the addresses
  that hosts registered with odhcpd**, which odhcpd did not assign. A
  registration has no iaid, so the count also merged it with a lease of iaid 0
  of the same host. (#511) (#519)

## [4.1.2] - 2026-12-23

With dnsmasq 2.93-r26 or later, on OpenWrt main since 2026-12-22, a `dhcp` write
could answer 200 for a `dhcp_option` that dnsmasq refuses, and the router then
lost DNS and DHCP. The write answers 500 and restores the config again. An
install, an upgrade or a removal of uapi from LuCI no longer leaves uhttpd down.
The package now installs the token store as a conffile. Upgrade every 4.x
install.

With dnsmasq 2.93-r18 to r23, a `dhcp` write that changes the config of dnsmasq
answers `500 reload_failed_unrecovered` on every uapi 4.x, because the reload of
dnsmasq.init exits 1. Upgrade dnsmasq to 2.93-r24 or later.

### Changed

- **The README and `docs/installation.md` install uapi from the packages feed of
  OpenWrt on OpenWrt main.** The project feed stays the source on OpenWrt 25.12,
  and gets each release before openwrt/packages takes it. (#518)
- **The APK of the project feed is the package of openwrt/packages.**
  `build/openwrt/uapi/` holds what `admin/uapi/` holds there: the Makefile,
  `files/`, `test.sh` and `test-version.sh`. The SDK builds the APK from a
  source tarball of uapi, as openwrt/packages does, and only `PKG_HASH`
  differs. The install no longer prints a bootstrap message:
  `docs/installation.md` now has a section that creates the first token. The
  install still says so when uhttpd does not run after its restart. The
  install hook no longer reloads uhttpd, which the `postinst` restarts, so the
  removal of the runtime state no longer deletes what a request of the new
  version wrote. The `prerm` removes each `ucode_prefix` that points at
  `main.uc`. `make stage` is gone, and `make source` writes the tarball of
  HEAD. (#517)
- **The package installs the token store `/etc/config/uapi` as a conffile, with
  mode 0600, as OpenWrt packages install their uci config.** The install hook
  no longer creates it from `/usr/share/uapi/config.template`, which the
  package no longer installs, and no longer sets its mode. Once the store holds
  a token, each upgrade keeps it and leaves `/etc/config/uapi.apk-new` beside
  it, which uci ignores. `apk del --purge` now deletes the store and its
  tokens, and an upgrade keeps them, with or without `--purge`. The upgrade
  from 3.3.0 to 4.1.1, whose hook created the store, keeps the store and its
  tokens. A move back to a release before 4.1.2 with `--purge` deletes them:
  make it without `--purge`. A store that `uapi-token create` made up to 3.2.0
  keeps its mode 0644: run `chmod 600 /etc/config/uapi` on it. (#516)

### Fixed

- **The validation sweep lists each field of `dhcp/odhcpd` that a later `config
  odhcpd` section sets.** odhcpd reads each section in order, and a value of a
  later section that it can convert overrides the first one, which uapi reads
  and writes, as LuCI's first form does and as unbound of OpenWrt 25.12 reads
  it. A read or a write of such a field gave no sign that odhcpd used another
  value. The spec of the GET and the PATCH of `/dhcp/odhcpd` says so too. (#520)
  (#521)
- **An install or an upgrade clears the runtime state of uapi while uhttpd is
  stopped.** The `postinst` restarted uhttpd and then removed the directories
  under `/var/run/uapi-*`, such as the idempotency cache and the rate-limit
  buckets. A request that came between the restart and the removal lost its
  state, and a retry with the same `Idempotency-Key` ran its write again. The
  `postinst` now stops uhttpd, removes the directories, and then starts
  uhttpd. A disabled uhttpd stays stopped, as before. It removes each directory
  of root that matches `/var/run/uapi-*` or `/tmp/uapi-*`, so keep no copy of
  the token store under such a name. (#515)
- **An install, an upgrade or a removal of uapi from LuCI no longer leaves
  uhttpd down.** LuCI runs apk under uhttpd, and procd kills each process of
  uhttpd when uhttpd stops. The package scripts restart uhttpd, so apk and the
  scripts ended in the middle, and the router had no LuCI and no API until a
  start of uhttpd over SSH or a reboot. The restart now runs after apk ends, a
  few seconds later. An install over SSH restarts uhttpd before apk ends, as
  before. (#527)
- **A `dhcp` write checks the DHCP section that dnsmasq.init writes late.** On
  OpenWrt main since 2026-12-22, dnsmasq.init probes a device for another DHCP
  server in the background, and writes the DHCP section of the device after
  that. uapi ran `dnsmasq --test` before, so a `dhcp_option` that dnsmasq
  refuses answered 200, and dnsmasq then stopped, with no DNS and no DHCP on
  the router. The write now waits for the section, for up to 6 s, and answers
  `500 reload_failed_restored` as before. When the probe takes longer, it
  answers `X-Reload-Status: unverified`. (#524)

## [4.1.1] - 2026-12-10

This release reads the IPv6 leases of odhcpd on OpenWrt main again. Since
2026-12-05, uapi gave no IPv6 lease there. A refused name of `dhcp/hosts`,
`dhcp/domains` or `dhcp/cnames` now says why in words. The descriptions of the
spec now say what a client sees and what odhcpd of OpenWrt main does. Upgrade
every 4.1.0 install.

### Fixed

- **The descriptions of `dhcp/odhcpd`, `dhcp/servers` and the IPv6 leases say
  what odhcpd of OpenWrt main does.** Since 2026-12-05, odhcpd of OpenWrt main
  ignores `leasefile` and `leasetrigger`, and the upgrade deletes them from the
  section named `odhcpd`. It takes `maindhcp` as false and `loglevel` as 4 at
  each reload when the option is not set, and it serves DHCPv4 only for
  `dhcpv4` `server`. The descriptions of these fields, `docs/resources.md` and
  `docs/security.md` now say so. `docs/non-uci-state.md` and the descriptions of
  `iaid`, `ia_type` and `hostname` say that `dhcp/leases?family=v6` holds the
  addresses that hosts registered with odhcpd, as `IA_NA` with `iaid` `0` and a
  name that odhcpd picks, and the leases that odhcpd takes back, as LuCI lists
  them. The wire does not change. (#512)
- **`dhcp/leases?family=v6` and the lease count of `dhcp/servers` read the
  leases of odhcpd on OpenWrt main again.** Since openwrt/odhcpd d81c530c,
  which OpenWrt main took on 2026-12-05, `ubus call dhcp ipv6leases` keys the
  leases by the uci interface, with the device inside, and no longer by the
  device. uapi read only the old shape, so it gave no IPv6 lease on OpenWrt
  main. It now reads both. OpenWrt 25.12 keeps the old shape. (#510)
- **The description of `instance` in `dhcp/hosts`, `dhcp/domains` and
  `dhcp/cnames` says what a client sees.** On `dhcp/hosts` it now says that
  unset means every instance, as the two others say. All three say that a
  write refuses a name that no `dhcp/dnsmasq` section has, that a stored list
  of two or more values names no section, and that such a value blocks every
  write of the record. On `dhcp/hosts` it also says that odhcpd and unbound
  ignore it. A client that knows only the spec, such as an agent of uapi-mcp,
  learned none of this. The wire does not change. (#507)
- **The description of `X-Reload-Status` names the third cause of
  `unverified`**: procd restarted unbound, and unbound did not run again in the
  2 s of its watch (#502). `docs/operations.md` said it, but the spec,
  `docs/errors.md` and `docs/raw.md` did not. The wire does not change. (#507)
- **A refused name of `dhcp/hosts`, `dhcp/domains` or `dhcp/cnames` says why
  in words.** The `422 invalid_format` on `name` of `dhcp/hosts` and
  `dhcp/domains`, and on `cname` and `target` of `dhcp/cnames`, answered `must
  match` and the regex of the field, of up to 153 characters, so a client could
  not tell that a final dot was the cause. It now answers, for example, `must
  not end with a dot`. The code and the field do not change, and the spec
  keeps the pattern. `GET /schema/<package>/<resource>` shows the message
  beside the pattern, as `x-uapi-pattern-message`. (#508)
- **A name with a newline is refused for its newline, and a stored name that
  blocks a write says why in words.** A `name` of `dhcp/hosts` with a newline
  answered the message of its pattern, `must not end with a dot`, which was
  false. A value with a newline or a carriage return now answers `must not
  contain a newline or carriage return` on each field with a pattern, as on a
  field without one. A stored `name` of `dhcp/domains`, or `cname` or `target`
  of `dhcp/cnames`, that holds a space, a tab or a list answered `must match`
  and a regex on a write of another field. It now answers `must be one word,
  with no space or tab`. The message of `cname` now says that a label of one
  character can be an underscore, as the field takes it. (#509)

## [4.1.0] - 2026-12-01

This release adds `dhcp/domains` and `dhcp/cnames`, the cause of a failed
reload in `recent_errors`, and the output of apk in the answer to a failed
package write. It also keeps the output of commands and the messages of
interpreter errors out of syslog and the diagnostics ring, because they can
quote config values. A write of `dhcp/hosts` now refuses a `name` that ends
with a dot, because unbound does not start with the record that it makes from
it, and its `instance` carries `x-uapi-clear-on-omit`, so that a client can
remove it. On OpenWrt main, a write that restarts unbound no longer fails
while procd restarts it. Upgrade every 4.0.x install. uapi-mcp shows the new
fields from 4.0.1.

From this release, a minor ships on the first Monday of a month, and a fix
ships as a patch when it is ready.

### Added

- **`recent_errors` of `/uapi/diagnostics` keeps the cause of a failed
  reload**: each entry carries `reload_error` and `restore_error`, null for a
  code that has none. A `reload_failed_restored` or `reload_failed_unrecovered`
  also logs a `uapi-reload-failure` syslog line with the request id and both
  fields. Before, the cause was only in the response, so nothing told why a
  reload failed once a client dropped the field or lost the response. The ring
  and the line keep the text that uapi writes, such as `dnsmasq exited with code
  1`, and not the output of the daemon after it, which stays in the response.
  (#489)
- **`dhcp/domains` models the local DNS records of `config domain`**, LuCI's
  Hostnames: `name`, `ip` and `instance`. A write reloads dnsmasq and unbound
  while procd runs them. The scope is `dhcp:domains`. (#487) (#498) (#500)
- **`dhcp/cnames` models the aliases of `config cname`**, LuCI's CNAME tab:
  `cname`, `target` and `instance`. A write reloads dnsmasq and unbound while
  procd runs them. It refuses a wildcard `cname`, which dnsmasq answers only in
  an `auth-zone`, and a final dot, from which unbound makes a name that it
  refuses. It also refuses a name that is too long, an alias that points to
  itself, and an alias that another section gives to the same dnsmasq instance,
  because dnsmasq does not start with them. The scope is `dhcp:cnames`. (#499)
- **A failed `apk add` or `apk del` answers the output of apk in
  `command_output`**, a new extension field of `internal_error`, and a feed
  create whose `apk update` fails answers it in `update_output`, without the
  lines that name another feed. Each holds the end of the output that fits in
  4096 bytes.
  The message and `update_status` keep only the text of uapi, such as `apk add
  failed (exit 1)`, and no longer point to syslog. Neither does the message of a
  failed password set, whose syslog line holds only the user name and the exit
  code. (#491) (#498)

### Fixed

- **A write that restarts unbound no longer fails while procd restarts it**.
  On OpenWrt main, procd lists the instance that it restarts as stopped, with
  the exit code 0 of the old process, until the cgroup of that process drains.
  uapi read that as a stop, restored the previous config and answered `500
  reload_failed_restored` with `unbound stopped after the reload, with exit code
  0`, for a write that worked. A stop with exit code 0 no longer counts: procd
  stops unbound with SIGTERM, on which it exits 0, and unbound exits 1 on a
  config that it refuses. Such an instance must run again in the 2 s of the
  watch, else the write keeps its commit and answers `X-Reload-Status:
  unverified`. An instance that procd restarts when the write starts is watched
  too. (#502)
- **`instance` of `dhcp/hosts` carries `x-uapi-clear-on-omit`**, as it does on
  `dhcp/domains` and `dhcp/cnames`. Without the flag, the Terraform provider
  kept an `instance` that the user removed from the configuration, so the
  record stayed bound to one dnsmasq instance. A client that reads the flag
  removes a stored `instance` that its configuration does not set, and the
  record goes to every instance again, as when a LuCI user empties the field.
  The server does not change: a PUT that leaves `instance` out removes it, and
  a PATCH that leaves it out keeps it. (#501) (#503)
- **A stored list in `instance` of `dhcp/hosts` reads as one string**, its
  values joined with spaces, as dnsmasq.init reads it and as `dhcp/domains` and
  `dhcp/cnames` read it. It read as an array, which the schema does not allow,
  and a write of the section then failed with `422 conflict`. A write still
  answers `422 conflict` for such a section, because no dnsmasq instance has
  that name and dnsmasq.init gives the host to none. (#503)
- **A write of `dhcp/hosts` refuses a `name` that ends with a dot**, with `422
  invalid_format` on `name`. unbound's `dnsmasq.sh` adds a dot to the name of
  the record that `add_extra_dns` makes from a host with `dns` set, without
  removing the one that is there, and unbound does not start with a name that
  ends with two. A client drops the final dot, which dnsmasq ignores in a
  `dhcp-host` line. A stored name with a final dot still reads, and a write of
  another field keeps it. This tightening uses the carve-out of
  `docs/versioning.md` for a payload that produced broken state. (#500)
- **A request that hits an exception that uapi does not catch keeps the
  `X-Request-Id` that its client sent** in the 500, the `uapi-internal` syslog
  line and the ERROR audit line, and the audit line names its token once uapi
  resolved it. Before, all three carried a new id, and the audit line the token
  `-`, so a search of syslog for the id of the client did not find them. Its
  entry in `recent_errors` now gives the method and the path,
  `uapi_requests_total` counts it under the `token_id` of its token, the ACCESS
  and `uapi-insecure-bypass` lines log it as any other request, and the read of
  what is left of its body keeps the deadline of `config limits`. (#494)
- **The request process no longer reads the whole output of `apk add`, `apk
  del`, `apk update`, `dnsmasq --test` or a failed init script into memory.** It
  keeps the end that fits in 4096 bytes, after a line `...` when the command
  printed more, which `command_output`, `update_output` and `reload_error`
  quote. A package script that printed megabytes made the request process hold
  all of it, on a router with little RAM. The refusal of `dnsmasq --test` now
  quotes the last line of its output, where dnsmasq prints the error that it
  stops on. (#495) (#498)

### Security

- **The output that a failed reload, restore or recovery quotes no longer
  reaches the diagnostics ring or syslog.** After a stop or a start that
  failed, the message of `recover_failed` in `recent_errors`, and the note of
  the `uapi-dnsmasq-recovery` syslog line, held the output of the init script.
  That output can quote any value of the config, and the ring reaches every
  token with `uapi:diagnostics:ro`. The response to the client that sent the
  request keeps it. (#489)
- **The `uapi-pkg-failure` syslog line no longer holds the output of apk**,
  which quotes what the scripts of a package print. It keeps the action, the
  name and the exit code. (#491)
- **The `uapi-internal` syslog line, `/uapi/diagnostics` and `recent_errors`
  no longer hold the message of an error of the interpreter**, which can quote
  the value that it failed on, a write-only key among them. They give its type
  and the place where it was raised. The message of an error that uapi raises
  with its own text stays. Before, a write turned each error into one of the
  second kind with the same message. (#491)

## [4.0.1] - 2026-11-24

This release fixes input checks on the ucode of OpenWrt main. Upgrade every 4.0.0
install.

### Fixed

- **A value with a newline no longer passes uapi's checks on OpenWrt main.** On
  the ucode of OpenWrt main, a check that should judge a whole value matched one
  line of it, so a value with a newline passed when one of its lines did, and
  produced broken state. uapi now answers `400 bad_request`, before the bearer
  check, for a newline or a carriage return in the path, in the name or the
  value of a query parameter, and in a request header that it reads:
  `Authorization`, `Content-Type`, `Content-Length`, `Transfer-Encoding`,
  `If-Match`, `If-None-Match`, `Idempotency-Key` and `X-Request-Id`. Such a
  request gets a request id of the server. A newline in a name, an id or a key
  of a body that uapi checks is refused with the code that the check already
  answers, mostly `422 validation_failed`, and `uapi-token create` refuses one
  in its arguments. A body of more than 2000 lines no longer answers 413 for
  them: uapi counted each newline as a `{` or a `[`. This refuses requests that
  4.0.0 accepted, under the carve-out of `docs/versioning.md` for a payload
  that produced broken state no caller can rely on. It fails loudly, with the
  400 or the 422. (#482)

## [4.0.0] - 2026-11-23

First release of the 4.x line. A router serves one API major, and 4.x mounts
at `/api/v4`: the upgrade removes the `/api/v3` mount. Clients change their
base URL and read `docs/migration-v3-to-v4.md`, which lists every change of
the wire surface and what a client must do for it.

The major makes uapi report what the daemons do. A read gives the value that
netifd, fw4, dnsmasq, wifi-scripts or mwan3 applies, and each field reads one
type, apart from two that read a number or a name. A write is refused while its
section holds a value that the daemon refuses, as LuCI refuses a save, and a
value that the platform takes is no error. The endpoints of uapi itself move
under `/uapi/`, `dhcp/leases6` merges into `dhcp/leases`, and openvpn becomes a
proto of `network/interfaces`.

4.x runs on OpenWrt main and the next OpenWrt release cut from it, and CI tests
OpenWrt main. The package depends on `netifd>=2026.07.17`, so apk does not
install 4.x on OpenWrt 25.12, and a 25.12 router stays on 3.5.0.

Before you move a router with openvpn instances to OpenWrt main, read the
openvpn section of the migration doc. On OpenWrt main, an instance that was off
starts, and a client can take the default route.

### Added

- **`sqm/queues` models the options of LuCI's sqm form.** A PUT removes each
  option that the resource does not emit, so a PUT of the read removed the ECN,
  DSCP, limit, target, qdisc option, link layer and log options that LuCI
  writes, and the Terraform provider updates with a PUT. Nineteen fields now
  carry them, as sqm-scripts 1.8.0 reads them, with the value of its
  `defaults.sh` for an absent option and the uci name in the description where
  it differs, such as `tcMTU` for `tc_mtu`. The three LuCI flags that only show
  or hide fields in the form are fields too. The limits, targets and qdisc
  options carry `x-uapi-clear-on-omit`, since null gives the qdisc its own
  default. (#480) (#481)
- **`docs/versioning.md` promises what the `X-Reload-*`, `X-Kernel-*` and
  `X-Mgmt-Path-Warning` headers can carry.** Each one only reports what a
  request did or found after uapi completed it, and never changes what the
  status code means or what a client must send or retry. A 4.x minor can add
  such a header, or a new value of one, as an additive change, so a client
  that passes them on, as uapi-mcp does, needs no release for it. (#476) (#479)
- **BREAKING: `firewall/zones` `input`, `output_policy` and `forward` carry
  `x-uapi-clear-on-omit`.** A zone that sets no policy reads null, and fw4
  applies the policy of `firewall/defaults` to it. Without the flag, the
  Terraform provider kept a policy that the user removed from the
  configuration, so it could not put a zone back on that policy. The server
  does not change: a PUT that leaves a policy out removes the option, as in
  3.x, and a PATCH that leaves it out keeps it. A client that reads the flag
  removes a stored policy that its configuration does not set. Migration note
  in `docs/migration-v3-to-v4.md`. (#448)
- **`POST /uapi/services/{name}/recover` starts again a service that procd gave
  up on.** After a write that answers `X-Reload-Status: stopped`, a client that
  only speaks HTTP had no way to start the daemon again, and a write that
  changes nothing runs no init script. The new action stops and starts the
  service once, as a write does for dnsmasq, when procd gave up on one of its
  instances. It answers 200 with `{"service": "dnsmasq", "recovered":
  ["cfg01411c"]}`. When procd gave up on none, it stops and starts nothing and
  answers 200 with an empty `recovered`. When an instance is still down, it
  answers 500 with the new code `recover_failed`, and the envelope names the
  service and each such instance in `service` and `stopped`. The stop and the
  start act on the whole service, so its other instances restart too. It takes
  `dnsmasq`, `lldpd`, `mwan3`, `odhcpd`, `prometheus-node-exporter-lua`,
  `snmpd`, `sysntpd`, `unbound` and `vnstat`, and answers 404 for another name,
  `network`, `uhttpd` and `dropbear` included: a stop of one of them cuts off
  the request or the management SSH session. It needs
  the new scope `uapi:services:rw`, or `rw` on a domain whose writes reload the
  service, such as `dhcp:rw` for dnsmasq. It holds the locks of the packages
  whose writes reload the service, so it answers 423 while such a write runs.
  `stopped_instances` of `GET /uapi/diagnostics` now lists only the instances
  of these services, since procd shows a one-shot instance that ended as it
  shows one that it gave up on. (#461)

### Changed

- **BREAKING: 4.x needs OpenWrt main or the next release, and the package
  refuses OpenWrt 25.12.** 4.x reads `network/interfaces.disabled` as the
  netifd of OpenWrt main reads it, and the netifd of 25.12 reads it another
  way. The package depends on `netifd>=2026.07.17`, the commit date of netifd
  e97e36f, which OpenWrt main has since its netifd `2026.09.11~06d06c86`.
  25.12.6 has netifd `2026.02.26~cbb83a18-r2`. On 25.12, `apk add` of a 4.x APK
  stops with `unable to select packages` and changes nothing, and `apk upgrade`
  keeps 3.x, so such a router stays on 3.5.0. Move the router to OpenWrt main,
  or to the next release cut from it, before you install 4.x. CI builds, tests
  and releases 4.x with the snapshot SDK and image of OpenWrt main only. It
  checks the snapshot SDK against the usign key of the OpenWrt snapshot builds
  in `build/openwrt-snapshot-usign.pub`, which replaces the 25.12 checksums of
  `build/sdk.sha256`. Migration note in `docs/migration-v3-to-v4.md`. (#463)
  (#465)
- **BREAKING: `network/interfaces.disabled` reads a stored `true` as true.**
  netifd takes `disabled 'true'` on an interface since `e97e36f` (committed
  2026-07-17),
  and does not register the interface. The read took only `1`, so such an
  interface read `disabled: false` while netifd ignored it. The read now takes
  `1` and `true`, as for `network/routes` and `network/rules`, and any other
  value reads false. A write still stores `1` or `0`. A section that stores
  `true` gets a new ETag once at the upgrade, and a plan that sets `false` for
  it shows a diff. The kernel apply and `GET /uapi/diagnostics?validate=1` also
  take such a wireguard interface as disabled, so its peers no longer make a
  write answer `X-Kernel-Status: blocked`. Migration note in
  `docs/migration-v3-to-v4.md`. (#463)
- **BREAKING: a write to a WireGuard interface that a stored peer keeps down
  keeps its commit and answers `X-Kernel-Status: blocked`.** Both proto
  handlers give wg every enabled peer of an interface at once, and wg refuses
  the config of the whole interface for one value that it cannot use, so the
  interface does not come up. A write of `network/interfaces` that switched an
  enabled interface to wireguard, enabled one, or created one under the name of
  such a peer answered 422 `conflict`. Such a write, and any other write that
  leaves a wireguard interface enabled, now keeps its commit, as LuCI saves it,
  and answers 200 with the new value `blocked` and the new header
  `X-Kernel-Blocked`, which names each such peer as `<interface>/<id>`. A write
  of another peer of the interface answers the same, with no restore. On
  OpenWrt main it answered 500 `reload_failed_restored` when netifd still read
  the restart as pending after 8 s, and undid the write, a DELETE included. It
  no longer waits for such an interface. On 25.12 it answered `skipped`, and an
  interface that is still up takes the write, which `X-Kernel-Applied` names. A
  write that fixes, disables or deletes the peer takes the usual path, and a
  batch that also applies another interface answers `partial`. A write that
  only removes peers of an interface whose restart does not end in 8 s keeps
  its commit and skips the interface. An allowed IP that wg takes after a `+`
  or without its whitespace, and a host for which the ucode handler gives wg no
  endpoint, no longer count as such a value, and an IPv6 zone that names no
  interface of the router does. `GET /uapi/diagnostics?validate=1` lists such
  a peer with `conflict` on the field `""`. `docs/errors.md` says that the
  `X-Reload-*` and `X-Kernel-*` prefixes hold advisory headers only. Migration
  note in `docs/migration-v3-to-v4.md`. (#462)
- **BREAKING: a DELETE of `uhttpd/instances/main` that holds uapi's mount
  answers 422.** A PUT or PATCH of `main` that removes uapi's own
  `ucode_prefix` entry was already refused. A DELETE of `main` removed the
  section with the entry and answered 204, and the next request got a 404 from
  uhttpd. Such a DELETE now answers 422 `validation_failed` with code
  `conflict` on `ucode_prefix`, also in `/uapi/batch`, and deletes nothing. A
  DELETE of another instance, or of a `main` without the entry, works as
  before. A `/raw/uhttpd` write runs no such check, and `docs/raw.md` says why.
  Migration note in `docs/migration-v3-to-v4.md`. (#454)
- **BREAKING: the mount moves from `/api/v3` to `/api/v4`.** One installation
  serves one API major. The upgrade removes the `/api/v3`, `/api/v2` and
  `/api/v1` entries from `ucode_prefix` of `uhttpd.main` and adds the `/api/v4`
  one, and the spec's `servers` URL ends in `/api/v4`. Every client must change
  its base URL. `GET /uhttpd/instances/main` reads the new entry and gets a new
  ETag, and a write to `main` that keeps only the 3.x entry answers 422
  `conflict`. `docs/versioning.md` has said since 3.0.0 that v4 mounts at
  `/api/v4`. Migration note in `docs/migration-v3-to-v4.md`. (#437)
- **BREAKING: a list cursor that ends on an anonymous section holds a hash.**
  The id of an anonymous section is its libuci name, which holds the position
  of the section in its package. After a delete of an earlier section, 3.x
  resumed the next page from the section that took that name, and skipped an
  item. A page that ends on an unmanaged section now gives `c_<id>.<hash>`, with
  a hash of the ETags of the items up to it, and the cursor answers 400
  `invalid_cursor` when one of them changed. A bare `c_<id>` of an unmanaged
  section answers 400 too. In 3.x a client could not tell whether the page of
  such a cursor skipped an item. Migration note in
  `docs/migration-v3-to-v4.md`. (#429)
- **BREAKING: the HTTP token mint refuses a scope that the server does not
  know.** `POST /uapi/tokens` checks each scope as `uapi-token create` does. A
  scope passes when its path is in the scope tree, is `raw:<package>`, or names
  all of a uci package that exists, such as `ddns:rw`, which `uapi-token
  create` now takes too. A typo, a removed scope such as `dhcp:leases6`, a path
  below a package outside the tree, a scope on a package that is not installed,
  or a malformed scope answers 422 `validation_failed` with code `not_in_enum`
  on its entry of `scopes`. No request of v4 checks such a path, so none of
  them grants access until such a package is installed. 3.x minted them, and
  answered 500 for a malformed one. This check runs before the escalation
  check. Announced in 3.5.0 (#415). Migration note in
  `docs/migration-v3-to-v4.md`. (#421)
- **BREAKING: a `dhcp/leases` entry without a client id reads `duid` null.**
  dnsmasq writes `*` for a missing client id, as for a missing host name, and
  3.x reads it as the string `"*"`. Announced in 3.5.0 (#392). Migration note in
  `docs/migration-v3-to-v4.md`. (#421)
- **BREAKING: two mwan3 values that mwan3 does not run answer 422, and two
  firewall reads say what fw4 applies.** A `mwan3/globals.loglevel` that
  iptables refuses, such as `err` or `warn`, answers 422 `not_in_enum`, and a
  `mwan3/members.metric` above 256, a member that mwan3 leaves out of its
  policy, answers 422 `out_of_range`. A stored one blocks every write of its
  section. A stored `loglevel` that iptables takes, such as `panic` or `0x3`,
  is no error, and the response schema declares a string without an enum. A
  `firewall/zones` policy that the zone does not set reads null instead of
  `REJECT`, since fw4 applies the policy of `firewall/defaults` there, and the
  schemas drop its default. This differs from the notice, which said that v4
  reads what fw4 applies: the policy that fw4 applies to such a zone is the one
  that `firewall/defaults` reads. A `firewall/defaults.synflood_rate` with a
  unit, such as `25/s`, reads with the whole unit that fw4 applies, such as
  `25/second`, where 3.x read null. A `synflood_burst` reads as fw4 parses it,
  so `0x10` reads 16. Such a section gets another ETag at the upgrade. A bool or
  number option of `firewall/defaults` that fw4's parser refuses, such as a
  `synflood_rate` of `abc`, or a burst that is no integer, is now an error of
  the section, because fw4 then applies no ruleset, and it blocks every write
  that does not replace it. Announced in 3.5.0 (#407, #408), and in 3.4.0 for a
  stored error (#308). A stored rate without a unit, such as `25`, read as the
  integer 25 in 3.x and now reads as the string `25/second`. Every rate reads
  as a string so that a Terraform client can type the field, because Terraform
  has no type that is an integer or a string.
  A write takes a string with the whole unit, such as `25/minute`, and refuses
  `25/m` and the string `"25"`. It also takes an integer, a rate per second. A
  rate that overflows 64 bits in the kernel with the burst, such as `1/minute`
  with a burst of 4294967295, answers 422 `out_of_range`, and a stored one is an
  error of the section. 3.x took such a write, and fw4 then applied no ruleset
  while `syn_flood` was on. Migration note in `docs/migration-v3-to-v4.md`.
  (#423)
- **BREAKING: `firewall/defaults.syn_flood` reads what fw4 applies.** LuCI's
  zones form writes `synflood_protect` and removes `syn_flood`, and fw4 reads
  `synflood_protect` first. 3.x read only `syn_flood`, so after a LuCI save it
  read `false` while fw4 protected. v4 reads `synflood_protect`, and
  `syn_flood` only when uci holds no `synflood_protect`. Such a section gets
  another ETag at the upgrade. A write of true stores `synflood_protect '1'`
  and removes `syn_flood`, as LuCI does. A write of
  false removes `synflood_protect` and stores `syn_flood '0'`, where LuCI
  removes both, so that a write that keeps false leaves a stored `syn_flood
  '0'` as it is. In 3.x a write over a stored `synflood_protect` answered 200
  and fw4 kept the old value. A `synflood_protect` that fw4 refuses is an error
  of the section, as the other options of #423 are, under the stored-error
  rule announced in 3.4.0 (#308). Migration note in
  `docs/migration-v3-to-v4.md`. (#439)
- **BREAKING: a bool of `firewall/defaults` that fw4 refuses reads null.** fw4
  stops on a list, or a value other than `1`, `on`, `true`, `yes`, `0`, `off`,
  `false` or `no`, such as a `drop_invalid` of `YES`, and applies no ruleset.
  Such a value is an error of the section that blocks every write that does not
  replace it (#423). It read `false`, so a plan that held `false` never sent the
  field, and each other write answered 422 on it. Now it reads null, and the
  schemas of the five bools admit null, so the plan shows a diff and its apply
  fixes the section. `syn_flood` reads null when `synflood_protect` or
  `syn_flood` holds such a value, since fw4 parses both, and a write of it then
  replaces both. An unset bool reads `false` as before. Such a section gets
  another ETag at the upgrade. Migration note in `docs/migration-v3-to-v4.md`.
  (#450)
- **BREAKING: a bool of a firewall zone, forwarding, rule, redirect or nat rule
  that fw4 refuses reads null.** fw4 skips such a section when one of its bools
  holds a list, or a value other than `1`, `on`, `true`, `yes`, `0`, `off`,
  `false` or `no`, such as an `enabled` of `YES`. 3.x read the default of the
  field, so such a rule read `enabled: true` while fw4 skipped it, and the
  sweep did not list it. Now `masq` and `mtu_fix` of `firewall/zones`, `enabled`
  of `firewall/forwardings`, `firewall/rules`, `firewall/redirects` and
  `firewall/nat`, and `reflection` of `firewall/redirects` read null for such a
  value, and their schemas admit null. The value is an error of the section
  that the sweep lists, and a PATCH that does not send the field answers 422 on
  it (#308). A write that sends true or false fixes the section, a null removes
  the option, and a PUT that leaves the field out removes it too. An unset bool
  reads as before. Such a section gets another ETag at the upgrade. Migration
  note in `docs/migration-v3-to-v4.md`. (#458)
- **BREAKING: three mwan3 rule and firewall zone writes that produce broken
  state answer 422.** mwan3 compares the `proto` of `mwan3/rules` with `tcp` and
  `udp` in lower case and drops the ports of another spelling, such as `TCP`, so
  the rule matches every port. Such a rule with `src_port` or `dest_port`
  answers 422 `conflict` on `proto`, and a stored one blocks every write of its
  section. A `proto` of `dccp` or `ipcomp` answers 422 `invalid_format`, because
  iptables 1.8.10 and musl do not know them, so mwan3 loads none of the rules of
  the family. A stored one reads as it is. fw4 skips a zone whose name starts
  with a digit or a dash, such as `1wan`, and a write of such a
  `firewall/zones.name` answers 422 `invalid_format`. Its request schema
  declared such a name valid, and now declares `^[a-zA-Z_][a-zA-Z0-9_-]*$`. A
  stored one blocks every write of its section. 3.x took these writes.
  Migration note in `docs/migration-v3-to-v4.md`. (#435)
- **BREAKING: a WireGuard peer endpoint that does not resolve follows the
  proto handler.** 3.x committed such an `endpoint_host`. On an up interface
  `wg set` refused the peer and the restore answered 500
  `reload_failed_restored`, and on
  a down one the write answered 200 `X-Kernel-Status: skipped`. On 25.12,
  wireguard.sh gives the endpoint to wg, which refuses the config of the whole
  interface at its next start for a name that does not exist. So a write that
  sends such a name for an enabled peer with a key answers 422 `conflict` on
  `endpoint_host` before its commit: a name for which busybox's nslookup gets
  NXDOMAIN, or a reply with no address, such as one that holds only a CNAME.
  This refuses a payload that 3.x stored on a down interface. A lookup that
  fails for a time, as on a timeout or a
  SERVFAIL, is not refused, because wg retries the name and the interface comes
  up once it resolves. A stored name is not checked. A host that inet_aton reads
  as an IPv4 address, such as `192.168.1.01` or `0x0a000001`, asks no resolver.
  On OpenWrt main, the ucode proto handler gives wg a host of only digits and
  dots as it stands, and wg refuses the config of the whole interface for one
  that inet_aton does not read, such as `10.0.0.256`. A write refuses such a
  host with 422 `invalid_format` on `endpoint_host`, a stored one too. The
  handler leaves out the endpoint of any other host for
  which nslookup prints no address, and keeps the peer, so the write sets the
  peer without it and answers 200 with the new `X-Kernel-Status: omitted`, a
  value that a client takes as it takes a new error code. Migration note in
  `docs/migration-v3-to-v4.md`. (#424)
- **BREAKING: a WireGuard endpoint with an IPv6 zone that musl refuses answers
  422.** Both proto handlers give wg an IPv6 `endpoint_host` as it stands, and
  musl's getaddrinfo reads its %zone. It takes digits up to 4294967295 on any
  address, and the name of an interface only on a link-local or multicast
  link-local address. wg refuses the config of the whole interface for any
  other zone, so the interface does not come up. 3.x took such a write, and on
  an up interface it answered 500 after the restore. A write now refuses a zone
  that musl refuses on every router, such as `2001:db8::1%x`, with 422
  `invalid_format` on `endpoint_host`, on a disabled peer too. A stored one
  blocks every write of its peer. A write that sends a zone that names no
  interface of the router, such as `fe80::1%nosuchdev`, for an enabled peer
  with a key, answers 422 `conflict`. A stored one is not checked, because an
  interface can exist at one time and not at another. Migration note in
  `docs/migration-v3-to-v4.md`. (#438)
- **BREAKING: some requests and reads follow the daemons more closely.** The
  request schema of `network/rules.ipproto` takes an integer from 1 to 255,
  where 3.x declared an integer or a string. A `dhcp/servers.leasetime` with a
  year suffix, which dnsmasq does not know, and a `network/bridge_vlans` port
  name longer than 15 characters, which no Linux interface has, answer 422
  `invalid_format`. A firewall policy, target, `reflection_src` or `family`
  reads as fw4 parses it, so a lower-case `accept` reads `ACCEPT`. A firewall
  `src_port`, `dest_port` or `proto`, or a `uhttpd/instances.listen_http` or
  `listen_https`, stored as one option of several words reads as its words. A
  numeric `network/routes.type` reads as its name, so `010` reads `prohibit`.
  Such a section gets another ETag at the upgrade. Announced in 3.5.0. Migration
  note in `docs/migration-v3-to-v4.md`. (#405)
- **BREAKING: a query parameter value outside its declared set answers 400.**
  3.x ignores it. A `managed` other than `true` or `false` on a curated list
  lists every section, a `validate` other than `1` on `/uapi/diagnostics` skips
  the sweep, and an empty `cursor` reads the first page. v4 answers 400
  `bad_request` for `managed` and `validate`, and 400 `invalid_cursor` for the
  empty cursor. Announced in 3.5.0. Migration note in
  `docs/migration-v3-to-v4.md`. (#403)
- **BREAKING: `dhcp/leases` refuses a `family` other than `v4` or `v6`.** 3.x
  ignores the parameter, so any value lists the IPv4 leases. v4 answers 400
  `bad_request`, as the `getDHCPLeases` call of LuCI refuses an unknown family.
  The `Link` to the next page now keeps the `family`, so the second page of
  `?family=v6` lists IPv6 leases. The spec declares `family` on both GETs, and
  the lease schema gains the v6 fields `iaid`, `interface`, `ia_type` and
  `prefix_length`, with `expires_at` null for a v6 lease that does not expire,
  where a v4 one reads 0. Announced in 3.5.0 (#320, #391); migration note in
  `docs/migration-v3-to-v4.md`. (#390)
- **BREAKING: `sqm/queues.enabled` reads `true` only where sqm-scripts starts
  the queue.** sqm-scripts (`src/run-openwrt.sh` at `77cf89e`) starts a queue
  only when `enabled` is the number 1. uapi read an absent value, or `yes`, `on`
  or `true`, as `true` with `normalize_bool`, for a queue that sqm leaves off.
  The read now follows sqm-scripts, and the schema default is `false`. A queue
  that LuCI made holds `1` or `0` and reads the same, as does a value such as
  `01`, `+1` or ` 1`, which the `-eq 1` test of busybox reads as 1. A plan that
  sets `enabled = true` on a queue read `false` now writes `1`, which starts SQM
  there. Announced in 3.5.0 (#372). Migration note in
  `docs/migration-v3-to-v4.md`. (#383) (#404)
- **BREAKING: one documented `runtime` envelope on every resource.** Every
  resource response holds `runtime`, an object that its schema requires. `id`
  and `runtime` joined the `required` list of the 42 curated CRUD and singleton
  resources, which already returned both. The four hand-written
  `openapi_runtime` blocks are kept, and the rest get the documented
  empty-object shape. Each key of `system/authorized_keys` and each item of
  `dhcp/leases` and `network/wireguard_kernel_peers` now holds `runtime: {}`,
  and the schemas of `packages/installed` and `packages/feeds` require the
  `runtime: {}` that they already returned. `/raw` answers the uci section and
  no `runtime`. Announced in 3.5.0 (#322). Migration note in
  `docs/migration-v3-to-v4.md`. (#354) (#422)
- **BREAKING: the special endpoints move under `/uapi/...`.** `/tokens` (and
  `/tokens/<id>`), `/metrics`, `/diagnostics`, `/batch` and `/auth/whoami`
  become `/uapi/tokens`, `/uapi/metrics`, `/uapi/diagnostics`, `/uapi/batch` and
  `/uapi/whoami`, matching the scopes that already existed. The scopes are
  unchanged, the public trio `/healthz`, `/openapi.json`, `/schema/*` stays at
  the top level, the old top-level paths answer 404, and the Prometheus `path`
  labels move with them. Announced in 3.5.0 (#319); migration note in
  `docs/migration-v3-to-v4.md`. (#352) (#400)
- **BREAKING: a write is refused for any stored error the section holds, as LuCI
  does.** LuCI validates every visible field of a form at save, so a stored
  value that breaks a rule now blocks every write of the section with 422, not
  only the errors the write adds. The schema check (type, enum, bound, pattern
  and the newline rule) judges the section that a PATCH of either kind leaves,
  as for a PUT, and so do the rules that 3.x applied only to the fields a
  request named, or only in the sweep: the `allowed_ips` of a disabled
  `network/wireguard_peers`, a `network/interfaces.listen_port` that reads -1,
  and several values of `ipaddrs`, `ip6addrs` or `ip6prefix`, or one value that
  uci holds as a list, on a proto whose handler reads the option as one value,
  such as 6in4. A PATCH that sends one value for such a field fixes it. Before
  v4 a write that left a stored value alone answered 200, so a broken section
  could still be disabled. Now the fix comes first, or goes through `/raw`. Each
  error that `GET /uapi/diagnostics?validate=1` lists blocks the write. A value
  that the platform takes is no error: it blocks no write and leaves the sweep,
  and only a request that changes a field to it answers 422. A request that
  sends back the value that the section holds, such as a PUT of the read,
  passes, with two exceptions. A request that names the `proto` of an
  interface that uapi does not model, such as `6in4` or `qmi`, answers 422 even
  when it sends the stored proto, because a PUT would delete the options of its
  handler, so only a PATCH that leaves `proto` out can change such an interface
  and keep its proto. A PUT of the `HELPER` target of a firewall rule stays
  refused as in 3.5.0, because a PUT removes the `set_helper` option that it
  needs. Announced in 3.4.0 (#308), migration note in
  `docs/migration-v3-to-v4.md`. (#350) (#405)
- **BREAKING: boolean reads follow the reader of their daemon.**
  `system.log_remote`, `system/timeservers` (`enabled`, `enable_server`,
  `use_dhcp`), the `usteer/config` booleans (`syslog`, `ipv6`, `assoc_steering`)
  and the `dropbear/instances` flags (`password_auth`, `root_password_auth`,
  `root_login`, `gateway_ports`) read with `shell_bool`, because their init
  scripts read them through libvalidate's `:bool:` or `config_get_bool`, which
  take ten spellings: `enabled` now reads `true` and `disabled` reads `false`,
  where v3 answered the default. Two defaults follow the daemon too: an absent
  `log_remote` reads `true`, as log.init takes it (`log_remote:bool:1`), and an
  absent usteer `syslog` reads `false`, as usteer's `set_config` resets it. A
  section whose read changes gets a new ETag once at the upgrade, and a write
  with an If-Match from before it answers 412. fw4's `parse_bool` readers keep
  `normalize_bool`. `sqm/queues.enabled` reads as sqm-scripts does (#383).
  Announced in 3.4.0 (#310, evidence #312, ubox `6f78fa4`).
  Migration note in `docs/migration-v3-to-v4.md`. (#348) (#365)
- **BREAKING: a `wireless/interfaces` section with no `mode` reads `null`.**
  wifi-scripts sets up nothing for such a section, so the read no longer reports
  an access point that does not exist. The write side changes the same way: a
  `null` mode is accepted and removes the option, and a create or PUT that sends
  no mode stores none. Announced in 3.4.0 (#307); migration note in
  `docs/migration-v3-to-v4.md`. (#347)
- **BREAKING: `mwan3/interfaces.family` reads `ipv4` when the option is unset
  or empty, and every response holds it as a string.** `mwan3.sh` and
  `mwan3track` read the option with `config_get family ... ipv4`, which takes
  an empty value as unset. 3.x read null for an unset family and `""`, a value
  outside the enum, for an empty one, for an interface that mwan3 runs as ipv4.
  A list now reads as the string that `config_get` makes of it. The response
  schema declares a required string, and the request schema no longer declares
  null and leaves `family` out of `required`: a PUT that leaves `family` out
  removes the option, and so does a null in a merge patch, after which the read
  answers `ipv4`. Announced in 3.4.0 (#306). Migration note in
  `docs/migration-v3-to-v4.md`. (#346) (#404)
- **BREAKING: curated string fields refuse a newline and a carriage return on
  write.** One check in the type gate (`check_schema_types`) refuses them in
  every curated string, so the refusal no longer depends on the per-field
  `LINE_RE`/`ONE_LINE_RE` patterns, which had disagreed about `\r`; the only
  opt-out is `system.notes`, marked `x-uapi-multiline`. Free-text fields such as
  descriptions are refused too. Announced in 3.4.0 (#276); migration note in
  `docs/migration-v3-to-v4.md`. (#344)
- **BREAKING: `network/routes.table` and `network/rules.lookup` accept a table
  name on write.** The request type of both is now a union of integer and
  string. A name is resolved exactly as netifd resolves it (number, then
  `default`/`main`/`local`, then `/etc/iproute2/rt_tables`) and stored as its
  id; a name that does not resolve answers 422 `invalid_format`, and an id of 0
  answers 422 `out_of_range`. The read still answers the id, so a plan stays
  stable when `rt_tables` changes, and a name stored by hand or by LuCI still
  reads as its id. The response type stays an integer, as in 3.x. Announced in
  3.4.0 (#240). Migration note in `docs/migration-v3-to-v4.md`. (#343) (#422)
- **A `wireless/interfaces` section without a `mode` no longer blocks its
  radio.** wifi-scripts sets up nothing for a section without a mode, so such a
  section no longer blocks a `wireless/devices` write that turns its radio on,
  and the validation sweep marks its errors `live: false`. A write to it is
  still checked as mode `ap`. (#404)
- **The code and the spec texts for OpenWrt 25.12 are removed.** 4.x does not
  install on 25.12, so uapi no longer looks for the WireGuard handler that
  netifd runs, and drops the rules of `wireguard.sh`: the nslookup check of an
  endpoint name before the commit, the `wg set` apply and the reads of that
  handler, and the parts of `X-Kernel-Status: blocked` that only 25.12
  answered. The descriptions of `X-Kernel-Status`, `X-Kernel-Applied`,
  `dhcp/servers.dhcpv4`, `network/interfaces.mtu` and the fields of
  `network/wireguard_peers` lose their 25.12 sentences. No answer changes on an
  OpenWrt main router that has wireguard-tools. On one without it, uapi read
  and checked the peers by the rules of `wireguard.sh`, which main does not
  ship, and now uses those of the handler that wireguard-tools installs.
  (#470)
- **BREAKING: `network/interfaces.listen_port` reads as the wireguard handler
  gives it to wg.** netifd parses no listen port, and the handler of OpenWrt
  main gives wg the number that ucode's `int()` reads from the stored value. A
  service name, such as `openvpn`, gives wg no port, so wg listens on a port
  that the kernel picks. The read gave the port of the name from
  `/etc/services`, such as 1194, or -1 for a name that does not resolve, and
  now gives null. A write of the interface no longer answers 422
  `out_of_range` while uci holds such a name, and a PATCH that switches to
  wireguard no longer answers 422 `conflict` for it. A PUT of the read removes
  the name, with no change for wg. A value that `int()` reads as a number, such
  as `0x10` or `1194x`, read -1 and now reads that number, 0 and 1194. A stored
  number outside 0 to 65535 still reads -1 and keeps both 422s, since wg refuses
  the whole config for it, and a PATCH that switches to wireguard over such a
  hidden number now answers 422 for a null too: send a port, or switch with a
  PUT. Migration note in `docs/migration-v3-to-v4.md`. (#471) (#470)
- **BREAKING: `dhcp/leases?family=v6` reads the leases of odhcpd over ubus,
  with the hostname that the client sent.** LuCI reads `ubus call dhcp
  ipv6leases` on OpenWrt main, since odhcpd can change or drop its lease file,
  and uapi now does the same. The entries do not change, because odhcpd writes
  only its bound leases to the file. In the file, odhcpd escapes each byte of a
  hostname other than a letter, a digit, `-`, `_` and `.`, and puts
  `broken\x20` before a name that it does not accept. So a client that sent
  `foo!` read `broken\x20foo\x21`, and now reads `foo!`. A control byte, the
  backslash and each byte that is not part of valid UTF-8 read as `\x` and two
  lowercase hex digits, as LuCI shows them, for the v4 leases too. `expires_at`
  is the time of the read plus the lifetime that odhcpd gives. Migration note
  in `docs/migration-v3-to-v4.md`. (#472) (#473)
- **BREAKING: `network/interfaces` takes `username`, the write-only `password`
  and `has_password` on proto pppoe, ppp and wwan, and a write that changes
  `proto` removes them unless it sends them.** A client could not set the
  PPPoE login of a wan through the curated API, and a PUT of such an interface
  removed `username` and `password` from uci, because a PUT removes each option
  that the resource does not emit. The three fields of proto openvpn now apply
  to these protos too: ppp.sh gives both to pppd, and wwan gives both to the
  handler of the modem that it finds. A PUT that keeps the proto and leaves
  `password` out now keeps the stored one, as for every write-only secret, and
  a PUT that leaves `username` out removes it. Each proto sends the login to
  another party, so a write that changes `proto` removes both unless it sends
  them, as LuCI's protocol switch does. This also holds between pppoe, ppp,
  wwan and openvpn, and on a switch from a proto that uapi does not model, such
  as qmi, whose read hides them. On such a proto they still do not apply.
  Migration note in `docs/migration-v3-to-v4.md`. (#469)
- **BREAKING: a v4 lease that does not expire reads `expires_at` null.**
  dnsmasq writes 0 for an infinite lease time, and the read gave that 0, so a
  client that computed the time left got epoch 0. A v6 lease that does not
  expire already read null, and rpcd-mod-luci reads both as no expiry. Both
  families now read null for it. Migration note in
  `docs/migration-v3-to-v4.md`. (#474) (#475)
- **BREAKING: `sqm/queues.interface` takes a device name, as sqm-scripts
  reads it.** The hotplug of sqm-scripts starts the queue whose `interface`
  equals the device that came up, and LuCI offers a device for it. uapi took
  only the name of a uci network interface, so every write of the stock queue,
  which holds `interface 'eth1'`, answered 422, and `wan` passed although sqm
  never matches it. A write now takes a kernel device name, 1 to 15 characters
  without `/`, `:` or whitespace, and does not check that the device exists,
  since a device such as `pppoe-wan` exists only while its interface is up. A
  uci interface name longer than 15 characters answers 422.
  `network/interfaces` describes `runtime.l3_device`, which gives the device of
  an interface. Migration note in `docs/migration-v3-to-v4.md`. (#477) (#478)
- **BREAKING: an absent option of `sqm/queues` reads the value that
  sqm-scripts gives it.** `download`, `upload`, `qdisc`, `linklayer` and
  `overhead` read null when the option was absent, although `defaults.sh` of
  sqm-scripts then applies 14698, 2302, `fq_codel`, `none` and 0. They now read
  those values, as a schema `default`. LuCI writes the options, so a queue that
  it made reads the same. Migration note in `docs/migration-v3-to-v4.md`.
  (#480) (#481)

### Removed

- **BREAKING: openvpn becomes a proto of `network/interfaces`, and
  `openvpn/instances` goes.** On OpenWrt main, the platform of 4.x, the openvpn
  package runs a tunnel as a netifd protocol, with no init script and no
  `/etc/config/openvpn`, so `openvpn/instances` read sections that nothing ran,
  and each write answered 503 `init_script_missing`. `network/interfaces` now
  takes `proto: "openvpn"`, with the options that `/lib/netifd/proto/openvpn.sh`
  reads as fields of that proto only: the 3.x field set, with the transport as
  `ovpnproto`, without `enabled`, `status`, `comp_lzo`, `compress`,
  `ncp_ciphers` and `ncp_disable`, and with `config`, `data_ciphers`,
  `username`, and the write-only `password` and `cert_password`. Each reads as
  netifd hands it to the handler. A write with several `data_ciphers` entries
  answers 422 `conflict`, because openvpn keeps only the last. `peerdns` and
  `nohostroute` apply to openvpn too. A POST without an id names the tunnel
  `vpn_<rand>`. `/openvpn/instances` answers 404, and `openvpn` and
  `openvpn:instances` leave the scope tree. No 3.x release announced the
  removal: v3 takes no more releases, and the path cannot work on the platform
  of 4.x. At the first boot on OpenWrt main, the openvpn package copies each
  `config openvpn` section into `/etc/config/network` once, and a section that
  was off on 3.x then runs. Migration note in `docs/migration-v3-to-v4.md`.
  (#468)
- **BREAKING: `dhcp/leases6` merges into `dhcp/leases`.** The endpoint is gone;
  `GET /dhcp/leases` still returns the IPv4 leases and `GET
  /dhcp/leases?family=v6` the IPv6 ones from odhcpd. The entry id is
  the MAC for v4 and the IP for v6, so a v6 entry is looked up as `GET
  /dhcp/leases/<ip>?family=v6`. The `dhcp:leases6` scope leaves the scope tree
  with the endpoint. Announced in 3.5.0 (#320); migration note in
  `docs/migration-v3-to-v4.md`. (#351)
- **BREAKING: `unsupported_media_type` leaves the `ErrorEnvelope.code` enum.**
  It was reserved and never emitted (uapi never rejects a body on
  `Content-Type`); the audit of emitted vs declared codes found it the only dead
  one. Announced in 3.5.0 (#323); clients branching on 415 must drop that
  branch. Migration note in `docs/migration-v3-to-v4.md`. (#349)
- **BREAKING: `network/interfaces.ip6prefix` no longer accepts a space-separated
  string on write.** The request type is array-only in both directions; a string
  answers 422 `invalid_type`. Announced since 3.2.0 in `docs/deprecations.md`,
  moved to "Removed in past releases" under 4.0.0, and the entry left the spec's
  "Upcoming in v4" block. The `x-uapi-write-string` marker is gone with it; the
  remaining `x-uapi-*` markers are documented once in `docs/versioning.md`
  (#329). Migration note in `docs/migration-v3-to-v4.md`. (#342)

### Fixed

- **The request schema of `snmpd/accesses` lists each field that a write
  needs.** Every write refuses an access without `context`, `version`, `level`,
  `prefix`, `read`, `write` or `notify`, because snmpd.init skips such an
  access and snmpd drops one without a context. The schema listed only `group`
  in `required`, so a client found out at the write. It now lists the eight
  fields for POST and PUT. No request that passed before is refused. (#478)
- **The SBOM lists every dependency of the package.** `tools/gen_sbom.sh` read
  only the first line of `DEPENDS`, so the SBOM of 3.5.0 left out
  `ucode-mod-fs`, `ucode-mod-digest`, `ucode-mod-log`, `ucode-mod-io` and
  `rpcd-mod-iwinfo`. It now reads the whole list, and the `netifd` of
  `EXTRA_DEPENDS`. (#465)
- **`POST /system/password` answers 422 for a user that does not exist.** uapi
  checked only the shape of `user`, so for an unknown user busybox passwd
  exited 1, and uapi answered 500 `internal_error` and logged it at
  `daemon.err`. A user that `/etc/passwd` does not hold now answers 422
  `validation_failed` with code `conflict` on `user`, and passwd does not run.
  The request failed before too, so no request that succeeded is refused.
  (#446)
- **BREAKING: on OpenWrt main, a WireGuard key that the ucode handler skips is
  an error, and its peer gets no route.** The handler matches a key as uci holds
  it, so it skips a peer whose `public_key` holds whitespace or a `#` comment,
  and leaves out such a `preshared_key`, or one that uci holds as a list. uapi
  judged the key as wg reads it under wireguard.sh, so it reported no error, and
  a write of the peer answered 200 and installed the routes of
  `route_allowed_ips` for the peer that the handler skips. Such a stored key now
  blocks every write of its peer there with 422 `invalid_format`, under the
  stored-error rule that 3.5.0 announces (#308), so no write installs a route
  for the peer. The `allowed_ips` or `endpoint_host` of a peer that the handler
  skips does not keep its interface down. Note in `docs/migration-v3-to-v4.md`.
  (#436)
- **A stored value that LuCI or the daemon takes blocks no write.** v4 checks
  each stored section against the schema of its resource (#308), and the
  schemas take what the platform takes, as in 3.5.0 (#410). The rules on what a
  daemon reads take more too: a `network/rules` form that netifd installs, such
  as an `ipproto` of `tcp`, a `wireless/devices` power or channel above the
  write bound and a `wireless/interfaces.mode` of `wds`, which wifi-scripts
  skips as it skips `ahdemo`, are no error. The firewall reads a policy, a
  target, `reflection_src` and a family as fw4 does, and a scalar port or proto
  option of a rule as its words. A numeric route type reads as netifd reads it,
  so `010` is `prohibit`. A `dhcp/servers.leasetime` with a year suffix, which
  stops dnsmasq, is refused on write, and a `mwan3/globals.mmx_mask` that is not
  a 32-bit number blocks the write. The migration doc lists what a read now
  gives. (#405)
- **BREAKING: `wireless/interfaces` reads one type for each option that uci can
  hold as a list.** 3.x read a stored list of `device`, `network`, `ssid`,
  `nasid`, `mobility_domain` or `r1_key_holder` as an array while its response
  schema said string, so a client with typed fields could not model them.
  `device` and `network` now always read as an array, or null, of the words that
  netifd splits at any whitespace, so a stored `radio0` reads `["radio0"]`. A
  write still takes a string or a list, and stores one entry as a string, as
  LuCI and `wifi config` write it. The other four always read as a string, or
  null: the text that wifi-scripts gives the daemon for a stored list, which is
  the JSON text of the list for `ssid` and the entries joined by spaces for the
  others. A stored list is no error, and a PUT of the read passes. The request
  schema of these four drops an `items` keyword that had no effect. A client
  must take an array for `device` and `network`. Migration note in
  `docs/migration-v3-to-v4.md`. (#405) (#451)
- **`mwan3/rules.proto` takes on write what iptables takes, and
  `mwan3/rules.family` reads what mwan3 runs.** A write takes a protocol name in
  any case, since iptables lowercases it, `mobility-header`, and an octal
  number with more leading zeros, such as `000017`, which 3.5.0 took and the v4
  request schema refused. A `family` stored as a list read as an array outside
  the schema, which blocked every write of the rule. It now reads as the string
  that `config_get` joins, such as `ipv4 ipv6`, and an empty one reads null.
  mwan3 runs the rule for both families on any value other than `ipv4` or
  `ipv6`, so the response schema drops its enum, and such a value blocks no
  write. A write still takes only `ipv4`, `ipv6` or `any`. 3.x read a list as an
  array, and `ipv4 ipv6` or an empty string outside its enum. A client that
  checks the enum of the read fails loudly on such a value, as in 3.x. (#435)
- **A WireGuard peer remove checks every section that it sets again before it
  changes the kernel.** A remove of a key that other sections of the interface
  hold set the first of them again, then refused a later one with a malformed
  preshared key or an `allowed_ips` entry marked `+` or `-`. The restore refuses
  that section before it changes the kernel, so the kernel kept what the remove
  had set. Only a hand edit stores such a section. (#424)
- **The restore sets a WireGuard peer with a host and no port with port 51820 on
  OpenWrt main.** Both proto handlers give wg port 51820 for such a peer, and
  the kernel apply of a write did too, but the restore on main left the endpoint
  out. The read of `endpoint_port` stays null. (#424)
- **BREAKING: uapi reads the `If-Match`, `If-None-Match`, `Idempotency-Key`
  and `X-Request-Id` headers.** uhttpd-mod-ucode sets no `HTTP_*` variable for
  them, and uapi read only those variables, so it ignored the headers. uapi now
  reads them from `env.headers`, which holds every request header. A header
  that is not empty wins over its query form, and an `X-Request-Id` header only
  when it matches `^[A-Za-z0-9_-]{8,128}$`. A request with one of the headers
  now gets the answer that the 3.5.0 spec declared for the header, where 3.5.0
  answered as if the header was not there. A write with a stale `If-Match`, or
  with an `If-None-Match` that matches, answers 412 and writes nothing. A GET
  with an `If-None-Match` that matches answers 304 with no body. A POST that
  repeats an `Idempotency-Key` replays the first response, or answers 409 for
  another body. A valid `X-Request-Id` is echoed and logged in place of a new
  ULID. A POST with an `Idempotency-Key` header outside
  `^[A-Za-z0-9_-][A-Za-z0-9_.:-]{0,127}$`, such as a base64 key, answers 400
  `bad_request` as `?idempotency_key=` does, where 3.5.0 answered 201. The
  3.5.0 spec declared no pattern for the key. 3.5.0 made a write that the
  precondition of the request refused, and a retry with the same key created a
  second section. The spec now declares the pattern on `?idempotency_key=`, and
  `?request_id=` on every operation. Migration note in
  `docs/migration-v3-to-v4.md`. (#431)
- **A feed write answers when the feed host does not.** `POST /packages/feeds`
  runs `apk update` after it writes the feed file, and apk waits 60 s for a
  fetch that makes no progress. With a host that did not answer, uhttpd killed
  the request at its 60 s timeout. The client got no answer, and the apk that
  ran on kept its database lock, so the next apk write answered 500. uapi now
  passes `reload_budget_s` of `config limits` (20 s unless set) to apk as
  `--timeout`, and kills `apk update` when it runs longer. The request then
  answers 200 with the feed written, and `update_status` says that `apk update`
  did not finish within the bound and was killed. `apk add` and `apk del` get
  the same `--timeout` but are not killed, because a kill can leave a package
  half installed. An install whose refresh was killed does not try the add
  again. (#447)
- **The spec says more exactly what a write takes.** The request schemas of
  `snmpd/accesses` `level` and `version`, `snmpd/groups` `version` and
  `unbound/server` `rebind_protection` no longer carry the pattern of the read
  beside their enum. That pattern admits values that the enum refuses, such as
  `any`, so it read as a wider bound. The descriptions now state three rules
  that only an `allOf` held, which a client that drops `allOf` could not see:
  NOTRACK on `firewall/rules` requires `match.src_zone`, a `use_dhcp` of false
  on `system/timeservers` requires `server`, and proto wireguard requires
  `addresses`. They also say how a write removes each write-only secret, which
  a null keeps. The server takes the same requests as before. (#449)
- **A write after which procd gives up on dnsmasq starts it again, or says that
  it is down.** The SIGHUP that the reload of dnsmasq.init sends right after
  procd restarts an instance can kill the new dnsmasq on a slow router. procd
  starts it again 5 s later and counts each such stop, and a reload does not
  reset the count. At the sixth stop in a row, procd gives up on the instance
  until the next reload, so DHCP and DNS stay down. The write that caused it
  answered 200 with `X-Reload-Status: ok`. A write that reloads dnsmasq, a
  `system` or `system/timeservers` write included, now waits 1 s after the
  reload and reads the instances from procd. When procd has given up on one,
  uapi runs `/etc/init.d/dnsmasq stop`, waits up to 2 s until procd lists no
  dnsmasq instance, and runs `/etc/init.d/dnsmasq start`, once per request. A
  start sends no SIGHUP, and the new instance counts from zero. The write keeps
  its commit. It answers `X-Reload-Status: ok` when dnsmasq runs
  again, and syslog holds `uapi-dnsmasq-recovery` with the request id. When
  dnsmasq stays down, it answers the new value `X-Reload-Status: stopped`, with
  the new header `X-Reload-Stopped`, which names each instance as
  `dnsmasq/<instance>`. When the start of dnsmasq has not ended within its 5 s,
  `unverified` wins, and `X-Reload-Stopped` comes beside it. `POST
  /uapi/services/dnsmasq/recover` starts it again. This holds for a POST, a PUT,
  a PATCH and a DELETE, which already carried the reload headers, and for the
  `POST /uapi/batch` 207. A raw write says it in `reload_note`. The stop and the
  start take their time from what is left of `reload_budget_s`, and uapi skips
  them and answers `stopped` when less than 10 s are left, so they add nothing
  to the time bound of a write. `GET /uapi/diagnostics` has a new field
  `stopped_instances`, which lists each instance that procd gave up on and will
  not start again on its own, as `{"service": "dnsmasq", "instance":
  "cfg01411c"}`. A stop that procd starts again 5 s later still answers `ok`.
  Additive. (#457)

## [3.5.0] - 2026-11-21

### Added

- **`/diagnostics` reports interrupted writes.** A write now records itself in
  `/var/run/uapi-interrupted-writes/` before the commit, under the package lock
  so the record and the commit are ordered together, and removes the record when
  it returns. When uhttpd kills the request process after the commit (client
  disconnect or `script_timeout`), or the write throws after it, the record
  survives: `GET /diagnostics` lists it under `interrupted_writes` with the
  packages, the request id, the staged sections and whether the reload had
  started. A record is named by the pid and the start time of its process, so a
  later process that gets the same pid does not hide it. Report only, and uapi
  still never finishes or restores another request's write. Additive. (#341)
  (#384)

- **Request bounds are configurable from `config limits` in
  `/etc/config/uapi`.** `max_body_bytes` (default 262144), `max_body_containers`
  (2000), `body_read_s` (10) and `reload_budget_s` (20) were compile-time
  constants; they are now read per request, with the compiled values as defaults
  and accepted ranges that ignore out-of-bounds values. An option can lower a
  bound and not raise it above its default: the body is parsed before the bearer
  check, so a raised body bound let a request without a token make the parse
  take hundreds of MB, and the time bounds at their defaults already fill
  uhttpd's 60 s. `GET /diagnostics` reports the effective values under `limits`,
  which its spec requires. Additive. (#339) (#374) (#389)
- **`POST /batch` results carry per-operation headers.** Each entry of the 207
  `results` array now has a `headers` object with the headers of the
  sub-request's own response: its own `X-Request-Id`, and on a 200 the `ETag` of
  the body, so a client can chain an `If-Match` after a batch. The reload and
  kernel outcome stays on the 207, one for the whole batch, because a
  sub-request runs no commit and no reload of its own. Additive. (#338) (#389)

### Changed

- **On OpenWrt main, a wireguard peer write waits for netifd to restart the
  interface.** The ucode proto handler of OpenWrt main restarts a wireguard
  interface on every peer change, and the kernel apply ran during that restart,
  so it skipped the interface: a peer that wg refuses was committed with a 200,
  and the interface stayed down. The apply now waits up to 8 s for the restart
  to end, and a restart that does not end fails the write with 500
  `reload_failed_restored` and a restore. The handler sets all the peers of an
  interface or none, so the same 500 answers a write to an interface that
  another stored peer already keeps down (#370). The 200 that this replaces left
  a peer committed and the interface down, a state that no caller could rely on,
  which is the carve-out of `docs/versioning.md` for a tightening in a patch.
  OpenWrt 25.12 is unchanged. (#366)

### Deprecated

- **The v4 announcement adds nine changes, and says more about two others.** In
  v4 a `managed` other than `true` or `false`, a `validate` other than `1` and
  an empty `cursor` answer 400, where 3.x ignores them. Two firewall reads say
  what fw4 applies (#408), a lease without a client id reads `duid` null (#392),
  a mwan3 `loglevel` of `err` or `warn` and a member `metric` above 256 answer
  422 (#407), and the HTTP token mint refuses a scope that the server does not
  know (#415). `network/rules.ipproto` takes only an integer in the request
  schema, a `dhcp/servers.leasetime` with a year suffix and a bridge-VLAN port
  name longer than 15 characters answer 422, and some firewall, uhttpd and route
  reads give the value as the daemon parses it (#405). An empty
  `mwan3/interfaces.family` reads `ipv4` too, and the v4 schema declares
  `family` as a string that every response holds. The refusal of a write over a
  stored error covers the schema checks, and a value that the platform takes is
  no error. `docs/deprecations.md` and the "Upcoming in v4" block of the spec
  now say so. (#414)
- **The v4 announcement says that `dhcp/leases` will refuse an unknown
  `family`.** 3.x ignores the parameter, so `?family=ipv6` or `?family=` lists
  the IPv4 leases. In v4 a value other than `v4` or `v6` answers 400
  `bad_request`, as `getDHCPLeases` of LuCI refuses an unknown family. (#391)
- **The v4 boolean change names the reader of each option and the three defaults
  that move with it.** The announcement of #310 said that every boolean field
  would follow the uci blob converter. In v4 each option reads as the daemon
  that consumes it reads it, an absent `system.log_remote` reads true and an
  absent `usteer/config.syslog` false, as logd and usteer read them, and
  `sqm/queues.enabled` reads true only for a value that sqm-scripts takes as 1.
  `docs/deprecations.md` and the "Upcoming in v4" block of the spec now say so.
  (#369)
- **The v4 announcement says what the v4 branch does.** It no longer says that
  this major accepts both forms of every announced change: that holds for
  `ip6prefix` alone. It adds that a `wireless/interfaces` write with no `mode`
  stores none in v4, and that a write that only disables a section with a stored
  error is refused. (#376)
- **The rest of the v4 program is announced in the published spec and
  `docs/deprecations.md`.** The "Upcoming in v4" block of `/api/v3/openapi.json`
  and the "Announced response-shape changes" section now also list four changes.
  The special endpoints move under `/uapi/...`, and the `path` label of the
  metrics follows them. `dhcp/leases6` merges into `dhcp/leases?family=v6` with
  its `dhcp:leases6` scope, so a token that holds `dhcp:leases` reads the IPv6
  leases too. Every resource returns a `runtime` object, and dead error codes
  leave the enum. The deprecation window runs from this release, not from v4.
  (#345) (#376)

### Fixed

- **`network/interfaces` stores one address as an option on a proto that uapi
  does not model, as LuCI does.** A write stored `ipaddrs` and `ip6addrs` as a
  uci list. netifd hands a list only to a handler that declares the option as
  one, and 6in4, gre, ipip and vxlan declare `ipaddr` and `ip6addr` as strings.
  So a PATCH of `ipaddrs` on a 6in4 tunnel answered 200, and the tunnel took the
  wan address as its local end, and a PATCH of `ip6addrs` left it without an
  IPv6 address. A write now stores one value of `ipaddrs`, `ip6addrs` or
  `ip6prefix` as an option on such a proto. It refuses several values with 422
  `conflict` when the handler declares the option as one value in `ubus call
  network get_proto_handlers`, because netifd hands it none of them. That
  refusal uses the carve-out of `docs/versioning.md` for a payload that produced
  broken state no caller can rely on. The validation sweep lists a stored list
  that the handler drops, and a PATCH that sends the value stores it as an
  option. (#412)
- **A read of a value that the platform takes conforms to its Response, and a
  write takes more of the values that LuCI writes.** An audit compared each
  schema constraint with LuCI and with the daemon that reads the option. A
  Response declared a bound or an enum that a stored value broke, in a
  configuration that LuCI or the daemon takes, such as `option metric '-1'` on a
  `network/interfaces` section, `option type 'bonding'` on a `config device`,
  the `HELPER` target that LuCI writes on a firewall rule, `option mode
  'ahdemo'`, `option encryption 'sae-compat'`, an mwan3 `count` above 10, an sqm
  `script` such as `simplest_tbf.qos`, or an unbound `ttl_min` above 86400.
  These Responses now take the value, which is branch (b) of the type carve-out
  in `docs/versioning.md`. No read changes, so nothing fails: a client that
  validated such a read failed and now passes. Where a write does not take the
  value, its bound moved to `x-uapi-write`, and the server refuses only a write
  that changes a field to it, with the same code and message as before. A write
  that sends the stored value back passes, such as a PUT of the read, which a
  full-body client sends, and the description of the field says so. A
  `firewall/rules` PUT of `HELPER` stays refused, because a PUT removes the
  `set_helper` option, which uapi does not model, and firewall4 skips a HELPER
  rule without it. Some of these values blocked every PATCH of their section and
  no longer do: a device or radio type that uapi does not write, a `vid` of 0,
  mode `ahdemo`, an unbound `rebind_protection` other than 0, 1 or 2, a
  `reqprefix` with an `:IAID`, a negated firewall port with a blank after the
  `!`, the `snat_ip` of an NPT rule, and an EAP SSID without a key, as LuCI
  writes it. Such an SSID needs a key only in a write that changes its
  encryption. A write also takes values that LuCI or the daemon takes and 3.4.0
  refused, which is an addition, such as the negated port, mark and DSCP forms
  with a blank, `sae-compat`, `wpa3-192`, `wpa-mixed`, `psk3`, `psk3-mixed`, a
  `network/rules.priority` above 32766, an mwan3 rule `proto` that iptables
  parses, an mwan3 `mmx_mask` in decimal or octal up to 32 bits, a `leasetime`
  of `infinite` or `deprecated`, and a `system.hostname` with a trailing dot. A
  PUT that sends back the `id` of an interface that LuCI named, such as `4g`,
  passes. A fix that would read another value, such as a firewall verdict in
  lower case, waits for v4. (#410)
- **On OpenWrt main, wireguard peers follow the proto handler that leaves out a
  value wg would refuse.** Since openwrt ecd9120f04, the ucode handler of main
  leaves out a peer whose key is not a WireGuard key, and the line of a
  preshared key, an endpoint or a keepalive that wg would refuse, where wg
  refused the whole config before. uapi still read and set such values as
  before: a write to another field of such a peer answered 500, the restore
  reported a peer with an unreadable preshared key as not restored, a read gave
  the keepalive or the port that wg reads instead of what the handler leaves
  out, and a switch to wireguard or an enable of the interface was refused for
  such a stored value, which no longer keeps the interface down. The read, the
  kernel apply, the restore and that refusal now follow the handler. On OpenWrt
  main, a read of `disabled`, `route_allowed_ips`, the endpoint port or the
  keepalive of a peer changes where the handler leaves the value out, and so
  does the ETag of that peer. 25.12 is unchanged. (#398)
- **The `Link` to the next page of a curated list keeps `managed`.** The link
  is relative, so it replaced the whole query, and the second page of
  `?managed=false` listed the managed sections too. (#399)
- **The install says when uhttpd does not run after its restart.** The feed of
  25.12.6 was rebuilt after the release, and `uhttpd` and its plugins do not pin
  each other's version, so `apk add uapi` installed `uhttpd-mod-ucode`
  2026.11.05 next to the `uhttpd` 2026.08.24 of the image, which then does not
  start: neither uapi nor LuCI answered, and the install said nothing. The
  post-install hook now checks that procd runs every uhttpd instance, and when
  one does not, prints the commands that upgrade `uhttpd` and its `uhttpd-mod-*`
  together. `docs/installation.md` asks for that upgrade before the install.
  (#395)
- **A wireguard peer apply refuses an `allowed_ips` marker that follows a
  space.** `wg set` drops every space of the list before it reads a `+` or `-`
  marker. So a stored entry with a space before its marker got past the check,
  and made the list an incremental update, which adds prefixes to what the peer
  holds instead of replacing them. On 25.12 the space had to be a tab, a line
  break or an escaped space such as `\040`. On OpenWrt main a plain space in a
  `list` entry was enough. The apply and the restore now refuse such an entry,
  as they refuse a marker at the start. A write that sets such a stored peer
  again, such as a DELETE of another peer of its interface, answered 200 in
  3.4.0 and now fails with 500 `reload_failed_restored`. A restore that sets
  one, which reported the write as restored, now reports
  `reload_failed_unrecovered`. This refusal of an `allowed_ips` entry with
  whitespace before its `+` or `-` uses the carve-out of `docs/versioning.md`
  for a payload that produced broken state no caller can rely on: the peer kept
  prefixes that its stored list does not hold. (#386)
- **Every list that pages declares `limit`, `cursor` and its paging headers in
  the spec.** No list declared the `limit` and `cursor` query parameters, and
  the read-only lists (`dhcp/leases`, `dhcp/leases6`,
  `network/wireguard_kernel_peers`) did not declare the `Link` and
  `X-Next-Cursor` headers that they send. The pattern of `X-Next-Cursor` also
  refused the cursor of a lease, which holds `.` or `:`. (#385)
- **`network/wireguard_kernel_peers` names the interfaces whose kernel it could
  not read.** When `wg show <interface> dump` failed on an up interface, or
  printed a shape that uapi does not read, the collection listed nothing for it
  and answered `200 []`, which reads as a kernel that holds no drift. It still
  lists nothing for such an interface, and now names it in the new
  `X-Kernel-Unread` response header, on the list and on a read by id. An absent
  header means that every up interface was read. The header is new, which is an
  addition under `docs/versioning.md`. (#380)
- **The description of `dhcp/servers.dhcpv4` says what an unset value does on
  each platform.** It said that dnsmasq serves on every value but `disabled`.
  Since openwrt `6f30f08d0e`, the dnsmasq of OpenWrt main reads an unset
  `dhcpv4` as `disabled`, so a server that reads `dhcpv4: null` serves DHCPv4 on
  25.12 and not on OpenWrt main. The description and `docs/resources.md` now say
  so, and that LuCI's setup writes `server`. Test 57 checks the unset case on
  both platforms, where it had stopped testing it. (#381)
- **`network/wireguard_peers` reads, routes and restores peers as the ucode
  proto handler of OpenWrt main does.** Where netifd has
  `/lib/netifd/proto/wireguard.uc`, uapi modeled the shell handler of 25.12 and
  reported keys and prefixes that the platform refused. It now follows that
  handler: no `printf %b` expansion of a stored value, one entry per list item,
  one route per entry with the prefix length that `int()` reads, no route for a
  peer without a key, and `disabled` and `route_allowed_ips` on only for `1`. A
  prefix length with a leading zero is refused under the shell handler only,
  where netifd reads it as octal. OpenWrt 25.12 is unchanged. (#366)
- **`dhcp/leases6` lists the leases of odhcpd, and `dhcp/servers` counts them.**
  odhcpd writes each lease on a line that starts with `#`, which the reader
  skipped, so the list was always empty and `runtime.active_leases_v6_iface` was
  always 0. The reader now takes those lines, as rpcd-mod-luci does for LuCI,
  from the `leasefile` of the odhcpd section, and skips a line whose fields do
  not parse. `interface` is the device that odhcpd names, for example `br-lan`.
  `dhcp/servers` matches it to the `l3_device` of its interface, and counts a
  lease of several addresses once. (#367)
- **The next page of `dhcp/leases` and `dhcp/leases6` loads.** A lease has no
  `id`, so the cursor read `c_null`, and following it answered 400
  `invalid_cursor` after the first page of 100 leases. The cursor is now the
  `ip` of the last entry of the page. (#367)

### Security

- **`wireless/interfaces` refuses WEP where the router cannot run it.** On
  OpenWrt 25.12, a section with `encryption wep` gave hostapd no WEP key, so the
  SSID ran open, and uapi answered 200. A write now answers 422 `conflict` on
  `encryption` for a value that starts with `wep`, unless the router sets WEP
  up. That needs the shell wifi-scripts and the daemon of the mode built with
  WEP: hostapd in mode ap, wpa_supplicant in mode sta or adhoc. The ucode
  wifi-scripts, which OpenWrt builds by default, give the daemon no WEP key, so
  such a write is refused on a stock image. uapi asks `hostapd -vwep` or
  `wpa_supplicant -vwep`, as LuCI does, only for a WEP value and only without
  the ucode wifi-scripts. Mode mesh takes no WEP. A stored WEP value shows in
  the validation sweep, and a write that leaves it as it is still passes, unless
  it sets the SSID up or changes its mode. This refuses requests that 3.4.0
  accepted, under the security carve-out of `docs/versioning.md`: the client
  asked for encryption and got an open network. It fails loudly, with the 422. A
  `wireless/devices` write that turns on a radio with such an enabled SSID
  answers 422 `conflict` on `disabled`. A stored `wep-open` or `wep-shared`,
  which LuCI writes, broke the Response enum and blocked every write of the
  SSID. Read and write take them now, under the same rule. (#409) (#411)

## [3.4.0] - 2026-11-04

### Deprecated

- **The v4 program is announced in the published spec and `docs/deprecations.md`.** The "Upcoming in v4" block of `/api/v3/openapi.json` and the "Announced response-shape changes" section of `docs/deprecations.md` now list every breaking change queued for v4: table names on write for `network/routes.table` and `network/rules.lookup`, the default refusal of newlines and carriage returns in curated strings, the `mwan3/interfaces.family` rule, the null read for a `wireless/interfaces` section without `mode`, the LuCI-style refusal of writes over a stored error, and the boolean reads that will follow the platform's converters. The deprecation window runs from this release, not from v4. (#316)
- **The announced v4 program no longer lists the mount move.** The mount is intrinsic to the major: one installation serves exactly one API major, the prefix flips at the package upgrade, and a generated client takes the new base URL from the v4 spec's `servers` block. The v3 precedent did the same: the 2.5.0 "Upcoming in v3" block carried ten bullets and no mount bullet, and `docs/migration-v2-to-v3.md` carried the move. The v3-to-v4 migration document carries it too. (#333)

## [3.3.0] - 2026-11-03

### Added

- **`dhcp/servers.dhcpv4`, `ra_flags` and `ra_slaac`** are the options that odhcpd.defaults writes
  into the stock `lan` section. A PUT removed them, as it removes every option that the resource
  does not model, so the router advertisements of `lan` lost the managed flag (M), and DHCPv4
  stopped where `dhcp/odhcpd` sets `maindhcp`. A PUT that leaves them out still removes them, so a
  client keeps them only once it sends them. `ra_flags` reads null when unset, which odhcpd takes
  as `other-config` only, and `["none"]` sets no flag. `dhcpv4` takes the four modes of `ra`.
  `ra_slaac` reads true when unset, as odhcpd does. The description of `ra_default` now says what
  odhcpd does with each value. (#283)
- **`GET /diagnostics` reports whether uapi uses each state directory.** The new field
  `state_dirs` holds each state directory under `/var/run`, keyed by its path, as uapi finds it,
  and the read creates and changes none of them. A directory reads `true` when uapi uses it,
  `false` when it does not, and `null` when it does not exist yet, as uapi creates it at its first
  write there. (#287)
- **`network/rules.suppress_prefixlength`, `tos`, `uidrange`, `ipproto`, `sport` and `dport`** are
  the match options that netifd reads on a `rule` and LuCI writes. A PUT removed them, as it removes
  every option that the resource does not model, so a PUT of a rule that LuCI configured changed the
  routing and answered 200. With `suppress_prefixlength: 0`, a rule that looks up `main` ahead of a
  VPN table sends every destination but the default route through `main`. Each field reads null when
  unset. `suppress_prefixlength` and `tos` read as netifd reads an integer, `ipproto` reads a decimal
  as an integer, and the other spellings and the three ranges read as uci holds them. A write takes
  an integer from 0 to 32 for `suppress_prefixlength` and from 1 to 255 for `ipproto`, as LuCI's
  form does, a `tos` of 0, 4, 8, 12, 16, 20, 24 or 28, and ports from 1 to 65534 and uids from 0 to
  4294967294 as plain decimals, alone or as a range that does not run backwards. The first two bounds
  are LuCI's, and netifd drops a rule whose `ipproto` is 0 and cuts a larger one to its low byte. For
  the others, netifd drops a rule whose `tos` is above 255, the kernel refuses the other `tos` values,
  port 0, port 65535, uid 4294967295 and a backwards range, and netifd wraps a larger port or uid into
  another number. A stored value in another form, such as a protocol name or a port with trailing
  text, passes a write that sends it back unchanged. A write that enables a disabled rule refuses a
  stored value only when netifd would drop the rule or the kernel would refuse it. Such a write
  answered 200 with no rule installed, so that refusal uses the carve-out in `docs/versioning.md`
  for payloads that produced broken state. (#288)
- **`network/wireguard_peers.allowed_ips` is optional.** LuCI leaves the list optional,
  wireguard.sh writes no `AllowedIPs` line for a peer without one, and wg sets such a peer with
  none. A stored peer without allowed IPs took no write at all, not even a PATCH that disabled it,
  and a POST or PUT without the field answered 422. These now answer 200, and so does a PATCH that
  sends `"allowed_ips": null`, which removes the list from uci and, on an up interface, from the
  peer in the kernel. `allowed_ips` leaves the `required` list of the Request schema. It stays
  required in the Response schema, because every read returns it, as null when unset. (#289)
- **`X-Reload-Status: unverified`** says that every init script of a write exited 0, but that the
  `dnsmasq --test` check after a dhcp write did not finish. The check is now killed after 10 s, and
  uapi cannot tell that bound from another `SIGKILL`, such as the OOM killer's. A killed check
  judges nothing, so the write keeps its commit and answers 2xx with this value. A raw write answers
  `reloaded: true` and a `reload_note` that says so, and a `POST /batch` that commits `dhcp` answers
  it in its 207. A client treats the value as a write that landed and whose dnsmasq config uapi did
  not confirm. A router that takes longer than 10 s to parse its dnsmasq config, such as a slow one
  with large adblock lists, answers it on every dhcp write. The value is new in the
  `X-Reload-Status` enum, which is an addition under `docs/versioning.md`. It also answers a reload
  that was still running when uapi stopped waiting for it, see the entry on the reloads under Fixed.
  (#291)
- **`413 payload_too_large`.** A POST, PUT or PATCH whose `Content-Length` is over 256 KiB (262144
  bytes), or whose body holds more than 2000 `{` and `[` characters, answers 413. uapi reads and
  parses the body before the bearer check, and `json()` takes about 1.6 KB for each object or
  array, so 1 MiB of `[{},{},...]` made a request without a token take 560 MB. The bounds keep that
  parse under about 13 MB. This refuses bodies that 3.2.0 read whenever they arrived in one part,
  under the security carve-out of `docs/versioning.md`: no curated request comes near them, since
  `/batch` takes at most 50 operations, and only a raw section with a list of thousands of entries
  could. uapi reads such a body and drops it, so the connection stays in step. (#293)
- **`network/wireguard_peers.runtime` reports what the kernel holds for the peer.** It was always
  empty, so a peer that `wg` changed by hand, or that a failed apply left behind, read as uci holds
  it, and since a PUT that changes nothing no longer sets the peer again, nothing reported the
  drift. uapi reads one `wg show <iface> dump` for each interface that a request reads, a
  collection GET included, and gives each peer `in_kernel`, whether the kernel holds a peer under
  the key that wg reads from the stored `public_key`, then the `endpoint`, `allowed_ips` and
  `persistent_keepalive` of the kernel, beside the fields that uci holds, and `latest_handshake`,
  `rx_bytes` and `tx_bytes`. The fields are null when the kernel holds no such peer.
  `allowed_ips` is in the form that the kernel prints, with the host bits cleared and IPv6 in its
  short form. uapi compares nothing and corrects nothing. Only a GET reads the runtime: a write
  answers `runtime: {}` and runs nothing for it under the lock, because its body comes before its
  kernel apply, and `X-Kernel-Status` says whether the apply landed. A GET in a `/batch` that
  writes answers `{}` too, since it runs before the apply of the batch. `runtime` is also `{}` when
  uapi did not read the kernel: the interface is not up, wg fails, wg prints a dump in a shape that
  uapi does not read, or the stored key gives wg more than a key or is too long to expand, so that
  a failed read never reads as a missing peer. The dump holds the private key of the interface and
  the preshared keys, and uapi drops them as it parses it. The Response schema documents the
  fields, which are new response fields under `docs/versioning.md`. (#298)
- **`GET /network/wireguard_kernel_peers` lists the WireGuard peers that the kernel holds and no
  uci section claims.** The `runtime` of `network/wireguard_peers` annotates each section, so a
  peer that a hand `wg set` added, or that a failed apply left behind, matched no section and no
  read reported it. The collection reads one `wg show <interface> dump` per up interface with
  proto=wireguard, the same dump that `runtime` reads, and lists each kernel peer that no section
  of `wireguard_<interface>` claims, keyed as wg reads the stored `public_key`, its later
  `PublicKey=` lines included. Disabled sections count as claiming, because the `runtime` of a
  disabled section already reports a peer that the kernel holds under its key, and a down interface
  or a failing `wg` lists nothing, as `runtime` answers `{}`. Each entry carries the interface, the
  public key, the endpoint, allowed IPs, keepalive, handshake time and byte counters of the
  kernel, and a stable `id`, the first 12 hex characters of the sha256 of the interface name and
  the key. Read-only: every write method answers `405 method_not_allowed`, a read takes no lock,
  and the scope is `network:wireguard_kernel_peers` under the `network` tree. (#303)

### Changed

- **`network/rules` takes a rule without a selector.** It required one of `in`, `out`, `src`, `dest`
  or `mark`, but netifd, the kernel and LuCI's form need none, and the rule that keeps the main table
  for every destination but the default route, `lookup main` with `suppress_prefixlength 0`, has
  none. A PUT of the read of such a rule answered 422. (#288)

### Fixed

- **`POST /tokens` cleans up before its commit, so a request killed during the cleanup loses no
  bearer.** A mint removed the rate-limit buckets and the last-used markers of the tokens that no
  longer authenticate, and folded their metric series into `token_id="-retired"`, after it
  committed the new token and before it answered. So a request that uhttpd killed during that
  cleanup left a committed token whose bearer no one had received. The mint now cleans up before
  its commit, under the same lock. `uapi-token create` cleans up before its commit too, so a name
  created again with it no longer keeps the state of the token that held the name before. No
  response changes. (#287)
- **`POST /tokens` and `uapi-token create` refuse a name that another section of the token store
  already holds.** `POST /tokens` answers `409 conflict`, and `uapi-token create` exits non-zero,
  as both did for a name that a token holds. This refuses a request that 3.2.0 accepted, under
  the carve-out of `docs/versioning.md` for a payload that produced state no caller can rely on.
  (#287)
- **The OpenAPI pattern of the token `name` in `POST /tokens` is `^[A-Za-z0-9_]{1,63}$`**, the
  names that the server takes. It admitted a hyphen, which the server refuses with 422. No request
  answers differently. (#287)
- **A token whose name is longer than 63 characters is rate-limited, and its last use is
  stamped.** Only `uapi-token` creates such a token, since `POST /tokens` takes at most 63
  characters. Its bucket file was named by the token, and the limiter took no name longer than 63
  characters, so every request of such a token was allowed. The last-used marker had the same
  limit, so `last_used_at` stayed unset. Both files of a longer name are now named by the sha256
  of the name. Such a token now gets `429 too_many_requests` past its rate, as every other token
  does, and `GET /tokens` and `/auth/whoami` show its `last_used_at`. The CLI takes the same names
  as before. A name longer than 238 characters still gets no series in `/metrics`, whose files are
  named by their labels. (#287)
- **An upgrade no longer leaves `/etc/config/uapi.apk-new`.** The package shipped a template at
  `/etc/config/uapi`, and apk keeps a changed file of `/etc` at an upgrade and writes the shipped
  copy beside it. The token store always differs, so every upgrade wrote the file. The template
  now lives at `/usr/share/uapi/config.template`, and the install hook copies it to
  `/etc/config/uapi`, mode 0600, only when that file does not exist. apk no longer owns the store,
  so an upgrade, a reinstall and `apk del` keep it. A sysupgrade keeps it as before, because
  base-files of OpenWrt 25.12.5 lists all of `/etc/config/` for it, and the package now also
  names the store in `/lib/upgrade/keep.d/uapi`. The upgrade from 3.2.0 or earlier keeps a store
  with tokens and deletes the `.apk-new` that the earlier upgrades left. Do not pass `--purge` to
  that upgrade, which loses every token. `uapi-token create` now creates a missing store with mode
  0600 too, where it followed the umask, and since libuci keeps that mode at each commit, the
  install hook sets mode 0600 on an existing store. (#286)
- **A PATCH that switches a `network/interfaces` section away from `wireguard` removes
  `private_key`, as a PUT does.** The read masks the key, so a PATCH did not count it among the
  options of the old proto and kept it, while it removed `listen_port` and `addresses`. LuCI's
  protocol switch removes it too. A PATCH that leaves the proto as it is still keeps a key that the
  read of that proto hides. Only the description of `private_key` changes in the spec. One payload
  sequence that 3.2.0 accepted now answers otherwise: a PATCH from `wireguard` to another proto,
  then a PATCH back to `wireguard` without `private_key`. 3.2.0 kept the old key and answered 200.
  The second PATCH now answers 422 `required` on `private_key`, and the old key is gone. A read
  never shows a key, so a client that does not hold the old one sends a new one, which changes the
  WireGuard identity of the interface. This is the tightening carve-out of `docs/versioning.md`:
  the key that the first PATCH kept was in no read, and a PUT of the same switch removed it, so no
  client could rely on it. The carve-out lets it ship in a patch, and it ships in this minor. It
  fails loudly, with the 422. (#289)
- **A WireGuard peer whose stored `public_key` holds a backslash can be written, disabled and
  deleted on an up interface.** Such a key comes from another writer, such as `/raw` or a shell,
  because a write of the resource refuses it. On an up interface, a DELETE of such a peer and a
  PATCH of it answered 500, and the restore after any failed write of a peer of that interface
  answered `500 reload_failed_unrecovered`, so the peer could not be removed through the API while
  the interface was up. When wg reads the stored value as the key alone, uapi now sets the peer, in
  a write or in the restore, and removes it, under the key that ifup gave wg for it. The restore
  also skips a stored peer whose key wg cannot read, with or without a backslash, because the
  kernel holds no peer under it, and goes on with the peers after it. A stored value that wg reads
  as more than the key alone, with or without a backslash, is refused by a write that sets the peer
  and by the restore, which then answers `reload_failed_unrecovered` before it changes the kernel
  of that interface. Its DELETE and a PATCH that disables it work. A value with a backslash that is
  longer than 512 bytes, which uapi does not read, is refused in the same way, and its DELETE
  answers 500 too. A write that sets such a key, or enables such a peer, still answers 422. No
  request or response schema changes. (#289)
- **`network/wireguard_peers.allowed_ips` reads the entries as wg splits them.** wireguard.sh joins
  a list with spaces, leaving out an empty entry, and makes each space a comma, and wg cuts the line
  at `#` and refuses an empty entry. So two prefixes that a tab separates are one entry, and a space
  at either end or next to another adds an empty entry, and wg refuses the config for either, so the
  interface does not come up. Such an option read as clean entries, so a PUT of the read stored a
  list that wg takes. It now reads as wg splits it, a list entry of two prefixes reads as two
  entries, and text after `#` is left out. Under the tightening carve-out in `docs/versioning.md`,
  three writes that passed now answer 422 for such an option: a write that leaves the peer enabled,
  a write of `network/interfaces` that switches its interface to wireguard or enables it, and a PUT
  of the read of a disabled peer. The first two left wg refusing the interface, and a PUT of the
  read stored entries that wg takes in place of ones that it refuses, without being asked. A write
  that leaves a peer disabled checks only the allowed IPs that it sends, so a peer that stores any
  allowed IP that wg cannot parse can now be disabled. The routes of `route_allowed_ips` are read
  from each word of the option, split at tabs and newlines too, as wireguard.sh installs them, and
  the restore gives wg the entries as it splits them, so a list entry of two prefixes keeps both
  routes and both allowed IPs. (#290)
- **`dhcp/hosts.tag` reads a list entry as the tags that dnsmasq.init sets.** dnsmasq.init joins the
  list with spaces and splits the words, so `list tag 'guest iot'` sets two tags, which read as one
  entry. An entry with a tab or a newline is split too, where before it made every write of the host
  answer 422. (#290)
- **`dhcp/dnsmasq.server` and `address` read an option as null.** dnsmasq.init passes them with
  `config_list_foreach`, which skips an option, so dnsmasq ignores an `option server`, which read as
  a list of one entry. A PATCH keeps such an option, and a write of a list stores the list in its
  place. (#290)
- **`dhcp/hosts.macs` takes `*` for a whole octet**, as dnsmasq does ("Ethernet addresses (but not
  client-ids) may have wildcard bytes", in its man page) and as the host form of LuCI does. Such a
  MAC answered 422. odhcpd cannot parse it and skips the whole host, as it does for one that LuCI
  stores, and the description says so. (#290)
- **`dhcp/odhcpd.maindhcp` reads true only for `1`, and a write that sends it stores `1` or `0`.**
  It read `yes` and `on` as true. dnsmasq.init stops serving DHCPv4 for a number above 0 in the
  section named `odhcpd`, and odhcpd takes `1` and `true` and keeps the value that it has for any
  other value or no option, because a reload does not reset it. So `yes` read true while dnsmasq
  kept serving, and `true` now reads false while odhcpd serves DHCPv4 and dnsmasq does too. A PATCH
  that sent the value that the read gave wrote nothing, so a PATCH of true kept `yes` and one of
  false kept `2`. A PATCH that sends the field now stores `1` or `0` even when the read already
  gives that value, so that both daemons agree. null still removes the option, and odhcpd then keeps
  its value until it restarts. The description says what each daemon and LuCI do. (#290)
- **`dhcp/servers.ra_flags` reads the flags that odhcpd sets.** uci's blob converter gives odhcpd
  the words of an option split at spaces and tabs, or each list entry whole, and odhcpd stops at the
  first word that is no flag name and keeps the flags before it. An option of spaces read null,
  which the description gives as `other-config`, so a PUT of the read removed it and turned the O
  flag on, and a word that ends in a newline read as a flag that odhcpd does not set. It now reads
  `["none"]` when odhcpd sets no flag. (#290)
- **A write to `dhcp/servers`, `dhcp/hosts`, `dhcp/dnsmasq`, `dhcp/odhcpd` or the raw `dhcp` package
  reloads unbound too, while procd runs it.** unbound reads `interface` and `ignore` of each server
  section, makes records of the `name` and `ip` of a host when `add_extra_dns` is set, reads
  `domain` and `port` of the dnsmasq section when it forwards local names to dnsmasq, and makes the
  directory of the odhcpd `leasefile`. It reloads on its procd trigger on `dhcp`, which a commit
  through libuci does not fire, so unbound kept its old config after a write that answered 200.
  unbound.init has no `reload_service`, so its reload starts the daemon, and uapi reloads it only
  while procd holds a `config.change` trigger for it, which it reads with a verbose `service list`,
  as a LuCI save does. That leaves unbound alone at boot, when unbound.init registers only a trigger
  on interface events, which starts unbound 3 s after the last of them. `X-Reload-Services` names
  `unbound` last, and a `POST /batch` lists it sorted. While `/etc/init.d/unbound` exists, such a
  write takes the lock of the `unbound` package, as a write to `unbound/server` does, whether
  unbound runs or not, and it asks procd for the trigger only once it holds its locks. So no write
  to unbound can restart unbound between the answer of procd and the commit, which would leave
  unbound on the config from before the commit. A restart that procd starts on its own, such as the
  one of the trigger on interface events at boot, takes no lock of uapi and can still fall there.
  When unbound ran before the write, the write waits 2 s for unbound to keep running. Two requests
  that 3.2.0 accepted can now be refused. A write after which unbound stops within 2 s answers
  `500 reload_failed_restored` and restores the previous config, or `500 reload_failed_unrecovered`
  when unbound stops on that config too: this uses the carve-out in `docs/versioning.md` for
  payloads that produced a state no caller can rely on, here DNS down, and it fails loudly. On a
  router where `/etc/init.d/unbound` exists, a write at the same moment as a write to
  `unbound/server`, `unbound/srv` or `unbound/ext`, or as a `system` write that can reload unbound,
  answers `423 locked`, whether unbound runs or not: no payload is refused, the same request
  succeeds on a retry, which a client already makes for 423, so `docs/versioning.md` counts no
  breaking change. (#291, #300)
- **A write to `system` reloads dnsmasq, odhcpd and unbound, and a write to `system/timeservers`
  reloads dnsmasq, each while procd runs it.** dnsmasq.init reads the hostname and
  `system.ntp.enabled`, odhcpd reads `timezone` and `zonename`, and unbound reads the hostname.
  dnsmasq and odhcpd have a procd trigger on `system`, and LuCI's ucitrack has `system` affect
  `dhcp`, on which unbound has one. uapi reloaded only `system` and `log`, or `sysntpd`, so these
  daemons kept the old values after a write that answered 200. A raw `system` write reloads the
  three daemons too. These writes run no `dnsmasq --test` check, so a dnsmasq config that was
  refused before, or that parses slowly, does not fail or undo a hostname or NTP change. With every
  daemon running, `X-Reload-Services` reads `system,log,dnsmasq,odhcpd,unbound` and
  `sysntpd,dnsmasq`. While `/etc/init.d/unbound` exists, a `system` write takes the lock of the
  `unbound` package before it asks procd, whether unbound runs or not, and when unbound ran before
  the write, it waits the full 2 s for unbound to keep running. A `system/timeservers` write takes
  no such lock. So the two refusals of the entry above apply to a `system` write too:
  `500 reload_failed_restored` or `500 reload_failed_unrecovered` when unbound stops after it, under
  the same carve-out, and `423 locked` at the same moment as a write to `unbound/server`,
  `unbound/srv`, `unbound/ext` or a dhcp write that can reload unbound, which is no breaking change.
  (#291, #300)
- **A dhcp write no longer starts a dnsmasq that the operator stopped, and no longer answers
  `503 init_script_missing` on a router without dnsmasq or without odhcpd.** `dhcp/servers`,
  `dhcp/hosts`, `dhcp/dnsmasq` and a raw `dhcp` write reloaded dnsmasq whether it ran or not, and
  dnsmasq.init implements reload as `start_service`, so the write started a dnsmasq that was
  stopped, for example to give port 53 to unbound. #280 avoided this only for `dhcp/odhcpd`. LuCI
  never starts it, because `stop` removes the procd service and its triggers. The same writes
  answered 503 on an image without dnsmasq, where odhcpd reads these sections, and a `dhcp/odhcpd`
  write answered 503 on an image without odhcpd. Every dhcp write now reloads dnsmasq, odhcpd and
  unbound each only while procd runs it, and when the `service list` call fails, since uapi then
  cannot tell. A write that answered 503 now answers 200. A write when none of the three runs
  answers `X-Reload-Status: no_reload` without `X-Reload-Services`, where `no_reload` meant until
  now that the write changed nothing, and a raw write then answers the `reload_note`
  `no daemon that reads this package runs, so none was reloaded`. A write while dnsmasq is stopped
  runs no `dnsmasq --test` check. (#291)
- **The `dnsmasq --test` check after a dhcp write is killed after 10 s.** It ran through a pipe with
  no time bound, so a config that dnsmasq could not finish reading, such as a `conf-file` on a mount
  that hangs, held the locks of the write until uhttpd killed the request at its 60 s script
  timeout. The client got no answer, and uci kept the new config without a restore. A killed check
  now judges nothing: the write keeps its commit and answers `X-Reload-Status: unverified`, see
  Added. The parse of a `conf-dir` with 500k adblock lines took 0.6 s on x86. `--test` now reads its
  stdin from `/dev/null`, as procd gives dnsmasq. (#291)
- **A PUT that changes nothing in uci no longer commits, reloads the daemon or sets a WireGuard
  peer again in the kernel.** A PUT set every option that it sent, so a PUT of the read rewrote
  the package, which drops its comments, ran the init scripts of the resource, and on
  `network/wireguard_peers` removed a peer without `endpoint_host` from the kernel and set it
  again, which reset its session. 3.2.0 fixed this for a PATCH only. A PUT now skips what a PATCH
  skips: a set of the value that uci holds, a delete of an option that uci does not hold, and a
  default that the read filled in for an option that uci does not hold, such as the
  `enabled '1'`, `disabled '0'` or `route_allowed_ips '0'` that a POST or a LuCI flag leaves out.
  This holds for the PUT sub-requests of a `POST /batch`, and for a raw PUT or PATCH, which skips
  an option that uci holds as sent, a boolean as `1` or `0` and a number as its text. A PUT of the
  read still writes what it stores in another form than uci holds, such as a list that uci holds
  as an option, a number in hex or a legacy option name, and the PUT of the read after it changes
  nothing. Two things follow for a client. An option that a PUT skips is not replayed over a
  commit that LuCI or a shell makes to the section during the request, so that commit keeps its
  value there, as under a PATCH, where the values of the PUT won before. A PUT or a PATCH of a
  section by its id, curated or raw, that changes nothing still answers `409 conflict` when
  another writer deleted the section during the request, as a PUT did before, where such a PATCH
  answered 200. This is a behavior fix with a header change, and the headers still report what ran: such a
  PUT now answers `X-Reload-Status: no_reload` and `X-Kernel-Status: no_kernel`, with no
  `X-Reload-Services` or `X-Kernel-Applied`, where it answered `ok`, and `ok` or `skipped` on a
  peer. Such a raw write answers `reloaded: false`, an empty `reload_services` and a
  `reload_note`, where it answered `reloaded: true`. No header, field, value or status is new.
  (#292)
- **The restore after a failed reload keeps what LuCI or a shell committed to the package during
  the request, before the commit of the request.** The commit replays the writes of the request
  over such a commit, so the commit keeps it, but the restore wrote back the snapshot that the
  request took when it took its lock, which undid that commit as well as the write. The snapshot
  is now taken right before the commit, for a single write and for each package of a
  `POST /batch`, so the restore keeps such a commit. A commit by another writer in the few
  microseconds between the snapshot and the load of the commit is still lost, as one between that
  load and the write of libuci is lost by any commit. A later entry covers a commit by another
  writer after the commit of the request, while the daemons reload. No request or response
  changes. (#292)
- **A request body that arrived in several parts was cut.** `uhttpd.recv()` returns at the first
  read that finds less than it asked for, and uapi called it once. So a body of more than a few KB
  could answer `400 bad_request` "Request body is not valid JSON" now and then, a large `/batch`
  included. On an OpenWrt 25.12.5 VM, a 16 KB body failed 2 times in 8. uapi now reads until it
  has `Content-Length` bytes, which it reads in base 0 as uhttpd does, so `0x10` is 16. (#293)
- **A request body sent with `Transfer-Encoding: chunked` is read.** uhttpd passes such a body
  de-chunked and with no `Content-Length`, and uapi read `Content-Length` bytes, so it read none of
  it. A chunked PUT or PATCH answered `400 bad_request` "Request body is required", a chunked POST
  ran with no body, and uhttpd parsed the chunks that arrived after the response as the next request
  on the connection. uapi now reads such a body until uhttpd closes the pipe after the last chunk. A
  chunked body over 256 KiB answers `413 payload_too_large`, as one with a larger `Content-Length`
  does. `docs/security.md` names the chunked bodies that uhttpd does not pass whole. (#296)
- **A `Content-Length` that uapi does not read as a whole number from 0 to 262144 answers
  `413 payload_too_large`.** uhttpd reads the header with `strtoul()` in base 0 into an `int`, so on
  a 64-bit router it wraps a value of 2^32 or more and reads some negative values as positive ones:
  it passes 2 bytes for `4294967298` and 262145 bytes for `-4294705151`. uapi read another length
  for such a value, so the body that it read was not the body that uhttpd passed. uapi now reads and
  drops what uhttpd passes. An empty value reads as 0, as uhttpd reads it. This refuses requests
  that 3.2.0 accepted, under the security carve-out of `docs/versioning.md`: no HTTP client sends
  such a value, and uapi and uhttpd disagreed on where its body ended. It fails loudly, with the
  413. (#296)
- **uapi reads what is left of a request body before it answers, on every path.** Some requests
  answered before uapi read their body: a POST, PUT or PATCH to `/healthz`, `/openapi.json` or
  `/schema`, a request refused with `403 tls_required`, and a GET or DELETE with a body. uhttpd
  parsed the rest of such a body as the next request on the connection, which answered 400 or closed
  the connection. Such a request answers as before, after uapi drops the rest of its body. (#296)
- **A request body that has not arrived in full 10 s after the start of the request answers
  `400 bad_request`.** uapi reads the body before the bearer check, from a blocking pipe that uhttpd
  hands over. So a POST, PUT or PATCH that declared a body and sent less, sent it slowly, or did not
  send the last chunk of a chunked body, held its request process, and one of the `max_requests` of
  uhttpd, 3 by default and shared with LuCI, for as long as the body took, up to the script timeout
  of uhttpd, 60 s by default, after which uhttpd answered 502. That needed no token. uapi now makes
  the pipe non-blocking, through the new dependency `ucode-mod-io` (`io.so`, 20 KB on x86_64),
  answers 400 with a message that names the 10 s, and logs a `uapi-body-deadline` line with the
  request id, the method, the path and the address of the client. The drop of what is left of a body
  stops at the same deadline. So a request that answers without reading its body gets its normal
  answer 10 s after it started when that body does not arrive, and logs the same line: a 413, a POST
  to `/healthz`, or a GET or DELETE with a declared body, and a DELETE has then already been
  applied. So does a request that uhttpd queued with a `Content-Length` that it reads as 0, such as
  `4294967296`, whose pipe uhttpd never closes. uhttpd keeps the connection open after the answer,
  and uapi cannot make it close it, so uhttpd parses what the client sends after a late body as a
  new request. A reverse proxy that streams request bodies to uhttpd and reuses its connections
  should buffer each body, or close a connection on which it did not finish sending a request. A
  package built without `ucode-mod-io` still starts, logs one line when uhttpd starts, and reads a
  body with no deadline. This refuses a body that 3.2.0 read when it arrived between 10 s and 60 s
  after the request started, under the security carve-out of `docs/versioning.md`: holding a slot of
  uhttpd needs no token, and a body at the bound of 256 KiB arrives within 10 s at about 210 kbit/s.
  It fails loudly, with the 400. (#299)
- **`network/wireguard_peers.allowed_ips` reads a printf %b escape and a comma as wg does, and the
  routes of `route_allowed_ips` follow the words that wireguard.sh routes.** wireguard.sh gives wg
  the line `AllowedIPs=` through `printf %b`, and wg splits it at commas, so `option allowed_ips
  '10.0.0.0/8\054192.168.0.0/16'` gives wg two prefixes, and so does a comma, while the read gave
  one entry. On an enabled peer, a write of the peer and a write of `network/interfaces` that
  switches its interface to wireguard or enables it answered 422 for that entry, and the restore
  after a failed write of any peer of the interface gave wg the entry as it stands, which wg
  refused, so it answered `500 reload_failed_unrecovered` and set none of the peers after it. The
  read, the kernel apply and the restore now give the entries that wg gets, so these writes answer
  200 and the restore sets the peer. A value that the escapes would give a second line, the end of
  the config or a byte that is not printable ASCII, or that holds a backslash and is longer than 512
  bytes, reads unexpanded, so its backslash shows in an entry. A value that wg reads as an empty
  line, such as one that starts with `#`, reads as one empty entry, because wireguard.sh still
  writes the line and wg refuses it, so the interface does not come up, and a write that leaves the
  peer enabled refuses it. wireguard.sh routes each word of the option as uci holds it, which printf
  %b never sees, with the address before the first `/` of the word and the length after its last, so
  the word above routes 10.0.0.0/16, and netifd reads that length in more forms than a decimal. A
  write took no route from such a word, so a disable or a DELETE left that route in the kernel, and
  the restore withdrew it. They now take the route that ifup installs, with the length read as
  netifd reads it. A PATCH that leaves `allowed_ips` as it is keeps the stored option and its route.
  A PUT of the read stores the two entries, and their routes replace it. Only the description of
  `allowed_ips` changes in the spec. Three requests answer otherwise than in 3.2.0, and none needs a
  carve-out of `docs/versioning.md`, because no request that 3.2.0 accepted is refused and each
  answer now says what wg and netifd do: a GET of such a peer gives the entries that wg holds, a
  write that disables or deletes it also withdraws the route that ifup installed for the word, and a
  failed write whose restore meets it answers `reload_failed_restored` where it answered
  `reload_failed_unrecovered`. (#297)
- **A JSON Patch that leaves a stored value as it is answers as a merge-patch PATCH does.** A JSON
  Patch (`Content-Type: application/json-patch+json`) schema-checked the whole patched document,
  which holds every stored value. So a peer whose stored `public_key` holds a backslash, which
  another writer such as `/raw` or a shell stored, answered 422 `invalid_format` on `public_key` for
  a JSON Patch of any other field, while a merge-patch PATCH of the same change answered 200 since
  #289. A JSON Patch now schema-checks only the fields that its operations name and leave in the
  document, with their values after the operations, as a merge patch checks only its body. This
  holds on every resource: a stored value that breaks a pattern, an enum or a bound of the request
  schema, such as a `clientid` with dashes, no longer fails a JSON Patch of another field. A JSON
  Patch that names such a value, such as one that sets a key with a backslash, still answers 422,
  and `validate()` still sees the whole section. No request that 3.2.0 accepted answers otherwise:
  only some that it refused with 422 now pass. (#297)
- **The restore after a failed write sets the WireGuard peers that follow a peer whose stored
  `preshared_key` wg cannot read.** The restore after a failed write of a peer sets every peer of
  the interface again from uci. It refused a peer whose stored preshared key is not a key, which
  only another writer such as `/raw` or a shell can store, and set none of the peers after it, so
  the write answered `500 reload_failed_unrecovered`. At ifup, wg refuses the whole config for such
  a key and so never sets that peer without one, and a set without the key would take from the peer
  the key that the kernel holds. The restore now leaves that peer as the kernel holds it and sets
  the peers after it. When the failed write did not name that peer and the kernel holds it, that
  restores it, and the write answers `500 reload_failed_restored`. When the write, or an earlier
  operation of its batch, set or removed that peer, or the kernel does not hold it, the restore
  cannot put it back: it sets the other peers and then answers `reload_failed_unrecovered`. A stored
  preshared key that wg reads as more than a key, through a later line or `\c`, is refused before
  the restore changes the kernel of the interface, as such a `public_key` is. For a later line,
  3.2.0 set the peer with the key of the first line. A write that sets a peer with such a key still
  answers 500. No schema changes. Two failed writes answer with another code than in 3.2.0, and
  neither needs a carve-out of `docs/versioning.md`, because both still answer 500: one of another
  peer whose restore meets a preshared key that wg cannot read answers `reload_failed_restored`
  where it answered `reload_failed_unrecovered`, and one whose restore meets a preshared key with a
  later line answers `reload_failed_unrecovered` where it answered `reload_failed_restored`. (#297)
- **A write to `network` reloads odhcpd too, while procd holds a config trigger for it.** odhcpd
  reads the network config and has a procd trigger on `network`, which a commit through libuci does
  not fire. So a write to `network/interfaces`, `network/devices`, `network/routes`,
  `network/rules`, `network/bridge_vlans`, `network/wireguard_peers` or the raw `network` package
  left odhcpd on what it read before a write that answered 200. A single write now reloads odhcpd
  after `network`, under the rule of a `dhcp` write: only while procd holds a `config.change`
  trigger for it, or when the `service list` call fails. A `POST /batch` reloads all its services
  once, in sorted order. With odhcpd running, `X-Reload-Services` reads `network,odhcpd`, and a raw
  write lists the same in `reload_services`. Only the description of `X-Reload-Services` changes in
  the spec. This diverges from a LuCI save on purpose. LuCI's ucitrack has `network` affect `dhcp`,
  and `wireless` affect `network`, so a LuCI save of either also reloads dnsmasq and unbound. From
  `/etc/config/network`, dnsmasq.init reads only `ula_prefix` of the globals, which no curated
  resource writes, and unbound reads that and the names of the interface sections. None of the three
  daemons reads `/etc/config/wireless`, and dnsmasq and unbound reload on the netifd events of the
  interfaces that they serve. Reloading them would make every network and wireless write take the
  lock of `unbound`, wait 2 s while unbound runs, and fail when unbound stops for a reason of its
  own. A `wireless` write reloads `network` only, as before, and `docs/raw.md` gives the details. A
  network write now runs one more init script while procd holds the trigger of odhcpd,
  `/etc/init.d/odhcpd reload`, which sends odhcpd a signal, and it holds the global SH and the lock
  of `network` while that runs, as for the rest of the write. It takes no lock that it did not take
  in 3.2.0, so it answers `423 locked` in no new case. One request that 3.2.0 accepted can now
  answer otherwise: a network write whose reload of odhcpd exits non-zero answers
  `500 reload_failed_restored` and restores the previous config, or `500 reload_failed_unrecovered`
  when the reload fails on that config too, where it answered 200. This uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, here odhcpd on its
  old config, and it fails loudly. (#300)
- **A write no longer waits for an init script that does not end until uhttpd kills the request.**
  uapi ran each `/etc/init.d/<svc> reload` through a pipe and read it to its end, so a script that
  did not end, or a process that it started and left running with the pipe open, held the request
  and its locks until uhttpd killed the request at its 60 s script timeout. The client got a 502
  after 60 s, uci kept the new config with no restore, and only the exit of the killed request
  released the locks. uapi now runs the reloads of a write in order, in one shell that it does not
  wait for, and reads their exit codes from a file. It waits for them for 20 s in all, those of a
  restore included, so a `system` write that reloads five services waits 20 s at most, and it does
  not kill a reload that runs longer. Such a reload is no failure: the write keeps its commit, runs
  no stay-up watch and no `dnsmasq --test` check, and answers 2xx with `X-Reload-Status:
  unverified` after about 20 s, where it got a 502 after 60 s. A raw write answers `reloaded: true`
  with a `reload_note` that names the reload still running and the reloads that follow it, and a
  `POST /batch` answers the header in its 207. A `system/cron_jobs` write answers the header alone,
  which it did not carry before, and logs the note to syslog. The result of that reload is unknown:
  the reloads after it run when it ends, unless it fails, and uapi does not see how they end. A
  write whose script exits but leaves a process holding its output now answers when the script
  exits. A reload that exits with a code other than 0 within the 20 s fails the write and restores,
  as before. So does a reload that cannot start, because the shell cannot fork or `/tmp` has no
  room for the exit codes. The restore gets what is left of the 20 s, so a reload that fails after
  more than about 10 s can leave too little time for the reloads of the restore, and the write then
  answers `500 reload_failed_unrecovered`, since uapi cannot say that the daemon runs the restored
  config. uapi does not kill a reload, because rc.common's `procd_lock` keeps the lock of the
  service in the children of the script, such as fw4: the next reload of that service, the one of
  the restore included, waits for them. A reload that takes longer than 20 s and then fails, which
  answered `500 reload_failed_restored` once it ended within the 60 s, now answers 2xx `unverified`
  and keeps the commit, and the failure shows only in the daemon. With the checks and a restore, a
  write to one package waits 49 s at most for one dnsmasq instance, which fits the default
  `script_timeout` of 60 s and not a lower one. A `POST /batch` restore adds up to 5 s for each
  further package, and the `wg set` of a kernel apply has no time bound, see
  `docs/operations.md`. No field or error code is added, and the header of a cron write is the only
  header that an endpoint did not carry before. `unverified` is new in this release, so widening
  what it covers changes no released meaning. No carve-out of `docs/versioning.md` is needed: no
  payload that 3.2.0 accepted is refused. (#301)
- **The restore after a failed reload no longer undoes what LuCI or a shell committed to the
  package during the reload.** LuCI and a shell take no uapi lock, and such a commit goes into the
  file that the request committed. The restore wrote back the snapshot from before both, so it
  undid that commit with the write and answered `500 reload_failed_restored`. The restore now
  compares the file with what the request committed, under the flock of libuci, and leaves a file
  that differs as that writer left it. The package keeps both writes, uapi reloads nothing for it,
  and the write answers `500 reload_failed_unrecovered`, whose `restore_error` names the package
  and says that another writer committed to it after the commit of the request. The daemon keeps
  what the failed reload gave it, so the operator checks the package and reloads it. In a
  `POST /batch`, the other packages are restored as before, and the restore reloads and checks the
  services of the packages that it wrote back, where it reloaded those of every package that the
  batch committed. A daemon that also reads a package that the restore left is still reloaded
  through the others, and reads that package as it is: in a batch of `system` and `dhcp` whose
  `dhcp` it left, dnsmasq, odhcpd and unbound reload through `system`. A file that uapi cannot
  read for the snapshot or after the commit stays as it is too, with a `restore_error` that says
  so, where an unreadable snapshot was written over the package as an empty one. A commit that
  lands between libuci's rename of the request's commit and the read that follows it, or between
  the comparison and the rename of the restore, is still undone. No field, header or code changes.
  Such a write answers `reload_failed_unrecovered` where it answered `reload_failed_restored`, and
  no carve-out of `docs/versioning.md` is needed, because both answer 500 and no request that
  3.2.0 accepted is refused. (#301)
- **The kernel apply and the restore refuse a peer whose stored `allowed_ips` holds an entry that
  starts with `+` or `-`.** wg reads a `+` or `-` before any prefix of a list as the marker of an
  incremental update, and takes the whole list as one: it adds the prefixes to what the peer
  already holds instead of replacing them, and refuses a command or a config that holds one marked
  `-`, in `wg set` as in the `wg syncconf` of an ifup, measured on wireguard-tools 1.0.20250521. A
  write already refused such an entry wherever it leaves the peer enabled, because it is not a
  CIDR, so only another writer stores one. The restore re-applied the stored list as it is, so a
  write that failed after its commit and was restored answered `reload_failed_restored` while the
  kernel held the peer under IPs that no entry names, and a DELETE of a key that such a peer also
  stores set it again as a merge and answered 200. Both paths now refuse the peer before anything
  changes in the kernel, so the write answers `500 reload_failed_unrecovered`, whose `reload_error`
  and `restore_error` name the peer. A `-` entry reached the same paths as a failure of `wg set`
  itself, whose raw error named nothing and, on a key that the kernel did not hold, left an empty
  peer behind. The refusal uses the carve-out of `docs/versioning.md` for payloads that produced
  broken state no caller can rely on: the 200 and the `restored` answered for a kernel that uci did
  not describe. (#302)

## [3.2.0] - 2026-10-29

### Added

- **`network/interfaces.sourcefilter` lets the downstream subnets of a routed `ip6prefix` reach
  the internet.** An ISP that routes a static block instead of delegating one by DHCPv6-PD goes in
  `ip6prefix` on the uplink, but the uplink's default route is source-specific and covers only its
  own addresses, so traffic from the downstream /64s matched no route. `sourcefilter: false` makes
  the upstream script add the default route without a source. It applies to protos `dhcpv6`,
  `ppp` and `pppoe`, whose scripts read it, and reads as null when unset. (#206)
- **`network/interfaces.ip6class` and `ip6weight`** complete the prefix-assignment options next to
  `ip6assign`, for every proto: `ip6class` limits which prefixes an interface takes its subnet from
  (`local` for the ULA prefix, or the name of the interface that received the prefix), and
  `ip6weight` orders the interfaces when they share a prefix. A stored scalar `ip6class` reads as
  its whitespace-separated words, which is how netifd reads it. (#206)
- **`network/interfaces.broadcast_flag` is uci's `broadcast` flag on proto `dhcp`**, which makes
  udhcpc ask the server for broadcast replies. LuCI writes it as `broadcast '1'`. uapi read that
  value as the static broadcast address, so a PUT of a dhcp interface that LuCI configured answered
  422. The wire name differs from the uci option because `broadcast` stays the address on proto
  `static`. Measured on OpenWrt 25.12.5: `true` starts udhcpc with `-B`, and `false` without it.
  (#208)
- **`network/interfaces.reqprefix` accepts a prefix with its length**, for example
  `2001:db8::/56`, as LuCI documents it and odhcp6c reads it. It accepted only a length, `auto` or
  `no`. (#208)

- **`wireless/devices` and `wireless/interfaces` model the options that bind a radio to its hardware
  and the 802.11r group of an SSID.** A PUT replaces the section with what the resource models, so a
  PUT of the read deleted them, and an IaC client updates with PUT. wifi-scripts finds the phy of a
  radio by `path`, then `macaddr`, then `phy`. `wifi config` writes `path` for every radio whose phy
  is named `phyN`, so the first apply that changed a radio deleted it, and the radio stayed down
  with all its SSIDs. On an SSID, the 802.11r options were dropped, which turned fast roaming off.
  `wireless/devices` gains `path`, `macaddr`, `phy` and `radio`, and LuCI's `cell_density` and
  `legacy_rates`. `wireless/interfaces` gains every 802.11r option of LuCI's WLAN roaming tab:
  `ieee80211r`, `nasid`, `mobility_domain`, `reassociation_deadline`, `ft_over_ds`,
  `ft_psk_generate_local`, `r0_key_lifetime`, `r1_key_holder`, `pmk_r1_push`, `r0kh` and `r1kh`.
  Each `r0kh` and `r1kh` entry holds a shared key, so both lists are write-only, a read reports
  `has_r0kh` and `has_r1kh`, and a PUT that leaves them out keeps them, as it keeps `key`.
  wifi-scripts writes `nasid`, `mobility_domain`, `r1_key_holder`, `r0kh` and `r1kh` into hostapd's
  config as lines, so a write refuses a newline in them and a value or an entry over 1024 bytes. It
  refuses a `nasid` over 48 bytes with fast transition, and over 253 bytes, the RADIUS limit of
  NAS-Identifier, on an EAP access point. It refuses a `mobility_domain` other than 4 hex digits, an
  `r1_key_holder` other than 12, and an entry that hostapd cannot parse while hostapd reads the key
  holder lists, which it does with owe too. hostapd refuses its whole config for any of these three.
  hostapd needs the form of `mobility_domain` only with 802.11r. With `fils`, which uapi does not
  model, wifi-scripts also gives the value to hostapd as the EAP domain of an access point, which
  takes any form, so a newline or a length in it counts there too, and its form does not (#273). It
  refuses `ieee80211r` with owe on an access point: owe gets no fast transition, and wifi-scripts
  reports the setup as failed unless both key holder lists are set. wifi-scripts stops the setup of
  the radio, with all its SSIDs, for a `reassociation_deadline` outside 1000 to 65535 on any enabled
  SSID that it sets up, so a write refuses such a value, and a negative `r0_key_lifetime`. A write
  is refused for such a value only when it adds the error, for example when it changes the field,
  enables the SSID or turns fast transition on. So a PUT or a JSON Patch that keeps a stored value
  passes, as a merge PATCH does. Turning the radio of the SSID on, or moving the SSID from a radio
  that is off or missing to an enabled one, is refused too. `GET /api/v3/diagnostics?validate=1`
  lists every SSID that holds such a value. These refusals use the carve-out in `docs/versioning.md`
  for payloads that produced a state no caller can rely on, and they fail loudly. The request schema
  declares the limits of `nasid` and the form of the key holder entries only for a body that names
  `mode` `ap`, because a merge PATCH that leaves `mode` out keeps the stored one.
  `reassociation_deadline` and `r0_key_lifetime` read the number that wifi-scripts reads from the
  stored text, as ucode converts it: ` 500` is 500, `0x10` is 16, a fraction is cut, and other text
  is 0, as hostapd reads it. Only the whole group keeps fast roaming working: with `ieee80211r` kept
  and the key holder lists dropped, wifi-scripts derives lists that the other access points do not
  share. `ft_psk_generate_local` reads null when unset, because wifi-scripts then picks it from
  `encryption`. A stored value other than `1`, `true`, `0` or `false` reads false, as wifi-scripts
  takes it. Other options still go with a PUT, such as `num_global_macaddr` on a radio and the
  802.11k and 802.11v options of an SSID. Every radio and SSID read gains the new fields, so its
  ETag changes once at the upgrade, and a write with an `If-Match` from before the upgrade
  answers 412. A client that builds its PUT body from its own model, such as terraform-provider-uapi
  3.1.0, still deletes them. Upgrade the provider to a release that models these fields together
  with uapi. (#239)

- **`503 config_missing`** answers a curated create, PUT or PATCH, a raw POST, or a `POST /batch`
  with a write, into a uci package whose file under `/etc/config/` does not exist, and names the
  file. `wireless` is the common case: only wifi-scripts creates `/etc/config/wireless`, so an image
  without it has no such file. (#235)

- **A sweep error of a `validate_new()` rule has `live`.** `GET /api/v3/diagnostics?validate=1`
  lists a stored value that such a rule refuses, whether the daemon reads it yet or not.
  `live: false` says that the daemon does not read it yet, for example because the section is
  disabled, so the value breaks nothing until a write or another writer enables the section. A 422
  does not have the field. (#256)

### Changed

- **`network/interfaces` refuses a field that the proto of the interface does not take, with 422
  `conflict` naming the field.** The spec publishes which protos take each field, as `allOf` entries
  on `proto`. Before, such a write answered 200 with no effect. A static address field such as
  `ipaddrs` or `netmask` was stored on any proto and read back, but netifd ignores it outside proto
  static. Any other field, such as `hostname` on a static interface, was dropped. That tightening
  uses the carve-out in `docs/versioning.md` for payloads that produced a state no caller can rely
  on, and it fails loudly. A `null`, an empty string or an empty list for such a field is still
  accepted and stores nothing. A request is checked only for the fields that it names, so a PATCH
  that changes only `proto` succeeds, unless the section fails a check of the new proto: static
  requires an address, wireguard a private key and addresses, and ppp and pppoe take an `mtu` from
  128 to 16384 only. The `mtu`, peer and `listen_port` checks of #220, #261 and #272 apply to such a
  PATCH too. That PATCH now removes the options of the old proto and keeps the options that apply to
  every proto, except a stored `private_key`, which a read masks and a PUT removes. Before, it kept
  the static address fields when it left proto static. With terraform-provider-uapi 3.1.0 and
  earlier, a proto switch fails with 422 when the state holds a field that the new proto does not
  take. That is always the case away from static or wireguard, and away from a proto that uapi does
  not model unless the new proto is wireguard: static requires its addresses, a read of the other
  two answers `nohostroute: false`, and only wireguard takes `nohostroute`. Upgrade the provider to
  a release that supports 3.2.0 together with uapi. (#208)
- **A `network/interfaces` read omits the fields that do not apply to its proto.** Before, it
  carried the static address fields on every proto, with any value that uci stored there. A stored
  option that the proto does not take is no longer read. A PATCH keeps it and a PUT removes it, as
  LuCI removes it on save. On a proto that uapi does not model, such as `6in4`, uapi cannot know
  which options the handler reads. A read there shows the modelled options that uci stores, and
  `nohostroute` reads `false` when it is unset, as on wireguard. A PATCH that leaves `proto` out
  refuses only `broadcast_flag`. The ETag of every interface changes once at the upgrade, so a
  write with an `If-Match` from before the upgrade answers 412. The Response schema requires only
  `proto`, as in 3.1.0, which already omitted the dhcp, dhcpv6 and wireguard fields on the other
  protos, so a field that a proto does not take is absent, not removed from the schema. On proto
  dhcp, uci `broadcast` is udhcpc's flag, and 3.1.0 read it as the static broadcast address, as
  `"broadcast": "1"`. No value of it was ever a correct answer there, which is branch (a) of the
  type carve-out in `docs/versioning.md`. It now reads as `broadcast_flag`, and `broadcast` is
  absent on dhcp. That is silent for a script: `jq .broadcast` prints null, so grep scripts for
  `.broadcast` on dhcp interfaces. (#208)
- **`network/routes.table` and `network/rules.lookup` refuse 0.** netifd cannot resolve table 0
  and drops the route or rule. A route with table 0, or a rule with lookup 0 beside another action,
  answered 200 with no effect, and a lookup rule with lookup 0 answered 422 `required`. Each now
  answers 422 `out_of_range`. That tightening uses the carve-out in `docs/versioning.md` for
  payloads that produced a state no caller can rely on, and it fails loudly. A stored table that
  netifd cannot resolve, such as a name missing from `/etc/iproute2/rt_tables`, reads as 0 too, and
  the validation sweep reports it. Every write to that section answers 422 until the table is fixed,
  where a PUT of the read used to remove the option and move the route into the main table.
  `table` and `lookup` also declare `maximum: 4294967295`, and a larger write answers 422
  `out_of_range`. netifd keeps a table id in 32 bits, so a larger number named another table or
  none, under the same carve-out. (#212)

- **`network/rules` refuses a `goto` that the kernel refuses, with 422.** Beside an action other
  than goto it answers `conflict`: with lookup, netifd installs a goto rule instead, and the
  kernel refuses the rule with any other action. A goto that does not jump past `priority`
  answers `out_of_range`, because the kernel answers "Backward goto not supported", for
  `goto 0` too. That tightening uses the carve-out in `docs/versioning.md` for payloads that
  produced a state no caller can rely on, and it fails loudly. `goto 0` answered `required`
  before. The schema no longer declares `default: "lookup"` on `action`, because the default
  depends on `goto`, and `goto` gets `maximum: 2147483647`. (#218)
- **`NetworkWireguardPeersResponse.endpoint_port` declares minimum 0.** A read of 0 means a port
  name that does not resolve, a number above 65535, or a stored `'0'`, which LuCI's form allows, so
  the old minimum of 1 did not describe the read. That is branch (b) of the type carve-out in
  `docs/versioning.md`. The Request keeps minimum 1, as in 3.1.0, so a write that changes the port
  to 0 still answers 422. A write that leaves a stored 0 as it is passes, unless it enables the
  peer, or changes the host or the key of an enabled peer, because the peer then uses port 0. That
  tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no caller
  can rely on, and it fails loudly. A write that passes sets the rest of the peer in the kernel,
  which keeps its endpoint, where 3.1.0 gave the kernel port 0. (#219)
- **`network/interfaces.mtu` and `network/devices.mtu` refuse a value below 68, with 422
  `out_of_range`.** netifd applies a device mtu only from 68 up and ignores a smaller one
  without a log, so such a write answered 200 with no effect. On proto wireguard,
  `wireguard.sh` applies it itself, and below 68 the device carries no IPv4 address while
  netifd reports the interface up. That tightening uses the carve-out in `docs/versioning.md`
  for payloads that produced a state no caller can rely on, and it fails loudly. A stored
  smaller value reads as it is, `GET /diagnostics?validate=1` lists it, and every write to that
  section answers 422 until it is fixed. LuCI's device form refuses values below 576, and uapi
  follows netifd. Measured on OpenWrt 25.12.5: a bridge with `mtu '60'` keeps 1500 and one with
  `mtu '1400'` gets 1400, and a wireguard interface with `mtu '60'` gets MTU 60 and no IPv4
  address. (#220)

- **`network/interfaces.mtu` takes 128 to 16384 on proto ppp and pppoe.** `ppp.sh` passes the
  value to pppd, which refuses anything outside that range. uapi 3.1.0 accepted 0 to 65535
  there, so such a write answered 200 and the link never came up. A write outside the range now
  answers 422 `out_of_range`. That tightening uses the carve-out in `docs/versioning.md` for
  payloads that produced a state no caller can rely on, and it fails loudly. LuCI's ppp and pppoe
  forms accept any value up to 9200, 0 to 127 included. Measured on OpenWrt 25.12.5: pppoe with
  `mtu '100'` logs "mtu value must be between 128 and 16384", and netifd disables the interface
  with `OPTION_ERROR`, without retrying. (#224)
- **`NetworkInterfacesResponse.listen_port` declares minimum -1.** -1 is what a port name that does
  not resolve reads, since 0 asks the kernel to pick a port, and wg then cannot bring the interface
  up. The old minimum of 0 did not describe the read either: a hand-written
  `option listen_port '-1'` already read -1, and `'65536'` read 65536 above the maximum. That is
  branch (b) of the type carve-out in `docs/versioning.md`. The Request keeps minimum 0, as in
  3.1.0, so a write of -1 answers 422. LuCI writes only 0 to 65535, so only a hand edit or another
  tool reaches -1. A write that brings up an interface that stores such a value, by a switch to
  wireguard or by enabling it, also answers 422, which uses the tightening carve-out for payloads
  that produced a state no caller can rely on, and fails loudly. A PATCH that leaves the value as it
  is passes while the interface stays live or stays disabled. A switch from a proto whose read does
  not show `listen_port`, such as static, is checked too (#272). (#225)
- **Request schemas declare the bounds that a write accepts, and Response schemas keep the bounds
  of a read.** A request inherited the read bounds, so it declared values that every write
  refuses. `NetworkInterfacesRequest.mtu` now starts at 68, or takes 128 to 16384 on proto `ppp`
  and `pppoe`. `NetworkDevicesRequest.mtu` starts at 68. `table` on `network/routes`, and
  `lookup` and `goto` on `network/rules` start at 1. The `name` of `firewall/rules`,
  `firewall/nat` and `firewall/redirects` takes at most 122 characters. The limit counts bytes,
  so that bound is exact only for an ASCII name. No request changes acceptance, because
  `validate()` already refused each of these values. The module marker is
  `x-uapi-write`, described in `docs/versioning.md`, and `GET /schema/<package>/<resource>`
  serves it as the module declares it: on `network/interfaces`, the enum of `proto` is now under
  `x-uapi-write`. (#229)
- **`FirewallNatRequest.match.device` declares at most 15 characters.** A write refused a longer
  name with 422 `out_of_range`, because nftables caps an interface name at 15 bytes, while the
  request schema declared no limit. The limit counts bytes, so the bound is exact only for an
  ASCII name. No request changes acceptance. `x-uapi-write` now applies to a nested property as
  well, and to an array element under `items`. (#232)

- **A raw write removes an option for `null` and `""`, as for `[]`.** uci removes an option set to
  `""`, LuCI does the same for both, and a raw PATCH merges as RFC 7396 says, where `null` removes
  a member. Before, `""` removed the option while the response still showed it, and `null` answered
  200 and stored nothing. (#237)
- **A raw write answers with the section as uci stores it, as a GET reads it.** Before, it echoed
  the request: `true` where uci stored `"1"`, a number where uci stored text, and `[]` for an
  option that the write had removed. (#237)
- **A raw PUT or PATCH refuses a `.type` or an `id` that differs from the section, with 422
  `read_only`.** Before, it answered 200 and changed neither. An echo of the values of the section
  still passes. That tightening uses the carve-out in `docs/versioning.md` for payloads that
  produced a state no caller can rely on, and it fails loudly. (#237)
- **`/diagnostics` keeps the first 512 bytes of each error message**, cuts before a character that
  the limit would split, and ends a cut message with `...`. The 400 for a control character in a
  request body names the key, and it answers before authentication, so without a limit any client
  could store a body of any size in the error ring, which lives in RAM. The response itself still
  carries the whole message. (#242)
- **The response schemas of the curated resources declare no `pattern`.** A read returns a value as
  uci holds it, and uci, LuCI or uapi 3.1.0 can store a value that breaks a pattern, so a GET
  answered a body that failed its own schema. For example, a section with
  `option clientid '01-23-45'` read back a `clientid` outside the declared `^[0-9A-Fa-f:]*$`. The
  request schemas keep every pattern, and the server checks a write as before. That is branch (b)
  of the type carve-out in `docs/versioning.md`. It only widens the response schemas, so no read
  that passed before fails now. (#256)

- **WireGuard keys must be keys that wg accepts.** A key is 32 bytes, so the last base64 character
  before `=` carries 2 bits that must be zero, and wg refuses a key in which they are not. uapi took
  any 43 base64 characters and `=`. So such a peer key answered 500 from `wg set` on an up
  interface, and any such key answered 200 otherwise, and then the tunnel did not come up at the
  next ifup. `public_key` and `preshared_key` of `network/wireguard_peers`, and `private_key` of
  `network/interfaces`, now answer 422 `invalid_format` for such a key. That tightening uses the
  carve-out in `docs/versioning.md` for payloads that produced a state no caller can rely on, and
  it fails loudly. The two peer keys declare the pattern `^[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=$`.
  A key from `wg genkey`, `wg pubkey` or `wg genpsk` always matches it. LuCI's form takes the other
  keys too, and wg then refuses them. A write carries a stored `private_key` forward, so an
  interface that stores such a key answers 422 to every write until a write sends a new key, as it
  did in 3.1.0 for a key outside the old pattern, and `GET /api/v3/diagnostics?validate=1` lists
  it. The same holds for a PUT of a peer that stores such a `preshared_key`. (#253)
- **`network/wireguard_peers.endpoint_host` refuses a `#`, and a colon outside an IPv6 address.**
  wg cuts its config line at `#`, so it finds no port. wireguard.sh puts brackets around every
  host with a colon, and wg reads a host in brackets only as an IPv6 address. Such a host made wg
  refuse the whole config at ifup, and `wg set` refuse the peer on an up interface, which answered
  500. An IPv6 address can end in a `%zone`, and whitespace around the host is ignored, as wg
  ignores it. As for the escapes of #247, a write is refused for such a host when it changes the
  host or enables the peer, and `GET /api/v3/diagnostics?validate=1` lists a peer that stores one.
  That tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no
  caller can rely on, and it fails loudly. LuCI takes only a host name or an address without a
  zone. (#253)
- **A WireGuard peer that routes its allowed IPs refuses a prefix length with a leading zero, such
  as `/010`.** netifd and `ip route` read the length in base 0, and wg reads it in base 10. So
  `fd00::/010` gave a route for `/8` to a peer that wg gave `/10`, and netifd installed no route for
  `/08`. `/00` to `/07` read the same in both and stay accepted. A write that sets such a prefix is
  refused, also when `route_allowed_ips` is off, because another writer can turn it on. A write
  that leaves a stored one as it is is refused only when it turns `route_allowed_ips` on or enables
  the peer, and the validation sweep lists the peer. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. LuCI takes such a length. (#253)
- **`network/wireguard_peers.persistent_keepalive` reads -1 when wg cannot read the stored value,
  and `NetworkWireguardPeersResponse.persistent_keepalive` declares minimum -1.** wireguard.sh gives
  the stored text to wg, which cuts it at `#`, removes whitespace, and takes `off` or a decimal from
  0 to 65535. uapi read `off` and `25x` as null, and the apply then gave the kernel 0, while wg
  refused `25x` at ifup and failed the whole tunnel. Such a value now reads -1, and `off` reads 0.
  The old minimum of 0 did not describe the read: a hand-written `'-1'` already read -1, and
  `'65536'` read 65536 above the maximum. That is branch (b) of the type carve-out in
  `docs/versioning.md`. A stored `'off'` now reads 0 instead of null, which is silent for a script.
  The Request keeps minimum 0, so a write that changes the keepalive to -1 answers 422. A write that
  leaves such a stored value as it is passes, and a PUT of the read stores -1, which wg refuses as
  it refuses the stored value. A write that enables the peer answers 422 for it, which uses the
  carve-out for payloads that produced a state no caller can rely on, and fails loudly.
  `GET /api/v3/diagnostics?validate=1` lists the peer. The kernel apply of a write and the restore
  after a failed write set such a peer, and leave its keepalive as the kernel holds it, so the peers
  after it in uci are set too. LuCI's form takes a decimal such as `25.5`, which wg refuses. (#253)
- **`dhcp/dnsmasq` and `dhcp/servers` refuse a double quote and a `#` after whitespace, with 422
  `invalid_format`.** The init script copies these values into dnsmasq's config without quotes.
  There, a double quote opens a string. When the string does not close, dnsmasq refuses to start,
  so DHCP and DNS stopped on the whole router after a write that answered 200. A `#` after
  whitespace starts a comment, so dnsmasq used only the start of the value. `domain`, `local`,
  `server` and `address` of `dhcp/dnsmasq`, and `domain` of `dhcp/servers`, now refuse both. A
  `#` after another character stays valid, as in `/#/` or `1.2.3.4#53`. `leasefile` and
  `resolvfile` refuse a double quote too. `dhcp_option` of `dhcp/servers` takes a quoted string
  with backslash escapes, as dnsmasq does. It refuses a string that does not close, a string
  right after another string, and a `#` after whitespace or right after a string. That tightening
  uses the carve-out in `docs/versioning.md` for payloads that produced a state no caller can
  rely on, and it fails loudly. No value in the uci configs of the OpenWrt feeds is refused.
  (#254)
- **`dhcp/servers` refuses a `dhcp_option` entry in which an address is followed by a second option,
  with 422 `invalid_format`.** dnsmasq.init passes each entry of the list to dnsmasq whole, and
  dnsmasq reads it as one option. So `3,10.99.0.1 6,10.99.0.1` gave option 3 the address
  `10.99.0.1 6`, and dnsmasq refused it and did not start. DHCP and DNS stopped on the whole router
  after a write that answered 200, in 3.1.0 too. An entry now answers 422 when, outside a quoted
  string, a field that reads as an address, such as `10.0.0.1`, `10.0.0.0/8` or `[::]`, is followed
  by whitespace and then by what starts a `dhcp-option` value: a number and a comma, `option:`,
  `option6:`, `tag:`, `net:`, `set:`, `vendor:`, `encap:` or `vi-encap:`. dnsmasq does start with
  such an entry for a name option, but `15,10.0.0.1 6,x` sent the domain `10.0.0.1 6,x`, which no
  client can use. The message says that each option needs its own entry. A text option keeps its
  spaces, as in `15,my domain`, `15,"my domain"` and `15,my 6,domain`, and so does a field after a
  comma, as in `encap:175, 190, "iscsi-client0"`. An entry such as `3,10.0.0.1, 6,10.0.0.1` passes
  the rule, and is left to the `dnsmasq --test` check after the reload. LuCI's form takes any entry,
  so a write that leaves a stored list as it is still passes, and
  `GET /api/v3/diagnostics?validate=1` lists such an entry. dnsmasq.init writes no option of an
  ignored section, so a write that clears `ignore` on a section that holds such an entry answers 422
  too. This tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state
  no caller can rely on, and it fails loudly. No value in the uci configs of the OpenWrt feeds is
  refused. (#279)
- **`lldpd/config` refuses a backslash in `lldp_description` and `lldp_mgmt_ip`, and a quote,
  whitespace, a backslash or a `#` in an `interface` entry, with 422 `invalid_format`.**
  lldpd.init writes these values on lldpcli command lines. lldpcli reads a backslash as an escape,
  also between quotes, so it removed a backslash from the value. After a final backslash, the
  quote stays open, and lldpcli skips the line. lldpd then used its default description or
  management address, while a read showed the stored value. The init writes `interface` without
  quotes, where lldpcli also reads a quote and a `#` as syntax. The shell splits an entry at
  whitespace into two entries. When lldpcli skips that line, lldpd listens on every interface. A
  single quote and a `#` stay valid in the two quoted fields. This reading of lldpcli comes from
  the lldpd 1.0.20 source, which OpenWrt 25.12 ships. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. No value in the uci configs of the OpenWrt feeds is refused. The read of an `interface`
  that uci holds as one option of several words, such as `option interface 'loopback lan'`, or as a
  list entry of several words, changes from one entry to its words, because the init joins the
  entries and splits them into words (#274). LuCI shows the option as its words and a list entry
  whole, and uapi follows the daemon. Read as one entry, as 3.1.0 read it, such a value would break
  the new pattern and make a JSON Patch of any field, or a merge PATCH of the read, answer 422.
  (#254)
- **`snmpd/accesses` refuses an access without `context`, `version`, `level`, `prefix`, `read`,
  `write` or `notify`, with 422 `required`.** snmpd.init skips an access that does not set each
  of these, so such a write answered 200 and snmpd did not use the access. The init tests
  `context` without quotes, so an empty `context` passes the test. The init then writes an
  access line with a word missing, which snmpd drops. The 422 for `context` says to use `none`,
  which the init writes as the empty context. `context` also refuses `*`, `?` and `[`, because
  the same test expands them to file names, and fails when several names match. LuCI writes no
  `context` unless the operator types one, and uapi 3.1.0 required only `group`. A write to an
  access that lacks one of these fields is refused only when it changes that field and leaves it
  empty, as for the key in #246. `GET /api/v3/diagnostics?validate=1` lists the access. That
  tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no
  caller can rely on, and it fails loudly. The stock snmpd config sets all eight fields. (#254)
- **`wireless/interfaces.ssid` takes at most 32 bytes.** hostapd and wpa_supplicant refuse a
  longer SSID in their config, so such a write answered 200, and the SSID did not come up in mode
  ap, sta or adhoc. A write that sends one now answers 422 `out_of_range` in every mode, as LuCI
  refuses it. uapi counts bytes, so a non-ASCII character counts for more than one. The
  `maxLength` of `WirelessInterfacesRequest.ssid` counts characters, so it is exact only for an
  ASCII SSID. A write that leaves a stored SSID as it is is refused for its length when it enables
  the SSID or moves it into mode ap, sta or adhoc, and `GET /api/v3/diagnostics?validate=1` lists
  it. Turning the radio of the SSID on, or moving the SSID from a radio that is off or missing to an
  enabled one, is refused too (#260, #262). That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. (#255)
- **`wireless/interfaces.key` refuses a key that the daemons refuse or misread.** This applies
  with `psk`, `psk2`, `psk-mixed`, `sae` and `sae-mixed`, with or without a forced cipher. In mode
  ap, wifi-scripts gives hostapd a key of 8 to 63 bytes as a passphrase and one of 64 bytes as a
  PSK, which hostapd takes only as hex digits, and no key for another length. With plain `sae`, a
  PSK leaves SAE without a password. In mode sta and adhoc, wifi-scripts gives wpa_supplicant every
  key as a passphrase between double quotes. wpa_supplicant refuses a passphrase that is not 8 to
  63 bytes or that holds a control character, except with plain `sae`, so a key of 64 hex digits
  fails there. The shell variant of wifi-scripts gave such a key as a PSK. In mode sta, adhoc and
  mesh, wpa_supplicant reads a `#` after an odd number of double quotes as the start of a comment.
  A write that sends such a key now answers 422 `out_of_range`, `invalid_format` or `conflict`, and
  no message quotes the key. A write that leaves a stored key as it is is refused for it when it
  enables the SSID or changes its mode or encryption, and `GET /api/v3/diagnostics?validate=1` lists
  it. Turning the radio of the SSID on, or moving the SSID from a radio that is off or missing to an
  enabled one, is refused too (#260, #262). LuCI takes 8 to 63 characters or 64 hex digits in every
  mode, and counts characters, where uapi counts bytes as the daemons do. That tightening uses the
  carve-out in `docs/versioning.md` for payloads that produced a state no caller can rely on, and it
  fails loudly. (#255)
- **`wireless/interfaces` refuses mode `wds` on write.** wifi-scripts sets up no interface in mode
  wds on OpenWrt 25.12, so such a write answered 200, and the SSID never came up. LuCI writes a WDS
  access point or station as mode `ap` or `sta` with option `wds`, which uapi does not model. A
  write that sends `wds` now answers 422 `not_in_enum`. A read still reports a stored `wds`, and a
  write that leaves it as it is is refused for it when it enables the SSID. Turning the radio of the
  SSID on, or moving the SSID from a radio that is off or missing to an enabled one, is refused too
  (#260, #262). `WirelessInterfacesRequest.mode` drops `wds` from its enum, and the Response keeps
  it. That tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state
  no caller can rely on, and it fails loudly. (#255)
- **`dhcp/servers.domain` refuses `*`, `?` and `[`, with 422 `invalid_format`.** dnsmasq.init
  splits the value into words without quotes when dnsmasq serves DHCPv6, so the shell expanded such
  a word to the names of the files in its working directory, and dnsmasq announced those as search
  domains. A domain name cannot hold these characters. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. (#257)
- **`wireless/devices` refuses a write that turns a radio on while an enabled SSID of the radio
  holds a value that wifi-scripts or a daemon refuses, with 422 `conflict` on `disabled`.**
  wifi-scripts sets up an SSID only while the SSID and its radio are enabled, so the daemons read
  its values only then. `wireless/interfaces` refused a write that enabled an SSID with such a
  value, but not a write that turned its radio on or moved it to another radio. Such a write
  answered 200, and the daemon got the value: a key with a newline added a line to hostapd's config,
  and a `reassociation_deadline` outside 1000 to 65535 stopped the radio. A create turns the radio
  on unless it sends `disabled: true`. The message names each such SSID and its fields, and quotes
  no value. A write that leaves a radio on, or off, is not checked. A write to `wireless/interfaces`
  that moves an enabled SSID with such a value from a radio that is off or missing to an enabled one
  is refused too. A move between two enabled radios is not checked, as before. An SSID is on each
  radio that `device` names, as a list or as words, as netifd reads it, and a radio is off when its
  `disabled` is `1` or `true`, or when it has no `type` (#262). The other way round, a write to an
  SSID whose radio is off or missing is no longer refused for a stored value that it leaves as it
  is, so enabling the SSID there passes, and the validation sweep lists the value with
  `live: false`. The refusals use the carve-out in `docs/versioning.md` for payloads that produced a
  state no caller can rely on, because such a write gave wifi-scripts or a daemon a value that it
  refuses, and they fail loudly. The rest only widens what a write takes. LuCI checks no SSID when
  it turns a radio on. A radio and its SSID as `wifi config` writes them, on 2g, 5g and 6g, take the
  enable. (#260)
- **A write of `network/interfaces` that makes the stored peers of a WireGuard interface live
  refuses a peer that a peer write refuses to enable, with 422 `conflict`.** wireguard.sh gives
  every enabled peer of the interface to one `wg syncconf`, and wg refuses the whole config for one
  peer that it cannot read, so the interface stays down. A peer write checks only its own peer. So a
  write that switched an enabled interface to proto `wireguard`, enabled a wireguard interface, or
  created one under the name of stored peers answered 200, and the tunnel did not come up. Such a
  write now answers 422 on `proto`, or on `disabled` when it enables the interface. The message
  names each such peer and its fields, and no value. A peer write needs its parent on proto
  `wireguard`, so a switch can send `disabled: true`, and the interface is enabled once its peers
  are fixed or disabled. The peer rules are the ones that a write of `network/wireguard_peers`
  checks when it enables the peer: the keys, the endpoint host, the port, the keepalive, and a
  prefix length with a leading zero when the peer routes its allowed IPs, which wg takes and the
  route reads in another way, and an allowed IP that a peer write refuses (#262). A write of an
  interface that is already live on wireguard, or that stays disabled, does not check the peers, and
  neither does the validation sweep. That tightening uses the carve-out in `docs/versioning.md` for
  payloads that produced a state no caller can rely on, and it fails loudly. LuCI checks no peer
  when it switches the proto. (#261)
- **A stored `network/wireguard_peers` value that wg refuses is live only on a peer with a public
  key.** wireguard.sh writes no `[Peer]` block for a peer without a key, so wg never reads its other
  values. `GET /api/v3/diagnostics?validate=1` reports the error of such a value with `live: false`,
  and a write that sets the key answers 422 for it. A port name that does not resolve keeps a second
  error there, because a PUT of the read is refused for it. The routes of `route_allowed_ips` do not
  need the key, so a prefix length with a leading zero stays live without one. (#261)
- **A radio without a `type` counts as off, and a write that gives an enabled radio its type is
  checked as one that turns it on.** netifd sets up no SSID of a wifi-device without a type
  (`/lib/netifd/wireless.uc`, before it reads `disabled`). So a write to an SSID of such a radio is
  no longer refused for a stored value that it leaves as it is, the validation sweep lists the
  value with `live: false`, and so does the `cell_density` of such a radio. A write of
  `wireless/devices` that gives the radio a type answers 422 `conflict` on `disabled` while an
  enabled SSID of the radio holds a value that wifi-scripts or a daemon refuses, as a write that
  enables the radio does. That uses the same carve-out as the refusal of #260, and the rest only
  widens what a write takes. (#262)
- **A write of `network/interfaces` that makes the stored peers of a WireGuard interface live also
  refuses a peer with an allowed IP that a peer write refuses.** wg refuses the whole config for an
  allowed IP that it cannot parse, as for the other peer rules of #261, and a peer write refuses
  such a value, and a few forms that wg takes, such as an IPv4 prefix length of three digits, as in
  `10.0.0.0/032`, on every write. The rule counts only on an enabled peer with a public key, because
  wireguard.sh gives wg no other peer. That uses the tightening carve-out of #261. (#262)
- **The uapi release APK installs `openapi.json` without whitespace**, and so does the test VM of
  the integration suite. `main.uc` reads the installed file whole into the request process that
  serves `GET /api/v3/openapi.json`, and uhttpd sends it uncompressed, so its size is paid in memory
  and on the wire. The file shrinks by about 30%, from 949,429 to 668,736 bytes for the spec at this
  change. The served document is the same JSON value, with its keys in the same order, so a client
  that parses it sees no change. A script that matches its text, such as a `grep` for
  `"version": "`, has to match without the space. The uapi package of the OpenWrt packages feed
  copies `build/openapi.json` from the release tarball, so it installs the indented file until its
  Makefile runs `tools/compact_json.py`. `make stage` now needs `python3`, which the OpenWrt SDK
  requires on the host too, and fails unless the installed copy parses to the same value as
  `build/openapi.json`, which stays indented in the repository. (#264)
- **A PATCH that switches an enabled `network/interfaces` to proto `wireguard` refuses a
  hand-written `listen_port` that does not resolve, with 422 `conflict` on `listen_port`.** The read
  of a proto that takes no `listen_port`, such as `static`, does not show the option, and a PATCH
  keeps an option that it leaves out, so the check of #225 could not see a value such as
  `nosuchservice` that a hand edit left there. wireguard.sh wrote it after `ListenPort=`, wg refused
  it, and the interface did not come up, while the PATCH answered 200. Such a PATCH now passes when
  it names `listen_port`, with a port or with a `null`, which now removes the option. A `null`
  removed nothing before, because a PATCH deletes only the options that the read of the old proto
  shows. A JSON Patch names it with `add`, because that read has no `/listen_port` to remove. A
  switch with `disabled: true` passes too, and a write that sends a port or `null` can then enable
  the interface. A PUT removes every option that it does not write, so the check does not apply to
  it. That tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state
  no caller can rely on, and it fails loudly. LuCI saves such a switch, and its wireguard form
  refuses the value at the next save, so uapi refuses earlier, at the write that makes wg fail. No
  stock `/etc/config/network` holds a `listen_port`. (#272)

### Deprecated

- **`network/interfaces.ip6prefix` as a string on write.** v4 removes it, so send an array. The
  row is in `docs/deprecations.md`, and the "Upcoming in v4" block of the spec announces it.
  (#217)

### Fixed

- **`wireless/interfaces.encryption` accepts a forced cipher, such as `psk2+ccmp`.** LuCI appends
  the cipher when one is chosen, and wifi-scripts reads the suffix. A read of such an SSID answered
  a value outside the declared enum, and a PUT of the read answered 422 `not_in_enum`, so the SSID
  could not be updated with PUT at all. The enum now takes each of its modes that LuCI offers a
  cipher for, followed by `+` and one of the ciphers that wifi-scripts parses, `aes` spellings
  included. These are new enum values. That is branch (b) of the type carve-out in
  `docs/versioning.md`: the server broke its declared enum for every SSID whose cipher LuCI forced.
  No read changes, so nothing fails: a client that validated such a read failed before and now
  passes. A key is required with a forced cipher as without one. That fixes a PSK or SAE SSID. An
  EAP SSID, with `wpa`, `wpa2`, `wpa3` or `wpa3-mixed`, still cannot be updated with PUT or PATCH
  unless the request sends a `key`: LuCI removes its `key`, and uapi requires one. LuCI's
  `wpa-mixed` and `wpa3-192` are not in the enum yet, with or without a cipher. (#239)
- **`network/interfaces.ip6hint` and `ip6ifaceid` now apply to every proto, as netifd reads
  them.** They were read and written only for proto `dhcpv6`. On a static interface, which is where
  they matter, a write answered 200 and stored nothing, so no caller could choose which /64 an
  interface gets, and a PUT erased a value that LuCI had written. They are now checked the way
  netifd parses them, as LuCI does: `ip6hint` as a hexadecimal subnet id below `0xffffffff`, and
  `ip6ifaceid` as `eui64`, `random` or an interface id whose network half is zero. This refuses with
  422 a prefix-form `ip6hint` such as `2001:db8::/56`, which netifd read as subnet `0x2001`, and an
  `ip6ifaceid` that has a network part or is not an address, which netifd replaced with `::1`. That
  tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no
  caller can rely on, and it fails loudly: an interface that already stores such a value answers
  422 to every write, naming the field, until the value is corrected or cleared, for example with
  `"ip6hint": ""`. 3.1.0 accepted only the prefix form, on dhcpv6, so this is the case for every
  `ip6hint` that uapi 3.1.0 wrote. An empty string still clears either option, and `ip6ifaceid`
  now also accepts `eui64` and `random`, which it refused. (#206)
- **`network/interfaces` reads and writes the options that netifd takes on every proto, on every
  proto.** `metric`, `defaultroute`, `delegate`, `ip4table` and `ip6table` each applied to some
  protos only: `metric` not to static, and `ip4table` not to dhcp. On the other protos, a write
  answered 200 and stored nothing, and a PUT erased a value that LuCI wrote. The same was true of
  `peerdns` on `pppoe`, `ppp` and `wwan`, of `reqprefix` on `pppoe` and `ppp`, and of `clientid` on
  `dhcpv6`, where it is a DUID. Measured on OpenWrt 25.12.5: `metric` and `ip4table` on a static
  interface put its routes into that table with that metric. (#208)
- **`network/interfaces.listen_port` is declared nullable.** A wireguard interface without
  `option listen_port` reads it as null, because the kernel then picks the port, and the spec
  declared an integer. That uses branch (b) of the type carve-out in `docs/versioning.md`: the
  server broke its declared type for every such interface. No read changes, because the value was
  already null. (#208)
- **`network/interfaces` reads integers and lists as netifd reads them.** uci hands netifd an
  integer option through `strtol` with base 0. uapi read decimals only, so `metric '0x10'`, which
  netifd applies as 16, read null, and `ip6assign '010'`, which netifd takes as 8, read 10. A
  scalar `dns`, `ipaddr`, `ip6addr` or wireguard `addresses` with several words read as one entry,
  while netifd, and the wireguard script for `addresses`, use each word. For example,
  `option dns '192.0.2.1 192.0.2.2'` is two servers, and a PUT of the old read of a scalar `ipaddr`
  with two addresses answered 422. `metric`, `ip6assign`, `ip6weight` and `mtu` now read hex and
  octal, and the lists read as their words. An empty string reads null. It already did for the
  integers and `ipaddr`, while `dns`, `ip6addr` and `addresses` read `[""]`. A value past int32
  now reads null too, because netifd truncates it differently on 32- and 64-bit targets. Measured
  on OpenWrt 25.12.5: `metric '0x10'` gives routes with metric 16, `mtu '0x578'` on wireguard
  gives mtu 1400, and `metric '16 '` gives routes without a metric, which uapi reads as null.
  (#209)
- **`network/routes` and `network/rules` read a table name as its id.** netifd resolves `table`
  and `lookup` as a number, as one of the aliases `default`, `main` and `local`, or as a name in
  `/etc/iproute2/rt_tables`, and LuCI writes the name. uapi read decimals only, so a name read
  null. A rule with `lookup 'main'` answered 422 "is required" to every write, and a PUT of the
  read of a route with a named table removed the option and moved the route into the main
  table. A name now reads as its id, a PUT of the read writes the id, and a PATCH keeps the
  stored name. Writing a name waits for the next major. (#212)
- **`network/routes`, `rules`, `devices`, `bridge_vlans` and `wireguard_peers` read integers and
  lists as netifd and `wireguard.sh` read them**, as #209 did for `network/interfaces`. Route
  `metric` and `mtu`, rule `priority` and `goto`, device `mtu` and bridge-vlan `vlan` now read
  hex and octal. A scalar `ports` on a device or a bridge-vlan, and a scalar `allowed_ips` on a
  peer, now read as their words. Before, a PUT of the read of a bridge with
  `option ports 'eth0 eth1'` wrote one port named `eth0 eth1`, which netifd cannot find, so the
  bridge lost both ports. A peer with a scalar `allowed_ips` of several prefixes answered 422 to
  every write, and uapi's own apply took the whole string as one prefix, so a DELETE did not
  withdraw the routes of the peer. The management-path guard splits a scalar `ports` too. The
  ETag of each affected section changes once. Measured on OpenWrt 25.12.5: `table 'uapi55'`
  with `metric '0x10'` gives a route in that table with metric 16, `table '0'` gives no route,
  a scalar `ports` with two names gives two bridge members, and a scalar `allowed_ips` with two
  prefixes gives two routes, which a DELETE withdraws. (#212)
- **`network/interfaces.ip6prefix` reads as an array, the list that netifd reads.** netifd's
  static proto, `dhcpv6.sh`, `wireguard.sh` and `6in4.sh` read `ip6prefix` as a list, and
  LuCI's wireguard and 6in4 forms write `list ip6prefix`, even for one prefix. uapi declared a
  string, so such a section read as an array that broke the declared type. A PUT of that read
  answered 422 `invalid_type`, every merge-PATCH of the section answered 422 `invalid_format`,
  even `{"auto": false}`, and `GET /diagnostics?validate=1` flagged it. A read is now always an
  array, also for a stored scalar, which netifd reads the same way. **Carve-out
  (`docs/versioning.md`, branch b): a response type changed in a minor, because the server
  violated its own declared `["string", "null"]` for every section that stores
  `list ip6prefix`.** A static section, which LuCI writes as a scalar, read back correctly, so
  branch (a) is not claimed. The change fails loudly for a typed reader: every interface with
  `ip6prefix` now reads an array, which terraform-provider-uapi 3.1.0 and earlier store as text, so
  every plan shows a change for such an interface and the apply fails with an inconsistent
  result. It is silent for a script: `jq -r .ip6prefix` now prints a JSON array, so grep
  scripts for `.ip6prefix`. Writers keep working, because a string is still accepted and split
  into words, as netifd splits a stored one. One prefix is stored as a scalar and several as a
  list, because blob.c drops a list given to a string attribute, and 6rd, map and 464xlat read
  `ip6prefix` as a string. So a PUT of the read turns LuCI's one-entry list into a scalar,
  which no reader tells apart. `option ip6prefix ''` reads null instead of `""`. The ETag of
  each interface with `ip6prefix` changes once. Measured on OpenWrt 25.12.5: two listed
  prefixes on a static interface both appear in its `ipv6-prefix` status and survive a PUT of
  the read. (#217)
- **`network/rules` goto rules reach the kernel.** netifd parses `action` with
  `system_rtn_aton`, which knows `unicast`, `unreachable`, `prohibit`, `blackhole` and `throw`
  but neither `lookup` nor `goto`, and it drops a rule whose action it cannot read. A goto rule
  is one with a `goto` and no `action`, which is what LuCI writes. uapi wrote `action 'goto'`,
  so netifd dropped every goto rule written through uapi while the write answered 200. It also
  read LuCI's goto rule as action `lookup`, so every write to it answered 422. A read now
  derives the action as netifd does, with `unicast` read as `lookup`. A write stores no action
  for lookup and goto, and clears a stored one. A rule that uapi stored before stays
  uninstalled until its next write, and `uci show network | grep "action='goto'"` lists them.
  Measured on OpenWrt 25.12.5: a rule with only `goto` is installed, the same rule with
  `action 'goto'` is not, and a PATCH of it through uapi installs it. (#218)
- **The published `network/rules` conditional accepts a rule whose only selector is `mark`**, as
  `validate()` does, so a client that validates against the spec can create one. (#218)

- **Installing, upgrading or removing uapi no longer starts a uhttpd that the operator
  disabled.** The install hook reloaded uhttpd, the postinst restarted it and the prerm reloaded
  it, and on OpenWrt both `reload` and `restart` start a stopped service. On a router where
  another web server owns ports 80 and 443, that started uhttpd beside it. Each step now runs
  only when uhttpd is enabled. (#203)
- **`network/wireguard_peers.endpoint_port` reads a service name as wg resolves it.** `wireguard.sh`
  passes `endpoint_port` to `wg`, which strips whitespace and resolves a name through
  `/etc/services`, so `option endpoint_port 'https'` works on the box. uapi read such a name as
  null. A PATCH of the peer then pushed port 51820 to the kernel, and the restore after a failed
  write pushed port 0, while wireguard.sh used 443. A read now gives the port that wg uses, and both
  apply paths push it. A name that does not resolve reads 0, which wg cannot use either, and so does
  a number above 65535, which read above the declared maximum. A peer that stores such a name read
  null in 3.1.0, and a write that leaves it as it is still passes. A write that enables the peer, or
  changes the host or the key of an enabled peer, answers 422 for it, and so does a PUT of the read,
  with `conflict`, because it would store port 0, which wg takes where it cannot resolve the name.
  That tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no
  caller can rely on, and it fails loudly. `persistent_keepalive` now reads with whitespace removed,
  as wg reads it, so `'25 '` reads 25 where it read null. (#219)
- **The `network/interfaces.mtu` description says where netifd applies it.** netifd applies an
  interface's `mtu` to its device only when that device has no `config device` section of its
  own, as `br-lan` has in the stock configuration, and to every device that joins the interface
  later, such as a Wi-Fi netdev. A device with its own section takes its MTU from
  `network/devices`. Measured on OpenWrt 25.12.5: on a bridge with its own section, the
  interface's `mtu '1400'` left the bridge at 1500, a device added to the interface got 1400 and
  the bridge then dropped to 1400 with it, and a dotted VLAN without a section got the
  interface's value. (#224)
- **`network/interfaces.listen_port` reads a service name as wg resolves it.** `wireguard.sh` writes
  `ListenPort` for `wg`, which resolves a name through `/etc/services`, so
  `option listen_port 'openvpn'` makes the tunnel listen on 1194. uapi read such a name as null, and
  a PUT of the read removed the option, so the tunnel then listened on a random port. A read now
  gives the port that wg uses. A PUT of the read writes the number, which netifd sees as a change,
  so it restarts the interface once and drops the tunnel briefly. A PATCH keeps the stored name and
  restarts nothing, also for a name that does not resolve, which reads -1. A write that sends -1
  answers 422, so a PUT of such a read is refused. netifd itself reads the option as an integer and
  does not restart the interface when it changes to a name, so a name takes effect at the next ifup.
  Measured on OpenWrt 25.12.5: `listen_port 'openvpn'` listens on 1194 and reads 1194, and
  `listen_port 'nosuchservice'` leaves the interface down and reads -1. (#225)
- **A `network/interfaces` read of a proto that uapi does not model conforms to the Response
  schema.** LuCI writes `6in4`, `gre`, `6rd` and other tunnel protos, and a read answers them as
  stored, while `NetworkInterfacesResponse.proto` declared an enum of the eight modelled protos.
  The Response no longer declares that enum, and the Request keeps it. That uses branch (b) of the
  type carve-out in `docs/versioning.md`: the server broke its declared type for every interface
  that LuCI configured with such a proto. A POST or PUT with such a proto still answers 422
  `not_in_enum`, now with a message that names the PATCH, which keeps the options of the proto's
  handler. A JSON Patch on such an interface now succeeds, as a merge patch already did. Before,
  it answered 422. No read changes, so nothing fails: a client that validated the read failed on
  such an interface and now passes. (#229)
- **A `network/interfaces` PATCH no longer writes `nohostroute '0'` when it does not name the
  field.** A PATCH skips a field whose value is the default, but it took the defaults from an
  empty section, read as proto `none`, where `nohostroute` does not apply. So every PATCH of a
  wireguard interface added `nohostroute '0'`. The value had no effect, but the section changed
  on a write that did not ask for it. A PATCH of any resource now takes the defaults from the
  section as the write leaves it. A PUT still writes `nohostroute '0'`, as it writes `auto '1'`
  and `disabled '0'`, because a PUT writes every field of the body. (#230)

- **A write into a uci package without a config file answered 200 and stored nothing.** The uci
  cursor stores nothing in a missing file and reports it only through a null return, which uapi
  ignored. On a router without a radio, or an image without wifi-scripts, `POST /wireless/devices`
  and `POST /wireless/interfaces` answered 200 with an `id` that a GET then answered 404 for, and a
  raw POST to a package without a file did the same. Such a write now answers `503 config_missing`
  before any uci write. That tightening uses the carve-out in `docs/versioning.md` for payloads that
  produced a state no caller can rely on, and it fails loudly. A PUT or PATCH of a curated id there
  answers the same 503 where it answered 404, as with `init_script_missing`. A DELETE still answers
  404, because no section can exist there, and a client reads a 404 on DELETE as already gone, as
  terraform-provider-uapi does at destroy after the package was removed (#277). A DELETE in a
  `POST /batch` answers the 503, because the batch commits as one write. The raw PUT, PATCH and
  DELETE still answer 404, because they look up the section first. A uci set, rename or commit that
  the cursor refuses now answers 500 instead of 200. In a `POST /batch` that refusal restores the
  packages that the batch committed before it and runs no reload and no kernel apply, where 3.1.0
  answered 207 and gave the kernel the WireGuard peers that the batch set (#277). A raw write whose
  reload service is not installed answers `503 init_script_missing` instead of a 500 that named an
  unknown kind. (#235)

- **A raw write of an option that uci cannot store answered 200 and stored nothing, or only part of
  it.** The cursor drops an option name outside letters, digits and `_` and still returns true. It
  refuses an object, and from a list that holds a null, an object or another list it stores only
  some of the items. Such an option, and a `.type` outside printable ASCII on create, such as one
  with a space, now answers 422 under the same carve-out. (#235)

- **A request body with a NUL or a control character answered 200 and stored something else.** uci
  drops a value with a control character other than tab, newline and carriage return when it replays
  the commit, and a NUL cuts the value short. A NUL also cut the check of an id short, so
  `"n1\u0000-x"` passed the section-name charset and created section `n1`. Such a body now answers
  `400 bad_request` on every endpoint. The message names the field that holds a control character,
  but not the one that holds a NUL, because `json()` cuts an object key at its first NUL. That
  tightening uses the carve-out in `docs/versioning.md` for payloads that produced a state no caller
  can rely on, and it fails loudly. A field check that refused such a byte with 422 before, such as
  `system/password`, the `name` of `dhcp/hosts` or the enum of `firewall/rules.target`, now answers
  400 instead. For these fields only the status of the refusal changes, and no payload that they
  accepted is refused. A tab, a newline, a carriage return and DEL still reach the field checks,
  because uci stores them, and a check that refuses them still answers 422. (#237)
- **A raw POST without an `id` answered 500 for a type that does not start with a lowercase
  letter**, such as `LoadPlugin` in olsrd. The generated id now takes the first letter of the type
  in lowercase, or `u`. (#237)
- **A raw read showed a stored `option id` as the section id**, as in a zerotier `network` section,
  and a PUT of that read deleted the option. `id` is now always the section name, and a PUT keeps
  the option. (#237)
- **A raw write stored `reloaded`, `reload_services` and `reload_note` as options when a client
  sent a write response back.** They are now ignored, as `managed` is. (#237)
- **A raw POST with an `id` of `0` or `false` got a generated id.** It now answers 422, as another
  id outside the section-name charset does. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. (#237)
- **A raw list of several items that starts with `""` answered 200 and stored the list without
  that item.** The uci binding drops a leading empty item. Such a list now answers 422 and names
  the item, such as `server[0]`. A list of one `""` still passes, so the one-item placeholders in
  the stock aria2, dufs and dnsproxy configs read and write back unchanged. That tightening uses
  the carve-out in `docs/versioning.md` for payloads that produced a state no caller can rely on,
  and it fails loudly. (#237)
- **A raw 422 named only the first refused field.** It now lists every refused field, as
  `docs/errors.md` says, and names a list item by its index, such as `proto[1]`. (#237)
- **The spec declared any raw request body.** `RawSectionRequest` now declares the option names,
  the values and the `.type` that a raw write takes. (#237)
- **A write read the package as it was before uapi took the lock.** The read that checks the
  target and the scope loads the package into uapi's uci cursor, and the cursor served every later
  read of the write from that copy. A commit by LuCI or a shell in the milliseconds before the lock
  was then invisible to the write: a PUT kept an option that the commit had added, and the
  response showed a section that uci did not store. The commit itself merged both, so no change
  was lost. The transaction now drops the package from the cursor once it holds the lock, for
  every write and for `/batch`. A raw write also checks again that the section has the type that
  the scope check approved, and answers 404 when another section took the name in between, where
  it wrote its body into that section. (#242)
- **A path that names a section by position, such as `@zone[0]` or `@[-1]`, answered with the
  position as its `id`.** uci resolves the position, and uapi put the text of the path in place of
  the section name, on raw, on the curated resources, and in the `name` of a token on `/tokens`.
  `id`, and the `name` of a token, is now the section name, and a write by position acts on that
  section. A curated PUT by position no longer refuses
  a unique field, such as the `name` of a firewall zone or the `ip` of a DHCP host, as taken by the
  section itself, and a token revoked by position no longer leaves its rate-limit bucket. (#242)
- **A raw PATCH removes the reload fields that a write stored as options before 3.2.0**, as it
  removes a stored `managed`. Only a PUT removed them, and a write response showed a stored
  `reload_note` next to a fresh `reloaded`. (#242)
- **The DELETE of a WireGuard peer works on an up interface when uci holds its `public_key` as a
  list, with whitespace, or not as a WireGuard key at all.** uapi refused to give such a value to
  `wg set ... remove`, so the DELETE answered 500, and so did a write that replaced the key or
  disabled the peer. uapi now removes the peer under the key that wg read from the config that
  wireguard.sh writes. When that is not a WireGuard key, the kernel holds no such peer, and uapi
  removes nothing. A key with a backslash, which wireguard.sh expands, still answers 500. (#247)
- **A stored WireGuard key with whitespace or a comment, which wg reads, no longer blocks its
  peer.** wireguard.sh writes the key on a line of the config for wg, and wg removes whitespace and
  a `#` comment from the line. uapi checked the text as uci holds it, so a write that enabled such
  a peer answered 422, and on an up interface every write of the peer answered 500. uapi now reads
  a stored key as wg does in each place: the check, the apply, the restore after a failed write,
  and the test that tells whether a write changes the key. So the restore no longer removes a peer
  whose key uci holds as a list, and a PUT that sends the same key no longer removes and sets the
  peer again, which cut its tunnel. (#253)
- **A WireGuard peer reads `endpoint_host`, `disabled` and `route_allowed_ips` that uci holds as a
  list as wireguard.sh reads them**, as one value of its items joined with spaces. A list `disabled`
  or `route_allowed_ips` read as unset, so a peer that wireguard.sh skips read as enabled, and a
  write put it into the kernel. Such a value now reads as wireguard.sh reads it, which is silent for
  a script. A list `endpoint_host` read as an array, outside the declared type, and reached `wg set`
  as JSON text, so every write of the peer on an up interface answered 500. It now reads as a
  string, which is branch (b) of the type carve-out in `docs/versioning.md`. A typed reader failed
  on the old read and passes now. uapi also removes whitespace from the host before it runs
  `wg set`, as wg does with the config of wireguard.sh. (#253)
- **The routes of `route_allowed_ips` are compared as netifd installs them.** uapi compared
  prefixes as text. A PUT that changed the spelling of a prefix, such as `FD00::/64` to
  `fd00::/64`, deleted the route that it had just installed, and the restore after a failed write
  deleted each route that uci spells in another way than the kernel prints it. A stored prefix
  length of 3 or more digits, such as `/0064`, was not read, so a DELETE left its route. An IPv4
  prefix with host bits, such as `10.0.0.1/24`, answered 500 on an up interface, because `ip route`
  refuses it. uapi now reads the length in base 0 and masks the address, as netifd does, compares
  routes in that spelling, and gives `ip route` the masked prefix. (#253)
- **Removing a WireGuard peer no longer drops another peer section with the same key from the
  kernel.** The kernel holds one peer per key. The DELETE, the disable or the key change of one
  section removed the peer that another enabled section of the interface also set, and that
  section stayed out of the kernel until the next ifup. uapi now sets each such section again, in
  uci order, so the last one wins, as at ifup. (#253)
- **A create or a PUT of `wireless/interfaces` that leaves `mode` out stores mode `ap`.** A read
  reports `ap` for a section with no mode, but a create stored no mode, and a PUT removed the
  stored one. wifi-scripts sets up no interface for a section with no mode, so the SSID never came
  up while every read showed an access point. A PATCH writes only what it changes, so a section
  that a hand edit left without a mode keeps none until a write sends `mode`, and its read still
  reports `ap`. (#255)
- **`network/interfaces` answers 422 for an `ipaddrs` or `ip6addrs` sent as a string.** It
  answered 500, because `validate()` read the string as a list. (#256)
- **A PUT or a JSON Patch no longer type-checks a write-only value that the caller did not send.**
  A write keeps a masked secret from uci, and uci can hold it in a shape that the schema does not
  declare, such as a WireGuard `preshared_key` that uci holds as a list, which wireguard.sh reads
  as one key. The schema check refused it with 422 `invalid_type`, so a PUT of the read failed.
  The schema check now covers what the caller sent, and the validation sweep no longer reports the
  shape. `validate()` still checks each secret, and refuses one that the daemon cannot use. (#256)
- **`dhcp/servers.domain` reads a list as one string, its entries joined with spaces.** LuCI stores
  the search domains as a list. A read answered an array where the schema declares a string, so a
  PUT of the read answered 422 `invalid_type`. dnsmasq.init and odhcpd both take the words of the
  value, so the joined string is what they use, and a PUT of it keeps them. That is branch (b) of
  the type carve-out in `docs/versioning.md`: the server broke its declared type for every
  interface whose search domains LuCI set. (#257)
- **`wireless/devices` reads `radio`, `channel`, `txpower` and `cell_density` as wifi-scripts reads
  them.** netifd converts `radio`, `txpower` and `cell_density` with ucode's `+v`, and mac80211.sh
  converts `channel` the same way. `+v` takes whitespace, a `0x` prefix and a fraction, and gives
  NaN for other text, which uapi reads as 0. uapi read only plain decimal digits, so a stored ` 6`
  read null, and a PUT of the read removed the channel that the radio used. A write still refuses
  a value outside the range, but the Response no longer declares the range, because a read can
  give a stored value outside it, such as `txpower '0x40'`. That is branch (b) of the type
  carve-out in `docs/versioning.md`. A write that leaves such a stored value as it is now passes,
  and so does a write that enables the radio, except for a `cell_density` outside 0 to 3, for which
  wifi-scripts stops the radio. That refusal uses the carve-out in `docs/versioning.md` for payloads
  that produced a state no caller can rely on, and it fails loudly. A write takes a channel up to
  233, where it refused one above 196, so the 6 GHz channels that LuCI offers can be written. (#257)
- **The descriptions of `unbound/srv.srv_line` and `unbound/ext.ext_line` no longer say that
  `unbound-checkconf` checks the lines.** Nothing runs it. unbound parses the lines when it
  restarts, and a line that it cannot parse makes it refuse its whole config. (#257)
- **A write that makes unbound stop, or that gives dnsmasq a config that it refuses to parse,
  answers `500 reload_failed_restored` and restores the previous config.** procd starts unbound with
  its new config on its own, so the init script exited 0, and unbound then exited on a `srv_line` or
  `ext_line` that it cannot parse. DNS stayed down while the write answered 200. When unbound runs,
  a write that reloads `unbound` or `unbound-uci-ext` now waits 2 s for each unbound instance to
  keep running. The restore runs the same check, so a restore that does not bring unbound back
  answers `reload_failed_unrecovered`. This applies to `unbound/server`, `unbound/srv`,
  `unbound/ext`, a `/batch` that holds one of them, and a raw write to the `unbound` package. These
  writes take 2 s longer. A write to `unbound/srv` or `unbound/ext` also takes the lock of the
  `unbound` package, so two writes that restart unbound at the same time answer `423 locked` for the
  second, as two writes to one package do. dnsmasq.init exited 0 too when dnsmasq then refused its
  new config, such as a `dhcp_option` of `3,not-an-address`, and DHCP and DNS stopped on the whole
  router. After a write that reloads `dnsmasq`, uapi now runs the command of each dnsmasq instance
  with `--test`, which parses the config that dnsmasq.init wrote and the files that it includes, and
  exits. A refusal answers `500 reload_failed_restored`, with a `reload_error` that names the
  instance and gives the first line of dnsmasq's output, and a restore whose config dnsmasq refuses
  too answers `reload_failed_unrecovered`. The check covers every instance, one that is not running
  included, since procd starts it on that config, so on a router whose dnsmasq config was refused
  before the write, a write that does not fix it answers `reload_failed_unrecovered`. A config that
  dnsmasq parses but cannot start with, such as one whose port another daemon holds, still answers
  2xx. This applies to `dhcp/servers`, `dhcp/hosts`, `dhcp/dnsmasq`, a `/batch` that holds one of
  them, and a raw write to the `dhcp` package. No write waits for the daemon to start. Each pays one
  parse of the whole config per instance, which grows with its size, and again on a restore.
  OpenWrt's reload of dnsmasq can restart the daemon, and uapi does not report that restart. A write
  that answered 200 and left unbound down, or gave dnsmasq a config that it refuses to parse, now
  answers 500, which is the tightening carve-out of `docs/versioning.md`. (#259, #279)
- **A PATCH body no longer has to carry the fields that a create requires.** The spec declared the
  `application/json` body of each PATCH as an `allOf` of the Request schema, with its `required`
  list and its conditionals. The server checks the required fields after it merges the body into
  the stored section. So a strict client refused partial bodies that the server accepts, such as a
  `wireless/interfaces` PATCH without `device`. The body of a CRUD PATCH is now `<Name>Patch`. It
  has the properties of `<Name>Request` with the same types and patterns. It has no `required` and
  no conditionals, also on a nested object such as `match`, and no defaults. A singleton PATCH body
  is a `<Name>Patch` built the same way (#263). This only widens the request schemas of PATCH, so it
  is not breaking under `docs/versioning.md`. (#258)
- **A PATCH body takes null on the fields that the server removes for a null.** A merge patch
  (RFC 7396) removes a field with null. The server skips a null in its type check, the merge sets
  the field to null, and `toUci` leaves the option out, so the write removes it. But the PATCH
  bodies of the spec refused null on 100 fields, such as `enabled` of a firewall rule, its `match`
  and `match.family`, and the booleans of the singletons. So a strict client refused a removal
  that the server accepts. Each `<Name>Patch` now takes null on these fields, at the top level and
  in a nested object. A singleton now has a `<Name>Patch` too, built the same way, and it is the
  PATCH body in place of `<Name>Request`, as #258 did for the CRUD resources. So a regenerated
  client finds the PATCH type of a singleton under `<Name>Patch`. `<Name>Request` stays for a
  client that names it. An array still takes no null item, because a merge patch replaces an array
  whole. Some fields keep their Request type, because a null does not remove them. A PATCH ignores
  `id`. A null keeps a write-only secret, such as `wireless/interfaces.key`. The server refuses a
  null with 422 for a field that the Request requires, such as `network/interfaces.proto`, except
  `mwan3/interfaces.family`, which its `validate()` does not require. It also refuses a null
  `wireless/interfaces.mode` with 422, although the Request does not require `mode` (#273). No
  `<Name>Request` and no `<Name>Response` changes. Every PATCH body that was valid stays valid, so
  this is not breaking under `docs/versioning.md`. (#263)
- **A WireGuard peer write and a feed create no longer answer 200 when the filesystem cannot hold
  the file that they write.** ucode's `close()` drops the write error, and uapi did not check the
  write. On a full tmpfs, the preshared key file stayed empty, and `wg` reads an empty key file as
  no key: a peer write set the kernel peer without its preshared key and answered 200 with
  `X-Kernel-Status: ok`, and the tunnel stopped handshaking with a peer that uses the key. Such a
  write now fails its kernel apply, and uci gets its previous config back. uapi stages a key
  before it changes the peer in the kernel, so a peer whose key cannot be staged stays as the
  kernel holds it, and no peer is removed for it. The restore sets every peer of the interface
  again and stages each key, so on a full tmpfs it answers `500 reload_failed_unrecovered` when an
  enabled peer of that interface has a preshared key, and `500 reload_failed_restored` when none has
  one. On a full overlay, `POST /packages/feeds` left an empty `<name>.list` and answered 200, a
  read then showed an empty URL, and a retry answered 409 because the file existed. It now removes
  the file and answers 500. No request or response field changes. (#267)
- **`/diagnostics` keeps its recent errors when several requests fail at the same moment.** Every
  append to the error ring wrote through one temp file name, so two appends at once wrote into
  one file, which then held a short array followed by the tail of a longer one. That is not JSON,
  so `recent_errors` read as empty right after a burst of errors, such as the 423s of a Terraform
  apply at parallelism 10 on one package. Each request process now writes its own temp file, and
  when two appends cross, the ring keeps the later one. An error ring append or a metrics counter
  whose rename fails also no longer leaves its temp file in tmpfs. (#267)
- **A revoke whose commit fails keeps the rate-limit bucket of its token.** `DELETE /tokens/{id}`
  dropped the bucket before it committed the delete, so a commit that failed kept the token and gave
  it a full burst again. The bucket is now dropped after the commit. (#267)
- **The restore after a failed reload no longer leaves the package empty or cut short.** It wrote
  the snapshot over `/etc/config/<package>` in place and did not check the write. A kill or a
  power cut between the truncation and the write left the package empty, a full overlay left it cut
  short while the write answered `500 reload_failed_restored`, and a `uci commit` by LuCI or a shell
  during the restore could read the half-written file. The restore now writes the snapshot to a
  temp file beside the package, reads it back, and renames it over the package. Before it writes,
  it waits up to 5 s for libuci's flock on the package file, so it does not write while a
  `uci commit` reads and writes the package. A LuCI or shell commit that already held the lock, or
  waited on it, can still rename its own file over the restored one, as one libuci commit can over
  another. A restore that cannot take the lock, write or rename the file answers
  `500 reload_failed_unrecovered`, and its `restore_error` names the file. A restore also writes
  back only the packages that the write changed: the snapshot of another one would undo a commit
  that another writer made since. Measured with the ucode of the OpenWrt 25.12 SDK on a full tmpfs:
  the old restore kept 4096 of 10600 bytes and reported nothing. (#268)
- **A read no longer shows a change that another writer staged and did not commit, and a write no
  longer commits or deletes it.** `uci set` in a shell stages a change in `/tmp/.uci`, and libuci
  applies that directory to every cursor that loads a package by name, uapi's included. So a GET
  reported a value that neither the file nor the daemon held, and its ETag changed with it. The next
  uapi write of the package committed the change, and a write that uapi refused deleted every staged
  change of the package. uapi now loads each package by its path, which reads the file alone, and
  its commit reloads the file and replays the writes of the request, so a commit by LuCI or a shell
  during the request is still kept. When another writer deleted a section that the request wrote
  into, the commit fails, and the write answers `409 conflict` with a message that names the package
  and says that a retry reads the new state. A `POST /batch` answers it once it has written back the
  packages that it committed before the failure and dropped the writes of the others. It runs no
  reload and no WireGuard reconcile then, because both come after every commit, so the daemons and
  the kernel stay as they were (#277). LuCI was not affected, because rpcd keeps a delta directory
  per session. A response changes only on a router where a shell staged a change and did not commit
  it, and no field or type changes. On the HTTP path, the staged change now takes effect when the
  shell commits it, and not before, which applies to the `uapi` package too: a token that
  `uci delete uapi.<name>` removes without a commit keeps authenticating, where it answered 401 at
  once, a token that `uci set` adds without a commit does not authenticate yet, and a staged change
  to `uapi.logging` or `uapi.ratelimit` applies once committed. The HTTP path also reads, writes and
  restores `/etc/config/<package>` only, and ignores an override that libuci reads in its place from
  `/var/run/uci/<package>`. Nothing in the OpenWrt feeds writes one. `uapi-token` keeps the default
  cursor of libuci, so it commits a staged change of the `uapi` package, as `uci commit uapi` does.
  (#268)
- **A token minted per run no longer adds files to tmpfs, which is RAM, until a reboot.** The metric
  series that carry `token_id`, in `uapi_requests_total` and `uapi_rate_limit_drops_total`, and the
  last-used marker in `/var/run/uapi-token-update/` kept a file per token name, and nothing removed
  them. So a client that mints a token per run, as the Terraform provider's ephemeral `uapi_token`
  does, added files with every run. A mint and a revoke, over HTTP and with `uapi-token`, now run a
  reap after their commit. It removes the rate-limit bucket and the marker of every token that no
  longer authenticates, because it is revoked, expired or deleted by hand, and it folds each series
  of such a token into the series with the same other labels and `token_id="-retired"`, which no
  token can be named. The count is added there, and the series of the token is deleted once that
  count is on disk. So a sum over `token_id` keeps its value across a fold, except in a scrape that
  overlaps the fold and in the cases that `docs/operations.md` § Metrics lists, and the requests of
  a token that no scrape saw twice reach Prometheus once a `-retired` series exists for their
  labels. The metrics output changes: a scrape after a fold no longer shows the series of the token
  and shows a `-retired` series, and `rate()` reads the fold as requests at that moment, so a
  `sum(rate())` over `token_id` shows a spike after a mint or a revoke. A token with no expiry that
  is never revoked keeps its files. The reap runs after the commit and under the `uapi` lock. No
  request, response or header changes. (#269)
- **A metrics counter that a full tmpfs could not write no longer reads 0 until a reboot.** The
  write of a counter checked only its rename, and ucode does not report the failed close, so on a
  full tmpfs the rename put an empty file over the counter. The counter then read as NaN, printed as
  0, and every later increment wrote NaN again. A counter is now renamed into place only when its
  size on disk is the size of its line, a counter file that holds no count is left out of a scrape
  and starts again at its next increment, which Prometheus reads as a reset, and a fold into
  `token_id="-retired"` deletes the series of a token only once its count is added. (#269)
- **Every path that no route serves is recorded as `path="unmatched"` in the metrics.** A request
  with no token could add metric files in tmpfs, which is RAM, until a reboot. The
  `path` label now names the route that serves a path, with `:id` for each parameter, a `/raw` path
  keeps its package only when `/etc/config` holds it, and every other path has the one label
  `unmatched`. The label of each route is the one it had. The metrics output changes for the paths
  that no route serves, such as `/` and `/auth`, which had their own label. (#269)
- **`uapi-token create` and `revoke` take the lock of the `uapi` package.** A write of `uapi-token`
  and a write of the HTTP path to `/etc/config/uapi` at the same moment could lose one of them, a
  revoke included. Both commands now take the locks that an HTTP write of the token store takes, and
  wait up to 10 s for them. When a lock is still held after 10 s, the command names it and exits 75
  (`EX_TEMPFAIL`), having written nothing. `uapi-token create` prints the bearer before its reap, so
  an interrupt during the reap cannot lose the bearer of a committed token. `docs/tokens.md` has the
  details. (#269)
- **A request that uhttpd kills no longer leaves its lock to the processes it started.** The lock
  files were opened without `O_CLOEXEC`, so every child started under a lock, such as an init
  script, `apk`, `passwd`, `wg` or `ip`, held a copy of the descriptor, and an flock belongs to the
  open file description. uhttpd sends `SIGKILL` when the client goes away before the response and
  when `script_timeout` runs out. The lock then stayed taken until that child exited, or for as long
  as a daemon that the child started outside procd ran, and every write behind the lock answered
  `423 locked` until then. The lock files are now opened with `O_CLOEXEC`, so the kill releases the
  lock. The child runs on, so the next write can now start while the reload or `apk` of a killed
  request still runs. A kill between the commit and the reload still leaves the write half done,
  which `docs/roadmap.md` records. No request, response or header changes. (#269)
- **The restore after a failed peer write no longer stops at a WireGuard peer without a public key
  or without allowed IPs.** wireguard.sh writes no `[Peer]` for a section without a key, and no
  `AllowedIPs` line for a peer without allowed IPs, which LuCI leaves optional, so ifup takes both.
  The restore sets every peer of an up interface again from uci and refused both, so any failed
  write of `network/wireguard_peers` on such an interface answered `500 reload_failed_unrecovered`,
  and the peers after it in uci were not set again. The restore now skips a section without a key,
  as wireguard.sh does, and sets a peer without allowed IPs with an empty `allowed-ips`, which
  clears the list in the kernel. A write that removes a peer from the kernel, such as a DELETE, sets
  again each other enabled section with the same key, and refused such a section in the same way. A
  write of `network/wireguard_peers` still requires `allowed_ips`. A failed peer write on such an
  interface now answers `500 reload_failed_restored`. No request or response schema changes. (#272)
- **A PATCH that changes nothing no longer rewrites the package of `network/rules`, `lldpd/config`,
  `snmpd/system` or `unbound/server`.** Each write of these clears an option, `action` of a lookup
  or goto rule, or the legacy `lldp_capabilities`, `sysServices` or `dnssec_enabled`, and a PATCH
  sent that delete even when the section did not hold the option. The bus counts a delete as a
  write, so the commit wrote the package again, which drops its comments. A PATCH now skips the
  delete of an option that the section does not hold. No request or response changes, and #277
  changes the headers of such a PATCH. (#272)
- **A write that sends `wireless/interfaces.mode` as null answers 422 `required`.** In 3.1.0, a
  merge PATCH of `{"mode": null}`, a PUT with a null mode, or a JSON Patch that removes `/mode` or
  replaces it with null removed the mode. wifi-scripts then set up no interface, while every read
  reported `ap`. Storing `ap` for the null, as a create without a mode does, would turn a station
  into an access point that broadcasts the station's SSID and key. So each of these writes, and a
  create with a null mode, now answers 422 on `mode`. A create or a PUT that leaves `mode` out
  stores `ap`, and a PATCH that leaves it out keeps the stored mode. LuCI cannot remove the mode.
  The Request and Patch schemas already refused a null `mode`. The 3.1.0 result was an SSID that
  never came up, which no caller can rely on, so this is the tightening carve-out of
  `docs/versioning.md`, and it fails loudly. (#273)
- **`dhcp/servers.dhcp_option` reads an option as its words, as dnsmasq.init does.** The init passes
  each entry of `list dhcp_option` to dnsmasq whole and splits `option dhcp_option` into words. LuCI
  shows such an option as its words too. uapi read the option as one entry, so a PUT of the read, or
  a write that changed the list, stored the whole value as one entry of a list. The init then wrote
  it on one line, such as `dhcp-option=lan,3,1.2.3.4 6,8.8.8.8`, which dnsmasq refuses as a bad IPv4
  address, so DHCP and DNS stopped on the whole router after a write that answered 200. Such an
  option now reads as its words. A PUT of the read, or a PATCH that changes the field, stores them
  as the entries of a list, and a PATCH that leaves the field out or unchanged keeps the option. A
  list reads as before. The read changes only on a router that holds the option form with several
  words, from one entry to its words, which is how dnsmasq.init and LuCI read it. The type of the
  field does not change. A word can break the pattern of the field:
  `option dhcp_option '3,1.2.3.4 6,"a b"'` now reads `["3,1.2.3.4","6,\"a","b\""]`, so a JSON Patch
  of any field of that server, and a PUT of the read, answer 422 where they answered 200. The init
  gives dnsmasq the same words, and dnsmasq refuses `6,"a` as a string that does not close, so that
  router already had no DHCP and no DNS. These refusals use the carve-out in `docs/versioning.md`
  for payloads that produced a state no caller can rely on, and they fail loudly. (#274)
- **`dhcp/hosts.macs` reads a `mac` option or list entry of several MACs as its words, as
  dnsmasq.init does.** The init joins the entries of `mac` with spaces, splits them into words, and
  gives dnsmasq each word as a MAC of the reservation. uapi read such a value as one entry, which
  fails the MAC check, so every write to a host with
  `option mac '00:11:22:33:44:55 00:11:22:33:44:66'`, or with that value as a list entry, answered
  422 on `macs[0]`, a PUT of the read included. Such a value now reads as its words. A PUT of the
  read, or a PATCH that changes `macs`, stores them as the entries of a list, and a PATCH that
  leaves `macs` out or unchanged keeps what uci holds. LuCI shows the option as its words and a list
  entry whole, and uapi follows the daemon. The read changes only on a router that holds such a
  value, from one entry to its words. The type of the field does not change. (#274)
- **The description of `mwan3/interfaces.family` says that a null removes the option, and that mwan3
  then uses ipv4.** The spec requires the key and takes null, and a read of an unset family gives
  null. So `PATCH {"family": null}` on the stock `wan6`, which sets `family 'ipv6'`, answers 200,
  and mwan3 then handles wan6 as IPv4 while the read says null. Only the description changes.
  `docs/roadmap.md` records the fix for the next major. (#274)
- **A write of a curated resource answers the section that it staged in uci, with the ETag that a
  GET then answers.** The body of a create, PUT or PATCH was built from the options that the write
  sent to uci, and a PATCH keeps an option that it does not name. So a PATCH answered null for such
  an option when the read of the section before the write hid it. A PATCH that switched an interface
  from proto `static` to `wireguard` with a hand-written `listen_port '51820'` answered
  `listen_port: null`, with an ETag that no GET gave, while uci kept the port and a GET answered
  51820. A client that stored the null saw drift at its next refresh, and its next apply deleted the
  port, and an `If-Match` with that ETag answered 412. The body is now `fromUci` of the section that
  the write staged, read back from the uci cursor of the request as a GET reads it. That is what
  `docs/errors.md` already promises: the `ETag` of a write is the hash of the resource's own body.
  So a write answers the body, apart from `runtime`, and the ETag that a GET then answers, unless
  another writer commits to the package while the request runs. `runtime` is read before the reload,
  so after a switch to `wireguard` its `effective_proto` still shows the old state, and the commit
  replays the writes over a commit of another writer, which the body does not show. It costs one
  read of the cursor's copy in memory per write, and no extra ubus call, because the old body passed
  the same connection to `fromUci`. A PUT and a create answered the same body before, because uci
  then holds what the write sent. Under `docs/versioning.md` this is a bug fix with no surface
  change: no field, type or status changes, and a PATCH response that disagreed with the next GET
  now agrees with it. (#275)
- **A PATCH that changes nothing no longer rewrites the package of a section that holds a write-only
  field.** A read masks `private_key` on `network/interfaces`, `preshared_key` on
  `network/wireguard_peers`, `key`, `r0kh` and `r1kh` on `wireless/interfaces`, and `key`,
  `tls_auth` and `pkcs12` on `openvpn/instances`, and a write carries the stored value back. So
  every PATCH of a section that holds one set it again to the value that uci held. The bus counts
  that as a write, so the commit rewrote the package, which drops its comments. A PATCH now skips a
  set of the value that uci already holds. No request or response changes, and #277 changes the
  headers of such a PATCH. (#275)

- **`uapi-token create` and `revoke` stop when libuci refuses the commit.** Neither checked the
  result. On a full overlay, `revoke` printed `Revoked token`, exited 0 and dropped the rate-limit
  bucket of a token that still authenticates, and `create` printed a bearer for a token that does
  not exist. Both now exit non-zero with the error of libuci, before they print and before they
  touch the state of the token. (#277)
- **A PATCH that changes nothing in uci no longer reloads the daemon or sets a WireGuard peer again
  in the kernel.** In 3.1.0 such a PATCH ran the init scripts of the resource, and on
  `network/wireguard_peers` the kernel apply set the peer from the body: it removed a peer without
  `endpoint_host` and set it again, which reset its session. A PATCH that names no field, or sends
  the values that uci holds, a stored `preshared_key` included, now commits nothing, runs no init
  script and changes nothing in the kernel. This holds for a merge PATCH, a JSON Patch and the PATCH
  of a singleton, and for the PATCH sub-requests of a `POST /batch`, which now reloads only the
  services of the packages that its writes changed. A PUT writes every option that it sends, so it
  still reloads, and so do a POST and a DELETE. A PATCH that changes only `preshared_key` still
  reaches the kernel. For a client, an empty PATCH no longer makes the daemon read its config again,
  which also applied a `uci commit` that a shell had made without a reload. This is a behavior fix
  with a header change, and both headers still report what ran: such a PATCH now answers
  `X-Reload-Status: no_reload` and `X-Kernel-Status: no_kernel`, with no `X-Reload-Services` or
  `X-Kernel-Applied`, where it answered `ok`, and `ok` or `skipped` on a peer. No header, value or
  status is new, and `docs/errors.md` now says that `no_reload` also covers a write that changed
  nothing. The `X-Reload-Services` of a batch names only the services that ran.
  terraform-provider-uapi only logs these headers. A raw PATCH that sends no option writes nothing,
  so it reloads nothing either, and answers `reloaded: false`, an empty `reload_services` and a
  `reload_note`, where it answered `reloaded: true` for a package whose reload service uapi knows. A
  raw PUT or PATCH that sends options sets each of them, also one that uci already holds, so it
  still reloads. (#277)
- **A write to `dhcp/servers`, `dhcp/hosts` or the raw `dhcp` package reloads odhcpd too, and a
  write to `dhcp/odhcpd` reloads dnsmasq too, while procd runs that daemon.** odhcpd reads a server
  section too, `ra`, `dhcpv6` and `ra_default` among others, and the static leases of a host, with
  `duid` and `hostid` for DHCPv6. odhcpd reloads on its procd trigger on the `dhcp` package, which
  fires on a `config.change` event. uapi commits through libuci and runs
  `/etc/init.d/<service> reload` itself, which sends no such event, and these writes ran only
  `dnsmasq`. So a write of these fields answered 200 with `X-Reload-Status: ok`, and odhcpd kept its
  old config until something else reloaded it or the router rebooted. In the same way, dnsmasq.init
  reads `maindhcp`, and a write of it reloaded only odhcpd, so dnsmasq went on serving DHCPv4 beside
  odhcpd, or neither served it. 3.1.0 has the same defect. LuCI saves through rpcd, which sends the
  event, and procd then reloads each daemon that runs and has a trigger on `dhcp`, such as dnsmasq,
  odhcpd and unbound. uapi now reloads odhcpd, or dnsmasq for `dhcp/odhcpd`, when its init script
  exists and procd lists the service, which it does from its start to its stop. A router without the
  daemon, or with the daemon stopped, skips it: the write does not answer `503 init_script_missing`
  for it, and the reload does not start a dnsmasq that the operator stopped to give port 53 to
  unbound. `X-Reload-Services` then reads `dnsmasq,odhcpd`, or `odhcpd,dnsmasq` on `dhcp/odhcpd`,
  and a `POST /batch` lists its services sorted, so `dnsmasq,odhcpd` for both. The `reload_services`
  of a raw write names odhcpd too. A `dhcp/odhcpd` write that reloads dnsmasq also runs the
  `dnsmasq --test` check after the reload. No status, header or field is new. (#280)

### Security

- **A `POST /batch` checks the scope of each operation before anything else.** It checked that the
  init scripts of its writes are installed before it checked the scopes of its operations, so a
  token learned from a `503 init_script_missing` whether a daemon that it has no scope for is
  installed, where a single request answers 403. A batch now checks the scopes first, also before
  the check of the config file that #235 adds, and answers the 403 of the first operation out of
  scope, as `batch_partial_failure`, before any write. (#277)
- **The metrics, the rate-limit buckets, the error ring and the idempotency cache keep their files
  private under `/var/run`, and so do the last-used markers of the tokens.** The first four were in
  `/tmp`. Each keeps its files in a directory of mode 0700, `/var/run/uapi-metrics`,
  `/var/run/uapi-ratelimit`, `/var/run/uapi-error-ring`, `/var/run/uapi-idempotency` or
  `/var/run/uapi-token-update`, with files of mode 0600. A package install or upgrade removes these
  five directories after its uhttpd restart, and the four that an older uapi kept in `/tmp`. The
  counters then start again from zero, which Prometheus reads as a reset, every token has a full
  burst, the error ring is empty, and the 24 h idempotency replay window starts empty. The buckets
  and the ring now check the size on disk before the rename, as the cache and the counters do, so a
  full tmpfs no longer empties the ring. Two idempotency stores of one key at the same moment no
  longer share a temp file, which could leave an entry that read as a miss. No request, response or
  header changes. (#270)
- **The idempotency cache keeps its entries private and bounded.** It keeps its entries in a
  directory of mode 0700 with files of mode 0600, a package install or upgrade empties it, a store
  removes the entries older than the 24 h TTL at most once an hour, and a `POST /batch` that only
  reads stores no entry. (#266)
- **A stored `persistent_keepalive` no longer runs as a root shell command.** `src/lib/wg.uc`
  put a peer's `persistent_keepalive` into the `wg set` command without quoting it. The restore
  after a failed peer write reapplies the interface's peers from uci, and that path read the raw
  option, which never passed `validate()`. So a value such as `0;touch /tmp/x` ran as root on
  the next failed peer write on that interface. It could be written by hand, or through
  `/raw/network/...` by a token with `raw:network:rw` and `network:rw`. The value is now read as a
  number, after removing whitespace as wg does, and formatted with `%d`. Measured on OpenWrt
  25.12.5: the value ran before this change and does not after it. (#219)

- **A raw `.type` with `#` or `;` created a section of another type past the scope check.** uci
  writes the type unquoted, so `config rule#x` re-reads as an anonymous `rule`. The scope check had
  mapped `rule#x` to the bare `firewall` domain, so a token with `raw:firewall:rw`, `firewall:rw`
  and `firewall:rules:ro` could create a firewall rule. A `.type` with `'`, `"` or `\` left the
  package unparseable, and only a shell could repair it. A `.type` that holds any of these five
  characters now answers 422. That tightening uses the carve-out in `docs/versioning.md` for
  payloads that produced a state no caller can rely on, and it fails loudly. No section type in
  the uci configs of the OpenWrt feeds holds one of these characters. The re-read was measured on
  OpenWrt 25.12.5. (#237)

- **A newline in `wireless/interfaces.key` added a line to hostapd's config.** A token with
  `wireless:interfaces:rw` and no raw scope could add any hostapd directive that way, and no read
  showed it. Measured on OpenWrt 25.12.5: such a write answered 200, and hostapd used the added line
  while every read showed the stored values. A write that changes the key to one with a newline now
  answers 422 `invalid_format` in every mode and encryption, because another writer can enable the
  SSID or change its encryption later. A write that makes the daemon read a stored key with a
  newline, by enabling the SSID or changing its mode or encryption, is refused too, and so is a
  write that turns the radio of the SSID on or moves the SSID from a radio that is off or missing to
  an enabled one. Any other write is not refused for the newline, and
  `GET /api/v3/diagnostics?validate=1` lists the SSID. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. LuCI's key field takes one line only. (#246)

- **A WireGuard peer's `allowed_ips` ran a command as root.** `is_valid_ipv6_cidr` read the prefix
  length with `int()`, which stops at the first non-digit, so `::/0;id>x;` passed as `::/0`.
  `src/lib/wg.uc` then gave the prefix to `ip route del` through a shell, unquoted. A token with
  `network:wireguard_peers:rw` stored the value on a disabled peer with `route_allowed_ips`, and
  the DELETE of that peer ran `id` as root. Measured on OpenWrt 25.12.5: the file that the command
  wrote held `uid=0(root)`. Every release since 2.4.1 has this. wg.uc now builds every `wg` and
  `ip` command as an argument list and quotes each argument, and an IPv6 prefix length must be 1 to
  3 digits. The check is shared, so `network/interfaces` (`addresses`, `ip6addrs`, `ip6prefix`),
  `mwan3/rules` and the address fields of `firewall/rules`, `firewall/nat` and
  `firewall/redirects` now refuse an IPv6 prefix with anything after its length too: netifd, fw4
  and `ip route` refuse or misread one, and fw4 drops the rule. That tightening uses the carve-out
  in `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. No IPv6 prefix in the uci configs of the OpenWrt feeds has such a tail. A write of a
  section that stores such a prefix answers 422 until it replaces the value, as for any other
  value that these resources refuse, and `GET /api/v3/diagnostics?validate=1` lists the section.
  (#247)

- **A token's `allowed_cidrs` could admit every IPv6 address.** The same `int()` reading took
  `fd00::/0x40`, `fd00::/0.64` or `fd00::/-0` as `/0`, so a token minted with such an entry was
  usable from any IPv6 source. Every release since 3.0.0, which matches IPv6 callers, has this. An
  IPv6 prefix length must now be 1 to 3 digits: the mint refuses another one with 422, or with an
  error from `uapi-token`, and a stored one admits no caller, so the token answers 401. The
  validation sweep does not cover tokens, and `uapi-token list` shows their `allowed_cidrs`. A token
  minted with an entry such as `fd00::/64x`, which matched `fd00::/64`, also answers 401 now and
  must be minted again. That break uses the security carve-out in `docs/versioning.md`: only a
  strict reading of the length makes sure that a token admits no source outside its `allowed_cidrs`.
  (#247)

- **A WireGuard peer's `endpoint_host` added a hidden peer at the next ifup.** On OpenWrt 25.12, a
  host could add a peer with any allowed IPs to the config that wireguard.sh gives wg, and no read
  of uapi or LuCI showed it. Measured on OpenWrt 25.12.5 with a token scoped
  `network:wireguard_peers:rw`: a POST while the interface was down answered 200, and the next ifup
  installed the extra peer. Every release since 1.1.0 accepts such a host. `endpoint_host` now
  refuses a backslash, a newline, and a bracket in a host with a colon. wireguard.sh brackets every
  host with a colon, so a bracketed IPv6 address, which uapi took before, already failed the whole
  tunnel: on OpenWrt 25.12.5 wg refused the config with
  `Unable to find port of endpoint: '[[fd00::1]]:51820'`. The rule sees the peer as if it were
  enabled, because another writer such as LuCI can enable it later. A write that changes the host,
  or that enables the peer through `disabled`, is refused for it. Any other write is not refused for
  the host, and `GET /api/v3/diagnostics?validate=1` lists a peer that holds one, enabled or not.
  The sweep also lists a stored `public_key` or `preshared_key` that is not a WireGuard key, and a
  write that enables such a peer is refused. That tightening uses the carve-out in
  `docs/versioning.md` for payloads that produced a state no caller can rely on, and it fails
  loudly. wireguard.sh takes the same host from LuCI's RPC, from `/raw` and from a shell, so the fix
  that closes it for every writer belongs upstream. (#247)

- **`docs/security.md` lists more write scopes that reach root.** `uhttpd:instances:rw`,
  `dhcp:odhcpd:rw` and `dhcp:dnsmasq:rw` set a program, a document root or a file that a root
  daemon uses, by design. `raw:<package>:rw` with a domain scope of that package counts as a root
  scope for each package that a root daemon or script reads. (#248)

- **Values that an init script writes into a daemon config or a shell command are checked.** An
  init script copies these values onto one line of a daemon config, so a newline added a
  directive: the string fields of every `snmpd` resource, `domain`, `local`, `server` and
  `address` of `dhcp/dnsmasq`, `domain` and `dhcp_option` of `dhcp/servers`, and
  `lldp_description` and `lldp_mgmt_ip` of `lldpd/config`. They now refuse a newline and a
  carriage return, and the two lldpd fields refuse a double quote too. snmpd splits its line into
  words, so `group`, `context`, `read`, `write` and `notify` of `snmpd/accesses`, `secname`,
  `source` and `community` of `snmpd/com2secs`, and `group` and `secname` of `snmpd/groups` also
  refuse whitespace. A script expands `leasefile` and `resolvfile` of `dhcp/dnsmasq`, and
  `src_port`, `dest_port` and `ipset` of `mwan3/rules`, unquoted, so these fields now refuse
  whitespace, `*`, `?` and `[`. `domain` of `unbound/server` takes only a DNS name, as labels of
  letters, digits, `-` and `_` separated by dots, and `clientid` of `network/interfaces` takes
  only hex digits with optional colons. In mode `monitor`, `adhoc` or `mesh`, wifi-scripts can
  pass `ssid` to a root shell command between single quotes, so `wireless/interfaces` refuses a
  single quote in `ssid` in these modes. As for the key in #246, a write that leaves such an SSID
  as it is is refused when it enables the SSID or moves it into one of these modes, and
  `GET /api/v3/diagnostics?validate=1` lists it. Turning the radio of the SSID on, or moving the
  SSID from a radio that is off or missing to an enabled one, is refused too (#260, #262). Each
  refusal answers 422 `invalid_format`, under the carve-out in `docs/versioning.md` for payloads
  that produced a state no caller can rely on. No value in the uci configs of the OpenWrt feeds is
  refused. (#250)

- **The removal of a WireGuard peer revokes every kernel peer that its stored `public_key` gives.**
  After an ifup, the kernel could hold more than one peer for one section. The DELETE of the
  section, a write that disabled it and a write that changed its key removed only one of them, so
  the others kept their access to the tunnel. They now remove each of them. A write through
  `network/wireguard_peers` cannot store such a `public_key`. (#253)

## [3.1.0] - 2026-10-11

### Added

- **`dhcp/hosts.match_tag` limits a reservation to requests that carry the given dnsmasq
  tags**, as LuCI's Match Tag does, and `!` negates. Only a tag that dnsmasq sets from the
  request itself before it looks up hosts can match, such as one from a `config vendorclass`
  rule: measured with a real DHCP client, a reservation with `match_tag: ["vc"]` applied to a
  client that sent the matching vendor class and not to one that did not. `known` and the DHCP
  range's own tag are set later, so `known` never matches and `!known` always does, whatever
  LuCI's help text suggests. dnsmasq reads only the list form, so a scalar `option match_tag`
  reads as null, and a write keeps even a single tag as a list. The spec described `tag` as
  tags a request must match, which is what `match_tag` does: `tag` sets tags on a request that
  matches. The description now says so. (#199)

- **`system/cron_jobs` manages the root crontab one line at a time.** `GET` lists the jobs in
  `/etc/crontabs/root` as busybox crond reads them, `POST` adds one, and `DELETE` removes one.
  Every other line stays byte for byte, so the lines that packages such as `acme` add survive. A
  write reloads cron and reports `runtime.crond_running` from procd, because the init script exits
  0 even when crond does not start. `runtime.runs_as_written: false` flags a line from another
  writer that crond reads differently from how it looks. Writes refuse what OpenWrt's crond
  misreads without a word: values out of range, weekday `7`, `*/N` in the day field, `@daily`,
  and `#` or a trailing backslash in the command. The new scope is `system:cron_jobs`. Its `rw`
  form runs commands as root, and its `ro` form reads every command in full. (#193)

### Fixed

- **A `dhcp/hosts` reservation on an IP that another reservation holds is refused.** dnsmasq
  treats two reservations on one address as fatal and stops, so the router lost DNS and DHCP
  after a write that answered 200. Such a write now answers `422` with field code `conflict` on
  `ip`. This tightening uses the carve-out in `docs/versioning.md` for a payload that produced a
  state no caller can rely on, and it fails loudly, with a 422, for every client. (#186)

- **An `authorized_keys` file that exists but cannot be read no longer loses keys.** uapi read
  such a file as empty, so the next add or remove rewrote it with only its own keys and could
  lock root out of SSH. A read, add or remove of such a file now fails with `500`, and syslog
  records the cause. A `PUT` replaces the file without reading it, as before. (#194)

- **A full filesystem no longer empties `authorized_keys` or the crontab.** uapi writes the new
  file under a temporary name and renames it into place, but it did not notice when the write
  ran out of space, because ucode's `close()` drops the error. The empty file then replaced the
  old one, and the request answered 200: every SSH key, or every cron job including package
  lines, was gone. Such a write now fails with `500` and leaves the old file in place. (#198)

- **A package install no longer fails on a cached index that is less than 4 hours old.** `apk
  add` refreshes an index only when its cached copy is older than 4 hours. Inside that window, a
  package that a feed rebuilt in place gave a 404, and a package that a feed added gave "no such
  package". When `apk add` fails, uapi now runs `apk update` and tries once more, even when
  `apk update` reports a failure, as it does whenever one feed is unreachable. A successful
  install costs nothing extra. (#195)

- **A package's `version` is complete.** `GET /packages/installed/{name}` and the install
  response cut most versions down to the release suffix, so `uapi` 3.0.0-r1 read as `r1`. The
  version now comes from `apk query`. The list response still returns `version: null`. (#196)

- **Links named the project's old location.** The spec's contact link and the SBOM's namespace,
  download location and homepage named `github.com/raspbeguy/uapi`. The provider link in the
  README and in the spec pointed at a Terraform Registry namespace that does not exist. All of
  them now name `openwrt-iac/uapi`. (#190)

### Security

- **`dhcp/hosts` refused nothing that dnsmasq reads as config syntax in `name` and `tag`.**
  Both go into the `dhcp-host` line that dnsmasq's init script writes. A newline in `name`
  started a dnsmasq directive of its own, so a token with `dhcp:hosts:rw` could add any dnsmasq
  option. Measured: `"name": "host1\nlog-queries"` put `log-queries` into the compiled config.
  A comma in `name` made dnsmasq refuse to start, and `tag: ["a,ignore"]` rendered
  `set:a,ignore`, which dnsmasq reads as the host's ignore flag. `name`, `tag` and `match_tag`
  now refuse a comma, a double quote, a `#`, a control character and a blank value, with `422`
  and field code `invalid_format`. This tightening uses the carve-out in `docs/versioning.md`
  for payloads that produced a state no caller can rely on, and it fails loudly for every
  client. (#199)

### Internal

- **A moved tag left its GitHub Release as an unpublished draft.** Deleting a tag to move it
  turns its release back into a draft, and the release job then uploaded the rebuilt artifacts
  to a release nobody could see. The job now publishes the release again. (#189)

## [3.0.0] - 2026-08-13

First stable v3 release. Promotion of `v3.0.0-rc3` after the provider integration window closed
with nothing filed. No code or spec changes since rc3; only the `VERSION` bump and this
changelog promotion.

The cumulative v3 changes vs. 2.5.1 are listed across the three RC entries below. As a contract
summary:

- `/api/v3/` mount; 48 curated resource endpoints plus `/raw/` passthrough, `/batch`, and the
  ops endpoints (`/healthz`, `/openapi.json`, `/schema`, `/metrics`, `/tokens`, `/auth/whoami`,
  `/diagnostics`).
- Separate `<Name>Request` and `<Name>Response` schemas for every resource. A read answers null
  for an unset uci option and both halves say so, which is what makes a read-modify-write
  round trip valid against the published document.
- A request naming a field the resource does not declare is refused with `422 unknown_field`
  rather than dropped in silence. `id`, `managed` and `runtime` stay tolerated so an apply can
  send a read straight back.
- A `PUT` or `PATCH` carrying no body is refused; a `PATCH` writes only the keys it was given,
  neither materialising defaults nor rewriting an operator's spelling.
- `allowed_cidrs` matches IPv6 callers, against entries of its own family only.
- 1230 unit tests, property-fuzz at 1000 iterations per resource per CI run, an integration
  suite against a real OpenWrt 25.12 VM including live response-conformance in both directions,
  soak with RSS/fd-leak watch, and eleven mutation-probed gates.

Upgrading from 2.x moves the mount from `/api/v2` to `/api/v3`; one installation serves one API
major. Read `docs/migration-v2-to-v3.md` before installing rather than after.

## [3.0.0-rc3] - 2026-08-13

### Added

- **The query-string fallbacks are declared in the spec.** uhttpd's CGI layer forwards a fixed
  header allowlist, and `If-Match`, `If-None-Match`, `Idempotency-Key` and `X-Request-Id` are not
  on it, so each has long had a `?if_match=` style fallback that a client had to know about from
  prose. They are now parameters on every operation that honours them, which is what a generated
  client needs in order to make a conditional or idempotent write at all.

- **`50_response_conformance_test.sh`**: validates live response bodies against the schemas the
  spec publishes for them, and checks the served document matches the one in the tree. Every
  other schema gate compares the document to itself, and the two defects above lived in exactly
  that gap: an unsatisfiable `allOf` composition is valid JSON Schema per node and only fails
  against a real body. It found the wireless defect on its first run.


- **`allowed_cidrs` accepts IPv6 prefixes.** The allowlist compared IPv4 only, so a token
  carrying one rejected every IPv6 caller and no v6 prefix could be expressed at all; both write
  paths refused one rather than store a prefix that could never match. A caller is matched
  against entries of its own family only, so `0.0.0.0/0` still denies an IPv6 caller and `::/0`
  denies an IPv4 one: on a dual-stack router, "any address" means listing both. An IPv4-mapped
  IPv6 caller is matched against the IPv4 entries, as before.

### Changed

- **BREAKING: a request naming a field the resource does not declare is now refused.** It used to
  be dropped in silence, so a body that named the wrong thing answered 200 and wrote nothing.
  `PATCH {"dest_port": ["9999"]}` on a firewall rule is the live example: the field lives under
  `match`, and at the top level it reported success and changed nothing. Such a request now
  answers 422 with field code `unknown_field`, naming the path (`match.nope` for a nested one).
  `id`, `managed` and `runtime` stay tolerated at the top level, because they appear in every
  response and in no request schema, and every IaC apply is a read-modify-write.

### Fixed

- **A revoked token's rate-limit bucket outlived it.** Nothing swept
  `/tmp/uapi-ratelimit`, so the file kept accruing against a name that no longer authenticated,
  and minting a fresh token under the same name inherited the old bucket's state. Both revoke
  paths now reap it. `uapi-token revoke` keeps its own uci cursor so it still works with ubus
  down, which means every side effect of revocation has to be repeated there rather than shared.

- **A `PATCH` or `PUT` with no body is now refused instead of writing.** The parser skipped an
  empty body and fell through with a null one. `PUT` was caught downstream by required-field
  validation, but a `PATCH` answered 200 and still committed: the merge folded the read view
  back in, so a request carrying no instruction at all materialised defaults into uci. Measured
  on a device, an empty `PATCH` added `enabled '1'` to a firewall rule that had no such option.
  Both verbs now answer 400 `bad_request`. `POST` is unaffected, because
  `/<resource>/{id}/adopt` legitimately takes no body.

- **A `PATCH` rewrote modeled keys it was not asked to change.** `diff_apply_patch` set every
  key in `toUci(merged)`, unchanged ones included, so a section storing `enabled 'on'` came back
  as `enabled '1'` after a `PATCH` of some unrelated field. uci and fw4 accept both spellings, so
  nothing behaved differently, but rewriting an operator's bytes is uapi correcting state rather
  than reporting it. A key is now written only when the patch actually moved it. `PUT` still
  normalizes the section, which is its documented contract.

- **Every entry of `GET /tokens` violated its own published schema.** `TokenMetadata` was
  composed as `allOf` over `WhoamiResponse`, which inherited that schema's `required` and so
  demanded `token_id` and `source_ip` from each entry. The token endpoints return neither: the
  listing names the token `name`, and `source_ip` is the caller's address, meaningful only for
  whoami. A strict generated client rejected the whole response. `TokenMetadata` now stands
  alone and declares the eight fields both `/tokens` and `/tokens/{id}` actually return.

- **105 response properties declared a type that forbade the null they return.** A read answers
  null for a uci option the operator never set, but `firewall/defaults.synflood_rate` was
  declared `integer`, `snmpd/system.sys_descr` `string`, `mwan3/globals.loglevel` an enum without
  null, and so on across 32 modules. A client generated from the document could not parse the
  response it was handed. rc1 widened 47 list-valued properties to `["array", "null"]`; these are
  the scalar equivalents, which were never swept. The widening applies to the response half only,
  via a new `x-uapi-read-nullable` marker: 21 of these properties are `required` on write and 26
  carry an enum, so widening the shared declaration would have made `{"target": null}`
  schema-valid on a create. Request schemas are byte-identical to rc2. Added
  `make lint-response-nullability`, which derives the requirement from each resource's real
  `fromUci` rather than from a list, with a gate-selftest probe.


- **`mwan3/globals.loglevel` declared a type admitting a null its own enum refused.** JSON Schema
  requires both to pass, so the property described a null nothing could satisfy while the runtime
  answers 200 to `{"loglevel": null}` and clears the option. The enum now lists null alongside the
  type. `lint-openapi-shape` gained a rule for the disagreement in either direction, with a
  gate-selftest probe.

- **A write-side rule demanded a masked secret of every read.** `wireless/interfaces` requires
  `key` when `encryption` is a PSK variant, and that conditional was copied verbatim into the
  response schema, where `key` is `writeOnly` and masked on read. Every read of an encrypted
  wireless interface therefore violated its own published schema. Response conditionals are now
  projected over what a response can actually supply, reusing the arm-keeping the request half
  already had. The property itself stays in the response half, because a request schema that is
  not a subset of its response makes a generated client treat a settable field as computed.


- **A `PATCH` wrote server-side defaults for fields it was not asked to touch.** Patching one
  field on a firewall rule added `enabled '1'`, and on a dhcp host added `dns '0'`, options the
  operator never set. Materialising a default pins it: the section stops following any later
  change to that default while an untouched section still follows it, so two sections that read
  alike diverge after an OpenWrt upgrade. A key absent from uci is now written only when its
  value differs from what an empty section of that type would read, which is what separates a
  default from a value the resource derived from another uci key (unbound reads `dnssec_enabled`
  and writes `validator`, and that write still happens).


- **Request schemas rejected the read-modify-write bodies the server accepts.** A read answers
  null for any uci option the operator never set, and an IaC apply sends that view back, so a
  live `firewall/rules` body carries ten null-valued keys. rc2's request half declared 248
  properties non-nullable, and 8 of 94 real bodies measured against a device therefore violated
  the schema they were published under while the server answered 200 to every one of them. The
  read-nullable widening now applies to both halves. The type was never what guarded a required
  field: `resource.validate()` is, and it still answers 422 naming the field for a null `target`
  on a create. A conditional that required a masked field went with it, for the same reason:
  `wireless/interfaces` demanded `key` when `encryption` was a PSK variant, and `key` is
  `writeOnly`, so no read-modify-write body could ever satisfy it. `validate()` still refuses a
  keyless PSK create with field `key`, code `required`.

## [3.0.0-rc2] - 2026-08-12

### Security

- **A feed URL carrying a newline appended a second, hidden apk repository.** `create_feed`
  anchored its pattern at the start only and wrote the value into
  `/etc/apk/repositories.d/<name>.list` verbatim, so
  `{"url": "http://legit/feed\nhttp://attacker/evil"}` produced two repository lines. apk trusts
  every line, so the injected one is arbitrary package installation as root on the next
  `apk add` an operator runs, and it was invisible through the API: both read paths parse a
  single line, so `GET` reported only the first. A token scoped to `packages:feeds` alone
  therefore reached code execution well outside that scope. Control characters are now rejected
  and the pattern is anchored at both ends. The same guard already existed for `set_password`
  and is now shared rather than duplicated.

- **`GET /raw/uapi` returned every token's `salt` and `hash`.** The curated endpoints gate both
  behind a flag only the internal auth path sets; the passthrough normalised the section
  verbatim and handed back exactly what they mask. Reaching it requires `raw:uapi` and
  `uapi:tokens` together, so this was disclosure rather than escalation, and bearers are random
  and salted, but the material flowed into anything built on a raw read, a config export or a
  backup being the obvious ones. Stripped now. A replace carries the stored values forward
  rather than deleting them, since a stripped field cannot come back in a request body and a
  plain read-modify-write would otherwise have destroyed the credential.

  Both were found by adversarially reviewing 3.0.0-rc1 and are fixed before 3.0.0 final.

## [3.0.0-rc1] - 2026-08-10

### Added

- **`POST /batch` reports its transaction outcome.** The 207 now carries `X-Reload-Status`, `X-Reload-Services`, `X-Kernel-Status` and `X-Kernel-Applied`, aggregated over the sub-writes. A batch commits and reloads once for the whole set, so there is one outcome to report, and the 207 is the only place it can be reported: the results array carries `{status, body}` and drops sub-response headers. A pure-read batch takes no lock and runs no transaction, so it emits nothing, matching a read anywhere else.

  This corrects a documented measurement rather than adding a new capability: the generator recorded that `/batch 207` returns none of these headers, which was true when measured and is now the thing being changed.

- `docs/migration-v2-to-v3.md`, and `make lint-wire-names` now fails on a waiver whose property no longer exists rather than only on one whose file does not.

- **`network/interfaces` models the IPv6 and broadcast fields a static interface needs**: `ip6addrs` (uci `list ip6addr`), `ip6gw`, `ip6prefix` and `broadcast`. An interface addressed only over IPv6 previously read back with no addresses and nothing to say a value had been seen and dropped, and echoing that body back was refused. The static-proto rule now asks for at least one address family rather than for IPv4, matching LuCI, whose static form marks neither `ipaddr` nor `ip6addr` required. Each field was observed taking effect on a real daemon: `broadcast` as `brd` on the netdev, `ip6gw` as the IPv6 default route, and `ip6prefix` in netifd's `ipv6-prefix`, delegating a /60 to `lan` from the /56 given.

### Changed

- **The URL prefix moves from `/api/v2/` to `/api/v3/`**, as it did across the v1 boundary. Upgrading the package strips every older mount and adds the new one, so uhttpd never serves the same `main.uc` under two prefixes: a stale `/api/v2` would otherwise look like the removed v2 surface while answering with v3 semantics. Verified by replaying the install hook against a box holding a v2 mount, which produced one `del_list`, one `add_list` and a single final prefix.


- **Every resource is now described by two schemas, `<Name>Request` and `<Name>Response`.** One schema served both directions until now, which is why `network/interfaces.ipaddr` had to be described in prose rather than as `readOnly`, why `dhcp/hosts.tag` kept `string` in its type for writers although responses were always an array, and why `runtime` and `managed` needed a `readOnly` annotation to stay out of a generated request model. Generated model names change for every resource. 46 pairs, and the 13 singletons gain a real request schema in place of the untyped `{"type": "object"}` patch body they carried before.

  Three announced changes ride on it, none of them expressible before: `managed` is absent from every request schema, `network/interfaces.ipaddr` is `readOnly` in the response half and absent from the request one, and `dhcp/hosts.tag` is array-only in both directions.

  `make lint-openapi-shape` gains a rule that a request schema may not carry `managed`, `runtime`, or any `readOnly` property, so the split cannot silently regrow. `GET /schema/<package>/<resource>` still serves the module's declared set as one object, and now says so.


- **List-valued fields read back `null`, not `[]`, when the uci key is absent.** uci cannot store an empty list, so `[]` already meant "absent" and distinguished nothing; a client could not tell the two apart because there were never two states. 46 properties across 22 resources widen to `["array", "null"]`. The request and response envelopes are untouched, where `[]` means empty rather than absent, as are the four `runtime` arrays, which come from ubus rather than uci. Verified that the four `runtime` arrays kept `[]` rather than being swept along with the rest.

  The payoff is that a list field can now carry `x-uapi-clear-on-omit`, which was impossible before: the flag requires a shape that reads absent as null, and `as_list` returned `[]`. `make lint-defaults` accepts the new `as_list_or_null(...)` shape alongside `section.X ?? null`, and still rejects plain `as_list`, verified in both directions.


- **`firewall/redirects` match fields are scalars**, where they were arrays capped at one entry: `src_ip`, `src_dip`, `src_dport`, `dest_ip`, `dest_port` and `src_port`. `proto` is genuinely a list and does not change. firewall4 refuses a list on these and discards the whole section, so the cap existed to stop uapi writing one; narrowing the type needed a major. What changes is when a mistake is caught, since a second value was accepted by the schema and refused at apply, after a declarative client had committed to a plan. Validation errors on them lose their index: `match.src_dport` rather than `match.src_dport[0]`.

- **A `<Name>Request` schema is emitted only where a write is possible.** The read-only lease endpoints carried one that nothing referenced, which blunts a signal a generated client reads: a missing request half means not writable, or removed. Two guarantees of the split are now asserted by `lint-openapi-shape` and written down in `docs/versioning.md`, the second being that a curated resource's response half contains every field of its request half, at any depth, which is what lets a client derive writability by membership.

### Removed

- **The `resolve_for_replace` seam in the handler.** Both implementors went with the mirrored names, and an extension point with no implementor is a permanent tax on every future change to the code around it. Its contract is gone from `docs/adding-a-resource.md` with it, along with the `Mirrored field pairs` section, which documented a hazard that no longer exists: a uci option now gets exactly one writable name, and a field that reads differently from how it writes is expressible as `readOnly` in the response half.


- **`dhcp/hosts.mac` and `dhcp/hosts.mac_aliases`.** `macs` is the only name, and it is the whole uci `list mac` as one array. Neither removed name was ever a uci option: `mac` was the list's first entry and `mac_aliases` the rest, so a client had to read two fields to learn what one reservation matched. Validation errors previously reported against `mac` now report against `macs`.

- **`network/interfaces.name` as a create input.** Send `id`, the universal section-name input since 2.2.0. The `422 conflict` for a disagreeing `id` and `name` goes with the field.

- **The 27 fields that wrote a uci option no OpenWrt component reads**, across `mwan3/globals`, `vnstat/config`, `lldpd/config`, `unbound/server`, `usteer/config` and `prometheus_node_exporter_lua/config`. Writes carrying them were already ignored, so nothing on the write side migrates; what changes is that they no longer appear in responses, where each carried a `default:` annotation an IaC client may have kept sticky. `prometheus_node_exporter_lua/config` loses 18 of its 20 fields and is now `listen_interface` and `listen_port`.

- **`vnstat/interfaces`, the whole endpoint.** It modelled `config interface` sections, which vnstat never reads, so a `POST` answered 200 and changed nothing the daemon looked at. Use the `interfaces` array on `vnstat/config`, remembering the values differ in kind: the removed endpoint took uci interface names (`lan`), vnstat wants device names (`br-lan`).

- **The compatibility machinery the above unlocks**: `merge_for_patch` and `resolve_for_replace` on both `dhcp/hosts` and `network/interfaces`, `equal_list`, and the mirrored-pair conflict rules in both `validate`s. Each existed only to decide which of two names for one uci option the caller meant.

### Fixed

- **A static interface could be created with no address at all, and reported `200`.** The static-proto rule counted the read-only `ipaddr` as an address, but only `ipaddrs` writes, so `POST {"proto": "static", "ipaddr": "192.0.2.99"}` passed validation, wrote nothing, and answered success; the error message for the empty case even recommended the field that does nothing. The rule now names `ipaddrs`, which is the only spelling a write can act on, so that body returns `422 ipaddrs required` instead of silently producing an interface the daemon cannot bring up. Verified on hardware, and the tightening was checked against a real `/etc/config`: 44 stock sections still round-trip, the four static interfaces among them included.

- **The management-path warning was blind to a `PUT` that strips the caller's own addresses.** It compared only the keys the body named, so a deletion, which a replace expresses by leaving a field out, produced no warning at all. A client still sending the retired `ipaddr` and no `ipaddrs` is exactly that shape: measured on a test box, the interface went from `192.0.2.88` to no address with a silent `200`. The comparison now treats an omitted field as a deletion on `PUT` and continues to treat it as "leave alone" on `PATCH`, and the retired `ipaddr` scalar left the watched set, since a read-only field can only describe a write that never happens. Verified against the interface carrying the request: the same `PUT` now answers `X-Mgmt-Path-Warning: interface=loopback changed=disabled,ipaddrs,netmask`, and the equivalent `PATCH` stays silent.

- Address formats are validated whatever the proto says. The checks sat inside the `static` branch while the write path was unconditional, so a body naming another proto skipped them entirely: a dhcp interface accepted `broadcast: "999.999.999.999"` and `ip6gw: "not-an-address"` with a `200` and committed both. Whether an address is required depends on the proto; whether a value is an address does not. `gateway` gains the format check it never had.

## [2.5.0] - 2026-08-09

### Added

- `examples/curl/adopt.sh`. Adoption is the operation an operator meets on any router configured before uapi arrived, and it had no runnable example: a section uci named anonymously reads `managed: false`, writes to it are refused with 409, and `POST .../adopt` renames it and hands back the new id. Verified end to end on hardware against a hand-written `config host`.

- `make lint-wire-names`, a gate over the second category a major has to announce: an API field whose name is not the uci option it writes. A rename is one API name for one key and stays; an alias is two API names for one key, which makes a round-trip ambiguous and cannot survive the request/response schema split. All three current aliases are announced for v3, and a fourth can no longer arrive quietly. Two further categories were built and rejected as too imprecise to gate on, recorded in the testing docs so nobody rebuilds them: section-type reachability reports thirteen false positives for every true one because netifd, odhcpd and mwan3 parse uci in C, and the boolean-as-free-text check cannot tell a type error from an ordinary raw comparison.

- `scripts/audit-dead-fields.sh` makes the dead-field audit re-runnable instead of a one-off claim: it checks all 426 uci options across every curated resource against the reader that consumes them, self-checks that it can see each package's option table before reporting anything, and fails on any option that is neither announced nor a recorded decision. The corpus is the part that goes wrong, and it fails in the direction of looking productive, so three wrong corpora on the first pass reported 63 live firewall4 options as dead. The audit now covers every curated resource. Five packages ship only a Makefile in the SDK feed, which left `firewall/*`, most of `network/*`, `dhcp/odhcpd`, `usteer/config` and `sqm/queues` unverified rather than verified-clean, and 2.5.0 is the last release that can announce a removal for v3. All 174 uci options those modules write were checked against the reader that actually consumes them, using the readers installed on a running device rather than extracted sources. One field was dead: `usteer/config.max_assoc_sta` is now flagged deprecated and announced for removal, because usteer's init forwards a fixed list of uci options to the daemon and this is not on it.

### Fixed

- `usteer/config.enabled` read the word spellings of true as enabled while usteer did not. The init reads the option with `uci -q get` and then compares `[ "$ENABLED" -gt 0 ]`, which is numeric rather than a bool parse, so `enabled 'true'` makes the shell bail with "out of range", and `start_service` returns without registering a procd instance, while uapi reported the daemon enabled. The read now mirrors that comparison exactly, including `enabled '2'` counting as enabled and an absent option defaulting to enabled.

- `disabled` on `network/interfaces`, `network/routes` and `network/rules`. netifd omits a disabled section entirely, so a section that does not exist on the box read back as ordinary active configuration and a declarative client saw a fully converged resource set with nothing to apply: no netdev, no route in the table, no matching ip rule, and nothing in a `GET` to say so. It also could not be cleared through the API, because a write cannot unset a field the model does not have, which left destroy-and-recreate as the only way back. `network/wireguard_peers` has modelled the same flag since it shipped. Verified on hardware: a route created with `disabled: true` is absent from `ip route`, reads back `disabled: true`, and a `PATCH` clearing it installs the route; the same holds for a rule in `ip rule` and for an interface, which netifd does not register at all while disabled. netifd does not parse the option the same way on all three: the interface flag is compared literally against `1`, while route and rule go through the boolean blob converter which also takes `true`. Each resource therefore reads it with the helper matching its own parser, measured three times against a reset baseline, because sharing one helper reports an interface as disabled while netifd has it registered and running.

- `lldpd/config` and `vnstat/config` now have integration coverage. Both packages sit outside the bare OpenWrt image, so every call to those resources answered 503 `init_script_missing` and neither was ever exercised against a real daemon, which is how `vnstat/interfaces` shipped modelling a section type vnstat has never read: an uninstalled package makes a wrong model look exactly like a right one. `install_uapi` now installs lldpd and vnstat2 at bootstrap, about 560 KiB together, and a new test asserts both of this release's daemon-boundary changes reach the daemon rather than merely reaching uci: `lldp_description` is checked in the `configure system description` line lldpd compiles into its config, and `vnstat/config.interfaces` in vnstat's own database via `vnstat --dbiflist`. Both resources also joined the stock-config round-trip. Verified on hardware in both directions, including that the section-type assertion rejects a `config interface` section holding the right device, which is the shape of the original bug.

- Eight deprecated fields now say why they are deprecated. `deprecated: true` tells a code generator that a field is going away; the description is the only place an operator learns the reason, and it is what a provider prints in a plan warning. Twenty-one fields carried that text and eight did not, two of them carrying no description at all, so anything downstream had to substitute a generic message that could not name the specific reason. Each now states it: `unbound/server.enabled` is read only on `config zone`, `vnstat/config.database_dir` is a key of a file that ships from upstream, and so on. `make lint-openapi-shape` now requires a description opening with `Deprecated` on any property carrying the flag, matched case-insensitively because `network/interfaces.name` predates the convention and opens `DEPRECATED in 2.2.0`. Documentation only, no behaviour change.

- `vnstat/config.interfaces`: the devices vnstat tracks, mapping to the `list interface` inside `config vnstat` that vnstat's init actually reads. This is the first time that setting has been reachable through the API. Values are device names as the kernel shows them (`br-lan`, `eth0`), which is what vnstat wants. Verified on hardware: `PATCH {"interfaces":["br-lan"]}` puts `br-lan` in the list and, after a service restart, vnstat is tracking `br-lan` in its database.


- Three response headers uapi emits are now declared in the OpenAPI document: `X-Kernel-Status`, `X-Kernel-Applied` and `X-Mgmt-Path-Warning`. All three were added to the code and to `docs/errors.md` without reaching the spec, so a generated client had no way to know they exist; the first two shipped earlier in this same release. Scoped to the responses that can actually carry them rather than to every write: the kernel pair comes from the uci transaction, so it is declared on the 163 curated-resource write responses and not on raw, non-uci or batch writes, which never run that path. `X-Mgmt-Path-Warning` is per-resource and per-verb, so it is declared on exactly three responses. `make lint-openapi-shape` now enforces both, deriving the guarded-resource count from `src/resources/` instead of a hand-kept list, and each rule ships with a self-test probe. Documentation only, no behaviour change.

- `dhcp/hosts.macs`: the whole uci `list mac` under one name, as an array. Every other uci list option in the API surfaces as a JSON array; this one did not. It was split positionally into `mac`, the first entry, and `mac_aliases`, the rest, so no single field answered what a reservation actually matched and a client had to concatenate two of them to find out. `macs` wins over both when sent, both old names keep working and keep reading back, and `PUT` resolves a stale split against the list the way `network/interfaces` already does for `ipaddrs` rather than refusing the body a full-replace client cannot avoid sending. Purely additive.

- The first architectural principle is now a test. "No partial-failure states, no config drift" was asserted in ten documentation files and covered by one unit test on the transaction module, never per resource, which is where it can go wrong: the transaction restores a snapshot, but whether a resource's write falls entirely inside that snapshot depends on the resource. `tests/unit/no_partial_state_test.uc` runs over the same 45 fixtures as the read-honesty property and injects the failure at reload, the one point where uci is already committed and the daemon then refuses. Validated by neutering the restore, which fails 33 of the 45 cases with the before-and-after uci printed.

- `make gate-selftest`: every gate now ships with a demonstrated failure. Thirteen probes break each gate on purpose and assert it says so, covering the six `lint` sub-targets, each of `lint-doc-refs`' five checks separately, `openapi-check` and `coverage`. A gate added without a probe fails the self-test, because the gate list is derived from the Makefile rather than hand-kept. Probes run in a throwaway git worktree that mirrors the working tree, so a mutation cannot reach your checkout and a gate can be validated in the same commit that adds it; a probe that changes nothing is reported as a broken probe rather than as a blind gate, since the two are indistinguishable from an exit code alone.

- `make lint-doc-refs`, a new lint that fails on a documentation reference which does not resolve: a repo path that is not there, a `module.export` a module does not export, a backticked `make <target>` the Makefile does not define, and an error code documented as returned that nothing in `src/` emits, plus the reverse of that last one. Four false claims about this project were found by hand within a few days, each corrected individually with nothing to stop the next; this catches the two shapes that are mechanically checkable, and its own header states the larger half it cannot reach ("this job proves X" where the job exists and does something adjacent, and modal invariants like `never` or `atomic`). Waivers are keyed by the reference with the reason as the value, because some references are deliberately unresolvable: `bench/baseline.json` is cited precisely because it does not exist.

- Advisory management-path guard. `GET /diagnostics` now reports `management_path`, naming the interface the request arrived through (`{address, device, interface}`), and a `network/interfaces` write that moves that interface's `disabled`, `proto`, `ipaddr` or `netmask`, or deletes it, returns an `X-Mgmt-Path-Warning` response header. This is the lockout class an atomic write cannot help with: a change that reloads cleanly and then severs the only path to the box. Advisory rather than a refusal, because renumbering the management path is a legitimate operation and LuCI warns rather than blocking on the same four field names; no firewall analysis, also matching LuCI, because predicting a firewall lockout means modelling fw4 zone and rule ordering. The interface is derived from the kernel's own route lookup rather than by comparing the caller's address against local prefixes, which is what makes it right for an operator arriving from another network, the case that matters most, and what makes it answer for IPv6 where uapi's prefix helpers are IPv4-only. Structural limit, documented: if the write really does strand the caller the response never arrives, which is why `management_path` exists as the pre-flight half. Purely additive.

- `GET /diagnostics?validate=1` sweeps every section a token may read through the same validation a write performs and reports the ones that would be rejected, with the reason. It answers "which sections on this router will stop being accepted" before an upgrade, instead of one `422` at a time part-way through an apply. Every section it reports is already broken on the router: a port match on `proto all` is already matching the whole protocol, and a multi-value redirect is already discarded by fw4, so the sweep is the first time anyone is told rather than new breakage. Opt-in, because it walks the whole configuration and `/diagnostics` is polled on an interval; without the parameter the response is unchanged. Each resource is included only if the token permits `:ro` on it as well as `uapi:diagnostics:ro`, since findings name sections and quote configured values, and `skipped_for_scope` reports what was left out so an empty result cannot be mistaken for a clean one. Read-only and side-effect free. Closes [openwrt-iac/uapi#47](https://github.com/openwrt-iac/uapi/issues/47).

- `X-Kernel-Status` and `X-Kernel-Applied` response headers on writes, saying whether a write reached the kernel rather than only uci. The kernel apply added in 2.4.1 skips an interface that is down or that netifd does not know, which is correct because `ifup` reads the peers from uci, but it left a client unable to tell that `200` apart from one whose peer is live. `X-Kernel-Status` is `ok` when every targeted interface was applied, `partial` when some were skipped, `skipped` when none was, and `no_kernel` for a resource with no kernel path, mirroring how `X-Reload-Status` reports `no_reload`. `X-Kernel-Applied` names the interfaces actually changed. Documented in `docs/errors.md` § Response headers.


- **`If-None-Match` is now evaluated on writes.** It was parsed for every method and then dropped for anything but `GET`, so a caller asking for "only if this has not changed" or "only if absent" had its condition silently discarded and the write performed anyway. RFC 9110 13.1.2 gives `304` for `GET`/`HEAD` and `412` for every other method; 13.2.2 requires the precondition to be evaluated before the method runs, so the check goes in the existing `precondition_check` seam, which already runs inside the transaction before `uci_commit`. A `412` therefore means nothing was written, and that is what the tests assert rather than the status alone. `If-Match` is still evaluated first, per 13.2.2's ordering.

  **This turns previously-successful writes into refusals**, which is the breaking clause in `docs/versioning.md`, and the carve-out argument is worth stating because it is arguable either way: the server accepted a request whose conditional semantics it then threw away, so the `200` was never a contract a caller could deliberately rely on. Anyone appending `?if_none_match=` to a write, which the integration suite proves is a real pattern, now gets `412` where they got `200`.

  Measured on hardware: `PATCH ...?if_none_match=*` on an existing resource returns `412` with uci unchanged; a matching etag likewise; a non-matching etag still writes and still carries its three transaction headers and its audit line; and conditional `GET` is untouched, returning `304` for both a matching etag and `*`.

  Out of scope, deliberately: collection `POST` still ignores `If-None-Match: *`, since there is no target resource whose etag could be tested, and the existing `409`-before-`412` ordering is unchanged because reshuffling it would move `If-Match` responses too.

- **`/raw` let a client write `option managed` into uci, where it then shadowed the derived value.** `managed` comes from uci's `.anonymous` flag and is never stored, but raw has no `toUci` to drop unknown keys: it copies the request body wholesale. A read-modify-write client therefore wrote the field back, and `normalize_section` let the stored option override the derived one, so the response came back as the **string** `"0"` where the schema promises a boolean. Measured on hardware, before and after: `PATCH /raw/firewall/<id> {"managed": false}` used to leave `option managed '0'` in the section and answer `"managed": "0"`; it now writes nothing and answers `"managed": true`. A section that already carries the stale option is handled too, which the first version of this fix missed: `normalize_section` derives `managed` after copying the section rather than before, so a stored value can no longer shadow it, and a patch sweeps the residue. Previously only a full replace could remove it, and the `[]` clear idiom could not reach it either, because the guard keeps the key out of the write set.

- `managed` is annotated `readOnly` across all 46 schemas that carry it. No `toUci` reads it and the write path hardcodes `.anonymous = false`, so a `PUT` sending `managed: false` has always answered 200 with `managed: true`; management state moves only through the adopt endpoint. Emitted as a bare boolean it read to a code generator as an ordinary writable field, so it landed in the request model of every generated client, which then sent a field the server ignores. The annotation is applied generator-side, mirroring how `runtime` is handled: adding it to each module's `schema_properties` instead would also add it to the runtime type checker and turn `managed: "true"` from 200 into 422, which is a tightening nobody asked for. `lint-openapi-shape` now enforces it, with a self-test probe.

- **Three fields wrote a uci key their daemon never reads, so the value never reached the device.** `lldpd/config.lldp_capabilities` wrote `lldp_capabilities` while lldpd reads `lldp_capability_advertisements`; `unbound/server.dnssec_enabled` wrote `dnssec_enabled` while unbound reads `validator`; `snmpd/system.sys_services` wrote `sysServices` while snmpd reads `sysService`, singular, a typo uapi inherited from upstream's own sample config. Each now writes the key its daemon reads, and still reads the old one when the new is absent, so an upgrade does not silently drop a value an operator set and report the default in its place. Every write also clears the legacy key. That is not tidiness: without it the legacy key never enters the footprint a `PATCH` deletes from, so clearing one of these fields removed the real key and left the old one behind for the fallback to resurrect, and the API answered `false` to the write and `true` to the very next read while the daemon had it off.

  **These settings start taking effect, which is the point and also the risk.** A value stored months ago and quietly ignored becomes live on the next write to that section. For `sys_services` that is inert SNMP metadata. For `lldp_capabilities` it can stop a TLV being advertised to neighbours. For `dnssec_enabled` it turns on **DNSSEC validation**, which will break resolution on a network whose upstream DNSSEC is broken. Check what those three options hold on your boxes before upgrading if that matters to you. **Carve-out (`docs/versioning.md`)**: the writes being corrected produced state no caller could rely on, because they never reached the daemon at all.

  Verified on hardware rather than by reading: `PATCH sys_services:76` now produces `sysService 76` in the generated `snmpd.conf`, and `lldp_capabilities:false` on a box carrying the old key produces `unconfigure lldp capabilities-advertisements` in lldpd's generated config.


- `dhcp/hosts.tag` now always reads back as an array. The same reservation answered with `"guest iot"` on a box storing `option tag 'guest iot'` and `["guest","iot"]` on one storing `list tag`, though dnsmasq word-splits the scalar and treats them identically, so a client had to handle two shapes to learn one thing. A stored scalar is split on the way out; a read never touches storage, and the first write-back converges it, which is invisible on the wire because both compile to `set:guest,set:iot`. Verified on hardware, including a `GET` fed straight back as a `PUT` leaving the view unchanged. A space-separated string is still **accepted on write**, because the 2.4.1 spec declared one and clients generated against it send one; v3 removes that and the field becomes array-only in both directions. **Carve-out (`docs/versioning.md`, branch b): a response type changed in a minor, because the 2.4.1 declaration `["string", "null"]` was violated by the server's own responses for any section storing `list tag`, the ordinary uci spelling for more than one tag.** A scalar `option tag 'red'` did read back correctly under the old type, so branch (a) does not apply and is not being claimed. This was previously announced as a v3 change to the read shape, which deferred a year of two-shape handling for no benefit: the objection was to normalizing storage, and splitting on read settles the wire shape without that.

- **The read-honesty property was blind to most of the fields it was supposed to protect.** Its default-masking guard compared each *seed* against the schema default, but seeds are keyed by uci option name and `schema_properties` by wire name, so every field whose names differ failed the lookup and was skipped in silence. It inspected 15 of 140 seeded keys. The consequence, measured rather than argued: deleting the `PasswordAuth` write from `dropbear.instances.uc`, which silently re-enables SSH password authentication across a `GET`-then-`PUT`, passed all 1126 tests. Dropping `masq` from `firewall.zones`, which silently disables NAT, did too. The guard now compares the **read-back** value against the default, which needs no name mapping because it asks the question the property actually depends on: if `toUci` dropped this field, would the re-read refill it and hide the loss? That exposed 101 blind pairs across 34 of the 46 cases, every one of which is now seeded off its default. Both deletions above are caught.

- The `/diagnostics` surface added in this release never reached `build/openapi.json`. The `?validate=1` parameter was undeclared, and `DiagnosticsResponse` still listed the six properties it had at 2.4.1 while the endpoint returns four more: `management_path`, `invalid_sections`, `swept_resources` and `skipped_for_scope`. A client generated from the spec could not see the sweep at all. All five are declared now, including the two error codes that appear only inside a sweep result, `unreadable` and `sweep_failed`, which are documented in `docs/errors.md` for the first time. Checked against a live response rather than against a reading of the source: the declared property set matches the emitted keys exactly, and a planted invalid section confirms the item shape down to the slash-form `resource` and the `{field, code, message}` errors.

- The management-path warning was blind to the field the deprecation steers clients toward. `ipaddrs` is the same uci option as `ipaddr` under the name that replaces it, but only the scalar was watched, and `merge_for_patch` deletes `ipaddr` from the merged body exactly when the caller sends the list. So `PATCH /network/interfaces/<inbound> {"ipaddrs": [...]}` renumbered the interface carrying the request and warned about nothing, as did a `PUT` naming only the list, whose `resolve_for_replace` returns early. Both are reported now. Also fixed the same omission in `docs/errors.md`, `docs/operations.md`, `docs/security.md` and the published header description, all of which named four fields.

- The DELETE arm of that warning had no test. It is not unreachable, contrary to the review that raised it: the delete path hardcodes `changed=removed` rather than going through the field comparison. The integration test can only assert the negative half, since exercising the real one would strand the box running it, so this is covered by a unit test instead: the handler now threads `mgmt.uc`'s existing route-lookup seam through from the request context, which production leaves unset.

- `PATCH {"mac": null}` on a `dhcp/hosts` reservation with more than one MAC returned `422` against `mac_aliases`, a field the caller never sent. `merge_for_patch` collapsed `mac` and `mac_aliases` into a single "did the body name the split" flag, so naming `mac` dropped the merged `macs` but kept the read view's `mac_aliases`, producing a list with no head, which is exactly the shape `validate` rejects. Clearing `mac` now clears the tail with it, since there is no uci list left to hold it. Dropping the DHCPv4 MACs while keeping a DHCPv6 reservation is a legitimate request and was the one shape that could not express it.

- **Clearing a list option answered 200 and changed nothing.** uci cannot store an empty list, so `[]` means "no value"; the uci binding refuses a zero-length array and `bus.uc` discarded that answer. Because the key was still present in the write set, neither diff loop took its delete arm, so `PATCH {"tag": []}` returned 200 with the field reported cleared while dnsmasq kept applying `option tag 'guest'` to the reservation. An empty array now takes the delete arm, The rule lives in `bus.uc`, which turns a set of `[]` into a delete: `[]` is the absence of a value, so setting one removes the option. Putting it there rather than in each write loop matters, because there are six across `handler.uc` and `raw.uc`, and it fixes raw passthrough as a side effect, which had the same silent drop. The test stub accepted `[]` and stored it, which is why no unit test could see this; it now refuses exactly what the real binding refuses. Affects `dhcp/hosts.tag`, `openvpn/instances` `remote`, `push` and `route`, `usteer` `event_log_types` and `ssid_list`, and `mwan3/interfaces` `track_ip` and `flush_conntrack`.

- **A write could be answered `304`, losing its headers and its audit line.** `maybe_304` ran on every response rather than only on reads, so appending the documented `?if_none_match=` fallback to a `PUT` or `PATCH` rewrote the response of a write that had already committed and reloaded. The caller got no `X-Reload-Status`, no `X-Kernel-Status` and no `X-Mgmt-Path-Warning`, and because the audit branch logs 2xx writes only, the write left **no audit line at all**: one query parameter kept a configuration change out of the trail that exists to record it. A `304`'d `POST` was also never cached for idempotency, so a retry with the same key created a second section. Measured on hardware: with the defect, `PATCH ...?if_none_match=*` returned `304` while uci moved from `192.168.222.1/24` to `192.168.222.77/24`; with the fix the same request returns `200`, three transaction headers and one audit line. Conditional GET is unaffected. RFC 9110 13.1.2 allows `304` only for `GET` and `HEAD`; the strictly conforming `412` for writes needs the precondition evaluated before the method runs (13.2.2) and is tracked separately.

- **An operator-disabled WireGuard peer could be re-enabled and pushed into the kernel.** `disabled` and `route_allowed_ips` are read by `wireguard.sh` with `config_get_bool`, which accepts `on`, `yes` and `enabled`; 2.5.0 moved them to the netifd-strict helper, which accepts only `1` and `true`. A peer spelled `option disabled 'yes'` therefore read back as enabled, and because a write persists the read view, any unrelated `PATCH` on that peer rewrote uci to `disabled='0'` and the kernel apply emitted a `set` that installed the peer live. Same defect on `route_allowed_ips`, where it also skipped route installation and skipped the `ip route del` on delete.

- `lint-defaults` was anchored on the literal name `normalize_bool`, so reclassifying fields onto the new helpers would have silently removed them from that gate: it went from seeing 75 boolean fields to 25 while still reporting OK, and a dropped `default:` annotation on any of the 50 would have shipped unnoticed. That annotation is what an IaC client reads to keep a field sticky, so losing it produces a perpetually non-converging plan. The lint now matches every helper that takes a default (79 fields), and the self-test gained a probe for the boolean shape, having previously probed only the string one, which is why the loss would have gone unreported.

- `mwan3/interfaces.enabled` and `openvpn/instances.enabled` declared a default of `true` while both daemons default them to off: mwan3's init reads `config_get_bool enabled $interface 'enabled' '0'` and openvpn's `section_enabled()` defaults both spellings to 0. A section with the option absent therefore read back as enabled, and because a write persists the read view, any unrelated `PATCH` wrote `enabled='1'` and switched it on. Same failure chain as the WireGuard peer above, reaching the opposite conclusion on adjacent lines, which is what an audit of the accepted set without the default looks like.

- Boolean readers, everywhere. The rule in the docs was "the netifd helper for netifd-owned fields and the wide one for the rest", and there is no "rest": OpenWrt has at least five readers with three different accepted sets, plus one this project cannot verify because ubox is not in the SDK. Auditing all 101 call sites against the actual reader in the OpenWrt sources moved 54 of them to a new `shell_bool` (the `get_bool` set, which the previous helper was short by `enabled`/`disabled`), 4 wireless fields to the strict netifd helper they had been reading too widely, and 4 raw-compare fields to a new `strict_bool`. The reader table in `docs/ucode-quirks.md` now lists every class with its helper, because that table is what produced the bug.

- Two fields were not booleans at all, and every write destroyed their value. `system.urandom_seed` is the filesystem path the entropy seed is saved to (`/sbin/urandom_seed` tests that it starts with `/`), and `lldpd`'s `lldp_description` is the free-text system description emitted verbatim into LLDP frames. Both were typed `boolean`, so a round trip replaced the operator's value with `"1"` and, for the seed, silently turned the feature off. Both are now strings. **Carve-out (`docs/versioning.md`): a type change on the wire.** It is earned by the write path, not the read path, and the earlier wording of this entry got that wrong. For `urandom_seed` the reader only acts on a value beginning with `/` (`sbin/urandom_seed`), so setting a real path was unreachable through a boolean, and asking for `true` wrote `'1'`, which leaves the feature off while every later read reports `true`: a lie that persists in uci. For `lldp_description` every write replaced the advertised system description with `"1"` or `"0"`. No uci value made either boolean a correct answer, which is the test the carve-out now states. What a caller does lose is the `false` a stock box returned for `urandom_seed='0'`; that reading was correct, but it was the only correct one the type could produce and it could not be acted on. **How loudly this lands depends on the client, and it is silent for a whole class of them.** A client sending a real JSON boolean is told: `{"lldp_description": true}` answers `422 invalid_type`. A client whose configuration language coerces booleans to strings never sends one. HCL does, so an unedited Terraform config carrying `lldp_description = true` serialises to `"true"`, which is a valid string and is accepted: verified on hardware, the advertised system description becomes the literal text `true`, and `urandom_seed = "true"` leaves the seed feature off while every read reports a plausible string. So check for the literal `"true"` or `"false"` in these two fields after upgrading rather than relying on an error. `dhcp/hosts.tag` is unaffected, because no such layer coerces a string into a list, which is why that correction does fail loudly.


- `ETag` was declared on 18 responses that never carry one and missing from 43 that always do. The same defect as the reload headers, in both directions at once: raw passthrough, `/packages`, `/tokens`, `/system/authorized_keys`, `/auth/whoami`, `/diagnostics` and the read-only lease views all declared an `ETag` they never send, while every `304` emitted one and declared nothing. `set_etag_header` has four call sites, all in the curated CRUD and singleton handlers, and `make_collection.get_one` returns bare, which is why "curated" alone is the wrong test: the lease views are curated and still carry none. The generator now takes explicit intent instead of guessing from the response schema shape, and `lint-openapi-shape` derives the expected set from the catalog's `kind` field. Measured on a real box: a curated item GET, a singleton GET and a curated PATCH each return one, while whoami, diagnostics, raw collection and item GET, a raw PATCH, the lease list and `POST /tokens` return none, a genuine 304 on both a singleton and a CRUD item (reached through `?if_none_match=`, since uhttpd's CGI env drops the header) carries the ETag it is now declared with, and a collection-kind item GET returns a real lease body with no ETag, which is the case that makes "curated" the wrong test on its own.

- `X-Reload-Status: no_reload` was documented with `system` as its example, which reloads `system` and `log`. All 43 writable resources declare at least one reload service, so `no_reload` describes a resource shape that does not currently exist and no shipped response carries it. The value stays defined, since the transaction still handles that shape, but the docs and the published enum description now say it is not reachable today instead of illustrating it with a resource that disproves it.

- `X-Reload-Status` and `X-Reload-Services` were declared on 15 response bodies that never emit them: every raw passthrough write, `POST /batch`, and the non-uci writes under `/packages`, `/tokens`, `/system/password` and `/system/authorized_keys`. None of those paths reaches `attach_reload_headers`, so a client generated from the spec was told to expect a header that could not arrive. Measured on a real box rather than inferred: curated writes return the pair on POST, PUT, PATCH, DELETE 204 and singleton PATCH, while raw returns neither on any of its four verbs, and `POST /batch`, `packages/feeds` POST and DELETE, `POST /tokens` and `authorized_keys` POST and DELETE return neither. The handful not exercised by hand (`DELETE /tokens/{id}`, `POST /system/password`, `packages/installed`) share the same response path as the ones that were, which is the thing the code check below actually pins. The declarations now follow the same `uci_tx` gate the kernel pair uses, leaving all four transaction headers on the 163 curated-resource write responses and nowhere else. `lint-openapi-shape` enforces both directions, deriving the curated path set from the generator's own `ENDPOINTS` catalog so a new resource needs no lint change, and both directions ship with a self-test probe. This removes a declaration rather than adding one, but nothing that was ever sent stops being sent: the header was already absent from these responses, so no client can have depended on receiving it, and OpenAPI response headers are never required.

- `dhcp/hosts` no longer accepts `mac_aliases` without `mac`, which silently discarded the MACs. The two are one uci `list mac`: the scalar is its first entry and the array the rest, so aliases with no primary describe a list with no head. `toUci` could not write it and wrote nothing at all, while `validate` passed the body because the identifier requirement is written against `mac` and `duid`; a reservation carrying a `duid` therefore answered `200` with its MACs gone. It now returns `422 conflict` on `mac_aliases`. Reported against that field rather than `mac` so it cannot collide with the identifier error under the field-and-code dedup. Writing the aliases as the list instead was rejected as a fix: `mac` would come back non-null, answering a different request than the one sent. **Carve-out (`docs/versioning.md`): a payload accepted before now returns 422**, earned because the old behaviour wrote no MACs, which is state no caller could rely on. The response body was already honest about the result, since it is rebuilt from `fromUci`; the defect was accepting a body uapi could not honour without saying so.

- `coverage`'s dead-export gate could never fire. `used_internally` scanned each module for the export's name as a token, and a module's own export block names every one of its exports, so every export counted as internally used and the `exit_code = 1` on dead exports was unreachable. A genuinely dead export passed cleanly. The export block is now excluded from that scan, verified in both directions: a planted dead export is reported and exits non-zero, and all 131 real exports still pass. Found by the gate self-test on its first complete run, which is the case for having it.

- `lint-emdash` had never run in CI. It lists tracked files with `git ls-files`, no CI job installed `git`, and `|| true` turned the resulting failure into a pass: the lint job logged `/bin/sh: git: not found` and reported success without reading a file. The em-dash rule was enforced on developer machines only. `git` is installed in the lint container now, and the recipe fails loudly if git is missing or if the checkout has no `.git` (an `actions/checkout` tarball export has no tracked-file list), so the next container change cannot silently disable the rule again.

- Seven false statements in the documentation, found by inventorying every checkable reference. `docs/packaging.md` cited `.github/allowed-signers`, which has never existed, for `.github/release-signers.asc`. The `verify-arch-build` "proves arch-neutrality" claim, corrected in the workflow comment in 2.5.0, survived in `docs/packaging.md` and `docs/release-process.md`. `docs/migration-v1-to-v2.md` documented dependency-aware ETags as current behaviour, though they were removed during the 2.x line. `docs/concurrency.md` said lock granularity for different packages is "asserted live" when the only assertion is a unit test over real flocks. Three docs claimed the concurrency test observes "5 distinct PIDs" when it asserts at least 2 and uhttpd caps concurrent CGI children at 3. `docs/operations.md` said 43 resources and `docs/testing.md` said the harness is ~100 lines. And `docs/lock-state-audit.md` claimed "17 sites audited" while its own reproduction command finds 36, with nine modules absent from the table entirely, including one added in this release; it now states its real coverage and the completion is tracked on the roadmap.

- A `PATCH` whose body is not a JSON object is rejected with `422 invalid_type` instead of answering `200` and changing nothing. The merge folded the body into the read view before validating, and the merge yields an object whatever the body was, so a scalar or a bare array reached the write path as a no-op and the response was indistinguishable from a successful partial update. A client sending a malformed body was told it had succeeded. This is a tightening under the `docs/versioning.md` carve-out: the payloads it now rejects could never have applied, so no caller can have been relying on the old answer, and reporting that a write landed when nothing was written is the one thing a write must not do. Both the collection and singleton PATCH paths are covered. Two shapes are deliberately unaffected: an empty request body, which arrives as null and has always meant "a request naming no fields", and a JSON Patch array under `application/json-patch+json`, whose body is an array of operations by definition. Closes [openwrt-iac/uapi#83](https://github.com/openwrt-iac/uapi/issues/83).

- CI no longer advertises checks it does not perform. The perf bench step was named a regression gate and the release process listed it as one, but the comparison it relies on runs only when `bench/baseline.json` exists; no such file has ever been committed and no step produces one, so the check has never executed and a latency regression of any size shipped green. It is now named and documented as measurement, which is what it does, and the threshold is marked uncalibrated rather than left looking tuned. `verify-arch-build`'s comment claimed it proved the APK is byte-identical across host arches and that a release should be held on divergence; it compares no digests and its matrix has no x86_64 leg to compare against. What it does enforce, and what 2.4.1 actually relied on, is that every arch's SDK tarball is pinned by checksum and that the package cross-builds under all three; the comment now says that. `415 unsupported_media_type` was documented as returned when a body is not JSON, but Content-Type is never inspected: `text/plain` and no header at all are both accepted and the write lands. It is now documented as reserved, since enforcing it would reject bodies that work today.

- Booleans owned by netifd are read the way netifd reads them. netifd converts uci strings through uci's own converter, which accepts only `1`/`true` and `0`/`false` and **drops the option** for anything else, falling back to its own default; uapi read them with a helper that also accepts `on`/`yes`/`off`/`no`, so it reported the operator's intent instead of the daemon's behaviour. Concretely `option auto 'no'` on an interface read back as `auto: false` while netifd, having dropped the value, autostarted the interface. The affected reads are `auto`, `nohostroute`, `peerdns`, `defaultroute` and `delegate` on `network/interfaces`, `disabled` and `route_allowed_ips` on `network/wireguard_peers`, `invert` on `network/rules` and `ipv6` on `network/devices`. Only netifd-owned fields changed: fw4 and the shell init helpers do accept the wider set, so reading those the strict way would introduce the same bug mirrored, and `docs/ucode-quirks.md` now carries the per-daemon table. Writes are unchanged and still emit `"1"`/`"0"`, which every reader accepts.

- A wireguard peer's `route_allowed_ips` routes are withdrawn even when the option was spelled `true` in uci. The kernel apply learns which routes the previous configuration installed from the peer's existing uci section, and that read accepted only `"1"`, so a section written by hand or by another tool with `true` was treated as having installed none: shrinking such a peer's `allowed_ips`, or deleting the peer, left its routes in the kernel directing traffic into the tunnel for prefixes it no longer had. Sections written through uapi were never affected, since uapi emits `"1"`/`"0"`.

- `network/interfaces` accepts IPv6 and dual-stack addresses on a wireguard interface. The `addresses` list was validated with the IPv4-only CIDR check, so `fd00::1/64` was refused with "must be a valid IPv4 CIDR" and **no IPv6-only or dual-stack tunnel could be configured through the API at all**, even though the published schema declares the array unrestricted and netifd's own handler parses both families. This is the same class as the `allowed_ips` fix in 2.4.1, which corrected the peer field and missed the interface's own addresses. Verified on hardware: a tunnel created with `["fd00:99::1/64", "10.99.0.1/24"]` comes up with both addresses present in the kernel. `ipaddr` and `ipaddrs` stay IPv4-only, since those are the static-proto v4 fields.

- `dhcp/hosts` no longer writes the inverse of a `dns` request. `name`, `tag` and `dns` were written by `toUci` but absent from `schema_properties`, so the central type gate never saw them: `dns: "0"` is a truthy string in ucode and wrote `dns=1`, enabling DNS for a reservation whose request asked to disable it. `name` and `dns` now carry schema properties, and the false lint waiver that excused `dns` as "not surfaced in schema_properties" is gone, its stated reason having been contradicted by `toUci` writing the field.

  **Carve-out (`docs/versioning.md`): these payloads were accepted before and now return `422`, and ship in a minor because the state they produced was one no caller could rely on.** `dns` earns it outright: the write did the opposite of what was asked, and `name: 123` was silently coerced into uci and rides the same carve-out. `tag` is deliberately left undeclared: dnsmasq reads it with a scalar `config_get` and then word-splits it, so a uci `list tag` is working configuration that the ubus API surfaces as an array, and a string schema would reject it. Declaring `tag` needs a decision about which shape the wire uses rather than just a type. Published types are unchanged, since the spec already inferred all three from a read sample; `dns` gains its `default: false`. dnsmasq reads `dns` with the shell `config_get_bool`, which accepts the wider spelling set, so the reader stays `normalize_bool` rather than the stricter netifd form.

- `wireless/interfaces.has_key` is always present. It was set only when a key existed, so the member was **absent** on a keyless section while the published schema declares a non-nullable boolean, meaning a plain `GET` of an open or OWE network violated the spec the server itself ships. Every sibling write-only flag already spelled it the documented way. Verified on hardware: two real `encryption: owe` interfaces now read `has_key: false` where the field was previously missing. An empty key also counts as no key, which is defensive rather than reachable, since uci does not store an empty option value.

- Two `unbound/server` validation messages named enum sets their own validator contradicts. `protocol` advertised `auto`, which is rejected, and omitted `default`, `ip6_local` and `ip6_prefer`, which are accepted; `resource_limits` omitted the accepted `default`. Both messages are now derived from the constant they validate against, as `domain_type` already was, so a new enum value cannot leave the message behind. Reachable on the `PATCH` delta path, where the central schema gate does not fire for a field the request did not name, which is why nobody had reported it.

### Deprecated

- Roughly thirty fields that write a uci option no OpenWrt component reads are announced for removal in v3, found by auditing every curated field against its reader in the OpenWrt sources. Each has never had any effect: the write is accepted and stored, and the daemon carries on as before. They are removed rather than corrected because, unlike the three repointed in this release, there is nothing to point them at: `mwan3rtmon` has no polling interval, vnstat's real settings live in a file that ships from upstream, LLDP-MED is a build-time switch, unbound is enabled through procd, and the prometheus exporter enumerates its collectors from disk. **Seven of that exporter's seventeen collector toggles name collectors that do not exist in the package at all.** Requests carrying these keys are already ignored, so nothing on the write side needs migrating; the read side does, since each is currently returned with a `default:` annotation, which is what an IaC client reads to keep an attribute sticky. Each is flagged `deprecated: true` on the property, which is what `docs/deprecations.md` requires and what actually reaches a client: a prose bullet in the spec description is read by a human, the flag is read by codegen.

- `managed` leaves the request half of every resource schema in v3. It is annotated `readOnly` from this release, which is the notice: a regenerated client stops putting it in request models.

- Each resource gains a separate request schema and response schema in v3. One schema serving both directions is what forces `dhcp/hosts.tag` to keep `string` in its type for writers while responses are always an array, and `network/interfaces.ipaddr` to be described in prose rather than as `readOnly`. The ledger already promised that consequence while the cause went unannounced.

- `vnstat/interfaces` is deprecated for removal in v3; use `vnstat/config.interfaces`. The endpoint has never worked. It models `config interface` sections, and vnstat only ever reads a `list interface` inside `config vnstat` (`vnstat.init:21,28`), so a `POST` returned 200, wrote a section, and vnstat carried on tracking exactly what it tracked before. Confirmed on a real router carrying both shapes at once: `vnstat.@vnstat[0].interface='br-lan' 'eth0'` was being tracked while two uapi-created `config interface` sections for `vlan30` and `lan` were ignored. **Migration is a translation, not a copy**: the dead endpoint took uci interface names (`lan`), the working field takes device names (`br-lan`). All seven of its operations carry `deprecated: true` in the spec, so a generated client surfaces the warning; prose in the ledger reaches a human reading the document and nothing else.


- `dhcp/hosts.mac` and `dhcp/hosts.mac_aliases` are deprecated in favour of `macs`, for removal in v3. All three name one uci `list mac`. Both are flagged `deprecated: true` on the property, unlike `network/interfaces.ipaddr` above, and the difference is not an oversight: `ipaddr` corresponds to a real scalar uci option and survives as a read, whereas uci has no scalar `mac` option on a host, so `mac` was never a uci field at all, only uapi's positional half of a list. Nothing is left for it to mean once `macs` exists, so both names go entirely rather than becoming read-only.

- `dhcp/hosts.tag` will read back as an array of strings, not a space-separated string, from v3. Both shapes are accepted on write today and the field reads back whichever uci holds, which is the inconsistency being retired: dnsmasq's tag construct is multi-valued and LuCI has always written the list form. Not flagged `deprecated: true` on the property, because the field itself survives and only the string form goes away; the notice lives in the field's description and in [`docs/deprecations.md`](docs/deprecations.md), alongside the other five v3 changes now listed under "Upcoming in v3" in the OpenAPI document's own description.

- `network/interfaces.ipaddr` is deprecated as a **write** input; send `ipaddrs` instead. Both name the same uci `list ipaddr` and the list already wins on write, so migrating means dropping the scalar from request bodies rather than changing any value. Reads are unaffected now and after removal: `ipaddr` keeps carrying the first entry of the list, and v3 marks it `readOnly` rather than deleting it. That read half is why the property is not flagged `deprecated: true` in the spec, since the flag has no read/write split and would tell a generator the field is disappearing; the announcement is in the field's `description` and in `docs/deprecations.md` instead. Announced now because a full-replace client cannot avoid sending both names, which is what [#60](https://github.com/openwrt-iac/uapi/issues/60) and [#65](https://github.com/openwrt-iac/uapi/issues/65) each cost a release to work around; one writable name per uci option removes the cause rather than resolving it per method.

- List-valued fields will read back `null` instead of `[]` when the underlying uci key is absent, targeted at v3 ([#39](https://github.com/openwrt-iac/uapi/issues/39)). uci cannot store an empty list, so `[]` already means "absent" and distinguishes nothing. This is a convention change across every curated resource and it breaks response validation for clients generated against the current `{"type": "array"}` schema, so it is announced here a major ahead rather than staged per field. Nothing changes in this release.

## [2.4.1] - 2026-08-03

### Fixed

- WireGuard peer writes now reach the kernel. A `POST`, `PUT` or `PATCH` on `network/wireguard_peers` committed the section to uci, answered `200`, and left the running tunnel untouched, so the peer did not exist as far as the kernel was concerned until something else restarted the interface. **`DELETE` had the matching hole: it answered `204` and the peer stayed live, so revoking a peer through the API did not revoke its access.** Operators who have deleted a peer through a release before this one and need that revocation to have taken effect should confirm with `wg show <interface> peers`.

  The cause is a platform-wide limitation rather than anything specific to uapi. netifd reads peer sections with `config_foreach wireguard_<iface>` inside the proto setup step, so a peer edit leaves the parent `interface` section unchanged, `/etc/init.d/network reload` finds nothing to converge, and does nothing at all. LuCI is affected too and documents the workaround in its own peer form ("Restart wireguard interface to apply changes"), because its Save and Apply resolves to that same `network reload` through a `config.change` event that carries only a package name and so cannot express which interface changed. uapi knows which resource was written, and therefore which interface is affected, so it applies the change itself.

  Each peer write is now pushed to the kernel with `wg set` after the commit: a set for a create or update, a remove for a delete, a remove for a peer being disabled, and a remove of the previous key before the set when a `PUT` rotates `public_key`. This is a new external command alongside the reload, `apk` and `passwd` calls uapi already makes. It is deliberate: WireGuard exposes no ubus service for peers, so netifd shells out to `wg` and so does LuCI's own backend. Asking netifd to re-apply instead was implemented and rejected on measurement, because the ubus call returns before the work happens and a failure takes the whole interface down: a single peer with an unresolvable `endpoint_host` dropped a working tunnel and its healthy peers while the API answered `200`. With `wg set` a bad peer fails alone, synchronously, and the write rolls back with the reason reported. uci remains the only config writer and the applied state is derived from committed uci, never from the request. `endpoint_host` is shell-quoted rather than newly validated, so no previously accepted payload starts being rejected; a preshared key is passed as a `0600` file and never as an argument.

  `route_allowed_ips` is applied too, with the routes spelled the same way netifd spells them and placed in `ip4table` / `ip6table` when the interface sets one; a prefix is withdrawn only once no remaining peer and no `config route` section still wants it. Peers on an interface that is down, or that netifd does not know, are written to uci and applied at the next `ifup`, as before. Closes [openwrt-iac/uapi#51](https://github.com/openwrt-iac/uapi/issues/51).

- `network/interfaces` no longer discards half of a body that sets `ipaddr` and `ipaddrs` to different addresses. Both are wire names for the same uci `list ipaddr`, and the list won whenever it was non-empty, so the scalar was dropped and the write answered `200` with the old address read back: a caller re-reading saw its own change vanish rather than fail.

  The answer differs by method, because the methods differ in what a caller can express. `POST` and `PATCH` report `422 validation_failed` with a `conflict` on `ipaddr`: naming both there is a choice, and `PATCH` can say which one it meant. `PUT` cannot. A full-replace caller sends every field it knows, the read mirrors the first list entry into `ipaddr`, so the scalar sits in its state even when its own config named only the list, and one of the two is stale by construction on every apply. Rejecting that body made `ipaddrs` unwritable through any such client. On `PUT` a differing `ipaddr` is therefore dropped in favour of the list, which is the precedence the write path already applied, so no uci outcome changes.

  **Carve-out (`docs/versioning.md`): the `POST` and `PATCH` rejection refuses a payload earlier releases accepted, and ships in a patch because the state it produced was one no caller could rely on.** The request said two different things about one option and was told neither had been ignored.

  The same collision made `PATCH` naming only `ipaddr` a silent no-op, since the merge folded the just-read `ipaddrs` into the body and that won. Whichever of the two the caller actually names now wins, and the other is dropped rather than resurrected from the server's own read. Closes [openwrt-iac/uapi#60](https://github.com/openwrt-iac/uapi/issues/60) and [openwrt-iac/uapi#65](https://github.com/openwrt-iac/uapi/issues/65).

- `network/wireguard_peers` accepts IPv6 and bare addresses in `allowed_ips`. The field required IPv4 CIDR notation, so **every IPv6 peer was refused and a dual-stack tunnel could not be configured through the API at all**, and a bare address was refused even though it is the form `wg show` prints back and netifd turns into a host route. All four shapes `wg` accepts (`10.0.0.0/24`, `10.0.0.5`, `fd00::/64`, `fd00::1`, and the `0.0.0.0/0` and `::/0` catch-alls) are now accepted, checked against `wg set` on a real interface, and what `wg` rejects is still rejected. This only widens what is accepted, so no payload that worked before stops working.

- `network/rules` accepts a packet mark as the only selector. It required one of `in`/`out`/`src`/`dest`, but `mark` is a selector in its own right and the one policy routing of reply traffic depends on: firewall4 marks in mangle prerouting and the rule sends the mark to a table, with neither source nor destination knowable in advance. `ip rule add fwmark 0x43 lookup 43` is valid, netifd writes exactly that from a rule carrying only `mark`, `lookup` and `priority`, and the kernel prints it back as `from all fwmark 0x43`. The check prevented nothing, since the workaround was to add `src: "0.0.0.0/0"`, which is what a mark-only rule already means. Closes [openwrt-iac/uapi#52](https://github.com/openwrt-iac/uapi/issues/52).

## [2.4.0] - 2026-07-31

Closes the gap between what the firewall resources advertise and what firewall4 actually applies. `target: "MARK"` was accepted but had no field to carry the mark value, so fw4 warned `must specify option 'set_mark' or 'set_xmark' for target 'mark'` and skipped the section: the write returned 200 and the rule silently never existed. Auditing the rest of the surface against fw4 found the same class repeatedly, plus the inverse (uapi rejecting configurations fw4 accepts). Closes [openwrt-iac/uapi#20](https://github.com/openwrt-iac/uapi/issues/20).

One item is a different and more serious shape than the rest, and is worth reading before upgrading: a port matched alongside a protocol that cannot carry one was not a no-op but a **widening**. firewall4 dropped the port and emitted the rule anyway, so it matched more traffic than asked for, and with the `all` wildcard it matched everything. Verified on hardware: `proto: ["all"]` with `dest_port: ["22"]` on an `ACCEPT` rule renders a bare `counter accept`. Such payloads are now rejected. See the entry under Fixed, and [openwrt-iac/uapi#24](https://github.com/openwrt-iac/uapi/issues/24).

### Upgrade note: payloads that were accepted and are now rejected

This release starts refusing configuration it previously wrote. Every shape below was already broken on the router before the upgrade: firewall4 was discarding the section, or emitting a rule matching more traffic than asked for, or the value was never validated at all. The `422` is not new breakage, it is the first time uapi says so.

Nothing here needs action on a router whose configuration uapi wrote and that has not been hand-edited. The risk is concentrated in sections adopted from an existing config, written by LuCI, or edited by hand, because those never passed through this validation.

| Payload | Result before | Why it was already broken |
|---|---|---|
| A port matched alongside a protocol that cannot carry one, on `firewall/rules`, `firewall/redirects` or `firewall/nat` | 200 | firewall4 dropped the port and emitted the rule anyway, so it matched the **whole protocol**. With `proto: ["all"]` it matched everything. |
| More than one value in a `firewall/redirects` `match` field (`src_ip`, `src_port`, `src_dport`, `dest_ip`, `dest_port`) | 200 | uci wrote a list, firewall4 refuses a list on those options and discarded the entire redirect. |
| `match.src_zone` or `match.dest_zone` set to `any` on `firewall/rules` | 200 | firewall4 has exactly one wildcard, `*`. `any` resolved against zone names, matched nothing, and the section was discarded. |
| `target: "NOTRACK"` with no source zone, or a wildcard one | 200 | firewall4 derives the chain name from the zone and discards the section without a named one. |
| A protocol token nftables cannot resolve (`ipcomp`, `l2tp`, `vrrp`), or a negated one | 200 | firewall4 renders the token verbatim and `nft -f` is atomic, so one unresolvable token rejected the **entire ruleset** and the router kept its previous firewall. A negated protocol had its negation silently dropped. |
| A port or address firewall4 cannot parse: out of range, a descending range, malformed | 200 | `firewall/rules` validated neither, so the section was discarded. |
| A zero-padded IPv4 octet such as `010.0.0.1` | 200 | `inet_pton` cannot read it, so firewall4 fell through to a network-name lookup, resolved nothing, and discarded the section. |
| A malformed IPv6 address such as `:::::` | 200 | Accepted by a character-class check, rejected by `inet_pton`, section discarded. |
| A non-contiguous netmask in an address firewall4 rewrites **to**: `snat_ip`, an SNAT redirect's `src_dip`, a DNAT redirect's `dest_ip` | 200 | firewall4 discards the section over one. Still accepted on match addresses, where it renders correctly. |
| A negated `match.dest_ip` on a DNAT redirect | 200 | firewall4 returns before emitting anything. Still accepted on an SNAT redirect, where `dest_ip` is an ordinary match. |
| `proto` or `dev_type` outside the accepted set on `openvpn/instances` | 200 | The enum reached the spec as the string `"NaN"`, which the type checker skips, so neither field was validated at all. |

Two of these were also widened while being enforced, so the new check is not simply stricter: the `openvpn` `proto` set gained the `tcp-client` and `tcp-server` spellings that luci-app-openvpn actually writes, and IPv6 validation now accepts the embedded-IPv4 form `::ffff:192.168.1.1` that the platform parses.

There is currently no way to ask a router which of its sections will be refused before writing to them; that gap is tracked in [openwrt-iac/uapi#47](https://github.com/openwrt-iac/uapi/issues/47).

### Added

- `firewall/rules` gains the `DSCP` target alongside the existing `MARK`, and the values they require: `set_mark` / `set_xmark` (value or value/mask, decimal or `0x` hex, 32-bit) and `set_dscp` (a symbolic class such as `CS0`, `AF11`, `EF`, `LE`, case-insensitive, or a number 0-63). A target that needs a value and does not have one is now a `422` instead of a rule the router discards.

- The `HELPER` target is deliberately **not** exposed. firewall4 accepts a `set_helper` naming any helper in its helpers file, but only emits the `ct helper` nftables object for helpers whose kernel module is loaded, and `nft -f` is atomic: a rule naming an unavailable helper makes the **entire ruleset** fail to load, leaving the router on its previous firewall. Helper modules ship as separate `kmod-nf-conntrack-*` packages and are absent by default, and uapi cannot verify availability from the resource layer (nor would a check hold, since the module can be removed later). Tracked as a follow-up.

- `firewall/rules` gains `match.mark` and `match.dscp`, each accepting a leading `!` for negation the way firewall4 does. `firewall/redirects` gains `match.mark`, the one match option fw4 accepts on a `config redirect`.

- New resource `firewall/nat` wrapping `config nat`, the only way to express MASQUERADE or exemption from source NAT. Targets are `SNAT` (with `snat_ip` / `snat_port`), `MASQUERADE`, and `ACCEPT`; the nested `match` block carries `src_zone` (the outbound, postrouting zone), `device`, addresses, ports, `proto`, and `mark`. Scope `firewall:nat`. Note `match.family` is deliberately not defaulted: firewall4 reads an absent family on a NAT section as IPv4-only for backwards compatibility, so reporting `any` would misdescribe the router; set it explicitly for dual-stack.

- `network/interfaces` gains `runtime.effective_proto`, the protocol netifd is actually running for the interface. It differs from the configured `proto` when the device has no handler registered for that protocol: netifd silently discards the value, reports `none`, and the interface is inert, while the write returns 200, uci keeps the value and a read-back returns it. `wwan` is the case that arises in practice, since its handler ships in the separate `wwan` package. Comparing the two fields is the only way to see the gap from outside, so a client can now detect and report it. The `proto` field description names the package each protocol needs. Closes [openwrt-iac/uapi#36](https://github.com/openwrt-iac/uapi/issues/36).

  Deliberately not a validation error. netifd registers handlers by scanning `/lib/netifd/proto` at startup and caches the result, and a `network reload` does not rescan, only a restart does. So a write refused for a missing handler could not be fixed by installing the package, which is the remedy such an error would have to recommend. The configuration is legitimate and only the runtime is behind it, which is what a runtime field is for.

### Fixed

- `firewall/redirects` models `src_dip`, the address firewall4 rewrites the source to on an SNAT redirect and matches the external destination against on a DNAT one. It was the only mandatory option of an SNAT redirect that uapi did not model, and because PUT is full-replace, leaving it out was destructive rather than merely limiting: verified on hardware that a plain read-modify-write of a working section returned 200, silently dropped `src_dip` and took two live nftables rules with it. The same loss applied to a DNAT section using `src_dip` for NAT reflection. With the field modelled it round-trips, and SNAT redirects are writable for the first time. Writes are refused exactly where firewall4 would discard the section: a missing or wildcard `match.dest_zone`, a missing `match.src_dip`, or a negated one. Source NAT on new configuration is better expressed with `firewall/nat`, which is where LuCI migrates these sections, and the `target` description says so. Closes [openwrt-iac/uapi#23](https://github.com/openwrt-iac/uapi/issues/23).

- **A redirect created through `firewall/redirects` was silently discarded by the router whenever it set `src_ip`, `src_port`, `src_dport`, `dest_ip`, or `dest_port`.** firewall4 marks only `proto`, `src_mac`, and `reflection_zone` as list options on a `config redirect`; the rest are scalars, and its `parse_opt` refuses a list outright, dropping the whole section. uapi modelled all of them as arrays and uci writes an array as a `list`, even for a single element, so the write returned 200 and the port forward never existed. The wire type stays an array for compatibility, but at most one value is accepted (a second is now a `422` rather than a dead rule) and uci receives a scalar. Sections adopted from an existing config were unaffected, which is why the failure went unnoticed.

- `firewall/rules` treated `match.src_zone` / `match.dest_zone` value `any` as a wildcard synonym for `*`. firewall4 has exactly one wildcard, `*`; `any` resolves against zone names, matches nothing, and the section is discarded. uapi additionally suppressed the "zone does not exist" error for it, so the operator got a stronger signal that the value was valid. `any` is now checked against real zones like any other name.

- Ports and addresses are validated against what firewall4 actually parses, across all three firewall resources. Previously `firewall/rules` validated neither, so `dest_port: ["70000"]` or a typo'd address returned 200 and the router discarded the rule; `firewall/redirects` bounded neither the magnitude nor the ordering of a range while rejecting fw4's `!` negation and `:` range separator, and accepted only bare IPv4 in `dest_ip`, rejecting IPv6, prefixes, ranges, and uci network names it resolves happily.

- The `proto` enum across the firewall resources rejected protocols firewall4 supports, including `gre`, `sctp`, `ipv6-icmp`, numeric values, `*`, and `tcpudp`, which is fw4's own default token and what LuCI writes. Accepted values are now exactly the tokens nftables can resolve, checked case-insensitively as fw4 does, with protocol numbers bounded at 255. The distinction matters more than it looks: fw4 renders the token verbatim into `meta l4proto`, nft resolves it against its own built-in table rather than `/etc/protocols`, and because `nft -f` is atomic an unresolvable token rejects the **entire ruleset** rather than one section. `ipcomp`, `l2tp`, and `vrrp` are in `/etc/protocols` but not resolvable by nft, so they are refused.

- `firewall/redirects` rejected `match.dest_zone: "*"`, which firewall4 permits on a DNAT (only the source side forbids the wildcard), and never checked `reflection_zone` against real zones, where a misspelling discards the entire port forward rather than just its loopback rules.

- `firewall/rules` no longer requires `match.src_zone` on every rule. firewall4 requires a source zone only for `NOTRACK`, whose chain name is derived from it; a rule without one is valid and lands in the `output` or `mangle_output` chain. Rules that omit it were previously rejected with a `422` uapi had no basis for.

- Conversely, `NOTRACK` now requires a **named** source zone: `match.src_zone` absent or set to the `*` / `any` wildcard is rejected. This is deliberate: firewall4 discards those sections outright (`must specify a source zone for target ...`), so the only configurations affected are ones that were already silently dead on the router.

- **A port matched alongside a protocol that cannot carry one was silently widened into a rule matching the whole protocol.** firewall4 assigns `src_port` / `dest_port` only inside its `case "tcp": case "udp":` branch, so for any other protocol the ports are dropped and the rule is still emitted. The wildcard is the worst case rather than an exemption: `{proto: ["all"], dest_port: ["22"]}` on an `ACCEPT` rule renders a rule accepting **everything**, because fw4 emits neither a protocol match nor a port match for it. Unlike the other defects in this release this is a widening rather than a no-op, so it fails validation on `firewall/rules`, `firewall/redirects` and `firewall/nat`. `firewall/nat` keeps one carve-out that the other two cannot have: a list of nothing but wildcards is accepted there, because `config nat` is the only section type fw4 runs `ensure_tcpudp` over, rewriting it to tcp+udp before the ports are read. A protocol list with no ports is unaffected, as is an absent `proto`, which fw4 defaults for itself. Closes [openwrt-iac/uapi#24](https://github.com/openwrt-iac/uapi/issues/24) in part.


- **`openvpn/instances` published a malformed `enum` for `dev_type` and `proto`, and validated neither field.** The schemas built the value with `keys(VALID_X) + [null]`, and ucode's `+` on two arrays does not concatenate: it coerces, yielding NaN, which the JSON encoder wrote as the string `"NaN"`. Both fields therefore shipped `"enum": "NaN"` where an array is required, so a code generator reading the published spec saw a broken enum on the only two fields of that resource with a closed value set. It also disabled the check at runtime, because `check_schema_types` skips a non-array enum, so any value at all was accepted. Nothing caught it: `openapi-check` only diffs the generated file against the committed one, and both were malformed identically. Found by running a real OpenAPI 3.1 validator over the document for the first time. Two new gates now stand behind it, `make lint`'s `lint-openapi-shape` and CI's `make openapi-validate`. Closes [openwrt-iac/uapi#27](https://github.com/openwrt-iac/uapi/issues/27).

- Repairing that enum makes `openvpn/instances` validate `proto` and `dev_type` for the first time, so a value outside the accepted set is now a `422` where it was previously stored unchecked. The accepted `proto` set was widened to everything openvpn takes before switching the check on: it had listed only `udp`, `tcp`, and the numbered variants, omitting the `tcp-client` and `tcp-server` spellings that luci-app-openvpn actually writes. Enforcing the narrower list would have rejected configuration the frontend most operators use produces.

- **A read-modify-write of any section holding a write-only secret either destroyed the secret or was impossible.** `private_key`, `key`, `preshared_key`, `tls_auth` and `pkcs12` are masked on read, surfacing only a `has_*` boolean, so a client that GETs a section cannot send the secret back. Each resource restored it inside its own `merge_for_patch`, which only the PATCH paths call; PUT is full-replace and had no equivalent, so it deleted the stored value. Where the field is optional the write returned 200 and silently erased the secret, the same shape as the `src_dip` loss above; where it is required (a wireguard interface, or a wireless interface whose encryption needs a key) validation rejected the body and the section could not be written through PUT at all. The carry-forward now lives in the handler, keyed on the `writeOnly` annotation the schemas already carried, and applies to every write path. An omitted **and** an explicit null secret both mean "keep": an IaC client that emits null for unset optional attributes must not destroy a working key, so clearing a secret remains deliberately inexpressible. Verified against a router's real wireguard interfaces, which previously could not be written back at all. Closes [openwrt-iac/uapi#30](https://github.com/openwrt-iac/uapi/issues/30).

- Non-contiguous netmasks are refused on the three addresses firewall4 rewrites **to** rather than matches on: `snat_ip` on `firewall/nat`, `match.src_dip` on an SNAT redirect, and `match.dest_ip` on a DNAT redirect. fw4 discards the whole section over one there. They remain accepted on every match address, where fw4 deliberately supports them and renders them as `saddr & <mask> == <addr>`; validating them uniformly would have rejected working configuration.

- A negated `match.dest_ip` is refused on a DNAT redirect, matching the guard firewall4 applies just before it gives up on the section. It stays valid on an SNAT redirect, where `dest_ip` is an ordinary match.

- Zero-padded IPv4 octets such as `010.0.0.1` are rejected. `inet_pton` parses an octet with base 0, so firewall4 cannot read the address at all, falls through to a uci network-name lookup, resolves nothing and discards the section. Same reasoning as the protocol-number spelling already enforced, and confirmed against `iptoarr` on a router.

- IPv6 validation was both too loose and too strict, in ways that each had a consequence. It accepted addresses `inet_pton` rejects, such as `:::::`, which reach the router and discard a section; and it refused the embedded-IPv4 form `::ffff:192.168.1.1`, which the platform parses and applies. Validation now follows the real grammar in both directions: at most one `::`, at most four hex digits per group, exactly eight groups once expanded, and an embedded IPv4 tail permitted only in the final 32 bits. This affects every resource that validates an address, not only the firewall ones.

- **`runtime` is now annotated `readOnly` on every schema that carries it, not just the three that document its shape.** It is derived from ubus and `toUci` ignores it, so it is never writable on any resource, but 42 of the 45 emitted a bare `{"type": "object"}` with no annotation, which a code generator reads as an ordinary writable free-form map. Regenerate any client that derives writability from the spec. `lint-openapi-shape` now asserts the annotation so it cannot go missing again. Reported from downstream while building provider support for this release, found by diffing the spec. Closes [openwrt-iac/uapi#40](https://github.com/openwrt-iac/uapi/issues/40).

- `firewall/rules` no longer lists `match` as required. It was accurate at v2.0.0, when every rule needed a source zone and therefore a `match` object to hold it; relaxing `src_zone` to NOTRACK-only earlier in this release made a match-less rule valid, and the spec kept advertising the old constraint. The server has always accepted such a rule, so this only stops the document overstating. `firewall/redirects` keeps the requirement, where it is real because `src_zone` is mandatory there, and `firewall/nat` still has none. Closes [openwrt-iac/uapi#42](https://github.com/openwrt-iac/uapi/issues/42).

- `/firewall/nat` stays singular, deliberately: `nats` reads badly and `nat_rules` would diverge from the `config nat` section type and from what LuCI calls it. The exception is now recorded at the endpoint declaration and allowlisted in the plural-collection lint rule, so it is enforced rather than remembered. Closes [openwrt-iac/uapi#41](https://github.com/openwrt-iac/uapi/issues/41).

### Internal

- `BatchOperation.body` declares `type: object` instead of being left untyped. Its shape is whatever the target resource accepts, so the spec cannot say more, but an untyped schema is precisely where the malformed `enum` above hid from every check that walks the document.

- `lint-openapi-shape` gains two rules, both prompted by spec defects a downstream consumer found by diffing rather than by any gate here: `runtime` must be `readOnly` wherever it appears, and a collection path segment must be plural unless allowlisted with a reason. A collection is identified structurally, by having a sibling `{id}` path, so neither rule guesses at naming. Closes [openwrt-iac/uapi#43](https://github.com/openwrt-iac/uapi/issues/43).

- `values.uc` gains `MARK_RE` / `MARK_MATCH_RE` / `MARK_MAX` and `masked_value_exceeds()`, shared by the three resources that now expose a mark so the accepted syntax cannot drift between them. The schema `pattern` constrains shape; `masked_value_exceeds` catches the bound a pattern cannot express, since a 10-digit decimal still overflows 32 bits and a 2-digit DSCP still exceeds 63.

- Where fw4 and LuCI disagree on accepted values, uapi follows fw4. LuCI's DSCP validation omits `LE` and is case-sensitive; fw4 accepts both, and fw4 is what applies the configuration, so a value the router honours is never rejected at the API.

- `firewall/nat` models `match.src_ip`, `match.src_port`, `match.dest_ip`, and `match.dest_port` as scalars, not arrays. firewall4 marks only `proto` as a list option on a `config nat` section; the others are scalars, and its `parse_opt` refuses a list outright ("option must not be a list") and discards the whole section. The sibling `config rule` and `config redirect` types do mark them as lists, so the arity genuinely differs per section type.

- Address and port fields on `firewall/nat` are validated against what firewall4 actually parses, in both directions. Addresses (`snat_ip`, `match.src_ip`, `match.dest_ip`) are typed `network` by fw4, which resolves a bare address, a prefix in either family, an address range, or a uci network name; uapi accepts exactly those forms, in fw4's own parse order, and additionally refuses the negation fw4 forbids on `snat_ip`. Ports accept fw4's full grammar (`80`, `1000-2000`, `1000:2000`, and a leading `!` on match ports but not on `snat_port`) and are bounded at 65535 with an ordered range, because a port fw4 cannot parse means it discards the whole section.

## [2.3.0] - 2026-06-24

Surfaces the known scope tree through a sanctioned interface so external consumers (the upcoming `luci-app-uapi` LuCI frontend, fleet inventory tools, anything that wants to render a scope picker) can enumerate valid scopes without parsing `src/lib/scope.uc` or hardcoding a copy. Closes [openwrt-iac/uapi#5](https://github.com/openwrt-iac/uapi/issues/5). Also plumbs per-token `rate` / `burst` overrides through the mint surfaces, closing a "planned for v2.x" gap that has been carried in `docs/tokens.md` since 2.0.

Commit-confirmed apply (the `?confirm` / `/confirm` surface) was present in the 2.3.0-rc1 pre-release and has since been deferred; it is not part of the 2.3.0 stable surface. The confirm wire contract is intentionally not frozen into v2 until its authz model is settled and a consumer needs it, so it does not lock in a contract that could only be changed with a major bump. See `docs/commit-confirm.md` and `docs/roadmap.md`.

### Added

- New CLI subcommand `uapi-token scopes` printing one scope path per line (sorted, greppable). Pair with `--json` for a JSON array suitable for piping into `jq` or any other consumer. The CLI is the durable cross-package interface; it works from any shell, Ansible playbook, or fleet inventory tool that can `ssh` to the router.

- New `scope.known_paths()` module export returning a sorted array of scope paths. ucode consumers on the same box (the LuCI frontend in particular) `require('scope')` and call this directly, matching how `uapi-token` itself imports the module.

Both surfaces enumerate the same internal `KNOWN_PATHS` const; the accessor (rather than a direct const export) lets the underlying representation change without breaking consumers.

- `POST /tokens` accepts optional `rate` and `burst` integer fields; `uapi-token create` accepts `--rate <N>` and `--burst <N>`. Both write `option rate '<N>'` / `option burst '<N>'` on the token's uci section. The request-path rate limiter (`src/lib/ratelimit.uc`'s `effective_limits()`) has been reading these uci options since 2.0.0; only the mint side was missing. `uapi-token show <name>` also now surfaces the configured rate/burst when set.

The OpenAPI vendor-extension option from the issue thread is deferred until a code-generated client surfaces with a concrete need; premature spec annotations without consumer evidence is what 2.2.2 / 2.2.3 corrected.

### Fixed

- PATCH no longer deletes uci options the resource does not model. Previously every write verb shared one `diff_apply` that deleted any existing uci option not re-emitted by `toUci`, so a partial PATCH (e.g. changing `unbound` verbosity, or any field on `firewall.rules`) silently wiped hand-set or stock options the curated model omits (`dns64_prefix`, `icmp_type`, `synflood_protect`, cert `key_type`/`ec_curve`, `ttylogin`, and many more). PATCH now preserves them (RFC 7396 merge-patch: only options inside the resource's own modeled footprint are touched). PUT keeps full-replace semantics: it normalizes the section to the modeled set, so unmodeled options are intentionally dropped on a PUT. An audit of all curated resources against their stock OpenWrt configs found this affected 13 resources.

- A JSON Patch (RFC 6902) that does not touch a write-only secret no longer drops it. The JSON Patch post-image is built from the masked read view (which exposes `has_key`, not `key`), so a patch that left the secret alone previously produced a post-image without it and tripped conditional-required validation ("key is required when encryption is ..."). The write path now carries forward any `writeOnly` field the patch did not set (`key`, `preshared_key`, `private_key`, `tls_auth`, `pkcs12`), matching what the merge-patch path already did; a patch that explicitly sets a new secret is left intact.

- Three validation rules relaxed to match what stock OpenWrt ships (found by the same audit): `wireless.devices` accepts an empty `country` (read back as null) and the `"00"` world regulatory domain (stock 6 GHz default); `wireless.interfaces` accepts `encryption='owe'` (Opportunistic Wireless Encryption, keyless, the stock 6 GHz default) without demanding a key; `network.devices` no longer requires `type`, so a `config device` options-override section (name + macaddr, no type, as `config_generate` emits on some targets) round-trips.

### Internal

- New integration test `tests/integration/44_stock_config_test.sh` round-trips every curated CRUD resource and singleton whose package ships in the bare OpenWrt 25.12.4 image (firewall, network, dhcp, dropbear, system): GET the section, adopt if unmanaged, PUT-self (or PATCH-self for singletons), then GET again and assert the persistable shape did not drift. A 422 or a diff surfaces a regression where uapi rejects (or silently mutates) what the platform itself ships. Resources from optional packages (snmpd, lldpd, vnstat, mwan3, etc.) are deferred to a follow-up that wires their install at VM-setup time. First run forced four schema relaxations to bring API rules in line with the platform: `igmp` accepted by `firewall.rules`/`firewall.redirects`; `*`/`any` wildcards accepted by `firewall.rules` zone refs; `dhcp.servers` no longer requires the referenced network interface to exist (stock ships `dhcp.wan` against an absent `network.wan` on x86); `is_valid_cidr_any` accepts IPv6 CIDR (used by `mwan3.rules` once mwan3 coverage lands).

## [2.2.3] - 2026-06-19

OpenAPI spec correctness fix on the `x-uapi-clear-on-omit` annotation introduced in 2.2.2. Caught by the terraform-provider-uapi agent before any consumer built against it.

### Fixed

- Drop `"x-uapi-clear-on-omit": true` from three `network/interfaces` fields whose fromUci shapes are incompatible with the Terraform plugin-framework's plain-Optional contract: `ipaddr` (derived from `ipaddrs`, the two alias to the same uci key), `ipaddrs` (`as_list()` returns `[]` for absent, not null), and `dns` (same `as_list()` empty-list coercion). A plain-Optional Terraform attribute MUST read back null when config omits it; anything else fails the apply with "Provider produced inconsistent result after apply." The flag stays on `netmask` and `gateway`, which read back null cleanly.

- The 2.2.2 criterion ("caller-owned and not defaulted") was too loose. The corrected criterion: a field carrying `"x-uapi-clear-on-omit": true` MUST have a fromUci assignment of exactly `<jsonkey>: section.<ucikey> ?? null` (no `as_list()`, no derivation, no aliasing) AND a `type:` declaration that includes `"null"`. `docs/adding-a-resource.md` documents both rules with safe/unsafe example pairs.

### Internal

- `make lint-defaults` gains two new checks:
  - `check_clear_on_omit_shape`: verifies each flagged field's fromUci RHS is `section.X ?? null`.
  - `check_clear_on_omit_type`: verifies each flagged field's `type:` declaration includes `"null"`.

  Both would have caught the 2.2.2 mistake at lint time. Verified by reverting the annotation drops and confirming all 3 violations fire before re-applying.

### Out of scope (deferred to openwrt-iac/uapi#3)

The original field-report leftover case (adopted `wan` carrying static `ipaddr`/`gateway`/`netmask`/`dns` after switching to `proto=dhcp`) is now partially closed: `netmask` and `gateway` can be cleared via clear-on-omit; `ipaddr`/`ipaddrs`/`dns` need a different clearing path. Three options sketched on the issue thread; the design call is its own conversation.

## [2.2.2] - 2026-06-19

OpenAPI spec enrichment to support the terraform-provider-uapi clear-on-omit work. No wire-surface change on any CRUD endpoint; no runtime behavior change; the `/openapi.json` document gains per-property annotations that downstream codegen consumes.

### Added

- `default: <value>` on every `schema_properties` field where uapi's `fromUci` synthesizes an unconditional fallback (`normalize_bool(section.X, true|false)`, `section.X ?? "literal"`). ~88 annotations across ~25 curated resources. Standard OpenAPI 3.1 / JSON Schema 2020-12 keyword; clients (Redoc, openapi-codegen, the terraform-provider-uapi spec ingester) surface it natively. Conditional defaults (e.g. `network.interfaces.peerdns` defaults to true under `proto=dhcp` only) are intentionally NOT annotated because the literal value would mislead under other protos.

- `"x-uapi-clear-on-omit": true` vendor extension on caller-owned, non-defaulted fields that are safe for an IaC client to clear when the operator's config omits them. Conservative scope: `network/interfaces` static-proto fields (`ipaddr`, `ipaddrs`, `netmask`, `gateway`, `dns`) surfaced by the 125-resource Terraform apply field report behind [openwrt-iac/uapi#3](https://github.com/openwrt-iac/uapi/issues/3). Other resources can opt in once concrete leftover-prone shapes surface in the field. Mutually exclusive with `default:`; a field cannot be both defaulted and clearable without producing perpetual non-converging diffs.

### Internal

- Load-bearing WHY comment in `src/lib/handler.uc` near `_check_value` declaring that `default:` in `schema_properties` is OpenAPI documentation only; the framework MUST NOT apply it. `fromUci` owns server-side defaults. A future change that silently fills absent fields from `default:` would defeat PATCH delta semantics and break the provider's clear-on-omit work.

- New `make lint-defaults` (folded into `make lint`): shell-grep check that every `normalize_bool(section.X, V)` and `section.X ?? "literal"` pattern in `src/resources/*.uc` has a corresponding `default: V` in the same file's `schema_properties` block. Catches the drift case where a new defaulted field lands without the annotation.

## [2.2.1] - 2026-06-18

Bug fix surfaced by a 125-resource Terraform apply on real hardware ([openwrt-iac/uapi#4](https://github.com/openwrt-iac/uapi/issues/4)). The 2.2.0 pre-create uniqueness check guarded the section id but missed the value-collision case for resources whose cross-section reference key is a separate option (e.g. fw4 keys forwardings/rules/redirects on `firewall.zone.name`, not the section id). A managed create with `name="lan"` next to the box's default `lan` zone produced two `firewall.zone` sections with the same `name` value, which fw4 could not disambiguate.

### Changed

- Pre-create and pre-modify (`POST` / `PUT` / `PATCH`) now reject payloads whose value in a resource's cross-section reference field collides with another section of the same type in the same package. The check returns `422 conflict` naming the offending section, which surfaces the correct workflow to callers: use `POST .../adopt` (Terraform: `terraform import`) to take over an existing section rather than creating a duplicate.

  Affected resources: `firewall/zones` (`name`), `network/devices` (`name`), `sqm/queues` (`interface`). `dhcp/servers` was already self-checking; its existing per-resource check is unchanged. All other resources are unaffected.

  Tightening previously-accepted payloads is technically a breaking change under strict semver reading, but the previously-accepted behavior produced broken state no caller can rely on (two same-named zones, two sqm queues on one interface, etc.), so it ships as a patch.

### Internal

- New optional `unique_field` declaration on curated resource modules. Framework reads it in `handler.uc.make()` to drive the new uniqueness check. Documented at `docs/adding-a-resource.md`.

## [2.2.0] - 2026-06-12

Three field-feedback items from a real OPNsense-to-OpenWrt migration drove this release. The naming-model items (callers want to keep meaningful section names like `lan` / `wan` instead of getting ULIDs) land here; the apply-with-rollback / commit-confirmed safety net is tracked as an open design question at [openwrt-iac/uapi#3](https://github.com/openwrt-iac/uapi/issues/3) and didn't make this cut.

Validated end-to-end across two RC cycles: rc1 on a 14-resource Terraform config against a PC Engines APU2 (OpenWrt 25.12.4), rc2 with the over-restriction fixes the rc1 testing surfaced.

### Added

- Settable `id` at create on every CRUD resource. `POST /<resource>` now accepts an optional `id` field at top level; when supplied it becomes the uci section name AND the response `id`. When absent the server emits the existing ULID. Validation runs once in the framework: uci section-name charset, 32-char default cap, and in-package uniqueness across all section types (so `POST /firewall/rules` with `id: "lan"` while a zone `lan` already exists returns `422 conflict` cleanly instead of failing on commit). Per-resource modules can tighten further; `network/interfaces` keeps its IFNAMSIZ-tight 15-char cap for `proto=wireguard` since netifd binds the uci section name to the kernel netdev name.
- `create_if_missing` opt-in flag on singleton resource modules. When set, `PATCH /<singleton>` creates the underlying uci section (named `main`) if absent instead of returning 404. Applied to `/unbound/srv` and `/unbound/ext` because their extension UCI packages can be wiped by an operator without uapi getting any warning; other singletons stay opt-out so a missing section keeps surfacing as a real problem.

### Changed

- `POST /<resource>/<existing-id>/adopt` keeps the existing section name when the target section is already named. Previously adopt always renamed the section to a ULID, which broke uci cross-references where other sections referenced this one by name (e.g. `firewall.zones.lan` referenced by `firewall.rules.src_zone = "lan"`). Anonymous (`cfgXXXXXX`) sections still get renamed to a managed id, since they had no stable name to begin with. Named sections become an idempotent acknowledgement: keep the name, return the existing view, no service reload (the previous path called `reload(services)` unconditionally on the success path; N adopts during a Terraform import fired N firewall/network reloads).
- `network/devices` no longer requires `ports` when `type=bridge`. uci and netifd accept portless bridges; the 2.1.0 validation was stricter than the platform, which inverted Terraform's create-bridge-before-members ordering, blocked incremental bridges, and rejected adoption of pre-existing portless bridges. The validate check and the `openapi_conditional` clause are both removed; `toUci` already handled the empty-list case correctly.
- `dhcp/hosts` no longer requires `ip`. dnsmasq accepts entries with just `mac` + `name` for DNS-only reservations (hostname-to-MAC mapping without a static lease), and the resource already has a `dns: bool` field reflecting that workflow. The validate check and the `openapi_required: ["ip"]` entry are removed; the existing `openapi_conditional` that requires either `mac` or `duid` (the actual platform constraint) stays.

### Deprecated

- `network/interfaces.name` (request input) in favour of the universal `network/interfaces.id`. Both are accepted during the deprecation window; if both are supplied they must match. The OpenAPI spec marks `name` as `deprecated: true`. Removal is scheduled for v3. See `docs/deprecations.md`.

### Policy

- Field renames within a major release are now allowed when paired with a deprecation window (both old and new accepted, old marked `deprecated: true` in the OpenAPI spec, removal scheduled for the next major). The deprecation log at `docs/deprecations.md` is the operator-facing source of truth.

### Documentation

- `docs/adding-a-resource.md` grows a "Validation should not be stricter than the platform" section pointing at the bridge and DNS-only-host antipatterns as canonical examples. Catching client mistakes is the point of `validate()`; inventing constraints uci/netifd doesn't have is not.

## [2.1.0] - 2026-06-07

Two themes in one release: new curated singletons for the
`unbound-uci-ext` package, plus the infrastructure move to the
`openwrt-iac` GitHub organisation (originally staged on `main` for a
2.0.3 tag that was rolled into 2.1.0 instead, since no API change
had shipped under 2.0.3).

### Added

- Curated `unbound/srv` + `unbound/ext` singleton resources.
  Wrap the UCI namespaces provided by the new `unbound-uci-ext`
  package (separate repo: `openwrt-iac/unbound-uci-ext`), exposing
  the unbound `server:` clause directives + outside-server clauses
  that the main unbound package deliberately keeps out of UCI.
  Install `unbound-uci-ext` from the openwrt-iac feed first; if the
  daemon is absent, uapi returns `503 init_script_missing` cleanly
  via the standard pre-flight (no partial state).
  - `GET` / `PATCH /api/v2/unbound/srv` carries `interface_bind` (list),
    `interface_outgoing` (list), `ip_transparent` (bool), `srv_line`
    (list, verbatim passthrough). Plus the standard `enabled`
    switch. Pair with `unbound.@unbound[0].interface_auto = false`
    on the existing `unbound/server` singleton for exclusive
    binding (loopback-only recursive resolvers behind dnsmasq is
    the canonical case).
  - `GET` / `PATCH /api/v2/unbound/ext` carries `ext_line` (list, one
    entry per rendered line; build whole `forward-zone:` / `view:` /
    `stub:` / `remote-control:` clauses by listing them in order).
  - New scopes `unbound:srv`, `unbound:ext`. The existing
    `unbound:*` umbrella covers both alongside `unbound:server`.

### Notice: feed and site URLs moved

The signed apk feed and the project site have moved from
`raspbeguy.github.io/uapi/...` to `openwrt-iac.github.io/...`. The
old URLs will stop serving fresh APKs after a 30-day grace period.
To migrate, replace the contents of
`/etc/apk/repositories.d/uapi.list` and
`/etc/apk/keys/uapi-feed.pub.pem` with the new feed:

```sh
curl -fsSL https://openwrt-iac.github.io/feed/uapi-feed.pub.pem \
    | tee /etc/apk/keys/uapi-feed.pub.pem > /dev/null
echo 'https://openwrt-iac.github.io/feed/packages/all/uapi/packages.adb' \
    > /etc/apk/repositories.d/uapi.list
apk update
```

The new feed aggregates stable releases from every repo under the
`openwrt-iac` org (uapi, `unbound-uci-ext`, ...), so one feed line
installs any of them. The signing key was rotated as part of the
move; the new public key is served from the feed root.

### Repository moves

- `raspbeguy/uapi` → `openwrt-iac/uapi` (this repo).
- New: `openwrt-iac/unbound-uci-ext`, the extension package exposing
  unbound `server:` directives that the main unbound package
  deliberately keeps out of UCI.
- New: `openwrt-iac/openwrt-iac.github.io`, the site + feed aggregator
  (signed apk index rebuilt from each source repo's latest stable
  GitHub Release).

GitHub redirects `raspbeguy/uapi/...` URLs to the new owner for
~60 days; bookmarks and git remotes should be updated. Tags and
commit history are preserved.

### Removed

- `.github/workflows/publish-web.yml`: the static site is no
  longer published from this repo; lives in
  `openwrt-iac/openwrt-iac.github.io:web/`.
- `.github/workflows/feed-purge-rc.yml`: the feed aggregator
  filters prereleases at the source via
  `gh release list --exclude-pre-releases`, so a scrub workflow is
  no longer needed here.
- The `Publish to APK feed on gh-pages` step in `ci.yml`:
  release-apk now attaches the APK to the GitHub Release and stops
  there; the aggregator picks it up.
- `web/` and `keys/` directories, migrated to the org-site repo.
- `FEED_SIGNING_KEY` repo secret, moved to the org-site repo.

## [2.0.2] - 2026-06-05

Bug-fix patch addressing two items from a real-world v2.0.0 field
migration (a ~127-resource OPNsense -> OpenWrt cutover driven through
`terraform-provider-uapi`). Strictly additive on the wire surface
(C1's `name` field is opt-in); compatible with every existing v2.0.x
client.

### Added

- **Caller-supplied `name` on `POST /network/interfaces` (every proto).**
  Interface section names are first-class semantic handles in OpenWrt
  (referenced by firewall zones, routes, dhcp servers, sqm queues;
  visible in `uci show network`; shown by LuCI). uapi now lets the
  caller pick the section name:

  ```json
  { "proto": "wireguard", "name": "wg_prod",
    "private_key": "...", "addresses": ["10.0.0.1/24"] }

  { "proto": "static", "name": "guest",
    "ipaddr": "192.168.99.1", "netmask": "255.255.255.0" }
  ```

  Validation: `^[A-Za-z][A-Za-z0-9_]{0,14}$` (uci section-name
  charset, IFNAMSIZ-tight; one rule across every proto). Only valid
  at create time (PUT/PATCH reject with `read_only`; rename via
  DELETE + POST). Must not clash with an existing section in the
  `network` package. The `name` becomes the uapi `id`; GETs return it
  under `id` only (the field is request-only).

  When `name` is absent, the server emits a 14-char `wg_<11-char>`
  fallback for `proto=wireguard` or the standard 28-char ULID
  otherwise.

  Touched: `src/lib/ids.uc` (length param on `new_id`),
  `src/lib/handler.uc` (new `id_for_create(body)` resource hook,
  used by `create()` and `adopt()` to override the standard ULID),
  `src/resources/network.interfaces.uc` (the `name` schema property,
  validation, and the `id_for_create` implementation).

### Fixed

- **WireGuard tunnels can finally come up.**
  In v2.0.0/v2.0.1, posting `proto=wireguard` to `/network/interfaces`
  silently created a config that could never bring the tunnel up:
  uapi named every managed section with a ~28-char ULID, but netifd's
  `wireguard.sh` uses the section name verbatim as the kernel netdev
  name, and Linux IFNAMSIZ caps interface names at 15 chars. The
  write returned 200; `logread` carried the actual failure
  (`Attribute failed policy validation`). Worst kind of bug: 2xx
  response, no client signal, broken on the box.

  Fixed by the `name`/`id_for_create` machinery from the Added entry
  above: wireguard interfaces either get a caller-supplied name or
  the IFNAMSIZ-fitting `wg_<11-char>` fallback. Adoption of
  anonymous `proto=wireguard` sections also uses the short-id format;
  before this fix, adopting an anonymous wireguard section also broke
  the netdev.

- **`423` message identifies the actual lock under contention.**
  Same-package writes serialise on the per-package EX (the design;
  cross-package writes still parallelise via SH on the global). The
  `423 locked` response in v2.0.0/v2.0.1 always said
  *"Another write transaction holds the global lock"*, which sent
  operators debugging in the wrong direction when the actual blocker
  was on the per-package EX. The message now branches:

  - `Another write transaction holds the per-package lock for '<pkg>'`
    - another uci writer holds the same package's EX. This is the
    common case under Terraform parallelism for same-package fleets.
  - `A non-uci writer holds the global write lock` - a `with_lock`
    path (`apk` install/remove, `system/password`,
    `system/authorized_keys`) is in flight.

  Touched: `src/lib/transaction.uc` (`default_acquire_pkg` returns
  `{ contention: "global"|"package" }` so `transaction()` can
  distinguish; `multi_transaction` and `with_lock` emit the same
  shape), `src/lib/errors.uc` (`locked(ctx, retry_after, info?)`
  branches the message; new `locked_from(ctx, retry_after, result)`
  helper that pulls `lock_kind`+`package` out of a transaction result
  so every call site is one line and another miss is unrepeatable),
  `src/lib/handler.uc` + `src/raw.uc` + `src/main.uc` +
  `src/lib/non_uci.uc` (all five locked-translation sites pass the
  info through).

### Documentation

- `CLAUDE.md` Concurrency section now states the actual two-tier
  lock model (SH on global + EX on per-package, vs. EX on global for
  non-uci writes) and the per-package vs. global distinction in the
  423 message. The previous one-line "Writes acquire a global flock"
  predated the v1.1 per-package design and was outdated.
- `CLAUDE.md` resource module contract gains the new optional
  `id_for_create(body)` field plus a paragraph documenting the
  `proto=wireguard` ULID exception (the only case in v2.x where the
  section name is consumed as a kernel object name).
- `docs/concurrency.md` adds two subsections: "423 message identity"
  (what the new wording means) and "Terraform parallelism" (when to
  drop to `-parallelism=1` for same-package fleets).
- `docs/errors.md` 423 row updated to match.

### Operator note

For clients that drive same-package fleets under default Terraform
parallelism (`-parallelism=10`): the provider's existing
retry-with-backoff continues to absorb the 423s. The change here is
purely the wording of those 423s; no behaviour change. For very
large same-package fleets (>100 writes), consider
`-parallelism=1` for that resource type; see
`docs/concurrency.md` for the trade-off.

## [2.0.1] - 2026-06-05

Bug-fix patch. Fixes a correctness issue in optimistic-concurrency
behavior reported against v2.0.0: per-resource ETags were polluted by
sibling-section state in the same uci package, causing legitimate
`If-Match` writes to fail with `412 precondition_failed` when an
unrelated sibling section changed.

### Fixed

- **Per-resource ETags are no longer package-global.**
  In v2.0.0, the `_deps_hash` mechanism walked every section of a
  resource's declared `depends_on` type via `uci_foreach` and folded
  the whole set into the ETag. Adding, mutating, or deleting an
  *unrelated* sibling section shifted every other resource's ETag,
  including resources the sibling did not reference. Real-world
  surface: a multi-resource `tofu destroy` left rules behind because
  deleting a firewall zone shifted the rule's ETag mid-run, and the
  rule's `DELETE` carried the now-stale `If-Match` from plan time.

  The fix makes the ETag a pure hash of the resource's own normalized
  body (the `runtime` block is still excluded, as before). Sibling
  sections in the same uci package no longer influence each other's
  ETags, so `If-Match` fires only when *this* resource has actually
  changed. The behavior previously documented and announced as
  "Dependency-aware ETags" (v2.0.0-rc1 entry, lower in this file) is
  **removed**: the cross-reference invariants those resources care
  about (`rule.src_zone -> zone exists`, `member.interface -> interface
  exists`, etc.) were already enforced at `resource.validate()` time on
  every write, so the ETag mix added no real protection.

  Touched: `src/lib/handler.uc` (deletes `_deps_hash`, `_canon_section`,
  `etag_with_deps`; simplifies `compute_etag`/`set_etag_header`/
  `precondition_check` signatures); 11 resource modules drop their
  `depends_on` declaration (`firewall.rules`, `firewall.redirects`,
  `firewall.forwardings`, `dhcp.servers`, `network.routes`,
  `network.bridge_vlans`, `network.wireguard_peers`, `sqm.queues`,
  `mwan3.members`, `mwan3.policies`, `mwan3.rules`).

  Regression coverage: a new unit test
  (`tests/unit/handler_test.uc::ETag is stable across unrelated sibling
  section churn`) and an inverted integration test
  (`tests/integration/34_batch7_endpoints_test.sh`) lock the new
  per-resource semantics in. The unit test fixture declares
  `depends_on` so it would have failed against v2.0.0 buggy code.

### Operator note: client-held ETags

The fix changes how ETags are computed for the 10 resource families
that previously declared `depends_on` (firewall rules/redirects/
forwardings, dhcp servers, network routes/bridge_vlans/wireguard_peers,
sqm queues, mwan3 members/policies/rules). Clients holding v2.0.0
ETags for these resources will see a one-shot `412 precondition_failed`
on their next `If-Match` write; the response carries the current ETag
in the body and the client picks it up for subsequent writes. ETags
for the other resources are byte-identical across the upgrade (the
old code already short-circuited to a pure body hash when
`depends_on` was absent).

The idempotency cache may serve responses with old ETag headers for
up to 24 hours after upgrade; a chained "POST then `If-Match` next-write"
flow against the affected resources may see one extra 412 within that
window.

### Docs

The CLAUDE.md resource module contract drops the `depends_on` field.
`docs/architecture.md`, `docs/adding-a-resource.md`, `docs/resources.md`,
`docs/errors.md`, `docs/roadmap.md`, `docs/migration-v1-to-v2.md`,
`README.md`, and `web/index.html` are updated to describe per-resource
ETags. The OpenAPI `info.description` and the `ETag` header component
description in `build/openapi.json` are updated in lockstep.

## [2.0.0] - 2026-06-04

First stable v2 release. Promotion of `v2.0.0-rc4` after the dogfooding
and provider-integration windows closed with no further wire-surface
issues. No code or spec changes since rc4; only the `VERSION` bump and
the changelog promotion.

The cumulative v2 changes vs. v1.2.1 are listed across the four RC
entries below. As a contract summary:

- `/api/v2/` mount; 32 curated resource endpoints + `/raw/` passthrough
  + `/batch` + ops endpoints (`/healthz`, `/openapi.json`, `/schema`,
  `/metrics`, `/tokens`, `/auth/whoami`, `/diagnostics`).
- 665 unit tests, property-fuzz at 1000 iterations per resource per CI
  run, integration suite against a real OpenWrt 25.12 VM, soak test
  with RSS/fd-leak watch, per-endpoint latency measurement.
- Per-package locking with deadlock-free batch acquisition; global
  `with_lock` for non-uci writes only.
- Optimistic concurrency via ETag + If-Match (header path through a
  reverse proxy; query-param fallback through uhttpd directly).
- Idempotency-Key support on POSTs; `Idempotent-Replayed` header on
  replays.
- Sensitive-field handling: write-only fields (`key`, `private_key`,
  `preshared_key`, `tls_auth`, `pkcs12`) with `has_<field>: bool`
  presence flag.
- Token mint via CLI or HTTP, scope-subset escalation guard, per-token
  rate limit, per-token request budget metric.
- OpenAPI 3.1.0 spec is the contract. `make openapi-check` gates spec
  drift in CI; `make lint-reserved` blocks Terraform-reserved or
  HCL-keyword schema property names; `make lint-refs` blocks dangling
  `$ref` strings.
- Multi-arch byte-identical APK (`PKGARCH:=all`) verified across
  x86_64 / aarch64 / arm_cortex-a7 / mips_24kc on every release.
- Signed tag (`git verify-tag` in CI), signed APK feed
  (`apk mkndx --sign-key`), reproducible SDK pin
  (`build/sdk.sha256`).
- gh-pages feed carries stable releases only; RCs publish to GitHub
  Releases (marked `--prerelease`) but never to the feed.

The v1.2.1 APK stays available on the feed indefinitely for operators
who need to pin to the v1 wire contract; `apk add 'uapi<2.0.0'` or
`apk add uapi=1.2.1-r1` gets you there. v1-to-v2 migration table at
`docs/migration-v1-to-v2.md`.

## [2.0.0-rc4] - 2026-06-04

Fourth release candidate for v2.0. Absorbs the second-pass review from
the Terraform-provider author against rc3: four wire-surface renames
the strict code generator flagged, plus six spec/doc correctness items
and a CI guard against the next provider-hostile field name. Folds in
operational fixes from the rc3 dogfooding cycle: the APK feed gate
that keeps RCs off the public feed, a Redoc dark-theme pass on the
documentation site, and a second test lint for spec integrity.

### Wire-surface renames (breaking vs. rc3)

These rename the JSON field; the underlying uci option stays the same.
A v1.2.x client never saw any of these fields, so there is no v1-to-v2
migration impact. The renames are bundled into rc4 so the operator
pays the migration cost once at the v2.0.0 boundary, not piecemeal.

- `mwan3/interfaces`: `count` -> `probe_count`. `count` collides with
  Terraform's reserved `count` meta-argument and was breaking the
  provider's schema validation.
- `firewall/zones`, `firewall/defaults`: `output` -> `output_policy`.
  `output` is an HCL block keyword; renders quoted in HCL and trips
  linters.
- `unbound/server`: `resource` -> `resource_limits`. Same HCL-keyword
  smell; also disambiguates from process-resource-limit semantics.
- `network/interfaces` runtime block: `ipv4-address`, `ipv6-address`,
  `ipv6-prefix` now emit snake_case (`ipv4_address`, `ipv6_address`,
  `ipv6_prefix`). ubus returns the hyphenated form; uapi normalizes
  per the project-wide snake_case-where-it-stops policy.

### Added

- **OpenAPI 3.1.0 nullable shape** throughout the spec
  (`type: [..., "null"]`), replacing the OpenAPI-3.0 `nullable: true`
  form. Strict 3.1 validators stop tripping on the legacy form.
- **`required` on nested `match`** for firewall rules and redirects:
  the sub-schema now states `required: ["src_zone"]` directly, in
  addition to the existing `openapi_conditional` form. Spec consumers
  that don't evaluate conditional schemas get the constraint for free.
- **Response headers documented under wire names** on every operation
  that emits them: `X-Request-Id` universally, `ETag` on item GETs and
  writes, `X-Reload-Status`/`X-Reload-Services` on writes,
  `Idempotent-Replayed` on POSTs, `Link`/`X-Next-Cursor` on paginated
  collections, `Retry-After` on 429/423, `WWW-Authenticate` on 401.
- **`adopt` operations gain a real description** explaining the
  ULID-rename + stale-id implications. Operation summaries fix the
  pluralization smell ("Adopt an anonymous firewall **rule**" instead
  of "rules").
- **`TokenCreateResponse` field descriptions**: `bearer` and `name`
  carry one-line explanations.
- **`has_<field>` convention documented** in `info.description` and
  `docs/adding-a-resource.md`. The snake_case-where-it-stops policy
  is now a written paragraph in the same doc.

### Hardening

- **`make lint-reserved`**: walks `build/openapi.json`'s
  `components.schemas` and fails CI on any top-level property whose
  name is a Terraform meta-argument (`count`, `for_each`, `depends_on`,
  `provider`, `lifecycle`, `connection`, `provisioner`) or HCL block
  keyword (`output`, `resource`, `data`, `module`, `variable`,
  `locals`, `terraform`). After rc4 the codebase has zero offenders;
  the guard catches the next provider-hostile name before it ships.
- **`make lint-refs`**: walks every `$ref` under `#/components/` in the
  emitted spec and fails on any dangling target. Caught a cross-
  section header rename that OpenAPI viewers had been rendering as
  an empty box.
- **APK feed gated to stable tags only**
  (`.github/workflows/ci.yml`). The `Publish to APK feed on gh-pages`
  step now skips any tag containing a hyphen (rc, alpha, beta, pre),
  so `apk add uapi` against the public feed only ever resolves to a
  true release. RCs still attach to the GitHub Release (marked
  `--prerelease`); install them deliberately via
  `apk add --allow-untrusted /tmp/uapi-<rc>.apk`.
- **`feed-purge-rc.yml` workflow**: operator-dispatched scrub for
  any pre-release APKs that landed before the gate existed. Defaults
  to dry-run, refuses to leave the feed empty, rebuilds the signed
  index from the remaining stable-only APKs. Used once on 2026-06-04
  to drop the five legacy RC APKs (1.0.0_rc1/rc2, 2.0.0_rc1/rc2/rc3).

### Documentation

- Redoc API reference at <https://raspbeguy.github.io/uapi/api/> now
  matches the project's dark palette throughout (sidebar, schema
  panels, code blocks). Heading typography uses the same sans-serif
  stack as the body to maintain visual rhythm on a docs page where
  every endpoint and section title is a heading.
- `docs/release-process.md` documents the stable-tags-only feed
  policy and the `feed-purge-rc` recovery workflow.
- `docs/installation.md` makes the stable-only feed convention
  explicit; RC install path described as deliberate manual download.
- `docs/migration-v1-to-v2.md` carries the rc3 -> rc4 wire renames
  alongside the original v1 -> v2 table.

### Internal

- `openapi_singular` is now a required field on every CRUD resource
  module (used by the adopt operation summary). The generator fails
  loudly on a missing declaration rather than silently emitting
  ungrammatical summaries.

## [2.0.0-rc3] - 2026-06-03

Third release candidate for v2.0. Folds in four hardening items and three
opportunistic resource curations from `docs/roadmap.md`. All changes are
additive (new error-envelope field, new metric label, new resource
endpoints, new scopes); rc2's wire surface is preserved.

### Added

- **mwan3 curation** (5 resources): `mwan3/interfaces` (per-WAN
  tracking), `mwan3/members`, `mwan3/policies`, `mwan3/rules`, and the
  `mwan3/globals` singleton. Cross-reference validation enforces
  `rule.use_policy -> policy`, `policy.use_members[] -> member`, and
  `member.interface -> interface`. `depends_on` chains those into
  ETag-aware dependency mixing.
- **usteer curation** (1 singleton, `usteer/config`): passive band-
  steering tuning. 33 options including `ssid_list` filter and two log
  list options. (`ssid_list` is a uci list option on the singleton, not
  a separate section type as the original roadmap implied.)
- **openvpn curation** (1 CRUD, `openvpn/instances`): per-tunnel config
  with ~50 options. `key`/`tls_auth`/`pkcs12` are write-only (read
  surfaces `has_<field>: bool`); `merge_for_patch` carries values
  forward so unrelated PATCHes do not wipe credentials. Filesystem path
  fields are validated against `^/[A-Za-z0-9_.+/-]+$` to reject
  shell-metacharacters.
- **Per-token request budget metric**: `uapi_requests_total` now carries
  a `token_id` label (operator-configured cardinality, bounded). Pre-auth
  failures (401 before authorize completes) fold to `token_id="-"`.
- **`/diagnostics` recent_errors ring buffer**: best-effort 20-entry
  sliding window of error envelopes emitted by the parent uhttpd VM.
  Each entry carries `{ts, request_id, code, status, method, path,
  message}`. Surface for post-incident debugging without syslog
  forwarding.

### Hardened

- **Constant-time hash compare in auth**: `values.constant_time_equals`
  closes the bulk timing channel previously disclosed under
  `docs/security.md` "Threat model out of scope". The authorize loop
  also no longer short-circuits on first match, removing the
  position-of-token timing leak.
- **Property-fuzz gate**: new `make test-property` runs at 1000
  iterations per resource (vs 200 in regular `make test`). Wired into
  CI as a distinct step so a fuzz regression has its own pass/fail line.

### Internal

- New scope paths: `mwan3`, `mwan3:globals/interfaces/members/policies/
  rules`, `usteer`, `usteer:config`, `openvpn`, `openvpn:instances`.
- New module `src/lib/error_ring.uc` (single-file JSON ring at
  `/tmp/uapi-error-ring/ring.json`; atomic rename pattern shared with
  ratelimit and idempotency).
- 37 new unit tests + 8 new property-fuzz subjects. 665/665 tests green.

## [2.0.0-rc2] - 2026-06-03

Second release candidate for v2.0. No wire-protocol changes vs rc1; the wire
surface is still locked at the rc1 contract. Fixes one real bug found by the
post-rc1 live-router smoke, twelve internal refactors from a structural code
review, and three new contributor docs.

### Fixed

- **`uapi-token create` no longer produces ghost tokens on hyphenated `--name`.**
  libuci rejects hyphens in section names with "Invalid argument", but
  ucode-mod-uci's `cursor.set` silently returns true on the rejection. The
  CLI would print a cleartext bearer that was never persisted; the operator
  got no signal until auth failed on every request. Both the CLI and the
  HTTP `POST /tokens` path now validate `--name`/`body.name` against
  `^[A-Za-z0-9_]+$` and fail loudly with a message that points the operator
  at the charset. All hyphenated example token names in `README.md`,
  `docs/tokens.md`, `web/`, and the OpenAPI intro now use underscores.

### Refactor (internal, no wire change)

Acted on a structural code review from a follow-up pass. Touches ~600 LOC
across handler, transaction, openapi generator, dispatcher, and resource
modules; spec output is byte-identical to rc1 throughout.

- `handler.uc` - extracted `diff_apply`, `etag_with_deps`, `apply_patch_body`
  from the make/make_singleton factories; `attach_reload_headers` shared by
  `translate_tx` and the DELETE 204 path. Both `patch()` functions are now
  linear: precondition check, apply_patch_body, validate, diff_apply,
  response.
- `transaction.uc` - `_finalize_after_reload(reload_err, restore_fn, body,
  services)` shared between single-package and multi-package paths. Removed
  the latent `result.body ?? result` fallback in favour of explicit null
  propagation.
- `gen_openapi.uc` - `responses(verb, success)` helper collapses 38 hand-
  spelled response blocks. `error_responses(verb)` gates write-only codes
  (409/412/422/423) off GETs and validates the verb at parse time.
  TAG_DESCRIPTIONS / X_TAG_GROUPS / STATIC_PATH_TAGS collapsed into one
  ordered `TAGS` list with derived builders.
- `errors.uc` - exported `STATUS_BY_CODE` / `FIELD_CODES` / `ALL_CODES`;
  gen_openapi now reads the error-code enum from there rather than
  hand-transcribing.
- `scope.uc` - `require_or_deny(...)` and a raw-tree variant
  `require_raw_scope(...)` collapse 20 hand-rolled scope-check sites
  in `main.uc` + `raw.uc`. Tightening the deny message format is now a
  one-helper edit.
- `src/lib/openapi_hints.uc` - new module holding cross-resource conditional
  fragments (`match_requires_src_zone`) imported by firewall.rules and
  firewall.redirects.
- `web/api/index.html` - uses the shared `web/style.css` instead of inline
  topbar CSS.

### Hardened

- **Redoc pinned to v2.5.3 with SRI integrity hash.** Was loading `latest`
  from a third-party CDN. The docs site sits next to the APK signing key
  on gh-pages, so a CDN-side compromise mattered. Browser now refuses any
  byte stream that doesn't match the committed sha384.

### Docs

- **New: `CONTRIBUTING.md`** - dev environment, `make` loop, what kinds of
  changes are welcome, commit/PR style, codebase tour.
- **New: `docs/ucode-quirks.md`** - language and OpenWrt-runtime gotchas
  that have each cost a debug round-trip on this project. First time these
  live in the public tree.
- **New: `docs/concurrency.md`** - fork-per-request rules, lock layout, the
  "would this require state to survive fork().exit()?" mental test.
- README docs list reshaped into operator-facing vs contributor-facing groups.
- `docs/migration-v1-to-v2.md` rename-note for `active_leases_v4_box_total`
  now describes the correct semantics (was previously inverted).

### Removed (slop / inverted-text cleanup)

- Stripped narrator preambles and stale field-name references from
  `transaction.uc`, `gen_openapi.uc`, CHANGELOG (rc1 retag intro removed),
  migration guide; 31 lines deleted, 4 added.

## [2.0.0-rc1] - 2026-06-03

First release candidate for v2.0. The wire surface is locked at this tag.

Major bump. One uapi installation serves exactly one API major; the v1 surface
no longer mounts under the v2 package. Operators who need v1 keep the 1.2.1
package installed. Migration table in `docs/migration-v1-to-v2.md`.

### Breaking

- **snake_case rename across `dropbear/instances`, `snmpd/system`, and
  `vnstat/config`** (16 fields total). Every fromUci/toUci key + every
  `schema_properties` entry now follows the project-wide `snake_case`
  convention. Full mapping in the migration guide.
- **Strict integer types** on every uci field declared `type: "integer"`.
  v1 accepted string-form integers (`"42"`); v2 requires real JSON integers
  (`42`). `fromUci` returns `null` for missing or non-numeric uci values via
  the new `values.as_int` coercion (previously `int("abc")` silently became
  `0`).
- **`schema_properties` completeness sweep.** Every fromUci-surfaced field has
  a typed schema entry. Bodies that previously slipped past the type check
  (silent drops in the toUci layer) now return `422 validation_failed`.
- **URL prefix bumped to `/api/v2/`** (was `/api/v1/`). The install hook
  removes the v1 entry from `uhttpd.main.ucode_prefix` and adds the v2
  one; clients must update their base URL. Versioning policy: one major
  per installed package, never parallel. Operators who need the v1 wire
  contract keep the 1.2.1 APK.

### Added

- **Conditional GET.** `If-None-Match: "<etag>"` (or `?if_none_match=` query
  param) returns `304 Not Modified` when the ETag matches. Same uhttpd
  CGI-allowlist carve-out as `If-Match`.
- **Inbound `X-Request-Id`** (or `?request_id=`) is echoed back; the
  server-generated ULID is used when absent or malformed.
- **`WWW-Authenticate: Bearer realm="uapi", error="<code>"`** on every 401
  (RFC 7235 + RFC 6750 compliance).
- **`/healthz` subsystem checks.** Body now includes `{checks: { ubus, uci,
  lock_dir, time_sync }}`. Returns 503 when any subsystem is degraded.
- **`/schema` / `/schema/<package>` / `/schema/<package>/<resource>`.** Public
  (no auth, like `/openapi.json`). Returns the resource module's
  `schema_properties` for dynamic clients without parsing the full OpenAPI.
- **`/auth/whoami`** returns the current bearer's token metadata
  (`token_id, scopes, source_ip, expires_at, allowed_cidrs, last_used_*`).
- **Token expiry.** `expires_at` field on token sections (`uapi-token create
  --expires-in 30d` extended). After the wall clock passes: `401 invalid_token`
  with `message: "Token expired"`.
- **Token IP scoping.** `allowed_cidrs` list on token sections. A request from
  a source IP outside the listed CIDRs returns `401 invalid_token` with
  `message: "Source IP not permitted for this token"`. Empty list = any IP.
- **Token last-used tracking.** `last_used_at` (epoch) and `last_used_ip`
  updated best-effort on each authed request; throttled to ~1 write/minute
  per token via a tmpfs sentinel.
- **`/tokens` HTTP route.** `GET` lists tokens (no secrets surfaced),
  `GET /<id>` reads one, `POST` mints a new bearer over the wire (returns the
  cleartext once), `DELETE /<id>` revokes. POST honours `expires_in_seconds`
  and `allowed_cidrs`. Scope check: caller must hold `uapi:tokens:rw` (or
  `*:rw`) AND every requested scope must be a strict subset of the caller's
  own - escalation returns `403 scope_escalation_blocked`.
- **Per-token rate limit.** File-backed token-bucket, default 100 req/s burst
  200. Returns `429 too_many_requests` with `Retry-After`. Configurable via a
  `config ratelimit` section in `/etc/config/uapi`.
- **`/metrics`** (Prometheus text). Series: `uapi_requests_total`,
  `uapi_request_duration_seconds_bucket`, `uapi_rate_limit_drops_total`,
  `uapi_lock_contention_total`, `uapi_validate_errors_total`. Path templates
  are normalized (`/firewall/rules/:id` not `/firewall/rules/r_01HX...`) to
  keep cardinality bounded. Scope: `uapi:metrics:ro`.
- **`/diagnostics`** returns version, uptime, loaded resources, current lock
  state. Scope: `uapi:diagnostics:ro`.
- **Idempotency keys.** `Idempotency-Key: <client-supplied>` header (or
  `?idempotency_key=`) on POST: first request caches the response under
  `sha256(token || key)`; subsequent requests with the same key replay the
  cached response (`Idempotent-Replayed: true` marker header). Same key with a
  different body returns `409 idempotency_key_conflict`. Cache TTL 24 h.
- **Cursor pagination.** Collection GETs accept `?cursor=c_<id>&limit=N`.
  Default 100, max 500. Response carries `Link: <...>; rel="next"` (RFC 8288)
  and `X-Next-Cursor: c_<id>` when more items follow. Malformed cursor →
  `400 invalid_cursor`.
- **`POST /batch`.** All-or-nothing across N packages. Body
  `{ operations: [{ path, method, body?, if_match? }, ...] }` (max 50). Pure
  reads acquire no lock; writes acquire per-package EX locks in sorted order
  (deadlock-free) under one combined snapshot/restore. Returns
  `207 Multi-Status` on success, the failing sub-request's status on abort
  with `{ code: "batch_partial_failure", aborted_at_index, reverted: true }`.
  Each sub-request is scope-checked independently.
- **JSON Patch (RFC 6902).** PATCH with
  `Content-Type: application/json-patch+json` switches from merge-patch (the
  default, RFC 7396) to JSON Patch ops:
  `add`/`remove`/`replace`/`move`/`copy`/`test`. `test` enables atomic
  conditional updates without `If-Match`.
- **Dependency-aware ETags.** Resources declare `depends_on: ["package:type"]`;
  the dependent's ETag mixes in the hash of the referenced state. Initial
  declarations: `firewall.rules`, `firewall.redirects`, `firewall.forwardings`
  → `firewall:zone`; `sqm.queues`, `network.routes`, `dhcp.servers`,
  `network.wireguard_peers` → `network:interface`; `network.bridge_vlans`
  → `network:device`. Changing a referenced section now invalidates the
  dependent's ETag.

### New error codes

- `429 too_many_requests` (rate limit)
- `403 scope_escalation_blocked` (token mint guard)
- `400 invalid_cursor` (pagination)
- `409 idempotency_key_conflict` (same key, different body)
- `batch_partial_failure` (carried in 4xx/5xx body when a `/batch` aborts)

### New scopes

`uapi`, `uapi:tokens`, `uapi:metrics`, `uapi:diagnostics`.

### Hardening

- **Non-uci base library** (`src/lib/non_uci.uc`) consolidates the
  `with_lock` + audit + envelope plumbing previously duplicated across
  `packages/*` and `system/access`.
- **Lock-and-state audit** (`docs/lock-state-audit.md`) - every fd-open and
  lock-acquire site walked; release proven on every exit including `die()`.
- **Function-level coverage gate** in CI: ≥80% of lib exports unit-tested,
  100% module-level coverage required.
- **Soak harness in CI** - short read-only sweep with RSS/fd-growth thresholds.
- **Performance benchmark** - per-endpoint p99 measured and reported on every
  CI run.
- **Signed-tag verification** required on release tags
  (`.github/allowed-signers`).
- **Reproducible SDK pin** - SHA256 checksum verified for the OpenWrt SDK
  download (`build/sdk.sha256`).
- **SPDX 2.3 SBOM** emitted per release. `make sbom` generates
  `build/sbom.spdx.json` with every shipped file's sha256, package
  dependencies, and the built APK's verification hash. CI attaches the
  SBOM to the GitHub Release alongside the APK.
- **Multi-arch build verification** on tag push. The `verify-arch-build`
  matrix job (aarch64_generic, arm_cortex-a7, mips_24kc) cross-compiles
  uapi against each arch's SDK to prove the `PKGARCH:=all` invariant
  holds (uapi is pure ucode + shell, so the byte-identical APK works on
  every arch; this job catches a regression if compiled code ever sneaks
  in).

### Documentation

- `docs/migration-v1-to-v2.md` - field renames, strict-int enforcement,
  new endpoint / error code / scope catalogs, client retry patterns.
- `docs/architecture.md` - fork model, lock layout, transaction recipe,
  schema layer, ETag derivation with dep mixing, rate-limit math, metrics
  emission path, where state lives.
- `docs/security.md` - threat model, scope tree examples, TLS posture,
  token storage, rate-limit guarantees, audit shape, hardened-deployment
  recommendations.
- `docs/release-process.md` - operator-facing release flow, SBOM,
  reproducible builds, arch-neutrality rationale, pre-release checklist,
  rollback.

### OpenAPI completeness and contract hardening

- **OpenAPI spec is now a complete machine-readable contract.** Every
  curated resource carries `required: [...]` derived from `validate()`'s
  unconditional requireds. Resources with proto/type discriminators
  (network/interfaces, network/devices, network/rules, dhcp/hosts,
  system/timeservers, wireless/interfaces) gain `allOf: [{if/then/required}]`
  blocks. The 3 resources that populate a runtime block
  (network/interfaces, wireless/interfaces, dhcp/servers) get typed
  `runtime` sub-shapes instead of an opaque `{type: object}`. Generator
  reads three new optional fields per resource module (`openapi_required`,
  `openapi_conditional`, `openapi_runtime`).
- **System endpoints now in the spec.** `/batch`, `/metrics`,
  `/diagnostics`, `/tokens` (GET / GET-by-id / POST / DELETE),
  `/auth/whoami`, `/schema`, `/schema/{package}`,
  `/schema/{package}/{resource}`, `/openapi.json`. The PATCH operations
  declare both content types (`application/json` for merge-patch,
  `application/json-patch+json` for RFC 6902).
- **Error envelope `code` is an explicit enum** in the spec. Includes
  every code uapi can emit (the full list now lives in the
  `ErrorEnvelope.properties.code.enum` array).
- **Response headers documented as components**: `WWW-Authenticate`,
  `Retry-After`, `ETag`, `X-Request-Id`, `Link` (RFC 8288),
  `X-Next-Cursor`, `Idempotent-Replayed`, `X-Reload-Status`,
  `X-Reload-Services`.
- **`X-Reload-Status` + `X-Reload-Services`** response headers on every
  write. `X-Reload-Status: ok` = init script exited 0 (NOT a runtime-
  convergence promise); `X-Reload-Status: no_reload` = the resource has
  no reload services. Documented loudly: convergence is out-of-band.
- **`dhcp/servers.runtime.active_leases_v4_total` renamed to
  `active_leases_v4_box_total`**. The old name was misleading - it sits
  on a per-server resource but counts box-wide (dnsmasq's lease file
  isn't interface-tagged). Breaking but in-window since v2.0.0 hadn't
  been announced. The v1.2.0 entry has been annotated with a forward
  pointer.
- **`/healthz` `version` field documented as the stable version-skew
  probe.** Clients should read it from there rather than inferring from
  the URL or installed package.
- **`dhcp/leases6.ia_type`** declares its enum (`IA_NA`/`IA_TA`/`IA_PD`)
  instead of being a bare string.
- **`docs/operations.md`** gains a "Success != converged" leading
  section and a "version is a stable contract field" note under
  `/healthz`.
- **Verified per-package lock granularity on a live router**: two
  concurrent writes against different uci packages both succeed in
  parallel (~280 ms each, no 423); same-package writes serialize
  correctly. The "single global write lock" concern in the review
  doesn't reflect current code - it's confusion with the
  `transaction.with_lock` path used by non-uci writes (apk,
  system/access), which DOES hold the global EX (correctly, because
  apk's own DB doesn't tolerate parallel installs).

## [1.2.1] - 2026-06-01

Patch release. Three small bugs found by exercising v1.2.0 against a real OpenWrt 25.12.4 router, plus one polish item (an honest error code when the daemon you're configuring isn't installed).

### Fixed

- **`packages/installed` always returned `[]` on apk-tools 3.x.** `list_installed()` called `apk info --installed`, a flag that exists on apk-tools 2.x but not 3.x (which OpenWrt 25 ships). Plain `apk info` is the right command; it prints one installed package name per line. The new implementation also filters output to the package-name regex so diagnostic lines never end up surfacing as fake packages.
- **`network/interfaces` `ipaddr` surfaced as an array on modern uci.** OpenWrt 25 uses `list ipaddr` for static-proto multi-address interfaces (loopback ships as `list ipaddr '127.0.0.1/8'`); uapi was returning the raw uci value, so a GET on a list-form interface returned `"ipaddr": ["127.0.0.1/8"]` instead of the schema-declared string. `fromUci` now surfaces both forms additively: `ipaddr` is always the first address as a string (preserving the v1.0/v1.1 contract); a new `ipaddrs` array carries the full list. `toUci` prefers `ipaddrs` when present and falls back to `ipaddr`. validate accepts either.
- **Makefile `lint-emdash` scanned `build/sdk/`** (OpenWrt feeds checkouts contain em-dashes in upstream package READMEs / test fixtures we don't author or control). `grep --exclude-dir=sdk` now skips it.

### Added

- **New error code `503 init_script_missing` with a pre-flight check.** Before any uci write, `transaction()` now confirms each `/etc/init.d/<svc>` listed in `reload_services` actually exists; missing → fail-fast with a 503 carrying the missing path in `message`, no uci change. Motivates this: live-router testing of v1.2.0 showed that POST `/sqm/queues` on a box without sqm-scripts produced `500 reload_failed_unrecovered`. The cause: step-5 reload returned exit 127 (script not found); the snapshot-restore worked but the SECOND reload attempt also returned 127 (same missing script), so uapi recorded both errors and surfaced "unrecovered" - misleading: uci IS in a known state, only the daemon reload couldn't run because the daemon isn't installed. The new pre-flight makes the two scenarios distinct on the wire:
  - `503 init_script_missing`: daemon not installed; uci state unchanged.
  - `500 reload_failed_restored`: daemon installed but reload exited non-zero; uci state restored from snapshot.
  - `500 reload_failed_unrecovered`: as before, only for the genuinely unrecoverable case (snapshot import / restore-reload both threw or returned errors).

  Step numbering in the atomic-transaction recipe shifts by one in CLAUDE.md: pre-flight is step 0, flock moves to step 1, etc.

### Tests

- Unit: 422 → 431 (+9 covering `ipaddr`/`ipaddrs` semantics, `init_script_missing` pre-flight against absent paths and unsafe names, empty `reload_services` pass-through).
- Integration: +1 file (`30_init_script_missing_test.sh`) verifying live behavior on a router without sqm-scripts: 503 returned, uci unchanged, healthy resources unaffected.

### Live verification

End-to-end run against a real OpenWrt 25.12.4 router (apk-tools 3.0.5) with the locally-built APK installed:

- 6 test phases, 131 assertions: 131 pass, 0 fail.
- `GET /packages/installed` now lists 188 packages (was 0).
- `GET /network/interfaces/loopback` returns `"ipaddr": "127.0.0.1/8"` (schema-conformant string) and `"ipaddrs": ["127.0.0.1/8"]`.
- `POST /sqm/queues` on the unpatched router returned `500 reload_failed_unrecovered`; on 1.2.1 it returns `503 init_script_missing` with `"init script /etc/init.d/sqm not found (is the daemon installed?)"` and leaves uci untouched.

## [1.2.0] - 2026-06-01

Minor release driven by a real Terraform-provider migration that exercised the v1.1 surface against an actual edge router. Three themes:

1. Closing the last "must drop to /raw/" gaps in the curated surface (proto=dhcp/dhcpv6 client options, NAT-loopback reflection on redirects, DHCPv6-reservation fields on dhcp/hosts, parity audit on unbound/server).
2. Surfacing the runtime state Terraform readers need (ubus-derived runtime blocks on network/interfaces, dhcp/servers, wireless/interfaces; new read-only dhcp/leases6 collection).
3. Closing the substantive deferred feature from v1.0's roadmap: ETags / If-Match optimistic concurrency.

Plus two non-uci additions (`system/password`, `system/authorized_keys`) for credential bootstrap, and a formalised "Non-uci resources" registry in CLAUDE.md so the bar for future non-uci additions stays high.

Purely additive: every endpoint, field, scope, response shape, and error code from 1.0.x and 1.1.x continues to work unchanged.

### Added

- **`network/interfaces` proto-conditional DHCP/DHCPv6 client fields.** Under `proto=dhcp`: `peerdns`, `defaultroute`, `metric`, `hostname`, `clientid`. Under `proto=dhcpv6`: `peerdns`, `reqprefix`, `reqaddress`, `ip6hint`, `ip6ifaceid`, `delegate`. Closes the "WAN with PD and noresolv" use case that previously required either dnsmasq workarounds or /raw/.
- **`firewall/redirects` NAT loopback.** New fields: `reflection` (bool), `reflection_src` (enum `internal`/`external`), `reflection_zone` (list). Native fw4 options; no more split-horizon-DNS workaround.
- **`dhcp/hosts` parity audit.** New fields: `duid` (DHCPv6 client id), `hostid` (IPv6 host-id hint), `mac_aliases` (additional MACs via uci `list mac`, backward-compatible with single-string `mac`), `broadcast` (`--dhcp-broadcast` workaround for older clients), `instance` (cross-refs `dhcp/dnsmasq` section names). validate requires either `mac` OR `duid`.
- **`unbound/server` parity audit.** New fields: `manual_conf`, `extended_stats`, `interface_auto`, `localservice`, `hide_binddata`, `rebind_protection`, `num_threads`, `ttl_min`, `domain`, `domain_type`. Listen-address binding deliberately not added; documented in `docs/non-uci-state.md` (no clean uci option exists upstream; use `/etc/unbound/unbound_srv.conf`).
- **`dhcp/leases6` (NEW read-only collection).** Parses `/tmp/(hosts/odhcpd|odhcpd.leases)` to surface odhcpd IPv6 lease state. Per-IA-address entries with `duid`, `iaid`, `hostname`, `interface`, `ia_type`, `ip`, `prefix_length`, `expires_at`. Forgiving parser fails soft on odhcpd format drift across versions.
- **`network/interfaces` runtime block.** Populated from `ubus call network.interface.<name> status`: `up`, `pending`, `available`, `l3_device`, `uptime`, `ipv4-address[]`, `ipv6-address[]`, `ipv6-prefix[]`, `route[]`. Drift-safe for Terraform (field already declared computed).
- **`dhcp/servers` runtime block.** Surfaces `active_leases_v4_total` (box-wide; dnsmasq doesn't tag leases by interface) and `active_leases_v6_iface` (per-interface; odhcpd does). *(renamed to `active_leases_v4_box_total` in v2.0.0; see the v2.0.0 entry below.)*
- **`wireless/interfaces` runtime block.** Looks up the kernel ifname via `network.wireless status`, then queries `iwinfo info`/`assoclist` via ubus. Surfaces `ifname`, `bssid`, `channel`, `frequency`, `signal`, `noise`, `txpower_actual`, `assoclist_count`. Requires new dep `rpcd-mod-iwinfo`.
- **`system/password` (non-uci, write-only).** `POST {user, password}` → 204. Shells out to `/bin/busybox passwd <user>` with the password piped twice via stdin (LuCI's recipe). Validates user as `^(root|[a-z][a-z0-9_-]*)$` and password as `>= 8` characters with no control bytes. Under `transaction.with_lock`. Audit log line carries the user name, never the password.
- **`system/authorized_keys` (non-uci).** `GET` lists; `POST` adds one; `PUT` replaces wholesale; `DELETE /<id>` removes one. File ops on `/etc/dropbear/authorized_keys` (mode 0600, atomic tmp+rename, symlink-safe). Server-side key validation against the allowed type set (`ssh-rsa`, `ssh-ed25519`, three ECDSA curves, two SK variants). Rejects newline/NUL injection in any key field. Stable id = sha256 prefix of the public-key blob (with a 48-bit dual-djb2 fallback in test environments without ucode-mod-digest).
- **ETags / `If-Match` optimistic concurrency.** Every CRUD `GET`, singleton `GET`, and successful write response carries an `ETag` header (sha256 prefix of the canonical JSON body, excluding the runtime block so live ubus drift doesn't trip spurious 412s). `PUT`, `PATCH`, `DELETE`, and singleton `PATCH` honour `If-Match`: stale value returns `412 precondition_failed` and aborts before any uci write. Multi-value (`"a", "b"`), `W/` weak prefix, and `*` (any-existing) all supported. Absent `If-Match` preserves last-write-wins. **uhttpd carve-out:** uhttpd's CGI env has a hard-coded HTTP_* allowlist that excludes If-Match; pass the ETag via `?if_match=<etag>` query parameter as the portable path (uapi accepts either).
- **New error code:** `412 precondition_failed`.
- **Non-uci resources registry in CLAUDE.md.** Six rows: `packages/installed`, `packages/feeds`, `dhcp/leases`, `dhcp/leases6`, `system/password`, `system/authorized_keys`. Each with source-of-truth, lock semantics, reload, audit shape. Adding a new non-uci resource means adding a row.
- **`docs/non-uci-state.md`.** Operator-facing companion to the registry, plus the out-of-scope state catalog (unbound listen-address binding, inittab, etherwake, px5g, FreeBSD sysctl, RRD/NetFlow history) with recommended out-of-band path for each.
- **Curation completeness rule** (CLAUDE.md): "*does this resource expose the options a typical real configuration of this section actually sets?*" as the test for any future curation gap.
- **`examples/curl/`** grew from 5 files to 15: `network_interfaces.sh`, `firewall_redirects.sh`, `firewall_forwardings.sh`, `wireguard_peers.sh`, `dhcp_servers.sh`, `uhttpd_instances.sh`, `sqm_queues.sh`, `dropbear_instances.sh`, `packages_installed.sh`, plus the existing ones.

### Changed

- **`handler.uc` resource factory** now passes `conn` as the second arg to every `fromUci` callsite (list, get_one, replace, patch, remove, adopt, singleton get/patch). Resources that don't need it ignore the extra arg; resources that want runtime data from ubus use it. Default behaviour unchanged for v1.0 resources.
- **`schema_properties` filled in** on seven v1.1 resources that shipped with empty stubs (`dhcp/odhcpd`, `snmpd/{com2secs,system}`, `uhttpd/certs`, `vnstat/{config,interfaces}`, `prometheus_node_exporter_lua/config`). OpenAPI codegen for downstream tooling now sees field types/ranges.
- **`uhttpd/certs.country`** validator accepts `^[A-Za-z]{2}$` (case-insensitive) and normalizes to uppercase in `toUci`. v1.1 accepted any 2-char string; the early v1.2 work tightened it to `^[A-Z]{2}$`, which was a backward-compat break and is now relaxed.
- **`unbound/server` enums** match upstream OpenWrt unbound: `protocol` now `{default, mixed, ip4_only, ip6_only, ip6_local, ip6_prefer}` (`auto` was rejected by the daemon); `resource` picks up `default`.
- **`tests/integration/14_observability_test.sh`** asserts the TLS-bypass audit-log gap is closed: a WRITE via `/etc/uapi.insecure` emits both the `uapi-insecure-bypass` NOTICE and the standard AUDIT line.
- **`tests/integration/22_network_extras_test.sh`** installs an `EXIT/INT/TERM` trap so the throwaway `br-uapitest` bridge is always cleaned up.

### Documentation

- **CLAUDE.md** updated: concurrency section describes the shipped ETag feature plus the uhttpd carve-out; the `v1.1+ roadmap` entry for ETags marked shipped; the curated endpoint list at the top still points readers at the generated `build/openapi.json` for the current authoritative list.
- **`docs/operations.md`** `/metrics` deferred-feature wording rewritten to reflect that the fork-per-request model is the actual blocker.
- **`docs/non-uci-state.md`** (NEW), see Added.

### Dependencies

- New runtime dep: `rpcd-mod-iwinfo` (for `wireless/interfaces` runtime block).

### Tests

- Unit: 350 (v1.1.1) → 422 (+72).
- Integration: 27 (v1.1.1) → 30 (+24_uhttpd_self_lockout, 25_dropbear_instances, 26_packages, 27_runtime_and_leases6, 28_system_access, 29_etags - already partly in v1.1.x; net +3 new files in v1.2).

### Notes

- Generated `openapi.json` grew to ~267 kB describing the expanded surface; spec carries `info.version: "1.2.0"`.
- Clients pinned to `uapi>=1.0` or `>=1.1` continue to work. Clients depending on any of the new endpoints or fields should pin `uapi>=1.2`.

## [1.1.1] - 2026-05-31

Patch release driven by a structured review of v1.1.0. No on-the-wire breaking changes. Two real bugs fixed, plus a security hardening sweep across the new v1.1 surface and several validation gaps closed.

### Fixed

- **handler.uc dynamic-type PUT/PATCH response leaked the sentinel `.type` instead of the real uci type.** For `network/wireguard_peers` this meant a successful write responded with `interface: "peer"` (substring after `"wireguard_"`) rather than the real parent interface name; a Terraform-style client refreshing from the write response would see drift on the next plan. The persisted uci state was always correct; only the response body was wrong. Static-type resources were unaffected (sentinel == real type). Added a regression test that PUT/PATCHes a wireguard peer and asserts the response `interface` matches the request.
- **`uhttpd/instances` self-lockout protection was documented but unimplemented.** The v1.1.0 code declared a `UAPI_PREFIX` constant and a `uapi_prefix_present` helper, but `validate()` was a no-op; a PATCH or PUT that stripped uapi's own `ucode_prefix` entry from the `main` instance silently locked the operator out of the API until console intervention. `validate(json, conn, id)` now enforces the check when `id == "main"` and rejects the write with `422 conflict` on the `ucode_prefix` field. To support this, `handler.uc` now passes `id` as a third argument to `validate()` (existing resources ignore it).

### Security

- **`packages/installed` and `packages/feeds` regex tightening (apk flag injection guard).** `PKG_NAME_RE` was `^[A-Za-z0-9_+.-]+$` and `FEED_NAME_RE` was `^[A-Za-z0-9_.-]+$`, both of which accepted a leading `-` or `.`. A name like `--allow-untrusted` or `--repository=http://attacker/` was regex-valid and reached `apk add` as a flag rather than a positional argument. Names starting with `.` (`.bashrc`, `..foo`) similarly bypassed the intended scoping. Patterns are now `^[A-Za-z0-9_+][A-Za-z0-9_+.-]*$` and `^[A-Za-z0-9_][A-Za-z0-9_.-]*$`; all `apk` invocations also use `--` to separate flags from positional arguments. Unit + integration tests cover both rejection paths.
- **`packages/*` writes now acquire the global `/var/lock/uapi.lock`.** The v1.1.0 implementation bypassed the transaction recipe's flock step; two concurrent installs raced apk's own DB lock and produced nondeterministic `5xx` instead of a clean `423 locked` with `Retry-After`. Refactored via the new `transaction.with_lock` helper, which acquires the same flock without the uci snapshot/reload machinery (apk doesn't go through uci).
- **`packages/*` error envelope no longer dumps raw apk stderr.** `apk add` / `apk del` failures previously surfaced the full stderr in `message`, which can contain absolute paths, mirror URLs, and on misconfigured feeds embedded credentials. The full output is now logged to syslog under the request_id; the response carries a generic `apk add failed (exit N); see syslog <request_id> for details` and the exit code.
- **`packages/*` info_one version-parse regex was broken.** `[:space:]` POSIX char-class syntax does not work in ucode/PCRE; `version` was silently always null. Now parses real `apk info` output.
- **`network/wireguard_peers` secret-masking now matches `wireless/interfaces`.** Previously the `preshared_key` field was returned as the literal string `"(set)"` on read; the field is now omitted on read and only `has_preshared_key: bool` surfaces. The PATCH path still carries the existing key forward via `merge_for_patch`.

### Changed

- **Resource validation gaps closed across v1.1 endpoints.** `snmpd/com2secs` now requires `source` (was silently accepting nonsense sections). `snmpd/accesses` cross-refs `group` against `snmpd/groups`. `vnstat/interfaces` cross-refs `interface` against `network/interfaces`. `network/rules` requires `goto` when `action=goto` (mirroring the existing `lookup` check). `system/timeservers` requires a non-empty server list when `use_dhcp=false`. `uhttpd/instances` validates `listen_http`/`listen_https` format and integer-field bounds. `firewall/defaults` validates `synflood_burst` / `synflood_rate` as positive ints. `uhttpd/certs` requires `commonname` and bounds `days` to 1-36500. `network/routes` validates `source` as IPv4/CIDR. `dhcp/dnsmasq` caps `cachesize` at 1000000 and requires `port` in 1-65535. `dhcp/servers` bounds `start`/`limit` to 0-254 (dnsmasq pool offset/size within a /24). `dropbear/instances` normalizes `PasswordAuth` / `RootPasswordAuth` / `GatewayPorts` to `"1"`/`"0"` (instead of mixed `"on"`/`"off"` and `"1"`/`"0"`).
- **`dhcp/servers` reload list narrowed to `["dnsmasq"]`.** ucitrack already cascades the `dhcp` package to `odhcpd`; the explicit listing produced a double reload.
- **CI: tag glob simplified to `v*` and concurrency cancels in-progress for non-tag refs.** The previous `v[0-9]+.[0-9]+.[0-9]+*` was GitHub filter-pattern syntax (where `+` is literal, not a regex quantifier) and worked by accident; the real release gate is the job-level `if: startsWith(github.ref, 'refs/tags/v')`. Branch and PR pushes now cancel superseded runs (saves runner minutes) but tag runs are never cancelled mid-publish.
- **`tests/integration/22_network_extras_test.sh`** installs an `EXIT/INT/TERM` trap so the throwaway `br-uapitest` bridge is always cleaned up on mid-test failure.

### Added

- **New integration tests for previously uncovered v1.1 endpoints:** `tests/integration/24_uhttpd_self_lockout_test.sh`, `25_dropbear_instances_test.sh`, `26_packages_test.sh`. The packages test specifically exercises the security hardening above against real `apk`.
- **`transaction.with_lock`** helper for non-uci write paths that need the same global serialization the uci recipe gets.

### Documentation

- **CLAUDE.md refreshed.** The curated endpoint list and the scope tree were stale (both still described v1.0); now point at the authoritative sources (`build/openapi.json`, `src/lib/scope.uc`) and enumerate the v1.1 additions.

## [1.1.0] - 2026-05-30

Comprehensive curation pass. Every additional uci section type a typical edge-router configuration relies on now has a curated CRUD or singleton endpoint, and uapi can manage its own runtime package set (apk install/remove and apk feeds). An orchestrator built on this release can drive `/api/v2/...` exclusively without falling through to `/raw/`. Purely additive: every endpoint, field, scope, and response shape from 1.0.x continues to work unchanged.

### Added

- **`network` extensions.**
  - `network/routes` (`network.route`) static routes; target/gateway/interface/table/metric/mtu/type. Validates target as CIDR/IP and cross-refs interface (skipped for blackhole/unreachable).
  - `network/rules` (`network.rule`) policy routing rules; in/out/src/dest/priority/lookup/goto/action/invert/mark.
  - `network/bridge_vlans` (`network.bridge-vlan`) bridge VLAN tagging; device/vlan/ports, vlan 1-4094, port spec regex, bridge cross-ref.
  - `network/wireguard_peers` dynamic-type resource over `wireguard_<parent_iface>`. Cross-refs the parent interface and requires it to be `proto=wireguard`. Preshared key is masked on read and carried through PATCH via `merge_for_patch`.
  - `network/interfaces` now accepts `proto=wireguard` with fields `private_key`, `listen_port`, `addresses` (CIDR list), `mtu`, `nohostroute`, `ip4table`, `ip6table`. `private_key` is masked on read (surfaced as `has_private_key: true`) and preserved across PATCH.
- **`firewall` extensions.**
  - `firewall/forwardings` (`firewall.forwarding`) zone-to-zone forwarding; cross-refs both zones.
  - `firewall/defaults` singleton input/output/forward verdict, syn_flood, drop_invalid, synflood_burst/rate, tcp_syncookies, flow_offloading.
- **`dhcp` extensions.**
  - `dhcp/servers` (`dhcp.dhcp`) per-interface DHCP server config; reloads dnsmasq + odhcpd.
  - `dhcp/dnsmasq` singleton global dnsmasq config; forwarders, address overrides, rebind protection, cache size, etc.
  - `dhcp/odhcpd` singleton odhcpd config; maindhcp, leasefile, loglevel.
- **`system` extensions.** `system/timeservers` (`system.timeserver`) enabled/enable_server/server list/use_dhcp; reloads sysntpd.
- **`dropbear/instances` (`dropbear.dropbear`).** Port, PasswordAuth, RootPasswordAuth, RootLogin, BannerFile, Interface, GatewayPorts.
- **`uhttpd` resources.**
  - `uhttpd/instances` (`uhttpd.uhttpd`) per-instance config; listen_http/listen_https/home/cert/key/ucode_prefix etc.
  - `uhttpd/certs` (`uhttpd.cert`) px5g cert generation params; days/bits/commonname/organization/location/state/country.
- **`unbound/server` singleton (`unbound.unbound`).** Recursive DNS server tuning; enabled/listen_port/dhcp_link/dnssec_enabled/recursion/resource/protocol/query_minimize/prefetch.
- **`sqm/queues` (`sqm.queue`).** Per-interface SQM shaping; interface/download/upload/qdisc/script/linklayer/overhead with enum validation.
- **`snmpd` resources.**
  - `snmpd/agents`, `snmpd/com2secs`, `snmpd/groups`, `snmpd/accesses`, and the `snmpd/system` singleton; together they cover the standard SNMPv1/v2c/v3 ACL stack.
- **`lldpd/config` singleton (`lldpd.lldpd`).** Protocol toggles (CDP/FDP/SONMP/EDP/LLDP-MED), lldp_class, mgmt IP, interface list.
- **`prometheus_node_exporter_lua/config` singleton.** listen_ipv6/listen_interface/listen_port plus per-collector booleans for cpu, meminfo, netdev, loadavg, filesystem, diskstats, uname, netstat, stat, vmstat, boottime, entropy, time, hwmon, textfile, thermal_zone, edac.
- **`vnstat` resources.** `vnstat/config` singleton (DatabaseDir/Interface5MinHours/MonthRotate) and `vnstat/interfaces` (per-iface enable).
- **`packages/installed` (apk packages).** CRUD-shaped resource over the on-router apk store. GET lists installed packages, POST installs (`apk add`), DELETE removes (`apk del`). Package names validated against `^[A-Za-z0-9_+.-]+$`. No uci involvement; shells out via `fs.popen` like `default_reload`.
- **`packages/feeds` (apk repositories).** Manages files under `/etc/apk/repositories.d/`. POST writes a new `.list` file with the supplied URL and runs `apk update`; DELETE removes the file and re-runs `apk update`. URL validated as `http(s)://`; feed name validated as `^[A-Za-z0-9_.-]+$`.
- **Scope tree.** New scopes: `network:routes`, `network:rules`, `network:bridge_vlans`, `network:wireguard_peers`, `firewall:forwardings`, `firewall:defaults`, `dhcp:servers`, `dhcp:dnsmasq`, `dhcp:odhcpd`, `system:timeservers`, `dropbear`, `dropbear:instances`, `uhttpd`, `uhttpd:instances`, `uhttpd:certs`, `unbound`, `unbound:server`, `sqm`, `sqm:queues`, `snmpd`, `snmpd:agents`, `snmpd:com2secs`, `snmpd:groups`, `snmpd:accesses`, `snmpd:system`, `lldpd`, `lldpd:config`, `prometheus_node_exporter_lua`, `prometheus_node_exporter_lua:config`, `vnstat`, `vnstat:config`, `vnstat:interfaces`, `packages`, `packages:installed`, `packages:feeds`. Wildcard `*:rw` continues to cover all of them.
- **Raw access composition.** `/raw/<package>/<id>` now consults the curated domain tree for every new section type above (including a `wireguard_*` prefix match for WG peers), so tokens carrying a curated scope but not `raw:rw` still see writes blocked or allowed consistently with the curated equivalent.

### Changed

- **`handler.uc` resource factory now supports dynamic uci types.** New optional hooks on the resource module: `type_predicate(t)`, `create_type(body)`, `id_prefix`. Default behavior is unchanged (a static `type` string still works exactly as in 1.0.x). The wireguard peers resource is the first user.

### Notes

- Generated `openapi.json` grew to ~250 kB describing the expanded surface; the spec carries `info.version: "1.1.0"`.
- Clients pinned to `uapi>=1.0` continue to work. Clients depending on any of the new endpoints should pin `uapi>=1.1`.

## [1.0.1] - 2026-05-30

Packaging fixes for the upgrade path. No API surface change; existing clients see no difference.

### Fixed

- **`apk upgrade uapi` now picks up the new code immediately.** uhttpd-mod-ucode compiles `main.uc` at parent startup and caches the VM; a plain reload does not re-read the script. 1.0.0's postinst only ran the uci-defaults wiring (which self-deletes after first install) and never told uhttpd to restart on upgrade, so operators upgrading from 1.0.0 would keep serving the previous compiled code until they manually `/etc/init.d/uhttpd restart`. 1.0.1's postinst restarts uhttpd unconditionally after the uci-defaults dance.
- **Bootstrap message no longer shown on upgrades.** The "Create a token / Verify reachable / OpenAPI spec at" banner only prints on first install (no tokens defined yet). Upgrades and remove/reinstall (where the conffile-preserved token store survives) suppress it.

## [1.0.0] - 2026-05-29

First stable release. Identical surface and behavior to 1.0.0-rc2; the version bump promotes the release candidate after CI and end-to-end testing confirmed the post-rc1 architectural changes (real-exit-code reload via `fs.popen`, TOCTOU fix, mid-tree scope wildcards, observability knobs, full integration coverage for every curated resource) hold up under real ubus/uci/netifd.

See the [1.0.0-rc1] and [1.0.0-rc2] entries below for the cumulative content shipping in v1.

## [1.0.0-rc2] - 2026-05-29

Major release-candidate iteration driven by an exhaustive code review of rc1 and a follow-on round of architectural hardening. The on-the-wire API contract is unchanged from rc1; the response semantics are now actually honest about what they claim.

### Fixed

- **Reload mechanism (the big one).** rc1 issued daemon reloads via `ubus call <service> reload`, which is fire-and-forget for every non-daemon service on OpenWrt (`firewall`, `dhcp`/`dnsmasq`): rpcd accepts the call, defers the init script, and unconditionally completes the request with `UBUS_STATUS_OK` regardless of the actual exit code. Net effect on rc1: uci writes hit disk, the API returned 200, the audit log said "success", and `fw4` never actually picked up the change until the next reboot. rc2 reloads via `fs.popen("/etc/init.d/<svc> reload")` and inspects the exit code directly. Reload failures now correctly trigger `500 reload_failed_restored` / `reload_failed_unrecovered` and the snapshot-restore recipe runs end-to-end.
- **TOCTOU window in handler.uc closed.** Every CRUD method (replace/patch/remove/adopt + raw equivalents) now loads the target section *inside* the flock callback. rc1 loaded outside, checked, then locked: a competing writer could mutate state between check and lock.
- **Raw create with explicit `id` now refuses to silently overwrite an existing section.** rc1's `POST /raw/<pkg>` with `body.id = <existing>` would clobber the section's type and merge options; rc2 returns `409 conflict` (pre-flight) plus a defense-in-depth recheck under the lock. The supplied id must also match `^[A-Za-z0-9_]+$` or the request gets `422 invalid_format`.
- **Top-level exception handler.** Uncaught throws inside `dispatch()` (commit failure, malformed scope, unexpected ubus error) now return a `500 internal_error` envelope with `X-Request-Id` and emit an `ERROR` audit line plus a `uapi-internal <request_id>` syslog trace. rc1 let them escape as a broken-CGI response with no envelope.
- **Healthz 503 envelope.** Now `{status:"degraded",errors:[...]}` (matching CLAUDE.md). rc1 incorrectly returned the standard error envelope.
- **System resource envelope.** `id` and `managed` are now stamped at the top level (every other curated resource already had them). `reload: ["system", "log"]` declared so `system` PATCH actually reloads the affected daemons. `log_remote` and `urandom_seed` normalized to JSON booleans on read.
- **Wifi PATCH key preservation.** rc1's PATCH on an encrypted `wireless.interfaces` section forced the caller to resend the cleartext passphrase. rc2 carries the key through via a `merge_for_patch` hook so `PATCH {"ssid":"new"}` works without exposing or losing the key.
- **bus wrapper handles ucode-mod-ubus null-return semantics.** ucode's `conn.call()` returns null on error and stashes the message in a separate `ubus.error()` accessor (not a thrown exception). rc1's `try/catch` therefore never fired. rc2's `bus.call` wrapper checks `r == null && ubus.error() != null` and surfaces real errors via `die()`.
- **Lock open-failure surfaces 500.** rc1 collapsed `fs.open("/var/lock/uapi.lock") == null` (infrastructure problem) into `423 locked` (transient contention). rc2 distinguishes them: contention is `423` with `Retry-After`, infrastructure failure is `500 internal_error` with the path.
- **Audit gating.** `ERROR`/`WARN` syslog now scoped to 401/403/5xx (matching CLAUDE.md). `/healthz` excluded from all log categories. Non-auth 4xx (404/405/409/422/423) no longer emit log lines.
- **ucitrack `/etc/init.d/<package>` fallback.** Now implemented (rc1 promised it; the code path was missing). Lets `/raw/` writes against packages without a ucitrack entry still trigger the right service.
- **OpenAPI schema accuracy.** `dhcp.leases` schema now lists `{expires_at,mac,ip,hostname,duid}` instead of a `{id,managed}` stub. `wireless.interfaces` surfaces `key` (writeOnly) and `has_key` (readOnly).
- **CIDR validation.** `999.0.0.0/24` is now rejected; rc1 only checked digit shape.
- **firewall.redirects** ports/IPs are now arrays (matching firewall.rules).
- **PATCH `match` deep-merge generalized.** rc1 hardcoded the `match` key in `handler.make().patch()`; rc2 uses a per-resource `merge_for_patch` hook, eliminating a latent footgun for the next nested-object resource.

### Added

- **Mid-tree scope wildcards.** `firewall:*:ro` permits ro on every firewall subresource but not the bare domain. `*:rules:ro` matches the `rules` subresource of every domain. Exact segments beat wildcards at the same depth.
- **Observability knobs.** `/etc/config/uapi`'s `config logging` section enables `option access '1'` (every request emits an `ACCESS` INFO line) and `option debug '1'` (per-ubus-call trace at `LOG_DEBUG`). Both default off.
- **`/etc/uapi.insecure` marker now leaves an audit trail.** Every request that bypasses TLS via the marker emits a `uapi-insecure-bypass <request_id> <method> <path> status=<n> remote=<addr>` syslog NOTICE.
- **Mutual TLS docs.** `docs/installation.md` covers the `tls_client_cert_file` / `tls_require_client_cert` route for service-account-as-cert auth.
- **`lib/values.uc` shared helpers.** `normalize_bool`, `as_list`, `is_valid_ipv4`, `is_valid_ipv6`, `is_valid_ip`, `is_valid_cidr` - dedupes 9 modules of inline copies (one of which had drifted).
- **Sample syslog output.** `docs/operations.md` includes example lines for every audit category plus the insecure-bypass and internal-error formats.
- **README "Why this approach" section** framing how uapi differs from prior REST-for-OpenWrt attempts.

### Security

- **Service-name regex guard in `default_reload`.** `^[A-Za-z0-9_-]+$` enforced before interpolating into the `/etc/init.d/<svc>` command string. Defense-in-depth against a future ucitrack entry that could otherwise carry shell metacharacters.
- **`validate()` runs inside the flock.** rc1 ran cross-reference checks (e.g. `firewall.rules.match.src_zone` exists) before acquiring the lock; rc2 runs them inside the transaction so a concurrent zone delete cannot race a rule creation.

### Tests

- **17 new integration tests** covering: TLS-required from non-loopback, lock contention (`423 locked` with `Retry-After`), reload-failure rollback (fail-once injection via `/tmp/fw-fail-once`), audit-line emission, observability knobs, top-level exception handler, raw-409 conflict, token-lifecycle + revocation propagation, CRUD for every previously-uncovered curated resource (network.devices, wireless.devices, wireless.interfaces), adoption flow for every CRUD-capable resource.
- **mac80211_hwsim** auto-loaded in the QEMU VM so wireless tests run for real instead of skipping.
- **Conffile preservation** verified across a same-version reinstall in `release_apk_smoke.sh`.
- **Audit-log assertion** in `03_firewall_rules_crud_test.sh` (captures `X-Request-Id`, greps `logread`).
- Unit suite grew from 253 to 270 cases.

### Removed

- 11 dead exports across `lib/` (`errors.STATUS_BY_CODE`/`FIELD_CODES`, `ids.ALPHABET`/`ULID_LEN`, `scope.KNOWN_PATHS`, `transaction.LOCK_PATH`, `ucitrack.FALLBACK`, `values.IPV4_RE`/`IPV6_RE`/`CIDR_RE`/`is_valid_ipv6`).
- Dead helpers `auth.stub_enabled` / `auth.stub_token` (no longer needed after the real auth implementation landed in v1.0.0-rc1).
- Dead `bus.uci_add` (every write path uses `uci_create_section`).

### Docs

- `CLAUDE.md` rewritten "Atomic transaction recipe" to describe the `fs.popen` reload path and the rationale (every ubus-mediated reload is fire-and-forget).
- "Deferred / future work" reorganized into a "v1.1+ roadmap" with explicit reasoning for each item still missing in v1; the items rc2 implemented (TOCTOU fix, mid-tree wildcards, ucitrack init.d fallback, reload-rollback integration test, ACCESS/DEBUG knobs) are gone from the list.
- Process items dropped from the roadmap (feed submission, raw→curated promotion, i18n).

## [1.0.0-rc1] - 2026-05-28

First release candidate. Native HTTP REST API for OpenWrt 25.12+ packaged as a single `.apk`. The on-the-wire API contract (`/api/v2/...`) is what 1.0.0 will ship; the package version stays `rc` until real-world deployments shake out the install path on a variety of router configurations.

### Surface

- Bearer-token auth with hierarchical scopes (`*:rw`/`*:ro`, `<domain>:rw/ro`, `<domain>:<sub>:rw/ro`), deepest-match-wins, raw access requires both raw-tree and domain-tree permission.
- 10 curated resources: `firewall/{rules,zones,redirects}`, `network/{interfaces,devices}`, `wireless/{devices,interfaces}`, `dhcp/{hosts,leases}`, `system`.
- Generic `/raw/<package>/<id>` passthrough for any uci section type uapi does not curate.
- `/healthz` (no auth) probes ubus reachability.
- `/openapi.json` serves the OpenAPI 3.1 spec (no auth).
- Token CLI: `uapi-token create/list/show/revoke`. Cleartext tokens printed exactly once at creation, stored salted-sha256.

### Guarantees

- Atomic writes: per-request global flock (`/var/lock/uapi.lock`), uci snapshot, validate, stage, commit, daemon reload, restore on reload failure.
- Concurrent reads are lock-free and always permitted at the scope level.
- Audit log line per successful write (syslog `daemon.notice`, plain text, parseable by `logread`).
- Stable resource IDs (ULID with one-char type prefix) survive `/etc/config` rewrites; anonymous sections from other tools are surfaced read-only with `managed: false` until explicit `POST .../adopt`.
- v1 API is additive-only: see CLAUDE.md "API versioning policy" for what triggers v2.

### Distribution

- Single `.apk` package built against the OpenWrt 25.12.4 SDK.
- Conffile-marked token store at `/etc/config/uapi` preserved across upgrades and removal.
- uci-defaults install hook wires `uhttpd.main.ucode_prefix` and self-deletes; pre-remove hook unwires it.
- Release-tier CI builds the APK and runs a full install/use/remove smoke test in a fresh QEMU VM.

[Unreleased]: https://github.com/openwrt-iac/uapi/compare/v2.5.0...HEAD
[2.5.0]: https://github.com/openwrt-iac/uapi/compare/v2.4.1...v2.5.0
[2.4.1]: https://github.com/openwrt-iac/uapi/compare/v2.4.0...v2.4.1
[2.4.0]: https://github.com/openwrt-iac/uapi/compare/v2.3.0...v2.4.0
[2.3.0]: https://github.com/openwrt-iac/uapi/compare/v2.2.3...v2.3.0
[2.2.3]: https://github.com/openwrt-iac/uapi/compare/v2.2.2...v2.2.3
[2.2.2]: https://github.com/openwrt-iac/uapi/compare/v2.2.1...v2.2.2
[2.2.1]: https://github.com/openwrt-iac/uapi/compare/v2.2.0...v2.2.1
[2.2.0]: https://github.com/openwrt-iac/uapi/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/openwrt-iac/uapi/compare/v2.0.2...v2.1.0
[2.0.2]: https://github.com/openwrt-iac/uapi/compare/v2.0.1...v2.0.2
[2.0.1]: https://github.com/openwrt-iac/uapi/compare/v2.0.0...v2.0.1
[2.0.0]: https://github.com/openwrt-iac/uapi/compare/v2.0.0-rc4...v2.0.0
[2.0.0-rc4]: https://github.com/openwrt-iac/uapi/compare/v2.0.0-rc3...v2.0.0-rc4
[2.0.0-rc3]: https://github.com/openwrt-iac/uapi/compare/v2.0.0-rc2...v2.0.0-rc3
[2.0.0-rc2]: https://github.com/openwrt-iac/uapi/compare/v2.0.0-rc1...v2.0.0-rc2
[2.0.0-rc1]: https://github.com/openwrt-iac/uapi/compare/v1.2.1...v2.0.0-rc1
[1.2.1]: https://github.com/openwrt-iac/uapi/compare/v1.2.0...v1.2.1
[1.2.0]: https://github.com/openwrt-iac/uapi/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/openwrt-iac/uapi/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/openwrt-iac/uapi/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/openwrt-iac/uapi/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/openwrt-iac/uapi/compare/v1.0.0-rc2...v1.0.0
[1.0.0-rc2]: https://github.com/openwrt-iac/uapi/compare/v1.0.0-rc1...v1.0.0-rc2
[1.0.0-rc1]: https://github.com/openwrt-iac/uapi/releases/tag/v1.0.0-rc1
