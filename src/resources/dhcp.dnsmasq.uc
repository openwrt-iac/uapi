let values = require('values');
let shell_bool = values.shell_bool;
let as_int = values.as_int;

// values.SHELL_WORD_RE, because the init script expands these unquoted, plus a double quote,
// which opens a string in dnsmasq's config.
const FILE_RE = "^[^ \t\n\r\"*?[]*$";
const HOSTS_FILE_RE = "^[^ \t\n\r\"*?[]+$";
// dnsmasq.init looks a whole entry up as a network name, so the names of `lan,guest` would reach
// dnsmasq as two device names. A single quote ends the name in the jsonfilter expression.
const INTERFACE_RE = "^[^ \t\n\r\"',]+$";

const TEXTS = [ "domain", "local", "leasefile", "resolvfile" ];
const BOOLS = [ "noresolv", "rebind_protection", "expandhosts", "domainneeded", "boguspriv", "filterwin2k",
                "authoritative", "readethers", "nonwildcard", "strictorder", "allservers", "rebind_localhost",
                "localservice", "localise_queries", "nonegcache", "filter_aaaa", "filter_a", "logqueries", "nohosts" ];
const INTS = [ "cachesize", "port", "min_cache_ttl", "max_cache_ttl", "dnsforwardmax", "ednspacket_max", "queryport" ];
const LISTS = [ "server", "address", "rebind_domain", "addnhosts", "bogusnxdomain", "interface", "notinterface",
                "listen_address" ];

// dnsmasq.init passes these with config_list_foreach, which skips an option.
function list_only(v) {
	return (type(v) == "array") ? v : null;
}

