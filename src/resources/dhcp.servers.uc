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
	return out;
}

function validate(json, conn) {
	let errs = [];

	values.require_present(errs, json, "interface");

	if (json.ra != null && !VALID_RA[json.ra])
		push(errs, { field: "ra", code: "not_in_enum",
		             message: "must be disabled, server, relay, or hybrid" });
	if (json.dhcpv6 != null && !VALID_RA[json.dhcpv6])
		push(errs, { field: "dhcpv6", code: "not_in_enum",
		             message: "must be disabled, server, relay, or hybrid" });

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
		domain:      { type: ["string", "null"], pattern: "^[^\"\n\r]*$", "x-uapi-write": { pattern: values.DNSMASQ_WORDS_RE },
		               description: "DNS search domains that dnsmasq or odhcpd announces over DHCPv6 and RA, separated by spaces. A list that LuCI stores reads as its entries joined with spaces." },
		dhcp_option: { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_OPTION_RE },
		               description: "DHCP options that dnsmasq sends on this interface, one option per entry, in the form of a dnsmasq `dhcp-option` without its tag, such as `3,192.168.1.1`, `option:dns-server,192.168.1.1,192.168.1.2` or `15,\"my domain\"`. dnsmasq.init passes each entry to dnsmasq whole, so dnsmasq reads it as one option. An entry answers 422 `invalid_format` when, outside a quoted string, a field that reads as an address, such as `10.0.0.1`, `10.0.0.0/8` or `[::]`, is followed by whitespace and then by what starts a `dhcp-option` value: a number and a comma, `option:`, `option6:`, `tag:`, `net:`, `set:`, `vendor:`, `encap:` or `vi-encap:`, as in `3,10.0.0.1 6,10.0.0.1`. While procd runs dnsmasq, uapi reloads it and then runs `dnsmasq --test` on the config that dnsmasq.init wrote for each instance, and a write whose config dnsmasq refuses to parse answers 500 `reload_failed_restored` and restores the previous list, or 500 `reload_failed_unrecovered` when dnsmasq refused the previous config too. A `--test` that does not finish within 10 s is killed, and the write keeps the list and answers `X-Reload-Status: unverified`. dnsmasq refuses a value such as `3,not-an-address` in a section that it reads, which is one that is not ignored, on an interface that is up and static." },
	},
};
