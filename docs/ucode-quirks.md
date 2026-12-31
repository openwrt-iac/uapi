# ucode quirks that have bitten this project

A running list of [ucode](https://ucode.mein.io/) and OpenWrt-runtime behaviors
that look like JavaScript but aren't. Each one has cost at least one CI
iteration to debug. Read this before touching ucode in this repo.

ucode is OpenWrt's native scripting language. It powers `uhttpd-mod-ucode`
(which serves uapi) and the build-time `gen_openapi.uc`. Most things work like
JavaScript; the surprises are below.

## Language

### No function hoisting AND no late binding

```ucode
function g() { f(); }     // <- ERROR when called: "left-hand side is not a function"
function f() { ... }
```

`g` captures the still-unset binding for `f` at its own declaration site. Define
helpers BEFORE callers. For mutual recursion, forward-declare with `let A; let
B;` and assign function expressions; `let` bindings are read at call time.

### No `try / finally`, only `try / catch`

Cleanup with the explicit pattern:

```ucode
let caught = null;
try {
    do_work();
} catch (e) {
    caught = e;
}
cleanup_must_run_either_way();
if (caught != null) die(caught);
```

`transaction.uc::transaction()` is the canonical example.

### No destructuring

`let [a, b] = arr;` and `let {x, y} = obj;` do not parse. Write `let a = arr[0];
let b = arr[1];`.

### `die(value)` flattens to string in `e.message`

When caught, `e.message` is a string. Rich exception objects do not survive. Use
return-based error signaling (`{ ok: false, kind: "..." }`) instead of throwing
custom-typed errors.

### Strings are not indexable

`s[i]` does not return a character. Use `substr(s, i, 1)` or `ord(s, i)`.

### Object literal keys must be strings

`{ "200": "OK" }` is fine; `{ 200: "OK" }` is not. Status codes and similar
numeric keys are stringly-typed in this codebase.

### Numeric-looking lookups coerce, but `in` does not

`obj[200]` does find the value stored at `"200"`: bracket access, `exists()` and
`delete` all stringify the key first. The `in` operator does not, so `200 in
obj` is false where `"200" in obj` is true.

### `for (let v in arr)` iterates values, not indices

```ucode
for (let v in [10, 20, 30]) print(v);   // 10 20 30
```

This is the opposite of JS's `for...in`. If you need an index, use a C-style
`for (let i = 0; ...)`.

### `loadfile()` inherits the calling VM's parse mode

`uhttpd-mod-ucode` runs the handler in template mode (`{%`). Loading a
raw-script `.uc` module from inside it needs explicit `loadfile(path, {
raw_mode: true })`. The `load_resource` helper in `src/main.uc` does this for
you.

### `type(null)` returns null, not a string

There is no type name for it: `type(null)` is the null value itself, so `type(x)
== "null"` never matches. Test `x == null` directly.

### `==` coerces, as in JavaScript

`false == ""` and `0 == ""` are true, while `false == null` and `0 == null` are
false. A test for an empty string written `v == ""` therefore also matches
`false` and `0`: in `network.interfaces` it let `sourcefilter: false` pass as an
empty value. Write `v === ""` when `v` can be a boolean or a number.

### `match()` and `json()` stop at the first NUL

`match("rule\u0000 x", /^[!-~]+$/)` returns `[ "rule" ]`: an anchored pattern
checks only the prefix and passes. uci takes C strings and then stores `rule`.
`json()` also cuts an object key at its first NUL, so `{"k\u0000x": 1}` parses
as `{ "k": 1 }`. `main.uc` therefore refuses the NUL escape in the request text
(`values.json_has_nul`) before any handler runs. `replace()` with a regex stops
there too: `replace("AB\u0000 CD", /[[:space:]]/g, "")` returns `AB`. `wg.uc`
relies on it to end a line of a WireGuard config at a NUL byte, as wg does.

### A pattern without the `s` flag matches each line on OpenWrt main

ucode 8a8b4d12a8 ("types: fix regexp `/.../s` flag inversion", 2026-03-20)
swapped the meaning of the `s` flag. Since then, and so on OpenWrt main, a regex
literal or a `regexp()` without `s` compiles with POSIX `REG_NEWLINE`: `^` also
matches after a newline, `$` also matches before one, and `.` and a bracket
expression that starts with `^` match no newline. With `s`, the anchors cover
the whole string and `.` matches a newline. Older builds do the reverse: OpenWrt
25.12 (ucode 2026.01.16), and ucode 0.0.20250529, which Alpine 3.24 ships and
the unit job of CI runs.

On OpenWrt main, `match("abc\nxyz", /^[a-z]+$/)` therefore returns `[ "abc" ]`:
an anchored check of a whole value passes when one line of the value passes. A
value without a newline matches alike on both builds, so `values.whole_match(s,
re)` takes only such a value, and each check of a name, an id, a key or a number
that must hold for the whole value goes through it. `main.uc` also refuses a
newline or a carriage return in the path, in the query and in the headers that
it reads, before any handler runs, and counts the `{` and `[` of a body after it
drops the newlines. The `s` flag is no fix: its meaning depends on the build,
and the unit job runs the older one. To see on a unit host what OpenWrt main
does with `/X/`, run `/X/s`, and the reverse.

### `const` is real

`const X = ...` is parsed and enforced. Top-level data tables in this repo are
mostly `const`.

### `fs` calls return null on failure and do not throw

`fs.rename`, `fs.unlink`, `fs.chmod` and the other `fs` calls report a failure
by returning null and setting `fs.error()`. A `catch` around one never runs: the
error ring and the metrics relied on one to remove the temp file after a failed
rename, and left it behind. Test the return value. `fs.open()` is the exception:
it returns null without setting `fs.error()`, so a failed open has no reason to
report.

### `close()` drops the write error, and `flush()` reports it backwards on the CI image

A small write only fills the stdio buffer, so `write()` answers its full length,
and a file's `close()` ignores the result of `fclose`. Neither reports a write
that the filesystem cannot hold. A `flush()` before the close does, but which
way round depends on the ucode. ucode fixed it on 2025-11-27, and since then a
flush answers `true` when it works and `null` when it fails, with the error in
`fs.error()`. ucode 0.0.20250529, which Alpine 3.24 ships and the unit job of CI
runs, answers `null` from a flush that worked and `true` from one that failed,
measured on `/dev/full`.

uapi therefore checks no `flush()` result. A write that must catch a full
filesystem compares the size of the file on disk with the length of what it
wrote, as `replace_private_file()`, the feed create, the preshared key file, the
idempotency cache and the metrics do, or reads the file back, as the restore
does. Both checks work the same on either ucode, so a unit test runs them
through a real file. `ulimit -f` in a child process, with `SIGXFSZ` ignored,
fails a write to a regular file as a full filesystem does: 0 leaves the file
empty, and 1 cuts it short after one block. Where a module writes a fixed path
that a test cannot write, such as `/var/run/uapi.wg.psk`, the test passes a
stub `fs` to `load_with_fs()` of `tests/harness.uc`. The stub creates the file
in `/tmp` and hands the module a handle on `/dev/full`, as in
`tests/unit/packages_test.uc` and `tests/unit/wg_test.uc`.

## OpenWrt runtime integration

### uhttpd CGI Status header needs a reason phrase

`Status: 200 OK` works; `Status: 200` is silently dropped and the response
defaults to 200. Always include the reason.

### uhttpd-mod-ucode loads handlers in template mode

The entry script must start with `{%` and define `global.handle_request(env)`.
Module-level code runs once at uhttpd startup in the parent VM; each request is
a forked child that inherits that VM via copy-on-write.

### `cursor.get(pkg, sect)` returns the section TYPE, not the dict

To get the option dict, use `cursor.get_all(pkg, sect)`. This codebase wraps the
call in `bus.uci_get` which does the right thing.

### `cursor.export` / `cursor.import` do not exist in ucode-mod-uci

The snapshot/restore mechanism in `transaction.uc` uses file IO on
`/etc/config/<pkg>`: the `uci_export` of `bus.connect()` reads the file, and its
`uci_import` writes a temp file beside the file that the package names and
renames it over that file. libuci writes its temp file in the config directory
instead, and renames it after it releases its flock on the package. If you need
a snapshot somewhere new, use the existing helpers.

### A delta directory passed to `cursor()` does not hide what `uci set` staged

`uci.cursor(null, dir)` makes `dir` the directory that the cursor saves its
changes in, and adds it to libuci's search path for delta files. `/tmp/.uci`
stays in that path, and ucode offers no call that removes it. So a package that
the cursor loads by name, including the load that `get()` or `set()` do on first
use, still carries what a shell staged with `uci set`, and a `commit()` stores
it while `/tmp/.uci` keeps it staged. rpcd clears the list in C. Measured with
libuci 2025.12.02 and ucode 2026.01.16 of the OpenWrt 25.12 SDK.

`cursor.load("/etc/config/<pkg>")` loads the package by its path, and libuci
applies no delta file to it. Later calls find it by its name. Two things change
for such a package: `revert()` answers `Invalid argument`, and `commit()` writes
the copy that the cursor holds instead of reading the file again and replaying
the delta. `bus.uc` replays the writes of a request itself for that reason. A
load by path also skips two checks of a load by name: it takes a name that
starts with a dot, such as libuci's temp file `.firewall.uci-XXXXXX`, and it
ignores an override in `/var/run/uci/<pkg>`.

### `ucode-mod-digest` exports `digest.sha256(s)` directly

It returns the hex digest. There is no separate `sha256_hex`.

### `cursor.set(pkg, name, type)` (three args) creates a named section

Prefer this over `cursor.add` + `cursor.rename` when you want a specific name
from the start. uapi uses ULID-named sections for everything it creates.

### uci writes a section type unquoted

`uci_validate_type` takes any printable ASCII except the space, but the export
writes `config <type>` without quotes. A type with `"`, `#`, `'`, `;` or `\`
therefore commits and reads back as syntax: `config rule#x 's'` re-reads as an
anonymous `rule`, and a quote leaves the package unparseable. Measured on
OpenWrt 25.12.5. `src/raw.uc` refuses these five.

### File-handle locking uses single-char flags

```ucode
fd.lock("x")    // LOCK_EX
fd.lock("s")    // LOCK_SH
fd.lock("n")    // LOCK_NB suffix, combine: "xn" for non-blocking exclusive
fd.lock("u")    // LOCK_UN
```

Returns `true` on success, `null` on `EWOULDBLOCK` (with `fs.error()` set). See
`transaction.uc::_lock_one()`.

An flock belongs to the open file description, and `fs.open` does not set
`O_CLOEXEC` unless the mode carries `e` (`"w+e"`). Without it every child that
`fs.popen` starts holds a copy of the descriptor, and so holds the lock until it
exits. The ucode of the OpenWrt 25.12.5 SDK (2026.01.16) maps `e` to `O_CLOEXEC`
in `uc_fs_open()`. With ucode 0.0.20250529, a child of `fs.popen` lists in
`/proc/self/fd` a descriptor that was opened `w+`, and none that was opened
`w+e`.

### `network.interface.<x>` `renew` re-applies the config the handler already had

netifd gives a proto handler a copy of the interface config taken when the proto
state was attached, and `renew` does not refresh it. A renew issued after a uci
write therefore re-applies what was already running, and returns success. netifd
also tears the interface down and back up for any proto-config change, so
editing a wireguard peer destroys a working tunnel before the new peer list has
been validated. uapi applies wireguard peers with `wg` directly for both
reasons; see `src/lib/wg.uc`.

### Every daemon parses uci booleans differently

Read a boolean the way its owning daemon reads it, or a GET reports the
operator's intent instead of the daemon's behaviour. The sets do not match, and
netifd's is the strict one:

| Reader | true | false | anything else | uapi helper |
|---|---|---|---|---|
| netifd C and odhcpd, via uci's blob converter | `1`, `true` | `0`, `false` | option **dropped**, daemon default applies | `platform_bool` |
| netifd ucode, `parse_bool` in `/lib/netifd/utils.uc` | `1`, `true` | `0`, `false` | undefined, caller default | `platform_bool` |
| fw4, `parse_bool` in `/usr/share/ucode/fw4.uc` | `1`, `on`, `true`, `yes` | `0`, `off`, `false`, `no` | a list too: the **section** is skipped, and a `defaults` section stops the load, read null | `fw_bool` |
| shell init scripts, `get_bool` in `/lib/functions.sh` | those plus `enabled` | those plus `disabled` | caller default | `shell_bool` |
| raw compare, `[ "$x" != "1" ]` | `1` | everything else | there is no else | `strict_bool` |
| numeric test, `[ "$x" -gt 0 ]` | a number above 0, whitespace around it included | `0`, a number below it, and any word, `true` included | there is no else | see below |
| libvalidate `:bool:` via `uci_validate_section` | `1`, `on`, `true`, `yes`, `enabled` | `0`, `off`, `false`, `no`, `disabled` | the same words in another case reach the script **empty**, anything else drops the **section**, see below | `shell_bool`, see below |
| unbound-uci-ext, the `case` of `ip_transparent` in `generator.sh` (v0.2.2) | `1`, `on`, `true`, `yes` | `0`, `off`, `false`, `no` | no `ip-transparent` line, so unbound keeps its `no` | `normalize_bool` with `false` |

So `option auto 'no'` on an interface does not disable autostart: netifd drops
the value and uses its own `true`.

When two daemons read one option with different rows, read true only for a value
that both take as true. `dhcp/odhcpd.maindhcp` goes to odhcpd through the blob
converter and to dnsmasq.init through `[ "$x" -gt 0 ]`, so only `1` reads true,
with `strict_bool`. odhcpd serves DHCPv4 for `true` while dnsmasq does too, and
dnsmasq stops for `2`. odhcpd then keeps the value that it had, because the
converter drops `2` and a reload does not reset `main_dhcpv4`, so it serves only
if it did before. A write that sends the field stores `1` or `0` even when the
read already gives that value (`rewrite_when_named` of the module), so that both
daemons agree.

**Pick the row, do not pick a default.** This table previously said
"`platform_bool`
for netifd-owned fields and `normalize_bool` for the rest", and that "the rest"
produced a bug in roughly forty places at once. Find the reader before
choosing, and cite it in a comment when it is not obvious.

The libvalidate row is now read, not guessed, in ubox `6f78fa4` (2025-10-30, the
25.12.5 SDK). It has two steps. First, `dt_type_bool()` in `validate/validate.c`
checks the value with `strcasecmp` against the ten spellings. A value that fails
makes `validate_data` fail, and the init script then drops the whole section
(`dropbear.init` and `sysntpd` both do this). Second, `bool_to_num()` in
`validate/cli.c` gives the script the value, and it compares with `strcmp`: the
five true spellings give `1`, the five false spellings give `0`, and any other
value
gives an empty string. So `ON` passes the check, and the script receives an
empty
value, not `1`. `shell_bool` takes exactly the ten spellings that give `1` and
`0`.

The uci blob converter is narrower: `uci_attr_to_blob()` in `blob.c` of libuci
`66127cd` (2025-12-02, the 25.12.5 SDK) takes `true`/`1` and `false`/`0` only,
with
`strcmp`. For anything else it adds no attribute, so the option is dropped, not
the
section.

Since v4 (#310), `system.log_remote`, `system/timeservers` and dropbear's flags
read with `shell_bool`, as `dropbear/instances.enable` already did, and so do
the `usteer/config` booleans, which usteer.init reads with `config_get_bool`.
Before, they read with `normalize_bool`, which misses `enabled` and `disabled`.
The v4 announcement in `docs/deprecations.md` cites these two pins as the
evidence.

Writes still emit `"1"` / `"0"`, which every reader above accepts.

A related trap the table cannot catch: an option that is not a boolean at all.
`system.urandom_seed` is the filesystem path the entropy seed is written to, and
`lldpd`'s `lldp_description` is free text. Both were typed boolean, so a write
replaced the operator's value with `"1"`.

### netifd reads integers and lists through the same converter

uci's `blob.c` is also how netifd reads every INT32 and ARRAY option
(`uci_attr_to_blob` and `uci_array_to_blob`), and neither matches the plain
reader:

| Option type | What netifd takes | Example | uapi helper |
|---|---|---|---|
| INT32: interface `metric`, `ip6assign`, `ip6weight` and `mtu`, route `metric` and `mtu`, rule `priority`, `goto`, `tos` and `suppress_prefixlength`, device `mtu`, bridge-vlan `vlan` | `strtol(v, &end, 0)` with nothing left over: hex after `0x`, octal after `0` | `0x10` is 16, `010` is 8, and `16 ` or `08` drop the option | `netifd_int` |
| ARRAY: `ipaddr`, `ip6addr`, `ip6prefix`, `ip6class`, `dns`, device and bridge-vlan `ports` | a list as it is, and a scalar split on spaces and tabs | `option dns '192.0.2.1 192.0.2.2'` is two servers | `as_word_list_or_null` |
| STRING: rule `uidrange`, `ipproto`, `sport` and `dport` | the text as uci holds it, and nothing for a list | `list sport '80'` sets no port | `netifd_string` |
| Routing table: route `table`, rule `lookup` | `system_resolve_rt_table`: a number through `strtoul` base 0 above 0, then `default`, `main`, `local`, then a name in `/etc/iproute2/rt_tables`, whose id column it reads in base 10. netifd drops the route or rule when nothing resolves | `main` is 254, `0` drops the route | `rt_table_id`, which reads 0 for what does not resolve |

The wireless options do not go through blob.c. netifd's ucode side reads them
from uci
itself, and `/lib/netifd/utils.uc` converts an option of type number with `+v`.
That takes
whitespace around the number, `0x`, `0o` and `0b`, a fraction and an exponent.
It reads
`010` as 10, and any other text as NaN. wifi-scripts writes the number into
hostapd's
config, where `atoi()` reads NaN as 0. `ucode_int` reads
`reassociation_deadline` and
`r0_key_lifetime` of `wireless/interfaces` that way.

`as_int` reads decimal only, which is right for a reader that parses base 10 and
wrong for netifd. `netifd_int` reads `""` and a value past int32 as null, where
blob.c gives 0 and a truncated number that differs between 32- and 64-bit
targets.
A proto script that loops `for a in ${addresses}` splits a scalar the same way
as
an ARRAY option. A shell reader that goes through `config_get` also joins a list
with spaces, so it splits a list entry that holds several words, where
`as_word_list_or_null` keeps that entry whole. `config_get_words` reads such a
value as the shell gets it, split at a tab and a newline too, and
`lldpd/config.interface`, `dhcp/hosts.macs` and `dhcp/hosts.tag` use it, where
LuCI's `L.toArray` keeps the entry whole. `config_get` leaves out an empty list
entry, as `append` adds nothing for it. The ucode proto handler of wireguard
reads a peer's `allowed_ips` without `config_get`: it takes a list as its
entries and an option as its words, and joins them with commas for wg, which
cuts the line at `#`, splits it at commas and strips the whitespace, so a list
entry that holds two prefixes and a space is one entry, which wg refuses.
`wg.allowed_ips` reads it that way, and keeps the whitespace in an entry so that
it shows. The routes of `route_allowed_ips` go to each entry, with the length
that ucode's `int()` reads. `config_get_bool` gets a list joined the same way as
`config_get`: read such a value with `config_get` before `shell_bool`.
`config_list_foreach` is the opposite case: it walks the entries of a list and
skips an option, so `dhcp/hosts.match_tag` and the lists of `dhcp/dnsmasq`, such
as `server`, read an option as null.

The reverse also holds: blob.c drops a `list` given to an attribute that is not
an ARRAY, so
6rd, map and 464xlat, which declare `ip6prefix` as a string, lose a listed
value. That is why
uapi writes one `ip6prefix` as a scalar and only several as a list.

blob.c splits an option at spaces and tabs only, and passes a list entry whole,
a
newline included. An option without a word, such as one of spaces, is an empty
ARRAY, which is not the same as no option. odhcpd sets no RA flag for an empty
`ra_flags`, `other-config` for an absent one, and stops at the first word that
is
no flag name, keeping the flags before it, so `dhcp/servers` reads the flags
that
it sets, and `["none"]` when there are none.

busybox `ip` reports an id above 255 in `/etc/iproute2/rt_tables` as "database
tables is corrupted", and `ip route show table 4255` answers "invalid argument",
while netifd resolves such a name normally. A test that reads tables through
`ip`
needs an id of 255 or less.

### busybox ash closes a high descriptor in the calling shell for `cmd N>&-`

With busybox 1.38.0, `cmd >&12 2>&1 12>&- 13>&-` left descriptor 13 closed in
the shell that ran `cmd`, so a later `echo 0 >&13` wrote nothing and reported no
error. With descriptors below 10, or with only 13 closed, it did not. The
busybox of OpenWrt 25.12.5 does the same. `default_reload()` closes the
descriptors with `exec` in a subshell that then runs the script, `(exec 12>&-
13>&-; exec <script> reload) >&12 2>&1`, so that nothing that the calling shell
needs passes through such a redirection.

### Real `ubus` and `uci` modules are `.so` packages

They live in the default `REQUIRE_SEARCH_PATH` ahead of any project paths.
Naming a local lib `ubus.uc` shadows nothing because the `.so` wins. uapi calls
its abstraction `bus.uc` to avoid the collision.

### The ubus module reads a blobmsg u32 as a signed int32

A daemon that sends a field with `blobmsg_add_u32` gives ucode a negative
number from 2^31 up, as `ubus call` prints it. odhcpd sends the iaid of a
DHCPv6 lease and the infinite lifetime 0xffffffff that way, so ucode reads
`-784789893` and `-1`. Mask the value with `& 0xffffffff` before you print it
in hex or compare it with 0xffffffff. A stub reply in a unit test holds the
negative number, as the ubus module gives it.

## When you find a new one

Add it here. The bar is "this would have saved me a CI round-trip if I had seen
it first." The list grows; that's how it pays off.
