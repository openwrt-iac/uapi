let values = require('values');
let shell_bool = values.shell_bool;
let platform_bool = values.platform_bool;
let as_int = values.as_int;
let fs = require('fs');
let odhcpd_leases = require('odhcpd_leases');

const LEASES4_PATH = "/tmp/dhcp.leases";

function read_file_or_empty(path) {
	let f = fs.open(path, "r");
	if (!f) return "";
	let c = f.read("all") ?? "";
	f.close();
	return c;
}

// active_leases_v4 is a box-total: dnsmasq's /tmp/dhcp.leases does not reliably
// tag leases by serving interface, so per-interface counts are not available.
// active_leases_v6_iface is per-interface: odhcpd writes the device of the
// interface into each lease line, which netifd reports as its l3_device. The
// asymmetry is named in the field set so a client comparing the two doesn't
// conflate them.
function count_v4_leases_total() {
	let n = 0;
	for (let line in split(read_file_or_empty(LEASES4_PATH), "\n")) {
		let t = trim(line);
		if (t == "" || substr(t, 0, 1) == "#") continue;
		// /tmp/dhcp.leases format: <expires> <mac> <ip> <hostname> [<duid>]
		let parts = split(t, " ");
		if (length(parts) < 4) continue;
		n++;
	}
	return n;
}

// A lease of several addresses or prefixes counts once. Two uci interfaces on one device count each
// other's leases: odhcpd of OpenWrt 25.12 names only the device, and the count reads both replies
// alike.
function count_v6_leases_for(conn, iface) {
	let dev = null;
	try { dev = conn.call("network.interface." + iface, "status", {})?.l3_device; } catch (e) {}
	let seen = {};
	for (let l in odhcpd_leases.read(conn))
		if (l.interface == dev && !l.self_generated) seen[l.duid + " " + l.iaid + " " + l.ia_type] = true;
	return length(keys(seen));
}

function lease_counts_for_interface(conn, iface) {
	return {
		active_leases_v4_box_total:   count_v4_leases_total(),
		active_leases_v6_iface:   count_v6_leases_for(conn, iface),
	};
}
const VALID_RA = {
	"disabled": true, "server": true, "relay": true, "hybrid": true,
};
const VALID_PREFERENCE = [ "low", "medium", "high" ];
// The options that toUci stores as they are, as a number, and as 1 or 0.
const TEXT_OPTIONS = [ "ra_preference", "ra_pref64", "max_preferred_lifetime", "max_valid_lifetime" ];
const INT_OPTIONS = [ "ra_lifetime", "ra_maxinterval", "ra_mininterval", "ra_mtu", "ra_hoplimit", "ra_reachabletime",
                      "ra_retranstime", "dhcpv6_pd_min_len", "ipv6_only_preferred" ];
const BOOL_OPTIONS = [ "dhcpv6_pd", "master", "ndproxy_routing", "ndproxy_slave", "dns_service" ];
const LIFETIME_RE = "^([0-9]+[smhdw]?|infinite)$";
// Each parameter after the addresses needs a name before its `=`: odhcpd does not check for one. It
// splits at a carriage return, a vertical tab and a form feed too.
const DNR_RE = "^[ \t]*0*([1-9][0-9]{0,3}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5])[ \t]+[^ \t\r\x0b\x0c]+([ \t]+[^ \t\r\x0b\x0c=][^ \t\r\x0b\x0c]*)*[ \t]*$";
const DNR_RULE = "must be a priority from 1 to 65535 and a domain name, then optionally the addresses, joined by commas, and the parameters, each starting with its name, all separated by spaces";
const NTP_RE = "^[^ \t]*[^0:. \t][^ \t]*$";
const NTP_RULE = "must be a host name or an address, in one word that holds a character other than 0, a dot and a colon, so not 0.0.0.0 or ::";
// uci's blob.c truncates a number past int32 on its way to odhcpd.
const INT32_MAX = 2147483647;
const UINT32_MAX = 4294967295;
const VALID_RA_FLAGS = [ "managed-config", "other-config", "home-agent", "none" ];

// uci's blob converter splits an option at spaces and tabs and passes a list entry whole, and
// parse_ra_flags() of odhcpd stops at the first word that is no flag and keeps the flags before it.
function ra_flags_set(v) {
	if (v == null) return null;
	let out = [];
	let words = (type(v) == "array") ? v : filter(split(v, /[ \t]/), (w) => w != "");
	for (let w in words) {
		if (index(VALID_RA_FLAGS, w) < 0) break;
		if (w != "none" && index(out, w) < 0) push(out, w);
	}
	return (length(out) > 0) ? out : [ "none" ];
}

