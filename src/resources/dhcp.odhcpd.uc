let values = require('values');
let strict_bool = values.strict_bool;
let as_int = values.as_int;

function fromUci(section) {
	return {
		id: section['.name'],
		managed: true,
		// dnsmasq.init tests `-gt 0` on the option of the section named odhcpd, and odhcpd takes
		// `1` and `true` through uci's blob converter. `1` is the one value both take.
		maindhcp: strict_bool(section.maindhcp) && section['.name'] == "odhcpd",
		leasedir: section.leasedir ?? null,
		leasefile: section.leasefile ?? null,
		leasetrigger: section.leasetrigger ?? null,
		loglevel: as_int(section.loglevel),
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	if (json.maindhcp != null)     out.maindhcp = json.maindhcp ? "1" : "0";
	if (json.leasedir != null)     out.leasedir = json.leasedir;
	if (json.leasefile != null)    out.leasefile = json.leasefile;
	if (json.leasetrigger != null) out.leasetrigger = json.leasetrigger;
	if (json.loglevel != null)     out.loglevel = "" + json.loglevel;
	return out;
}

function validate(json) {
	let errs = [];

	return errs;
}

return {
	package: "dhcp",
	type: "odhcpd",
	// dnsmasq.init reads maindhcp to decide whether dnsmasq serves DHCPv4, and the init of unbound of
	// OpenWrt 25.12 makes the directory of leasefile when it takes records from odhcpd.
	reload_if_running: ["odhcpd", "dnsmasq", "unbound"],
	rewrite_when_named: { maindhcp: "maindhcp" },
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	schema_properties: {
		maindhcp:     { type: "boolean", default: false,
		                description: "Use odhcpd as the DHCPv4 server in place of dnsmasq. A read gives true only for `1` in the section named `odhcpd`, as dnsmasq.init reads it: dnsmasq stops serving DHCPv4 for a number above 0 there, while odhcpd is installed, unless odhcpd is disabled and dnsmasq has DHCPv6 support. odhcpd takes `1` and `true` from any `config odhcpd` section. For any other value or no option, odhcpd of OpenWrt main takes false at each reload since 2026-12-05, and odhcpd of OpenWrt 25.12 keeps the value that it has, which is false after a start. So a stored `true` reads false while odhcpd and dnsmasq both serve DHCPv4, and a stored `2` reads false while dnsmasq stops and odhcpd does not serve, or on OpenWrt 25.12 serves only if it did before. A write of true stores `1` and a write of false stores `0`, also when the read already gives that value, so a write that sends the field makes both daemons agree. null removes the option, and odhcpd of OpenWrt main then takes false at the reload, while odhcpd of OpenWrt 25.12 keeps its value until it restarts. In a section that is not named `odhcpd`, a read gives false, and a write of true stores `1` and still reads false. LuCI shows any value other than `1` unchecked, and removes the option when it saves the form." },
		leasedir:     { type: ["string", "null"],
		                description: "Directory where odhcpd of OpenWrt main writes the lease file `odhcpd.leases.<interface>` of each interface that it serves as `server`, since 2026-12-05. odhcpd makes the directory, rewrites a file at each lease change, and moves the files at a reload when the directory changes. With no option, odhcpd writes no lease file. The upgrade sets `/tmp/odhcpd/leases` in the section named `odhcpd` when it has none, and so does a new config. When odhcpd runs in its jail as the user `odhcpd`, the init script gives the directory to odhcpd only for an absolute path whose directories are root's, and logs an error for another one, where odhcpd cannot write. LuCI offers the field as `Lease directory`. odhcpd of OpenWrt 25.12 ignores it and writes `leasefile`" },
		leasefile:    { type: ["string", "null"],
		                description: "Path where odhcpd persists active leases. odhcpd of OpenWrt main ignores it since 2026-12-05 and keeps one lease file for each interface in its option `leasedir`. The upgrade deletes this option from the section named `odhcpd`" },
		leasetrigger: { type: ["string", "null"],
		                description: "Script invoked on lease add/update/del. odhcpd of OpenWrt main ignores it since 2026-12-05, and a DNS server takes the records from the ubus event `dhcp.hosts.update`. The upgrade deletes this option from the section named `odhcpd`" },
		loglevel:     { "x-uapi-read-nullable": true, type: "integer",
		                description: "syslog priority (0=emerg .. 7=debug). odhcpd keeps the low 3 bits of another number. With no option, odhcpd of OpenWrt main takes 4 at each reload since 2026-12-05, and odhcpd of OpenWrt 25.12 keeps the level that it has until it restarts" },
	},
};
