// inet_pton parses an octet with base 0, so a zero-padded one is either octal
// or unparseable: firewall4 fails to read 010.0.0.1, falls through to a uci
// network-name lookup, resolves nothing and discards the whole section. Same
// reasoning as the protocol-number spelling in proto_problem.
const IPV4_RE = /^(0|[1-9][0-9]{0,2})(\.(0|[1-9][0-9]{0,2})){3}$/;
const IPV6_GROUP_RE = /^[0-9a-fA-F]{1,4}$/;
const CIDR_RE = /^[0-9]{1,3}(\.[0-9]{1,3}){3}\/[0-9]{1,2}$/;
const MAC_PATTERN = "[0-9A-Fa-f]{2}(:[0-9A-Fa-f]{2}){5}";
const MAC_RE = regexp("^" + MAC_PATTERN + "$");
// A key is 32 bytes, so the last of its 43 base64 characters holds 2 unused bits, and wg refuses a
// key in which they are not zero.
const WG_KEY_PATTERN = "[A-Za-z0-9+/]{42}[AEIMQUYcgkosw048]=";

function normalize_bool(v, default_val) {
	if (v == null) return default_val;
	if (v === true || v === "1" || v === "on" || v === "true" || v === "yes")
		return true;
	if (v === false || v === "0" || v === "off" || v === "false" || v === "no")
		return false;
	return default_val;
}

// netifd converts uci strings to blob booleans through uci's own converter,
// which accepts only "1"/"true" and "0"/"false" and DROPS the option for
// anything else, so the daemon falls back to its own default. Reading such a
// field with normalize_bool reports the operator's intent instead of what
// netifd will do: `option auto 'no'` read back as false while the interface
// autostarts. The default passed here must therefore be the daemon's default,
// not a uapi-chosen one.
//
// Only for fields netifd parses, which is both the C daemon and its ucode side
// (`parse_bool` in /lib/netifd/utils.uc, which governs wireless). Every other
// reader accepts a wider set; see the table in docs/ucode-quirks.md and pick the
// helper from it rather than defaulting to normalize_bool.
function platform_bool(v, default_val) {
	if (v === true || v === "1" || v === "true") return true;
	if (v === false || v === "0" || v === "false") return false;
	return default_val;
}

// `get_bool` in /lib/functions.sh, which every `config_get_bool` in an init
// script or proto handler goes through. Its set is normalize_bool's plus
// `enabled`/`disabled`, and the two extra spellings are the whole reason this
// exists: reading `option disabled 'enabled'` with the narrower helper reports
// the opposite of what the shell will do. A libvalidate `:bool:` reaches its
// script through the same ten spellings: validate_data's bool_to_num turns
// them, and only them, into 1/0.
function shell_bool(v, default_val) {
	if (v === true || v === "1" || v === "on" || v === "true" || v === "yes"
	    || v === "enabled")
		return true;
	if (v === false || v === "0" || v === "off" || v === "false" || v === "no"
	    || v === "disabled")
		return false;
	return default_val;
}

// Options nothing converts, read raw and compared against the literal "1"
// (`[ "$x" != "1" ]`). Everything else, including `true`, is false to that
// reader, so there is no default to pass: absence and `yes` are the same answer.
function strict_bool(v) {
	return v === "1" || v === 1 || v === true;
}

// config_get in /lib/functions.sh gives a script a list option as its items joined by spaces, and
// `append` adds nothing for an empty item.
function config_get(v) {
	return (type(v) == "array") ? join(" ", filter(v, (e) => e !== "")) : v;
}

// The ucode of OpenWrt main (since ucode 8a8b4d12a8) compiles a pattern without the s flag with
// REG_NEWLINE, so ^ and $ match at each line and an anchored pattern judges one line of a value; older
// builds, such as OpenWrt 25.12 and the unit hosts, do the reverse. A value without a newline matches
// alike on both, so a check of a whole value takes only such a value.
function whole_match(s, re) {
	return (type(s) == "string" && index(s, "\n") < 0) ? match(s, re) : null;
}

// A value that reaches a line-oriented config file, a shell argument or a stdin prompt cannot
// carry control characters: one embedded newline turns a single value into two lines. That is
// how a feed URL appended a second, attacker-chosen apk repository which every later install
// trusted and no read path showed, since both parsed one line.
function has_control_chars(s) {
	for (let i = 0; i < length(s); i++) {
		let c = ord(substr(s, i, 1));
		if (c < 32 || c == 127) return true;
	}
	return false;
}

// uci keeps tab, newline and carriage return, but drops a value with any other control byte when
// it replays the commit (uci_validate_text), and the write still answered 200.
const UCI_DROPPED_CTRL_RE = /[\x01-\x08\x0b\x0c\x0e-\x1f]/;

// Returns the path of the first key or string in a request body that uci would drop, or null.
function unstorable_text_path(v, path) {
	if (type(v) == "string")
		return match(v, UCI_DROPPED_CTRL_RE) ? (path ?? "body") : null;
	if (type(v) == "array") {
		for (let i = 0; i < length(v); i++) {
			let bad = unstorable_text_path(v[i], sprintf("%s[%d]", path ?? "body", i));
			if (bad != null) return bad;
		}
	}
	else if (type(v) == "object") {
		for (let k, e in v) {
			let p = (path == null) ? k : path + "." + k;
			let bad = match(k, UCI_DROPPED_CTRL_RE) ? p : unstorable_text_path(e, p);
			if (bad != null) return bad;
		}
	}
	return null;
}

// A NUL ends the C string that uci stores, and match() also stops there, so an anchored pattern
// checks only the prefix: an id "n1\u0000-x" passed /^[A-Za-z0-9_]+$/ and uci stored section n1.
// The check reads the text, because json() cuts an object key at its first NUL. A raw NUL byte
// fails the parse, so the escape is the one form left, led by an odd number of backslashes.
function json_has_nul(text) {
	return match(text, /(^|[^\\])(\\\\)*\\u0000/) != null;
}