function fromUci(section, conn) {
	let anonymous = !!section['.anonymous'];
	let iface = section.interface ?? null;
	let runtime = {};
	if (iface != null && iface != "") {
		try { runtime = lease_counts_for_interface(conn, iface); }
		catch (e) { runtime = {}; }
	}
	return {
		id: section['.name'],
		managed: !anonymous,
		interface: iface,
		start: as_int(section.start),
		limit: as_int(section.limit),
		leasetime: section.leasetime ?? null,
		ignore: shell_bool(section.ignore, false),
		force: shell_bool(section.force, false),
		dynamicdhcp: shell_bool(section.dynamicdhcp, true),
		ra: section.ra ?? null,
		dhcpv6: section.dhcpv6 ?? null,
		ra_default: as_int(section.ra_default),
		dhcpv4: section.dhcpv4 ?? null,
		ra_flags: ra_flags_set(section.ra_flags),
		ra_slaac: platform_bool(section.ra_slaac, true),
		ra_preference: values.config_get(section.ra_preference) ?? null,
		ra_lifetime: as_int(section.ra_lifetime),
		ra_maxinterval: as_int(section.ra_maxinterval),
		ra_mininterval: as_int(section.ra_mininterval),
		ra_mtu: as_int(section.ra_mtu),
		ra_hoplimit: as_int(section.ra_hoplimit),
		ra_reachabletime: as_int(section.ra_reachabletime),
		ra_retranstime: as_int(section.ra_retranstime),
		ra_pref64: values.config_get(section.ra_pref64) ?? null,
		max_preferred_lifetime: values.config_get(section.max_preferred_lifetime) ?? null,
		max_valid_lifetime: values.config_get(section.max_valid_lifetime) ?? null,
		dhcpv6_pd: platform_bool(section.dhcpv6_pd, true),
		dhcpv6_pd_min_len: as_int(section.dhcpv6_pd_min_len),
		master: platform_bool(section.master, false),
		ndproxy_routing: platform_bool(section.ndproxy_routing, true),
		ndproxy_slave: platform_bool(section.ndproxy_slave, false),
		dns_service: platform_bool(section.dns_service, true),
		dnr: values.as_word_list_or_null(section.dnr),
		ntp: values.as_word_list_or_null(section.ntp),
		ipv6_only_preferred: as_int(section.ipv6_only_preferred),
		// LuCI writes a list, with no space in an entry. dnsmasq.init joins the entries with
		// config_get and splits the words, and odhcpd takes the entries, or the words of an option,
		// so the entries joined with spaces read the same to both.
		domain: values.config_get(section.domain) ?? null,
		// dnsmasq.init passes each entry of a list whole, and splits an option into words.
		dhcp_option: values.as_word_list_or_null(section.dhcp_option),
		runtime: runtime,
	};
}

function toUci(json) {
	let out = {};
	if (json.interface != null)    out.interface = json.interface;
	if (json.start != null)        out.start = "" + json.start;
	if (json.limit != null)        out.limit = "" + json.limit;
	if (json.leasetime != null)    out.leasetime = json.leasetime;
	if (json.ignore != null)       out.ignore = json.ignore ? "1" : "0";
	if (json.force != null)        out.force = json.force ? "1" : "0";
	if (json.dynamicdhcp != null)  out.dynamicdhcp = json.dynamicdhcp ? "1" : "0";
	if (json.ra != null)           out.ra = json.ra;
	if (json.dhcpv6 != null)       out.dhcpv6 = json.dhcpv6;
	if (json.ra_default != null)   out.ra_default = "" + json.ra_default;
	if (json.dhcpv4 != null)       out.dhcpv4 = json.dhcpv4;
	if (type(json.ra_flags) == "array" && length(json.ra_flags) > 0)
		out.ra_flags = json.ra_flags;
	if (json.ra_slaac != null)     out.ra_slaac = json.ra_slaac ? "1" : "0";
	if (json.domain != null)       out.domain = json.domain;
	if (type(json.dhcp_option) == "array" && length(json.dhcp_option) > 0)
		out.dhcp_option = json.dhcp_option;
	for (let k in TEXT_OPTIONS)
		if (json[k] != null) out[k] = json[k];
	for (let k in INT_OPTIONS)
		if (json[k] != null) out[k] = "" + json[k];
	for (let k in BOOL_OPTIONS)
		if (json[k] != null) out[k] = json[k] ? "1" : "0";
	for (let k in [ "dnr", "ntp" ])
		if (type(json[k]) == "array" && length(json[k]) > 0) out[k] = json[k];
	return out;
}