function fromUci(section) {
	return {
		id: section['.name'],
		managed: true,
		domain: section.domain ?? null,
		local: section.local ?? null,
		noresolv: shell_bool(section.noresolv, false),
		rebind_protection: shell_bool(section.rebind_protection, true),
		expandhosts: shell_bool(section.expandhosts, false),
		cachesize: as_int(section.cachesize),
		port: as_int(section.port),
		domainneeded: shell_bool(section.domainneeded, true),
		boguspriv: shell_bool(section.boguspriv, true),
		filterwin2k: shell_bool(section.filterwin2k, false),
		authoritative: shell_bool(section.authoritative, true),
		readethers: shell_bool(section.readethers, true),
		leasefile: section.leasefile ?? null,
		resolvfile: section.resolvfile ?? null,
		server: list_only(section.server),
		address: list_only(section.address),
		nonwildcard: shell_bool(section.nonwildcard, true),
		strictorder: shell_bool(section.strictorder, false),
		allservers: shell_bool(section.allservers, false),
		rebind_localhost: shell_bool(section.rebind_localhost, false),
		localservice: shell_bool(section.localservice, false),
		localise_queries: shell_bool(section.localise_queries, false),
		nonegcache: shell_bool(section.nonegcache, false),
		filter_aaaa: shell_bool(section.filter_aaaa, false),
		filter_a: shell_bool(section.filter_a, false),
		logqueries: shell_bool(section.logqueries, false),
		nohosts: shell_bool(section.nohosts, false),
		min_cache_ttl: as_int(section.min_cache_ttl),
		max_cache_ttl: as_int(section.max_cache_ttl),
		dnsforwardmax: as_int(section.dnsforwardmax),
		ednspacket_max: as_int(section.ednspacket_max),
		queryport: as_int(section.queryport),
		rebind_domain: list_only(section.rebind_domain),
		addnhosts: list_only(section.addnhosts),
		bogusnxdomain: list_only(section.bogusnxdomain),
		interface: list_only(section.interface),
		notinterface: list_only(section.notinterface),
		listen_address: list_only(section.listen_address),
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	for (let k in TEXTS) if (json[k] != null) out[k] = json[k];
	for (let k in BOOLS) if (json[k] != null) out[k] = json[k] ? "1" : "0";
	for (let k in INTS) if (json[k] != null) out[k] = "" + json[k];
	for (let k in LISTS) if (type(json[k]) == "array" && length(json[k]) > 0) out[k] = json[k];
	return out;
}

// dnsmasq 2.93 keeps a null name for each of these, and `--test` passes. The daemon then
// segfaults on the first query that it forwards.
function crashes_dnsmasq(name) {
	return !match(name, /^[ -~]*$/) || length(replace(name, /\.$/, "")) > 253 ||
		length(filter(split(name, "."), (label) => length(label) > 63)) > 0;
}

function validate(json, conn, id) {
	let errs = [];
	let check = (field, bad, message) => {
		if (type(json[field]) != "array") return;
		for (let i, v in json[field])
			if (type(v) == "string" && bad(v))
				push(errs, { field: sprintf("%s[%d]", field, i), code: "invalid_format", message });
	};
	check("rebind_domain", (v) => length(filter(split(v, "/"), crashes_dnsmasq)) > 0,
	      "must hold ASCII names of at most 253 characters, with labels of at most 63: dnsmasq crashes on any other");
	check("bogusnxdomain", (v) => {
		let a = replace(trim(v), /\/0+([0-9])/, "/$1");
		return !values.is_valid_ip(a) && !values.is_valid_cidr_any(a);
	},
	      "must be an IPv4 or IPv6 address, with an optional prefix length");
	check("listen_address", (v) => length(filter(split(v, ","), (a) => !values.is_valid_ip(trim(a)))) > 0,
	      "must be an IPv4 or IPv6 address");
	let port = (v) => as_int(v) ?? 53;
	let stored = (id != null) ? conn?.uci_get("dhcp", id) : null;
	if (json.queryport > 0 && json.queryport == (json.port ?? 53)
	    && (stored == null || as_int(stored.queryport) != json.queryport || port(stored.port) != json.queryport))
		push(errs, { field: "queryport", code: "conflict",
		             message: "must not be the port on which dnsmasq answers, because dnsmasq then refuses every query that it sends upstream" });
	return errs;
}

return {
	package: "dhcp",
	type: "dnsmasq",
	// unbound reads domain and port when it forwards local names to dnsmasq.
	reload_if_running: ["dnsmasq", "unbound"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	schema_properties: {
		domain:            { type: ["string", "null"], pattern: values.DNSMASQ_TEXT_RE },
		local:             { type: ["string", "null"], pattern: values.DNSMASQ_TEXT_RE,
		                     description: "Local domain pattern (e.g. /lan/) resolved authoritatively" },
		noresolv:          { type: "boolean", default: false },
		rebind_protection: { type: "boolean", default: true },
		expandhosts:       { type: "boolean", default: false },
		cachesize:         { "x-uapi-read-nullable": true, type: "integer", minimum: 0, "x-uapi-write": { maximum: 1000000 } },
		port:              { "x-uapi-read-nullable": true, type: "integer", minimum: 0, maximum: 65535,
		                     description: "DNS port. 0 turns the DNS server of dnsmasq off, as next to another resolver" },
		domainneeded:      { type: "boolean", default: true },
		boguspriv:         { type: "boolean", default: true },
		filterwin2k:       { type: "boolean", default: false },
		authoritative:     { type: "boolean", default: true },
		readethers:        { type: "boolean", default: true },
		leasefile:         { type: ["string", "null"], pattern: FILE_RE },
		resolvfile:        { type: ["string", "null"], pattern: "^([^ \t\n\r\"*?[]*/)?([^/ \t\n\r\"]+([ \t]+[^/ \t\n\r\"#][^/ \t\n\r\"]*)*)?$",
		                     "x-uapi-write": { pattern: FILE_RE } },
		server:            { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE },
		                     description: "Upstream DNS servers, each a dnsmasq `server`, the uci `list server`. dnsmasq.init passes only the entries of a list, so a stored `option server`, which dnsmasq ignores, reads as null. A write that sends a list stores the list in its place." },
		address:           { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE },
		                     description: "Fixed answers, each a dnsmasq `address`, such as `/example.lan/192.0.2.1`, the uci `list address`. dnsmasq.init passes only the entries of a list, so a stored `option address`, which dnsmasq ignores, reads as null. A write that sends a list stores the list in its place." },
		nonwildcard:       { type: "boolean", default: true },
		strictorder:       { type: "boolean", default: false,
		                     description: "Ask the upstream servers in the order in which the resolv file lists them, not first the ones that answered last." },
		allservers:        { type: "boolean", default: false,
		                     description: "Send each query to all upstream servers, and answer with the first reply." },
		rebind_localhost:  { type: "boolean", default: false,
		                     description: "Let an upstream answer in 127.0.0.0/8 or ::1 pass the rebind protection, as a DNS blocklist service (RBL) needs. dnsmasq.init reads it only while `rebind_protection` is true." },
		localservice:      { type: "boolean", default: false,
		                     description: "Answer only DNS clients whose address is in a subnet of the router. The stock config sets it. dnsmasq ignores it when `interface`, `notinterface` or `listen_address` holds an entry." },
		localise_queries:  { type: "boolean", default: false,
		                     description: "When a name of a hosts file has several IPv4 addresses, answer only the ones in the subnet of the interface that the query came in on, if there is one. The stock config sets it." },
		nonegcache:        { type: "boolean", default: false,
		                     description: "Do not cache negative answers, such as for a name that does not exist." },
		filter_aaaa:       { type: "boolean", default: false,
		                     description: "Remove the IPv6 addresses (AAAA) from the answers. With `filter_a` too, no answer holds an address." },
		filter_a:          { type: "boolean", default: false,
		                     description: "Remove the IPv4 addresses (A) from the answers. A client without IPv6 then reaches no name." },
		logqueries:        { type: "boolean", default: false,
		                     description: "Write each DNS query to syslog, with the address of the client. The log then holds the names that each client looks up, and older lines leave it sooner." },
		nohosts:           { type: "boolean", default: false,
		                     description: "Do not read `/etc/hosts`. The hosts files of `addnhosts` and of dnsmasq.init are still read." },
		min_cache_ttl:     { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "integer", minimum: 0, "x-uapi-write": { maximum: 2147483647 },
		                     description: "Seconds that dnsmasq keeps an answer in its cache at least, for an answer with a shorter TTL. dnsmasq takes a value above 3600 as 3600, and wins over `max_cache_ttl` with it. 0 or unset keeps the TTL." },
		max_cache_ttl:     { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "integer", minimum: 0, "x-uapi-write": { maximum: 2147483647 },
		                     description: "Seconds that dnsmasq keeps an answer in its cache at most. 0 or unset sets no limit." },
		dnsforwardmax:     { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "integer", minimum: 0, "x-uapi-write": { maximum: 2147483647 },
		                     description: "DNS queries that can wait for an upstream server at the same time. dnsmasq takes 150 when it is unset. With 0, dnsmasq refuses every query that it would send upstream." },
		ednspacket_max:    { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "integer", minimum: 0, "x-uapi-write": { maximum: 65535 },
		                     description: "Largest EDNS UDP packet in bytes that dnsmasq takes and announces. dnsmasq takes 1232 when it is unset, and a value below 512 as 512. dnsmasq keeps only the low 16 bits of a stored value above 65535." },
		queryport:         { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "integer", minimum: 0, maximum: 65535,
		                     description: "Source port of every query to an upstream server. Unset, dnsmasq takes a random port for each, which protects against forged answers. 0 takes one port that the system chooses, without that protection. It must differ from `port`, which is 53 when it is unset, because dnsmasq otherwise forwards no query." },
		rebind_domain:     { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE },
		                     description: "Domains whose upstream answers can hold a private address, each a dnsmasq `rebind-domain-ok`: a name such as `example.lan`, or several as `/a.lan/b.lan/`. A name covers its subdomains. dnsmasq.init reads it only while `rebind_protection` is true. A name of more than 253 characters, with a label of more than 63 or with a character outside ASCII is an error of the section, because dnsmasq crashes on the next query with it. Write such a name in its `xn--` form. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
		addnhosts:         { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE, "x-uapi-write": { pattern: HOSTS_FILE_RE } },
		                     description: "Paths of more hosts files, or of directories of them, that dnsmasq reads and answers from. The jail of dnsmasq gets each path read-only. dnsmasq.init splits a path at whitespace and expands `*`, `?` and `[` for the jail, so a write refuses them. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
		bogusnxdomain:     { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE },
		                     description: "Addresses, each with an optional prefix length, that turn an upstream answer that holds one into a name that does not exist. dnsmasq does not start with an entry that is no address. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
		interface:         { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE, "x-uapi-write": { pattern: INTERFACE_RE } },
		                     description: "The only interfaces on which dnsmasq answers DNS and DHCP, besides loopback, each a `network/interfaces` id or a device name, where a final `*` matches any ending. Unset, dnsmasq answers on all. A list without `lan` leaves the LAN without DNS and DHCP, and so does a list that holds only names that do not exist. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
		notinterface:      { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE, "x-uapi-write": { pattern: INTERFACE_RE } },
		                     description: "Interfaces on which dnsmasq answers neither DNS nor DHCP, each a `network/interfaces` id or a device name, where a final `*` matches any ending. It wins over `interface`. An entry `lan` leaves the LAN without DNS and DHCP, and `loopback` leaves the router itself without dnsmasq. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
		listen_address:    { type: ["array", "null"], items: { type: "string", pattern: values.DNSMASQ_TEXT_RE },
		                     description: "The only addresses on which dnsmasq answers DNS and DHCP, besides the interfaces of `interface`. A list without the LAN address of the router leaves the LAN without DNS and DHCP, and without `127.0.0.1` the router itself has none, unless `interface` holds an entry. dnsmasq does not start with an entry that is no address. An IPv6 address takes no `%` zone. dnsmasq.init passes only the entries of a list, so a stored option reads as null." },
	},
};