// A value bound for dnsmasq's config lands in a one-line directive such as
// `dhcp-host=tag:a,aa:bb:..,10.0.0.5,name`, where each of these is syntax. Measured on dnsmasq
// 2.93: a comma ends the field, and dnsmasq refuses to start when the rest is not a field;
// a double quote opens a string that never closes, and it refuses to start; `#` after
// whitespace turns the rest of the line into a comment; a newline begins a directive of its
// own, so a value can inject any dnsmasq option.
function dnsmasq_value_problem(v) {
	if (trim(v) == "")
		return "must not be blank";
	if (has_control_chars(v) || match(v, /[,"#]/))
		return "must not contain a comma, a double quote, a '#' or a control character: dnsmasq reads each as config syntax, and a newline would add a directive of its own";
	return null;
}

// The same syntax for a value that needs its comma, such as `server` or a dhcp-option. A `#` is a
// comment only after whitespace, so `/#/` and `1.2.3.4#53` stay valid, and so does a `#` at the
// start, because each value follows `=` or `,` on its line.
const DNSMASQ_PLAIN = "[^\"\n\r \t#]#*|[ \t]";
const DNSMASQ_TEXT_RE = "^#*(" + DNSMASQ_PLAIN + ")*$";
// A dhcp-option can quote a string, with backslash escapes, to hold a comma. Neither a `#` nor a
// quote can follow the string: dnsmasq keeps the whitespace state from before the string, and
// reads a quote right after a closing one as text.
const DNSMASQ_STRING = "\"([^\"\\\\\n\r]|\\\\[^\n\r])*\"";
const DNSMASQ_OPTION_RE = sprintf("^#*((%s)?(%s))*(%s)?$", DNSMASQ_STRING, DNSMASQ_PLAIN, DNSMASQ_STRING);
// dnsmasq.init passes each entry of `list dhcp_option` whole, and dnsmasq reads it as one option:
// `3,10.0.0.1 6,10.0.0.1` gives option 3 the address `10.0.0.1 6`, and dnsmasq does not start. A
// text option takes whitespace, as in `15,my domain`, and `15,my 6,domain` is a working domain
// option to dnsmasq. So only a field outside a string that reads as an address counts: digits and
// dots, as an IPv4 address with or without a prefix length, or a bracketed IPv6 address. It counts
// when whitespace follows it and then what starts a dhcp-option value in parse_dhcp_opt() of
// dnsmasq 2.93: a number and its comma, `option:`, `option6:`, or a tag, vendor or encap prefix.
// For a name option dnsmasq starts with such an entry: `15,10.0.0.1 6,x` sends the domain
// `10.0.0.1 6,x`, which no client can use, and telling those options apart would take the option
// table of dnsmasq.
const DNSMASQ_STRINGS = regexp(DNSMASQ_STRING, "g");
const DNSMASQ_ADDRESS_THEN_OPTION = /(^|,)[ \t]*([0-9./]*\.[0-9./]*[0-9]|\[[0-9A-Fa-f:.]*\])[ \t]+([0-9]+[ \t]*,|(option6?|tag|net|set|vendor|encap|vi-encap):)/;

function dnsmasq_option_problem(v) {
	if (!match(replace(v, DNSMASQ_STRINGS, '""'), DNSMASQ_ADDRESS_THEN_OPTION))
		return null;
	return "must hold one option: dnsmasq reads each entry as one option, and here an address is followed by whitespace and the start of another, such as '6,' or 'option:'. Each option needs its own entry";
}

// dnsmasq.init splits the `domain` of a dhcp section into words without quotes, so the shell also
// expands a glob in it to file names.
const DNSMASQ_WORDS_RE = "^#*([^\"\n\r \t#*?[]#*|[ \t])*$";

function as_list(v) {
	if (v == null) return [];
	if (type(v) == "array") return v;
	return [v];
}

// The read-side sibling. uci cannot store an empty list, so an absent key and an empty one are
// the same state, and `[]` distinguished nothing while forcing every list field to be
// non-nullable. Reading absent as `null` is what lets a list carry `x-uapi-clear-on-omit` and
// lets an IaC client model the field as a plain optional.
//
// Separate from as_list rather than a change to it: 14 call sites pass a caller-supplied value
// rather than a uci key, and there `[]` is right because it means the caller sent nothing to
// iterate, not that the device holds nothing.
function as_list_or_null(v) {
	if (v == null) return null;
	if (type(v) == "array") return length(v) > 0 ? v : null;
	return [v];
}

// A daemon that expects a list reads a stored scalar as whitespace-separated words: uci's
// blob.c splits it that way for netifd, and dnsmasq's init script does the same in shell.
function as_word_list_or_null(v) {
	if (v == null) return null;
	if (type(v) == "array") return v;
	let out = [];
	for (let t in split(trim("" + v), /[ \t]+/)) if (t != "") push(out, t);
	return length(out) > 0 ? out : null;
}

// An init script that reads a list with config_get and loops over it unquoted gets the entries
// joined with spaces, split at the shell's IFS, so `list mac 'a b'` is two MACs to it. LuCI shows
// such an entry whole, and uapi reads what the daemon gets.
const SHELL_IFS_RE = regexp("[ \t\n]+");

function config_get_words(v) {
	v = config_get(v);
	if (v == null) return null;
	let out = filter(split("" + v, SHELL_IFS_RE), (t) => t != "");
	return length(out) > 0 ? out : null;
}

// Single-line passthrough validation shared by resources that mirror
// unbound-uci-ext's seam-file generator. The regex pattern uses a literal
// newline in the character class because ucode's regex parser treats `\n`
// inside `[...]` as the two characters `\` and `n`, not as a newline
// escape. The 256-char ceiling
// lives in code below because ucode's regex engine rejects `{m,n}` when
// `n > 255`. MAX_LINE_LEN matches unbound-uci-ext's generator.sh; changing
// here without changing there desyncs validation.
const LINE_RE = "^[^\n]+$";
const MAX_LINE_LEN = 256;

function check_lines(field, value, errs) {
	if (type(value) != "array") return;
	for (let i = 0; i < length(value); i++) {
		if (type(value[i]) == "string" && length(value[i]) > MAX_LINE_LEN)
			push(errs, { field: sprintf("%s[%d]", field, i),
			             code: "invalid_format",
			             message: sprintf("must be 1..%d characters with no newline", MAX_LINE_LEN) });
	}
}

// An init script copies these values onto one line of a daemon config, and uci keeps a
// newline, so a newline adds a directive.
const ONE_LINE_RE = "^[^\n\r]*$";
// The daemon splits its config line on whitespace, so whitespace in one of these values moves
// the next values into other positions.
const ONE_WORD_RE = "^[^ \t\n\r]*$";
// An init script expands these values unquoted, so whitespace adds an argument and *, ? or [
// expands to file names.
const SHELL_WORD_RE = "^[^ \t\n\r*?[]*$";

// uci stores everything as strings; the curated layer wants real numeric
// values for fields declared `type: "integer"`. Returns null on missing or
// non-numeric input to avoid the silent int("abc") = 0 trap.
function as_int(v) {
	if (v == null) return null;
	if (type(v) == "int") return v;
	if (type(v) == "string" && v != "" && whole_match(v, /^-?[0-9]+$/))
		return int(v);
	return null;
}

// uci's blob.c hands a daemon an INT32 option through strtol(v, &end, 0) and drops the option
// when anything is left over: `0x10` is 16, `010` is 8, and `16 ` is nothing at all. It takes ""
// as 0.
function blob_takes_int(v) {
	return type(v) == "string" &&
		(v == "" || match(v, /^[[:space:]]*[+-]?(0[xX][0-9A-Fa-f]+|0[0-7]*|[1-9][0-9]*)$/) != null);
}

// blob.c truncates a value past int32 differently on 32- and 64-bit targets, so it reads null here,
// and so does "".
function netifd_int(v) {
	if (v == "" || !blob_takes_int(v))
		return null;
	let n = int(v, 0);
	return (n < -2147483648 || n > 2147483647) ? null : n;
}

// blob.c hands netifd a STRING option as it is, and skips a list given to it.
function netifd_string(v) {
	return (type(v) == "string") ? v : null;
}

// netifd's ucode side converts a wireless option of type number with `+v` (/lib/netifd/utils.uc):
// it takes whitespace around the number, a 0x, 0o or 0b prefix, a fraction and an exponent, reads
// `010` as 10, and reads any other text, a list included, as NaN. wifi-scripts writes the number
// into hostapd's config as text, and atoi() cuts the fraction and reads NaN as 0.
function ucode_int(v) {
	if (v == null) return null;
	let n = +v;
	if (type(n) == "double") n = int(n);
	return (type(n) == "int") ? n : 0;
}

const RT_TABLE_ALIASES = { default: 253, main: 254, local: 255 };

// netifd resolves a route `table` or a rule `lookup` with system_resolve_rt_table: a number
// through strtoul base 0, then three aliases, then /etc/iproute2/rt_tables, whose reader is only
// called when the first two miss. netifd drops the route when nothing resolves, and table 0 never
// does, so 0 is what this returns for both: null would read as no table at all, and a PUT of that
// read would move the route into the main table.
function rt_table_id(v, read_rt_tables) {
	if (type(v) != "string") return null;
	if (match(v, /^[[:space:]]*[+-]?(0[xX][0-9A-Fa-f]+|0[0-7]*|[1-9][0-9]*)$/)) {
		let n = int(v, 0);
		if (n < 0 && n >= -4294967295) n += 4294967296;
		if (n >= 1 && n <= 4294967295) return n;
	}
	if (exists(RT_TABLE_ALIASES, v)) return RT_TABLE_ALIASES[v];
	for (let line in split(read_rt_tables() ?? "", "\n")) {
		let tok = filter(split(line, /[ \t]+/), (t) => t != "");
		if (length(tok) < 2 || substr(tok[0], 0, 1) == "#" || tok[1] != v) continue;
		let id = match(tok[0], /^[0-9]+/);
		let n = id ? int(id[0]) : 0;
		return (n <= 4294967295) ? n : 0;
	}
	return 0;
}

function is_valid_ipv4(s) {
	if (!whole_match(s, IPV4_RE)) return false;
	for (let part in split(s, ".")) {
		let n = int(part);
		if (n < 0 || n > 255) return false;
	}
	return true;
}

// A character-class check accepted addresses inet_pton rejects, such as
// ':::::', and refused the embedded-IPv4 form '::ffff:192.168.1.1' that it
// parses. Both directions matter: the first reaches the router and discards a
// section, the second rejects an address the box applies. Structural rather
// than a regex because the real grammar is unreadable as one and its
// quantifiers approach the limit ucode's engine accepts.
function is_valid_ipv6(s) {
	if (type(s) != "string" || s == "" || index(s, ":") == -1) return false;

	let halves = split(s, "::");
	if (length(halves) > 2) return false;

	let count = 0;
	for (let i = 0; i < length(halves); i++) {
		if (halves[i] == "") continue;
		let groups = split(halves[i], ":");
		for (let j = 0; j < length(groups); j++) {
			let g = groups[j];
			// The embedded IPv4 form occupies the final 32 bits, so it is only
			// legal as the last group of the whole address.
			if (index(g, ".") != -1) {
				if (i != length(halves) - 1 || j != length(groups) - 1) return false;
				if (!is_valid_ipv4(g)) return false;
				count += 2;
				continue;
			}
			if (!whole_match(g, IPV6_GROUP_RE)) return false;
			count++;
		}
	}

	return (length(halves) == 2) ? (count <= 7) : (count == 8);
}

function is_valid_ip(s) {
	if (type(s) != "string" || s == "") return false;
	if (index(s, ":") != -1) return is_valid_ipv6(s);
	return is_valid_ipv4(s);
}

function is_valid_cidr(s) {
	if (!whole_match(s, CIDR_RE)) return false;
	let parts = split(s, "/");
	if (!is_valid_ipv4(parts[0])) return false;
	let prefix = int(parts[1]);
	return prefix >= 0 && prefix <= 32;
}

// int() reads only the leading digits, so "::/0;id>x;" passed as ::/0, and wg.uc gave that
// string to `ip route` through a shell, which ran `id` as root.
function is_valid_ipv6_cidr(s) {
	if (type(s) != "string") return false;
	let parts = split(s, "/");
	if (length(parts) != 2 || !is_valid_ipv6(parts[0]) || !whole_match(parts[1], /^[0-9]{1,3}$/))
		return false;
	return int(parts[1]) <= 128;
}

// Stock OpenWrt configs ship IPv6 CIDRs in several places
// (mwan3 default_rule_v6's `option dest_ip '::/0'` is the forcing case).
function is_valid_cidr_any(s) {
	return is_valid_cidr(s) || is_valid_ipv6_cidr(s);
}

// Expands an IPv6 address to its full 32 hex digits so two addresses can be
// ordered by plain string comparison, which is all the range check needs. The
// embedded-IPv4 tail has to become two hex groups first: padding it as a group
// would yield '.3.4' and silently misorder the range.
function ipv6_sort_key(s) {
	let dot = index(s, ".");
	if (dot != -1) {
		let cut = 0;
		for (let i = 0; i < dot; i++) if (substr(s, i, 1) == ":") cut = i;
		let v4 = substr(s, cut + 1);
		if (is_valid_ipv4(v4)) {
			let o = split(v4, ".");
			s = substr(s, 0, cut + 1)
			    + sprintf("%02x%02x:%02x%02x", int(o[0]), int(o[1]), int(o[2]), int(o[3]));
		}
	}

	let head = s, tail = "";
	let dbl = index(s, "::");
	if (dbl != -1) {
		head = substr(s, 0, dbl);
		tail = substr(s, dbl + 2);
	}
	let parts = [];
	for (let g in split(head, ":")) if (g != "") push(parts, g);
	let tailp = [];
	for (let g in split(tail, ":")) if (g != "") push(tailp, g);
	while (length(parts) + length(tailp) < 8) push(parts, "0");
	for (let g in tailp) push(parts, g);
	let out = "";
	for (let g in parts) out += substr("0000" + lc(g), -4);
	return out;
}

function ipv4_to_int(s) {
	let parts = split(s, ".");
	let n = 0;
	for (let p in parts) n = (n * 256) + int(p);
	return n;
}

function ipv4_in_cidr(addr, cidr) {
	if (!is_valid_ipv4(addr) || !is_valid_cidr(cidr)) return false;
	let parts = split(cidr, "/");
	let net = ipv4_to_int(parts[0]);
	let prefix = int(parts[1]);
	if (prefix == 0) return true;
	let mask = (-1 << (32 - prefix)) & 0xFFFFFFFF;
	return (ipv4_to_int(addr) & mask) == (net & mask);
}

// Expand to eight 16-bit words so a prefix comparison has something fixed-width to work on.
// Returns null for anything is_valid_ipv6 rejects, so callers get one failure mode.
function ipv6_words(s) {
	if (!is_valid_ipv6(s)) return null;
	let halves = split(s, "::");
	let sides = [];
	for (let h in halves) {
		let out = [];
		if (h != "") {
			for (let g in split(h, ":")) {
				// The embedded IPv4 tail occupies the last two words.
				if (index(g, ".") != -1) {
					let o = split(g, ".");
					push(out, (int(o[0]) * 256) + int(o[1]));
					push(out, (int(o[2]) * 256) + int(o[3]));
					continue;
				}
				push(out, hex(g));
			}
		}
		push(sides, out);
	}
	let head = sides[0];
	let tail = (length(sides) > 1) ? sides[1] : [];
	let words = [ ...head ];
	if (length(sides) > 1)
		for (let i = length(head) + length(tail); i < 8; i++) push(words, 0);
	for (let w in tail) push(words, w);
	return (length(words) == 8) ? words : null;
}

function ipv6_in_cidr(addr, cidr) {
	if (!is_valid_ipv6_cidr(cidr)) return false;
	let parts = split(cidr, "/");
	let a = ipv6_words(addr), n = ipv6_words(parts[0]);
	if (a == null || n == null) return false;
	let prefix = int(parts[1]);
	for (let i = 0; i < 8; i++) {
		let bits = prefix - (i * 16);
		if (bits <= 0) break;
		let mask = (bits >= 16) ? 0xFFFF : ((0xFFFF << (16 - bits)) & 0xFFFF);
		if ((a[i] & mask) != (n[i] & mask)) return false;
	}
	return true;
}

// Strips IPv4-mapped-in-IPv6 prefix when a sockaddr_in6 produced ::ffff:1.2.3.4.
function normalize_addr(addr) {
	if (type(addr) != "string") return null;
	if (substr(addr, 0, 7) == "::ffff:") return substr(addr, 7);
	return addr;
}

// Matches a caller against an allowlist of either family. Both matchers are tried rather than
// dispatching on the caller's family, because each rejects an address of the other family
// outright, so a v6 caller cannot be admitted by `0.0.0.0/0` and a v4 caller cannot be admitted
// by `::/0`. A mixed list therefore allows both families instead of rejecting either.
//
// The address is normalized first, so a v4-mapped v6 peer is tested against the v4 entries:
// uhttpd binds 0.0.0.0 and [::] separately and a v4 peer arrives as a plain dotted quad, but a
// proxy or a differently built server can still hand over ::ffff:a.b.c.d.
function addr_in_any_cidr(addr, cidr_list) {
	let a = normalize_addr(addr);
	if (a == null) return false;
	if (type(cidr_list) != "array") return false;
	for (let c in cidr_list) {
		if (ipv4_in_cidr(a, c) || ipv6_in_cidr(a, c)) return true;
	}
	return false;
}

// Byte-XOR-accumulate compare; runtime depends on the shorter length only,
// not on where the first mismatching byte sits. Length difference folds into
// the accumulator so unequal-length inputs always differ. Required for
// closing the timing channel in auth's hash compare (see docs/security.md).
function constant_time_equals(a, b) {
	if (type(a) != "string" || type(b) != "string") return false;
	let la = length(a), lb = length(b);
	let n = (la < lb) ? la : lb;
	let acc = la ^ lb;
	for (let i = 0; i < n; i++)
		acc |= ord(substr(a, i, 1)) ^ ord(substr(b, i, 1));
	return acc == 0;
}

// firewall4 accepts a mark as value[/mask] in decimal or 0x-prefixed hex, and
// lets match options negate with a leading '!', which LuCI writes with a space
// after it too. Shared by every resource that exposes a mark, so the accepted
// syntax cannot drift between them.
const MARK_VALUE = '(0[xX][0-9a-fA-F]{1,8}|[0-9]{1,10})';
const MARK_RE = '^' + MARK_VALUE + '(/' + MARK_VALUE + ')?$';
const MARK_MATCH_RE = '^(![ \t]*)?' + MARK_VALUE + '(/' + MARK_VALUE + ')?$';
const MARK_MAX = 0xFFFFFFFF;

// The pattern constrains digit count, not magnitude: a 10-digit decimal still
// overflows 32 bits, and a 2-digit DSCP still exceeds 63. Components that are
// not numeric (symbolic DSCP names like EF) coerce to NaN and are ignored.
function masked_value_exceeds(v, max) {
	if (type(v) != "string" || v == "") return false;
	for (let part in split(replace(v, /^!/, ""), "/")) {
		let n = +part;
		if (n != n) continue;
		if (n < 0 || n > max) return true;
	}
	return false;
}

// nft caps a comment at 128 bytes and fw4 prefixes every one with "!fw4: ",
// and it caps an interface name at 15. Exceeding either makes nft reject the
// entire ruleset, so these are hard limits rather than style preferences.
const NAME_MAX = 122;
const DEVICE_MAX = 15;

// firewall4 resolves a protocol name or number and firewall4 then renders it
// verbatim as `meta l4proto <token>`. nft resolves that against its OWN built-in
// table, which is narrower than /etc/protocols: ipcomp, l2tp and vrrp all exist
// in /etc/protocols yet nft answers "Could not resolve protocol name", and since
// `nft -f` is atomic one such token rejects the ENTIRE ruleset rather than one
// section. Protocol numbers stop at 255. fw4 lowercases the value and treats
// '*' as a wildcard, so both are accepted here.
const PROTO_NAMES = {
	"tcp": true, "udp": true, "tcpudp": true, "icmp": true, "icmpv6": true,
	"ipv6-icmp": true, "esp": true, "ah": true, "igmp": true, "gre": true,
	"sctp": true, "dccp": true, "udplite": true, "ipip": true, "ipv6": true,
	"ipv6-route": true, "ipv6-frag": true, "ipv6-nonxt": true, "ipv6-opts": true,
	"ospf": true, "pim": true, "rsvp": true, "ipencap": true,
	"any": true, "all": true, "*": true,
};
const PROTO_MAX = 255;

// Shape only, so the spec documents the field; the authoritative check is
// proto_problem, which fw4's case-insensitivity makes awkward to express as a
// pattern (ucode's regex engine has no inline-flag support).
const PROTO_RE = '^!?[A-Za-z0-9*][A-Za-z0-9-]{0,31}$';

function proto_problem(v) {
	if (type(v) != "string") return null;
	// fw4 parses a leading '!' and then drops the invert flag when rendering, so
	// a negated protocol silently becomes a rule matching exactly that protocol.
	if (substr(v, 0, 1) == "!")
		return { code: "invalid_format",
		         message: "firewall4 cannot express a negated protocol" };
	let s = lc(v);
	if (s == "") return { code: "invalid_format", message: "must not be empty" };
	if (PROTO_NAMES[s]) return null;
	// nft parses a protocol number with base 0, so a leading zero means octal:
	// 08 and 09 are unresolvable and fail the whole ruleset, while 017 quietly
	// becomes 15. Only a canonical decimal spelling is safe.
	if (match(s, /^(0|[1-9][0-9]{0,2})$/)) {
		if (+s <= PROTO_MAX) return null;
		return { code: "out_of_range",
		         message: sprintf("protocol number must not exceed %d", PROTO_MAX) };
	}
	return { code: "invalid_format",
	         message: "must be a protocol name nftables can resolve, or a number 0-255" };
}

// firewall4 parses a port as a single number or a min-max / min:max range,
// each endpoint within 0..65535 and the range ordered; match options may be
// negated with a leading '!', target options such as snat_port may not. Shared
// so the three firewall resources cannot drift from what the router accepts.
const PORT_RE = '^[0-9]{1,5}([-:][0-9]{1,5})?$';
const PORT_MATCH_RE = '^([ \t]*![ \t]*)?[0-9]{1,5}([-:][0-9]{1,5})?$';
const PORT_MAX = 65535;
const PORT_CRE = regexp(PORT_RE);
const PORT_MATCH_CRE = regexp(PORT_MATCH_RE);

// A port fw4 cannot parse makes it discard the whole section, so passing one
// through would be a silent no-op.
function port_problem(v, allow_invert) {
	if (type(v) != "string") return null;
	if (v == "") return { code: "invalid_format", message: "must not be empty" };

	if (!match(v, allow_invert ? PORT_MATCH_CRE : PORT_CRE))
		return { code: "invalid_format",
		         message: allow_invert
		             ? "must be a port or port range (e.g. 80, 1000-2000, 1000:2000), optionally negated with a leading '!'"
		             : "must be a port or port range (e.g. 80, 1000-2000, 1000:2000)" };

	let bounds = [];
	for (let part in split(replace(v, /^[ \t]*![ \t]*/, ""), /[-:]/)) push(bounds, +part);
	for (let n in bounds) {
		if (n > PORT_MAX)
			return { code: "out_of_range",
			         message: sprintf("port %d exceeds the maximum of %d", n, PORT_MAX) };
	}
	if (length(bounds) == 2 && bounds[0] > bounds[1])
		return { code: "out_of_range", message: "port range start must not exceed its end" };

	return null;
}

// firewall4 types its address options as `network`, resolving a host address,
// addr/prefixlen, addr/netmask, an addr-addr range, or a uci network name, any
// of them optionally negated. Validating these as bare IPv4 rejects working
// configuration; accepting anything lets a typo reach the router, where fw4
// discards the whole section. So check only the forms we can tell apart: a
// value that looks like an address is validated as one, and a bare word is
// left for fw4 to resolve as a network name.
function address_problem(v) {
	let bad = { code: "invalid_format",
	            message: "must be an address, a prefix, an address range, or a uci network name" };

	if (type(v) != "string") return null;
	if (v == "") return bad;

	let s = replace(v, /^!/, "");
	if (s == "") return bad;

	if (index(s, ".") == -1 && index(s, ":") == -1 && index(s, "/") == -1)
		return match(s, /^[A-Za-z0-9][A-Za-z0-9_-]*$/) ? null : bad;

	// fw4's parse_subnet splits on '/' first, so a mask may not appear inside a
	// range, and a range has exactly two endpoints of the same family.
	let ends = split(s, "-");
	if (length(ends) > 2) return bad;
	if (length(ends) == 2) {
		for (let e in ends) if (!is_valid_ip(e)) return bad;
		if (is_valid_ipv4(ends[0]) != is_valid_ipv4(ends[1])) return bad;
		// nft rejects a descending range with "Range negative size", and because
		// nft -f is atomic that takes the whole ruleset with it. Both families
		// behave the same way, so compare v6 as an expanded hex string rather
		// than checking only the v4 case.
		let lo = ends[0], hi = ends[1];
		let descending = is_valid_ipv4(lo)
			? (ipv4_to_int(lo) > ipv4_to_int(hi))
			: (ipv6_sort_key(lo) > ipv6_sort_key(hi));
		if (descending)
			return { code: "out_of_range",
			         message: "address range start must not exceed its end" };
		return null;
	}

	if (is_valid_ip(s) || is_valid_cidr_any(s)) return null;

	// addr/netmask, which fw4 accepts alongside addr/prefixlen
	let seg = split(s, "/");
	if (length(seg) == 2 && is_valid_ip(seg[0]) && is_valid_ip(seg[1])
	    && is_valid_ipv4(seg[0]) == is_valid_ipv4(seg[1]))
		return null;
	return bad;
}

// firewall4 supports a non-contiguous mask on a MATCH address, rendering it as
// `saddr & <mask> == <addr>`, but discards the section outright when one
// appears in an address it has to rewrite to: a DNAT dest_ip, an SNAT src_dip,
// or snat_ip. Mirrors fw4's to_bits returning -1. A prefix length cannot be
// non-contiguous, so only the addr/netmask form is examined.
function has_noncontiguous_mask(v) {
	if (type(v) != "string") return false;

	let seg = split(replace(v, /^!/, ""), "/");
	if (length(seg) != 2) return false;

	let hex;
	if (is_valid_ipv4(seg[1])) {
		hex = "";
		for (let o in split(seg[1], ".")) hex += sprintf("%02x", int(o));
	}
	else if (is_valid_ipv6(seg[1])) hex = ipv6_sort_key(seg[1]);
	else return false;

	let seen_zero = false;
	for (let i = 0; i < length(hex); i++) {
		let n = index("0123456789abcdef", substr(hex, i, 1));
		for (let b = 3; b >= 0; b--) {
			if ((n >> b) & 1) {
				if (seen_zero) return true;
			}
			else seen_zero = true;
		}
	}
	return false;
}

// firewall4 wires src_port and dest_port into a rule only inside its
// `case "tcp": case "udp":` branch, so a port beside any other protocol is
// dropped and the rule is still emitted, matching the whole protocol instead of
// the port asked for. That is a widening rather than a no-op, which is why it
// has to fail validation. `config nat` is the one place a lone wildcard is
// safe: ensure_tcpudp rewrites it to tcp+udp before the ports are read.
const TCPUDP = { "tcp": true, "6": true, "udp": true, "17": true, "tcpudp": true };
const PROTO_WILDCARD = { "any": true, "all": true, "*": true };

function port_proto_conflict(protos, wildcard_rewrites) {
	if (length(protos) == 0) return false;

	let all_tcpudp = true, all_wildcard = true;
	for (let p in protos) {
		let lp = (type(p) == "string") ? lc(p) : null;
		if (lp == null || !TCPUDP[lp]) all_tcpudp = false;
		if (lp == null || !PROTO_WILDCARD[lp]) all_wildcard = false;
	}

	return !(all_tcpudp || (wildcard_rewrites && all_wildcard));
}

// uci cannot store an empty option value, so a field set to "" is a field the daemon
// will never see: absent and empty are the same condition, and every resource spelled
// that out per field. Pushing rather than returning a problem, unlike the value helpers
// above, because the answer is about a field's absence and there is nothing to inspect.
function require_present(errs, obj, field, wire_name) {
	let v = obj[field];
	if (v != null && v != "") return true;
	push(errs, { field: wire_name ?? field, code: "required", message: "is required" });
	return false;
}

// One walk instead of twelve. Resources each had their own uci_foreach to answer "does a
// section with this name exist", differing only in which key identifies it (`.name` for
// the section name, an option name where the daemon keys on a value) and whether a second
// option has to match. Returns a set so a caller checking several values walks once.
function section_index(conn, pkg, sec_type, key, filter) {
	let out = {};
	// Callers reach validate() with a null conn from the unit suite, and several of the
	// walks this replaces carried their own guard for it.
	if (conn == null) return out;
	conn.uci_foreach(pkg, sec_type, function(s) {
		if (filter != null && !filter(s)) return;
		let k = s[key];
		if (k != null && k != "") out[k] = true;
	});
	return out;
}

// fw4's parse_enum: a choice in any case, or a prefix of one, which picks the first choice that it
// starts, so a stored `accept` or `acc` is ACCEPT. A value that names no choice reads as it is, and
// the schema refuses it, as fw4 skips the section.
function fw_enum(v, choices) {
	if (type(v) != "string" || v == "") return v;
	for (let c in choices)
		if (lc(substr(c, 0, length(v))) == lc(v)) return c;
	return v;
}

// fw4's parse_opt gives its default to an unset bool, and refuses a list or a value that parse_bool
// refuses, which skips the section, so such a value reads null and not the default. toUci gives a
// null of such a field as [], or a PATCH of null would keep the value: the handler removes only an
// option that the toUci of the read gives.
function fw_bool(v, default_val) {
	return (v == null) ? default_val : normalize_bool(v, null);
}

const FW_BOOL_REFUSED = "A stored list, or a value other than 1, on, true, yes, 0, off, false or no, reads null and is an error of the section, because fw4 then skips the section. A write of the field replaces such a value, and a null removes it.";

function string_or_null(v) {
	return (type(v) == "string") ? v : null;
}

// fw4's parse_int is `+val`. It uses the result as whole numbers, so the fraction of 1.5 does not count.
function fw_int(v) {
	let n = (type(v) == "string") ? int(+v) : null;
	return (type(n) == "int") ? n : null;
}

// The read gives null for a value that fw4 refuses, which the schema takes, so this judges each such
// option as uci holds it. A PATCH keeps an option that the request does not name, and the sweep
// judges what uci holds, where a PUT removes each option that it leaves out.
function fw_refused_options(errs, conn, id, delta, partial, opts, refuses, hint, prefix) {
	if (conn == null || id == null || partial === false) return;
	let stored = conn.uci_get("firewall", id) ?? {};
	for (let opt in opts)
		if (stored[opt] != null && refuses(stored[opt]) && !exists(delta ?? {}, opt))
			push(errs, { field: (prefix ?? "") + opt, code: "invalid_format", live: true,
			             message: "holds a value that fw4 refuses, so fw4 skips the section: send " + hint });
}

function fw_refused_bools(errs, conn, id, delta, partial, opts) {
	fw_refused_options(errs, conn, id, delta, partial, opts,
	                   (v) => normalize_bool(v, null) == null, "true, false or null");
}

// fw4's parse_target, in its order of choices. fw4 applies its default target, with a warning, to a
// redirect or a nat rule whose target parses as another one.
const FW_TARGETS = [ "ACCEPT", "REJECT", "DROP", "NOTRACK", "HELPER", "MARK", "DSCP", "DNAT", "SNAT",
                     "MASQUERADE", "NPT" ];
function fw_target(v, allowed, fallback) {
	let t = fw_enum(v, FW_TARGETS);
	if (index(FW_TARGETS, t) < 0 || allowed == null || index(allowed, t) >= 0) return t;
	return fallback;
}

// musl's getprotobyname compares a name against this built-in table, case-sensitively.
const MUSL_PROTOCOLS = [ "ip", "icmp", "igmp", "ggp", "ipencap", "st", "tcp", "egp", "pup", "udp", "hmp",
                         "xns-idp", "rdp", "iso-tp4", "xtp", "ddp", "idpr-cmtp", "ipv6", "ipv6-route",
                         "ipv6-frag", "idrp", "rsvp", "gre", "esp", "ah", "skip", "ipv6-icmp", "ipv6-nonxt",
                         "ipv6-opts", "rspf", "vmtp", "ospf", "ipip", "encap", "pim", "raw" ];

// fw4's parse_family.
function fw_family(v) {
	if (type(v) != "string") return v;
	if (v == "any" || v == "all" || v == "*") return "any";
	if (v == "inet" || index(v, "4") >= 0) return "ipv4";
	if (index(v, "6") >= 0) return "ipv6";
	return v;
}

function fw_enum_family(v) {
	let f = fw_family(v);
	return (f == "any" || f == "ipv4" || f == "ipv6") ? f : null;
}

const UNIT_NSECS = { second: 1000000000, minute: 60000000000, hour: 3600000000000, day: 86400000000000 };
const RATE_UNITS = keys(UNIT_NSECS);
const U64_MAX = 18446744073709551615;

// fw4's parse_limit: a rate, then a unit or a prefix of one, after a `!`. fw4 applies a rate without a
// unit per second. Its `+m[1]` is a uint64 that stops at 18446744073709551615, where int() gives NaN
// from 2^63 on.
function fw_limit(v) {
	let m = (type(v) == "string") ? match(trim(replace(v, /^[ \t]*!/, "")), /^([0-9]+)(\/([a-z]+))?$/) : null;
	if (m == null) return null;
	let unit = (m[3] == null) ? "second" : filter(RATE_UNITS, (u) => substr(u, 0, length(m[3])) == m[3])[0];
	return (unit != null) ? { rate: +m[1], unit: unit } : null;
}

// nft_limit_init refuses a packet limit with -EOVERFLOW when rate + burst, or the nanoseconds of the
// unit divided by the rate, times the burst, overflows a u64. fw4 writes no burst for a 0, and nft
// then applies 5.
function nft_overflows(limit, burst) {
	let b = (burst == 0) ? 5 : burst;
	let tmp = UNIT_NSECS[limit.unit] / limit.rate;
	return limit.rate > U64_MAX - b || (tmp > 0 && b > U64_MAX / tmp);
}

// fw4's parse_int is `+val`, and its templates print the number into `burst <n> packets`, which nft
// takes only as an integer: `0x10` and `1e3` are 16 and 1000, and `16.5` stops the load.
function fw_burst(v) {
	let n = (type(v) == "string") ? "" + (+v) : "";
	let burst = match(n, /^-?[0-9]+$/) ? int(n) : null;
	// int() gives NaN past int64.
	return (burst == burst) ? burst : null;
}

// fw4 prints the rate into the ruleset, and nft refuses all of it for a rate of 0. That happens only
// when fw4 renders the section, so a stored value that it does not render blocks no other write.
function fw_limit_errors(errs, field, v, burst, rendered) {
	if (type(v) != "string" || v == "") return;
	let limit = fw_limit(v);
	if (limit == null)
		push(errs, { field, code: "invalid_format",
		             message: "must be a rate with an optional unit of second, minute, hour or day, such as 10/minute: fw4 skips the section otherwise" });
	else if (rendered && limit.rate == 0)
		push(errs, { field, code: "out_of_range", message: "is a rate of 0, which nft refuses, so fw4 would apply no ruleset" });
	else if (rendered && nft_overflows(limit, burst))
		push(errs, { field, code: "out_of_range",
		             message: "overflows 64 bits in the kernel with the burst, so nft refuses it and fw4 would apply no ruleset" });
}

const LIMIT_FORM = "a rate with an optional unit of second, minute, hour or day, such as `10/minute`. A rate without a unit is per second. A stored list reads null and is an error, because fw4 then skips the section.";

function match_limit_from_uci(section) {
	return { limit: string_or_null(section.limit), limit_burst: fw_burst(section.limit_burst) };
}

function match_limit_to_uci(json) {
	return {
		limit: (type(json.limit) == "string" && json.limit != "") ? json.limit : [],
		limit_burst: (json.limit_burst != null) ? "" + json.limit_burst : [],
	};
}

function match_limit_errors(errs, json, conn, id, delta, partial) {
	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	let limited = type(json.limit) == "string" && json.limit != "" && json.enabled !== false;
	let burst = json.limit_burst ?? 0;
	fw_refused_options(errs, conn, id, delta, partial, [ "limit" ], (v) => type(v) != "string", "a string or null");
	fw_refused_options(errs, conn, id, delta, partial, [ "limit_burst" ],
	                   (v) => +v != +v || (limited && fw_burst(v) == null), "an integer or null");
	if (limited && burst < 0)
		push(errs, { field: "limit_burst", code: "out_of_range",
		             message: "is negative, which nft refuses, so fw4 would apply no ruleset" });
	else
		fw_limit_errors(errs, "limit", json.limit, burst, limited || stored?.limit !== json.limit);
}

function match_limit_schema(section) {
	return {
		limit: { type: ["string", "null"], "x-uapi-clear-on-omit": true,
		         description: sprintf("How many packets this %s matches at most, %s A leading '!' matches only the packets above the rate. The packets that it does not match go on to the next rules.", section, LIMIT_FORM) },
		limit_burst: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 4294967295 },
		               description: "How many packets above `limit` match in a burst. Unset or 0, nft applies 5. It has no effect without `limit`. A read gives the number as fw4 parses it, so `0x10` reads 16. A stored value that is no integer reads null, and it is an error where it stops fw4 or nft." },
	};
}

// fw4 prints `log` into the ruleset, and nft refuses to load any of it for a prefix over 127 bytes, or
// with a `$` that no digit follows, which starts a variable there. That happens only when fw4 renders
// the section, so a stored value that it does not render blocks no other write.
const LOG_PREFIX_MAX = 127;

function fw_log_errors(errs, json, conn, id) {
	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	let moved = (opt) => stored == null || stored[opt] !== json[opt];
	let named = normalize_bool(json.log, null);
	let logs = type(json.log) == "string" && json.log != "" && named !== false;
	let rendered = logs && json.enabled !== false;
	if (logs && (rendered || moved("log"))) {
		if (named) {
			if (match(json.name ?? "", /\$([^0-9]|$)/))
				push(errs, { field: "name", code: "conflict",
				             message: "holds a `$`, which nft reads as a variable in the log prefix that `log` makes of the name, so fw4 would apply no ruleset" });
		}
		else if (match(json.log, /\$([^0-9]|$)/))
			push(errs, { field: "log", code: "invalid_format",
			             message: "holds a `$`, which nft reads as a variable, so fw4 would apply no ruleset" });
		else if (length(json.log) > LOG_PREFIX_MAX)
			push(errs, { field: "log", code: "out_of_range",
			             message: sprintf("must be at most %d bytes, the limit of nft for a log prefix: fw4 would apply no ruleset", LOG_PREFIX_MAX) });
	}
	fw_limit_errors(errs, "log_limit", json.log_limit, 0, rendered || moved("log_limit"));
}

function log_schema(section, off) {
	return { type: ["string", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { maxLength: LOG_PREFIX_MAX },
	         description: sprintf("Log the packets that this %s matches, as a string. `1`, `on`, `true` or `yes` log with the name of the %s as the prefix, and LuCI writes `1`. `0`, `off`, `false` or `no` do not log%s. Any other value is the prefix itself, of at most %d bytes and without a `$`, except before a digit, because nft would refuse the whole ruleset. A stored list reads null and is an error, because fw4 then skips the section.", section, section, off ?? "", LOG_PREFIX_MAX) };
}

function log_limit_schema(section) {
	return { type: ["string", "null"], "x-uapi-clear-on-omit": true,
	         description: sprintf("The most log messages of this %s, %s Unset, fw4 applies the `log_limit` of its zone, if there is one. It has no effect without `log`.", section, LIMIT_FORM) };
}

// The schedule of a rule, a redirect or a nat section, which fw4 reads alike in the three. `monthdays` is
// not here: fw4 does not support it, and skips a section that has it, except a rule that drops or rejects.
const WEEKDAYS = [ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" ];
const DAY_NAMES = [ "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" ];
const SCHEDULE_DATES = [ "start_date", "stop_date" ];
const SCHEDULE_TIMES = [ "start_time", "stop_time" ];

// fw4's parse_weekdays: names or prefixes of names in any case, after a `!` that negates them all. null
// for what fw4 refuses, and for the seven days negated, which match no day and which no list of days says.
function fw_weekdays(v) {
	if (type(v) != "string") return null;
	let words = replace(v, /^[ \t]*!/, "");
	let days = [];
	for (let w in split(trim(words), /[ \t]+/)) {
		let day = filter(DAY_NAMES, (d) => w != "" && substr(d, 0, length(w)) == lc(w))[0];
		if (day == null) return null;
		push(days, WEEKDAYS[index(DAY_NAMES, day)]);
	}
	if (words != v) days = filter(WEEKDAYS, (d) => index(days, d) < 0);
	return (length(days) > 0) ? days : null;
}

function fw_time(v) {
	let t = whole_match(v, /^([0-9]{1,2})(:([0-9]{1,2})(:([0-9]{1,2}))?)?$/);
	return (t && +t[1] <= 23 && +(t[3] ?? 0) <= 59 && +(t[5] ?? 0) <= 59)
		? { hour: +t[1], min: +(t[3] ?? 0), sec: +(t[5] ?? 0) } : null;
}

function fw_date(v) {
	let d = whole_match(v, /^([0-9]{4})(-([0-9]{1,2})(-([0-9]{1,2})(T([0-9:]+))?)?)?$/);
	let time = d ? fw_time(d[7] ?? "0") : null;
	return (time && +d[1] >= 1970 && +d[1] <= 2038 && +(d[3] ?? 0) <= 12 && +(d[5] ?? 0) <= 31)
		? timegm({ year: +d[1], mon: +(d[3] ?? 0) || 1, mday: +(d[5] ?? 0) || 1, ...time }) : null;
}

function schedule_from_uci(section) {
	let out = {};
	for (let opt in [ ...SCHEDULE_DATES, ...SCHEDULE_TIMES ]) out[opt] = string_or_null(section[opt]);
	out.weekdays = fw_weekdays(section.weekdays);
	out.utc_time = fw_bool(section.utc_time, false);
	return out;
}

function schedule_to_uci(m) {
	let out = {};
	for (let opt in [ ...SCHEDULE_DATES, ...SCHEDULE_TIMES ])
		out[opt] = (type(m[opt]) == "string" && m[opt] != "") ? m[opt] : [];
	// fw4 skips a section with a list here, so the days are one option, as LuCI writes them.
	out.weekdays = (type(m.weekdays) == "array" && length(m.weekdays) > 0) ? join(" ", m.weekdays) : [];
	out.utc_time = (m.utc_time != null) ? (m.utc_time ? "1" : "0") : [];
	return out;
}

function schedule_errors(errs, json, conn, id, delta, partial) {
	let refused = (opts, refuses, hint) =>
		fw_refused_options(errs, conn, id, delta?.match, partial, opts, refuses, hint, "match.");
	refused([ ...SCHEDULE_DATES, ...SCHEDULE_TIMES ], (v) => type(v) != "string", "a string or null");
	refused([ "weekdays" ], (v) => fw_weekdays(v) == null, "a list of days or null");
	refused([ "utc_time" ], (v) => normalize_bool(v, null) == null, "true, false or null");

	let m = json.match ?? {};
	let set = (opt) => type(m[opt]) == "string" && m[opt] != "";
	for (let opt in SCHEDULE_DATES)
		if (set(opt) && fw_date(m[opt]) == null)
			push(errs, { field: "match." + opt, code: "invalid_format",
			             message: "must be YYYY-MM-DD from 1970 to 2038, or with a time YYYY-MM-DDThh:mm:ss, where the parts at the end are optional: fw4 skips the section otherwise" });
	for (let opt in SCHEDULE_TIMES)
		if (set(opt) && fw_time(m[opt]) == null)
			push(errs, { field: "match." + opt, code: "invalid_format",
			             message: "must be hh:mm:ss up to 23:59:59, where the seconds and the minutes are optional: fw4 skips the section otherwise" });

	let start = set("start_date") ? fw_date(m.start_date) : null, stop = set("stop_date") ? fw_date(m.stop_date) : null;
	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	let moved = stored == null || length(filter(SCHEDULE_DATES, (opt) => stored[opt] !== m[opt])) > 0;
	if (start != null && stop != null && start > stop && (json.enabled !== false || moved))
		push(errs, { field: "match.stop_date", code: "conflict",
		             message: "is before start_date, so fw4 skips the section" });
}

function schedule_schema() {
	let date = "a date as YYYY-MM-DD, from 1970 to 2038, or with a time as YYYY-MM-DDThh:mm:ss. The parts at the end are optional, and a missing one counts as the first month or day, or as 0.";
	let time = "a time of the day as hh:mm:ss, where the seconds and the minutes are optional.";
	return {
		start_date: { type: ["string", "null"], "x-uapi-clear-on-omit": true, description: "Match from this moment on, " + date },
		stop_date:  { type: ["string", "null"], "x-uapi-clear-on-omit": true, description: "Match up to this moment, " + date + " It must not be before `start_date`." },
		start_time: { type: ["string", "null"], "x-uapi-clear-on-omit": true, description: "Match each day from this time on, " + time },
		stop_time:  { type: ["string", "null"], "x-uapi-clear-on-omit": true, description: "Match each day up to this time, " + time + " When it is before `start_time`, the match runs over midnight." },
		weekdays:   { type: ["array", "null"], items: { type: "string", enum: WEEKDAYS },
		              description: "Match on these days only, and on every day when unset. A stored negated value, such as `! Sat Sun`, reads as the days that it leaves." },
		utc_time:   { "x-uapi-read-nullable": true, type: "boolean", default: false,
		              description: "Read the dates and times above as UTC, and not as the local time of the router. The weekdays stay in local time. firewall4 before 2026-12-29 ignores this option." },
	};
}

// Whether the write changes one of these fields of `match`. fw4 applies a section that breaks some
// rules, and matches more traffic than the fields say, so a write that leaves the fields as they are
// passes, also a PUT of the read.
function match_changed(conn, id, from_uci, m, fields) {
	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	if (type(stored) != "object") return true;
	let old = from_uci(stored).match;
	return length(filter(fields, (f) => sprintf("%J", old[f]) != sprintf("%J", m[f]))) > 0;
}

// The fields of an ipset section, and the set that `ipset` of a rule or a redirect names.
const SET_TYPES = [ "ip", "port", "mac", "net" ];
const SET_FIELDS = [ ...SET_TYPES, ...map(SET_TYPES, (t) => "src_" + t),
                     ...map(SET_TYPES, (t) => "dest_" + t), ...map(SET_TYPES, (t) => "dst_" + t) ];

// fw4's parse_ipsettype: a type or a prefix of one in any case, after a direction in lower case. null
// when fw4 refuses a value, and for the type `set`, for which it skips the section.
function fw_set_fields(v) {
	let out = [];
	for (let w in as_word_list_or_null(v) ?? []) {
		let m = match(w, /^((src|dst|dest)_)?(.+)$/);
		let t = m ? filter(SET_TYPES, (t) => substr(t, 0, length(m[3])) == lc(m[3]))[0] : null;
		if (t == null) return null;
		push(out, (m[1] ?? "") + t);
	}
	return (length(out) > 0) ? out : null;
}

// Whether fw4 keeps the section of the set.
function set_loads(s) {
	let fields = fw_set_fields(s.match), family = fw_enum_family(s.family);
	if (fields == null || (family == null && s.family != null)) return false;
	return family != "any" || length(filter(fields, (f) => match(f, /(ip|net)$/))) == 0;
}

// The set that a service or an interface declares over ubus, which fw4 takes as it takes one of uci.
function declared_set(conn, name) {
	let ask = (object, method, args) => {
		try { return conn.call(object, method, args); }
		catch (e) { return null; }
	};
	let sets = [];
	let add = (holder) => { if (type(holder) == "object" && type(holder.firewall) == "array") push(sets, ...holder.firewall); };
	for (let service, data in ask("service", "get_data", { type: "firewall" }) ?? {}) {
		add(data);
		if (type(data) == "object") for (let instance, d in data) add(d);
	}
	for (let i in ask("network.interface", "dump", {})?.interface ?? []) add(i.data);
	return filter(sets, (s) => s?.type == "ipset" && s.name == name && normalize_bool("" + (s.enabled ?? 1), null) && set_loads(s))[0];
}

// The family that fw4 gives a list of addresses: null for both, or when a name of a network can be either.
function addresses_family(v) {
	let families = uniq(map(as_list(v), (a) => (type(a) != "string") ? null
		: (index(a, ":") >= 0) ? "ipv6" : match(a, /^[ \t]*!?[ \t]*[0-9.\/-]+[ \t]*$/) ? "ipv4" : null));
	return (length(families) == 1) ? families[0] : null;
}

const ICMPV6_NAMES = { "icmpv6": true, "ipv6-icmp": true, "58": true };
const ADDRESS_FIELDS = [ "src_ip", "src_dip", "dest_ip" ];

const SETMATCH_RE = /^[ \t]*(!?)[ \t]*([a-zA-Z_.][a-zA-Z0-9\/_.-]*)([ \t]+(.*))?$/;

// The set of that name that fw4 uses, which is the one that a service declares when uci also holds
// one, and the last section of uci that has the name.
function find_set(conn, name) {
	let named, set;
	conn.uci_foreach("firewall", "ipset", (s) => {
		if (s.name != name) return;
		named = s;
		if (normalize_bool(s.enabled ?? "1", null) && set_loads(s)) set ??= s;
	});
	return { named, set: declared_set(conn, name) ?? set };
}

function set_family_of(set) {
	return fw_enum_family(set.family)
		?? (length(filter(fw_set_fields(set.match) ?? [], (f) => !match(f, /mac$/))) > 0 ? "ipv4" : "any");
}

// The family that the sets of `match.ipset` give a section, or null, and whether one holds ports, with
// which fw4 leaves every protocol but tcp and udp out.
function setmatch_scope(conn, refs) {
	let family = null, ports = false;
	for (let v in (conn != null) ? as_list(refs) : []) {
		let p = (type(v) == "string") ? whole_match(v, SETMATCH_RE) : null;
		let found = p ? find_set(conn, p[2]) : null, set = found?.set ?? found?.named;
		if (set == null) continue;
		let f = set_family_of(set);
		if (f != "any") family ??= f;
		ports ||= length(filter(fw_set_fields(set.match) ?? [], (t) => match(t, /port$/))) > 0;
	}
	return { family, ports };
}

// fw4 skips a section for each of these. A write that changes none of the fields passes, and so do the
// sweep and a write of the name, because fw4 can know a set that uapi does not see.
function setmatch_errors(errs, json, conn, id, from_uci) {
	let m = json.match ?? {}, active = json.enabled !== false;
	let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
	let refs = match_changed(conn, id, from_uci, m, [ "ipset" ])
		|| (active && normalize_bool(stored?.enabled, null) === false);
	if (!refs && !match_changed(conn, id, from_uci, m, [ "proto", "family", ...ADDRESS_FIELDS ])) return;
	let protos = map(as_list(m.proto), (p) => lc(p));
	let ported = length(filter(protos, (p) => TCPUDP[p])), wild = length(filter(protos, (p) => PROTO_WILDCARD[p]));
	let takes_ports = ported > 0 || wild == length(protos);
	let set_family = null, seen = {};
	for (let i, v in as_list(m.ipset)) {
		if (type(v) != "string") continue;
		let bad = (code, message) => push(errs, { field: sprintf("match.ipset[%d]", i), code, message });
		let p = whole_match(v, SETMATCH_RE);
		let dirs = p ? filter(split(p[4] ?? "", /[ \t,]+/), (d) => d != "") : [];
		if (p == null || length(dirs) > 3 || length(filter(dirs, (d) => d != "src" && d != "dst" && d != "dest")) > 0) {
			bad("invalid_format", "must be the name of a set, after an optional '!', with up to three directions src or dest after it");
			continue;
		}
		if (conn == null) continue;
		let found = find_set(conn, p[2]), named = found.named;
		let set = found.set ?? (active ? null : named);
		if (set == null) {
			if (refs) bad("conflict", sprintf("set %J %s, so fw4 skips the section", p[2],
			                                 named ? "is not enabled, or fw4 skips it" : "does not exist"));
			continue;
		}
		let types = map(fw_set_fields(set.match) ?? [], (f) => replace(f, /^.*_/, ""));
		dirs = map(fw_set_fields(set.match) ?? [], (f, n) => match(dirs[n] ?? f, /^d/) ? "dest" : "src");
		if (length(filter(types, (t, n) => t == "mac" && dirs[n] == "dest")) > 0)
			bad("conflict", "matches a destination MAC address, which fw4 cannot do, so it skips the section");
		let key = join(" ", [ p[2], ...dirs ]);
		if (seen[key] != null && seen[key] != p[1])
			bad("conflict", "is both negated and not negated here, so fw4 skips the section");
		seen[key] ??= p[1];
		if (index(types, "port") >= 0 && !takes_ports)
			push(errs, { field: "match.proto", code: "conflict",
			             message: "must hold tcp or udp, or be all, with a set that holds ports: fw4 skips the section otherwise" });
		let own = set_family_of(set);
		if (own != "any" && set_family != null && own != set_family)
			push(errs, { field: "match.family", code: "conflict",
			             message: sprintf("set %J is of the family %s and another set of %s, so fw4 skips the section", p[2], own, set_family) });
		else if (own != "any") set_family = own;
	}
	if (set_family == null) return;

	// fw4 judges each protocol on its own, and takes icmpv6 as IPv6 whatever `family` says.
	let v6_protos = length(filter(protos, (p) => ICMPV6_NAMES[p]));
	let mismatch = (field, what) => push(errs, { field, code: "conflict",
		message: sprintf("%s, and a set in ipset is of the family %s, so fw4 skips the section", what, set_family) });
	if (v6_protos > 0 && v6_protos == length(protos)) {
		if (set_family != "ipv6") mismatch("match.proto", "icmpv6 is IPv6 only");
	} else if ((m.family == "ipv4" || m.family == "ipv6") && m.family != set_family
	           && !(v6_protos > 0 && set_family == "ipv6"))
		mismatch("match.family", "is " + m.family);
	for (let f in ADDRESS_FIELDS) {
		let family = addresses_family(m[f]);
		if (family != null && family != set_family) mismatch("match." + f, "holds only " + family + " addresses");
	}
}

const SETMATCH_SCHEMA = { type: ["array", "null"], items: { type: "string" },
	description: "Match the packets whose fields are in each of these sets of firewall/ipsets, given by their names, such as `[\"blocked\"]`. firewall4 before 2026-12-29 skips a section with more than one. A leading '!' matches the packets that are not in the set, and up to three directions after the name, src or dest, replace those of the set, such as `blocked dest`. A set that a service or an interface declares over ubus counts too. A set must exist and be enabled when a write changes this field or enables the section. fw4 skips the section while a set is missing, and a stored name of such a set is no error. A set that holds ports needs tcp or udp in `proto`, or all, and fw4 leaves out the other protocols." };

// fw4's parse_icmptype: a name of its ICMP table, of its ICMPv6 table or of both, case-sensitive, or a
// number with an optional code, which it matches in both families.
const ICMP_NAMES = {
	v4: [
		"any", "network-unreachable", "host-unreachable", "protocol-unreachable", "fragmentation-needed",
		"source-route-failed", "network-unknown", "host-unknown", "network-prohibited", "host-prohibited",
		"TOS-network-unreachable", "TOS-host-unreachable", "host-precedence-violation", "precedence-cutoff",
		"source-quench", "network-redirect", "host-redirect", "TOS-network-redirect", "TOS-host-redirect",
		"ip-header-bad", "required-option-missing", "timestamp-request", "timestamp-reply",
		"address-mask-request", "address-mask-reply",
	],
	v6: [
		"no-route", "address-unreachable", "packet-too-big", "bad-header", "unknown-header-type",
		"unknown-option", "multicast-listener-query", "multicast-listener-report", "multicast-listener-done",
		"neighbour-solicitation", "neighbor-solicitation", "neighbour-advertisement",
		"neighbor-advertisement", "router-renumbering", "node-info-query", "node-info-response",
		"inverse-neighbour-discovery-solicitation-message", "inverse-neighbor-discovery-solicitation-message",
		"inverse-neighbour-discovery-advertisement-message",
		"inverse-neighbor-discovery-advertisement-message", "v2-multicast-listener-report",
		"home-agent-address-discovery-request-message", "home-agent-address-discovery-reply-message",
		"mobile-prefix-solicitation", "mobile-prefix-advertisement",
		"certification-path-solicitation-message", "certification-path-advertisement-message",
		"seamoby-protocol-message", "multicast-router-advertisement", "multicast-router-solicitation",
		"multicast-router-termination", "fmipv6-message", "rpl-control-message",
		"ilnpv6-locator-update-message", "duplicate-address-request", "duplicate-address-confirmation",
		"mpl-control-message", "extended-echo-request", "extended-ping", "extended-echo-reply",
		"extended-pong",
	],
	both: [
		"echo-reply", "pong", "destination-unreachable", "port-unreachable", "communication-prohibited",
		"redirect", "echo-request", "ping", "router-advertisement", "router-solicitation", "time-exceeded",
		"ttl-exceeded", "ttl-zero-during-transit", "ttl-zero-during-reassembly", "parameter-problem",
	],
};

// The families that fw4 matches the type in, or null for a type that it refuses.
function fw_icmp_families(v) {
	if (type(v) != "string") return null;
	if (index(ICMP_NAMES.v4, v) >= 0) return { ipv4: true };
	if (index(ICMP_NAMES.v6, v) >= 0) return { ipv6: true };
	let m = whole_match(v, /^([0-9]+)(\/([0-9]+))?$/);
	return (index(ICMP_NAMES.both, v) >= 0 || (m && +m[1] <= 255 && +(m[3] ?? 0) <= 255))
		? { ipv4: true, ipv6: true } : null;
}

return {
	normalize_bool, platform_bool,
	shell_bool,
	strict_bool, as_list, as_list_or_null, as_word_list_or_null, config_get_words, as_int, blob_takes_int, netifd_int,
	netifd_string, rt_table_id, config_get, ucode_int,
	whole_match, has_control_chars, unstorable_text_path, json_has_nul, dnsmasq_value_problem, dnsmasq_option_problem,
	DNSMASQ_TEXT_RE, DNSMASQ_OPTION_RE, DNSMASQ_WORDS_RE,
	require_present, section_index,
	MAC_PATTERN, MAC_RE, WG_KEY_PATTERN,
	MARK_RE, MARK_MATCH_RE, MARK_MAX, masked_value_exceeds, fw_enum, fw_target, fw_family,
	fw_bool, FW_BOOL_REFUSED, fw_refused_bools, fw_refused_options, fw_icmp_families, match_changed,
	string_or_null, fw_limit, nft_overflows, fw_burst, fw_limit_errors, LIMIT_FORM,
	fw_log_errors, log_schema, log_limit_schema,
	match_limit_from_uci, match_limit_to_uci, match_limit_errors, match_limit_schema,
	fw_int, fw_enum_family, SET_FIELDS, fw_set_fields, setmatch_errors, setmatch_scope, SETMATCH_SCHEMA,
	schedule_from_uci, schedule_to_uci, schedule_errors, schedule_schema,
	PORT_RE, PORT_MATCH_RE, PORT_MAX, port_problem,
	PROTO_RE, PROTO_MAX, proto_problem, port_proto_conflict, MUSL_PROTOCOLS,
	NAME_MAX, DEVICE_MAX,
	address_problem, has_noncontiguous_mask,
	is_valid_ipv4, is_valid_ipv6, is_valid_ip, is_valid_cidr, is_valid_ipv6_cidr, is_valid_cidr_any,
	ipv4_to_int, ipv4_in_cidr, ipv6_in_cidr, ipv6_words, addr_in_any_cidr, normalize_addr,
	constant_time_equals,
	LINE_RE, MAX_LINE_LEN, check_lines, ONE_LINE_RE, ONE_WORD_RE, SHELL_WORD_RE,
};