// odhcpd's parse_leasetime, which keeps the default of 90 minutes for what it cannot parse or hold.
function valid_lifetime(v) {
	if (v == "infinite") return UINT32_MAX;
	let m = (type(v) == "string") ? match(v, /^([0-9]+)([smhdw]?)$/) : null;
	if (m == null) return 5400;
	let n = +m[1] * { "": 1, s: 1, m: 60, h: 3600, d: 86400, w: 604800 }[m[2]];
	return (n > UINT32_MAX) ? 5400 : (n < 60) ? 60 : n;
}

// What odhcpd makes of a set ra_mininterval.
function lowered_mininterval(min, max) {
	let bound = int(((max < 4) ? 4 : (max > 65535) ? 65535 : max) * 3 / 4);
	return (min < 3) ? 3 : (min > bound) ? bound : min;
}

function validate(json, conn, id, delta) {
	let errs = [];

	values.require_present(errs, json, "interface");

	if (json.ra != null && !VALID_RA[json.ra])
		push(errs, { field: "ra", code: "not_in_enum",
		             message: "must be disabled, server, relay, or hybrid" });
	if (json.dhcpv6 != null && !VALID_RA[json.dhcpv6])
		push(errs, { field: "dhcpv6", code: "not_in_enum",
		             message: "must be disabled, server, relay, or hybrid" });

	// odhcpd ignores a prefix that it cannot parse, so a stored one is no error of the section.
	let pref64 = delta?.ra_pref64;
	if (type(pref64) == "string" && !values.is_valid_ipv6_cidr(pref64)
	    && (id == null || pref64 != conn?.uci_get("dhcp", id)?.ra_pref64))
		push(errs, { field: "ra_pref64", code: "invalid_format",
		             message: "must be an IPv6 prefix of length 96, 64, 56, 48, 40 or 32" });

	// odhcpd draws the delay between two advertisements from uint32 `max - min`, after it lowers max to
	// the valid lifetime that it announces. It clamps only a set ra_mininterval, and an unset one stays
	// 200, so a lower max wraps and the delays last days.
	let max = json.ra_maxinterval ?? 600, min = json.ra_mininterval;
	let valid = valid_lifetime(json.max_valid_lifetime);
	let stored = (id != null) ? conn?.uci_get("dhcp", id) : null;
	let moved = stored == null || as_int(stored.ra_maxinterval) !== json.ra_maxinterval || as_int(stored.ra_mininterval) !== min
		|| values.config_get(stored.max_valid_lifetime) !== json.max_valid_lifetime || stored.ra !== json.ra;
	if (moved && type(max) == "int" && min == null && (max < 200 || valid < 200))
		push(errs, { field: "ra_mininterval", code: "required",
		             message: "is required with a ra_maxinterval or a max_valid_lifetime below 200 seconds, because odhcpd keeps 200 for an unset one and then stops its periodic router advertisements" });
	else if (moved && type(max) == "int" && type(min) == "int" && valid < lowered_mininterval(min, max))
		push(errs, { field: (json.max_valid_lifetime == null) ? "ra_mininterval" : "max_valid_lifetime", code: "conflict",
		             message: "ra_mininterval must not be above max_valid_lifetime, which is 90m when unset, because odhcpd then stops its periodic router advertisements" });

	// Intentionally NOT verifying that json.interface names a real
	// network.interface section: stock OpenWrt ships `config dhcp wan`
	// referencing the `wan` interface, which on targets without a default WAN
	// port (e.g. x86 generic) is absent. dnsmasq tolerates dangling interface
	// refs (section is silently inactive until the interface appears), so
	// rejecting them would be stricter than the platform.

	return errs;
}

// LuCI's form takes any entry, and dnsmasq does not start on an address option in which an address
// is followed by a second option, so uapi refuses here what LuCI and 3.1.0 can store.
// dnsmasq.init writes no option of an ignored section. It also skips a section whose interface has
// no device or is not static, which netifd decides at the reload, and uapi does not model that.
function validate_new(json) {
	let errs = [];
	let opts = json.dhcp_option;
	if (type(opts) != "array") return errs;
	for (let i = 0; i < length(opts); i++) {
		let p = (type(opts[i]) == "string") ? values.dnsmasq_option_problem(opts[i]) : null;
		if (p != null)
			push(errs, { field: sprintf("dhcp_option[%d]", i), code: "invalid_format", message: p,
			             live: !json.ignore });
	}
	return errs;
}

return {
	package: "dhcp",
	type: "dhcp",
	// odhcpd reads the section too, ra, dhcpv6 and ra_default among others, and unbound reads its
	// interface and ignore. Their procd triggers on dhcp do not fire for a commit through libuci.
	reload_if_running: ["dnsmasq", "odhcpd", "unbound"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	validate_new: validate_new,
	openapi_singular: "DHCP server",
	openapi_required: ["interface"],
	openapi_runtime: {
		type: "object",
		description: "Lease counters derived from /tmp/dhcp.leases (v4 box-total) and odhcpd statefile (v6 per-interface). Empty {} when no interface is bound.",
		properties: {
			active_leases_v4_box_total: { type: "integer", minimum: 0,
			                          description: "Total IPv4 leases box-wide; dnsmasq leases are not interface-tagged" },
			active_leases_v6_iface: { type: "integer", minimum: 0,
			                          description: "IPv6 leases that odhcpd assigned on this section's interface, a lease of several addresses or prefixes once. An address that a host registered with odhcpd (RFC 9686) does not count" },
		},
	},
	schema_properties: {
		interface:   { "x-uapi-read-nullable": true, type: "string" },
		start:       { "x-uapi-read-nullable": true, type: "integer", minimum: 0, maximum: 4294967295 },
		limit:       { "x-uapi-read-nullable": true, type: "integer", minimum: 0, maximum: 4294967295 },
		leasetime:   { type: ["string", "null"], pattern: "^([0-9]+[smhdwSMHDW]?|infinite|deprecated)$",
		               "x-uapi-write": { pattern: "^([0-9]+[smhdwM]?|infinite|deprecated)$" },
		               description: "Lease time: a number of seconds, or with a suffix s, m, h, d or w, or infinite, or deprecated, as LuCI writes it. dnsmasq also reads an upper-case suffix, which odhcpd refuses, so a write takes only M of those, as before. A year suffix stops dnsmasq" },
		ignore:      { type: "boolean", default: false },
		force:       { type: "boolean", default: false },
		dynamicdhcp: { type: "boolean", default: true },
		ra:          { "x-uapi-read-nullable": true, type: "string", enum: keys(VALID_RA) },
		dhcpv6:      { "x-uapi-read-nullable": true, type: "string", enum: keys(VALID_RA) },
		ra_default:  { type: ["integer", "null"], "x-uapi-write": { minimum: 0, maximum: 2 },
		               description: "When odhcpd announces this device as default router in its router advertisements. 0 or null, when the router has an IPv6 default route and the interface a global prefix. 1, when the interface has a prefix, a ULA one included. 2, always." },
		dhcpv4:      { "x-uapi-read-nullable": true, type: "string", "x-uapi-write": { enum: keys(VALID_RA) },
		               description: "DHCPv4 service on this interface. LuCI offers `disabled` and `server`, and its DHCP setup writes `server`. dnsmasq serves on every value but `disabled`, and takes an unset value as `disabled`. odhcpd has no DHCPv4 relay. odhcpd of OpenWrt 25.12 serves on every value but `disabled` too, and odhcpd of OpenWrt main serves only on `server` since 2026-12-05 and logs an error for `relay` and `hybrid`. odhcpd serves only when `dhcp/odhcpd` sets `maindhcp`, and takes null as `disabled`." },
		ra_flags:    { type: ["array", "null"], items: { type: "string", enum: VALID_RA_FLAGS },
		               description: "Flags that odhcpd sets in the router advertisements of this interface. Without the option, odhcpd sets only `other-config` (O). `managed-config` (M) tells clients to ask DHCPv6 for an address. `none` sets no flag, and LuCI writes it when no flag is selected. A read gives the flags that odhcpd sets: uci passes it the words of an option split at spaces and tabs, or each list entry whole, and odhcpd stops at the first word that is no flag name and keeps the flags before it. When it sets none, such as for an option of spaces, the read gives `none`. null or `[]` removes the option, which gives `other-config`. odhcpd also sets `managed-config` when `dhcpv6_pd_preferred`, which uapi does not model, is set with DHCPv6 prefix delegation." },
		ra_slaac:    { type: "boolean", default: true,
		               description: "Whether odhcpd sets the autonomous flag on the prefixes of its router advertisements, so that clients configure their addresses with SLAAC. odhcpd reads only `1`, `true`, `0` and `false`, and takes true for any other value." },
		ra_preference: { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "string", "x-uapi-write": { enum: VALID_PREFERENCE },
		               description: "Preference of this router in its router advertisements, for a client that hears several routers: `low`, `medium` or `high`. null gives `medium`. odhcpd takes these words and `default`, which is `medium`, and gives `medium` for any other value. dnsmasq.init reads the option too, for the router advertisements that dnsmasq sends in place of odhcpd, and there any value that holds `high` or `low` is that preference." },
		ra_lifetime: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 65535 },
		               description: "Router lifetime in the router advertisements of odhcpd, in seconds. 0 says that this router is no default router. null gives 2700. odhcpd raises another value below `ra_maxinterval` to it. Some old hosts ignore a lifetime above 9000. dnsmasq ignores it and sends 7200." },
		ra_maxinterval: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: INT32_MAX },
		               description: "Longest time between two unsolicited router advertisements of odhcpd, in seconds. null gives 600. odhcpd raises a value below 4 to 4, and lowers one that is too large for a router lifetime. A write refuses a value below 200 without a `ra_mininterval`: odhcpd keeps the 200 of an unset one, and then stops its periodic advertisements." },
		ra_mininterval: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: INT32_MAX },
		               description: "Shortest time between two unsolicited router advertisements of odhcpd, in seconds. null gives 200, whatever `ra_maxinterval` holds, so a write needs a value with a `ra_maxinterval` or a `max_valid_lifetime` below 200 seconds. odhcpd raises a value below 3 to 3, and lowers one above three quarters of `ra_maxinterval` to that." },
		ra_mtu:      { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 1280, maximum: 65535 },
		               description: "MTU in the router advertisements of odhcpd. null gives the MTU of the interface, and odhcpd lowers a larger value to it." },
		ra_hoplimit: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 255 },
		               description: "Hop limit in the router advertisements of odhcpd. 0 or null gives the hop limit of the interface." },
		ra_reachabletime: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 3600000 },
		               description: "Reachable time in the router advertisements of odhcpd, in milliseconds: how long a client takes a neighbour as reachable after it confirmed it. 0 or null leaves it unspecified." },
		ra_retranstime: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 60000 },
		               description: "Retransmission time in the router advertisements of odhcpd, in milliseconds: how long a client waits between two neighbour solicitations. 0 or null leaves it unspecified." },
		ra_pref64:   { type: ["string", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { pattern: "^[0-9A-Fa-f:.]+/(96|64|56|48|40|32)$" },
		               description: "NAT64 prefix that odhcpd announces in its router advertisements (RFC 8781), such as `64:ff9b::/96`. RFC 8781 has only the lengths 96, 64, 56, 48, 40 and 32, and odhcpd announces no prefix of another length. LuCI takes any length. null announces none." },
		max_preferred_lifetime: { type: ["string", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { pattern: LIFETIME_RE },
		               description: "Upper limit for the preferred lifetime of the prefixes that odhcpd announces, as a string such as `2700`, `45m` or `infinite`: seconds, or a number with a suffix s, m, h, d or w. null gives `45m`. odhcpd raises a value below 60 seconds to 60, and takes the default for a value that it cannot parse." },
		max_valid_lifetime: { type: ["string", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { pattern: LIFETIME_RE },
		               description: "Upper limit for the valid lifetime of the prefixes that odhcpd announces, in the form of `max_preferred_lifetime`. null gives `90m`. odhcpd lowers a preferred lifetime above the valid one to it. A write refuses one below `ra_mininterval`, with which odhcpd stops its periodic router advertisements." },
		dhcpv6_pd:   { type: "boolean", default: true,
		               description: "Whether the DHCPv6 server of odhcpd delegates prefixes to clients. odhcpd reads only `1`, `true`, `0` and `false`, and takes the default for any other value, as for `master`, `ndproxy_routing`, `ndproxy_slave` and `dns_service`." },
		dhcpv6_pd_min_len: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: 64 },
		               description: "Shortest prefix length, so the largest prefix, that odhcpd delegates to a client. A client that asks for a shorter length gets this one. null gives 62. 0 sets no limit, and LuCI takes 1 to 64." },
		master:      { type: "boolean", default: false,
		               description: "Whether this interface is the upstream side from which odhcpd relays RA and DHCPv6 and proxies NDP to the other interfaces. `ra` and `dhcpv6` must be `relay` or `hybrid` here to relay. odhcpd sends no router advertisements of its own on such an interface. LuCI lets only one section set it, and uapi does not check that." },
		ndproxy_routing: { type: "boolean", default: true,
		               description: "Whether odhcpd adds routes to the IPv6 neighbours that it proxies. It matters only with the option `ndp`, which uapi does not model." },
		ndproxy_slave: { type: "boolean", default: false,
		               description: "Whether this interface is an external NDP proxy slave of odhcpd. It matters only with the option `ndp`, which uapi does not model." },
		dns_service: { type: "boolean", default: true,
		               description: "Whether odhcpd announces the address of the router as IPv6 DNS server. It matters only without the option `dns`, which uapi does not model." },
		dnr:         { type: ["array", "null"], items: { type: "string", "x-uapi-write": { pattern: DNR_RE, "x-uapi-pattern-message": DNR_RULE } },
		               description: "Encrypted DNS servers that odhcpd announces over RA, DHCPv6 and, when it serves it, DHCPv4 (RFC 9463). Each entry is `<priority> <domain name> [<address>,<address> [<parameter>=<value> ...]]`, such as `100 dns.example.com 2001:db8::53,192.0.2.53 alpn=doq port=853`. The priority is 1 to 65535. `_lifetime=<seconds>` sets the lifetime of the server. odhcpd logs an error for an entry that it cannot parse, and announces the others. A stored option reads as its words, as odhcpd and LuCI take it." },
		ntp:         { type: ["array", "null"], items: { type: "string", "x-uapi-write": { pattern: NTP_RE, "x-uapi-pattern-message": NTP_RULE } },
		               description: "NTP servers that odhcpd announces, each an IPv4 address, an IPv6 address or a host name. It sends the IPv6 addresses and the names over DHCPv6, and the IPv4 addresses only over DHCPv4. With null, a version of odhcpd after 2026-12-05 announces the address of the router when its NTP server serves the interface. A write refuses `0.0.0.0` and `::`, for which odhcpd drops the whole interface, and LuCI takes them. dnsmasq ignores the option." },
		ipv6_only_preferred: { type: ["integer", "null"], "x-uapi-clear-on-omit": true, "x-uapi-write": { minimum: 0, maximum: INT32_MAX },
		               description: "Seconds that a DHCPv4 client that can work without IPv4 waits before it asks for an address again (RFC 8925). 0 or null does not send the option. odhcpd raises 1 to 299 to 300, and LuCI takes 0 or 300 to 86400. odhcpd sends it only when it serves DHCPv4, which needs `maindhcp` of `dhcp/odhcpd`. dnsmasq ignores it." },
		domain:      { type: ["string", "null"], pattern: "^[^\"\n\r]*$", "x-uapi-write": { pattern: values.DNSMASQ_WORDS_RE },
		               description: "DNS search domains that dnsmasq or odhcpd announces over DHCPv6 and RA, separated by spaces. A list that LuCI stores reads as its entries joined with spaces." },
		dhcp_option: { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_OPTION_RE },
		               description: "DHCP options that dnsmasq sends on this interface, one option per entry, in the form of a dnsmasq `dhcp-option` without its tag, such as `3,192.168.1.1`, `option:dns-server,192.168.1.1,192.168.1.2` or `15,\"my domain\"`. dnsmasq.init passes each entry to dnsmasq whole, so dnsmasq reads it as one option. An entry answers 422 `invalid_format` when, outside a quoted string, a field that reads as an address, such as `10.0.0.1`, `10.0.0.0/8` or `[::]`, is followed by whitespace and then by what starts a `dhcp-option` value: a number and a comma, `option:`, `option6:`, `tag:`, `net:`, `set:`, `vendor:`, `encap:` or `vi-encap:`, as in `3,10.0.0.1 6,10.0.0.1`. While procd runs dnsmasq, uapi reloads it and then runs `dnsmasq --test` on the config that dnsmasq.init wrote for each instance, and a write whose config dnsmasq refuses to parse answers 500 `reload_failed_restored` and restores the previous list, or 500 `reload_failed_unrecovered` when dnsmasq refused the previous config too. A `--test` that does not finish within 10 s is killed, and the write keeps the list and answers `X-Reload-Status: unverified`. dnsmasq refuses a value such as `3,not-an-address` in a section that it reads, which is one that is not ignored, on an interface that is up and static." },
	},
};
