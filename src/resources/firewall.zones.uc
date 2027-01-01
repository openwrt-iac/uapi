let values = require('values');
let fw_bool = values.fw_bool;
let as_list_or_null = values.as_list_or_null;

const POLICIES = [ "ACCEPT", "REJECT", "DROP" ];
const VALID_FAMILIES = { "any": true, "ipv4": true, "ipv6": true };

const BOOLS = [ "masq", "masq6", "masq_allow_invalid", "mtu_fix" ];

// fw4's parse_int is `+val`, and it tests bits of the result, so the fraction of 1.5 does not count.
function log_bits(v) {
	let n = (type(v) == "string") ? int(+v) : null;
	return (type(n) == "int") ? n : null;
}

function fromUci(section) {
	let anonymous = !!section['.anonymous'];
	return {
		id: section['.name'],
		managed: !anonymous,
		name: section.name ?? null,
		input: values.fw_enum(section.input, POLICIES),
		output_policy: values.fw_enum(section.output, POLICIES),
		forward: values.fw_enum(section.forward, POLICIES),
		network: as_list_or_null(section.network),
		masq: fw_bool(section.masq, false),
		masq6: fw_bool(section.masq6, false),
		masq_src: values.as_word_list_or_null(section.masq_src),
		masq_dest: values.as_word_list_or_null(section.masq_dest),
		masq_allow_invalid: fw_bool(section.masq_allow_invalid, false),
		mtu_fix: fw_bool(section.mtu_fix, false),
		log: (section.log == null) ? 0 : log_bits(section.log),
		log_limit: values.string_or_null(section.log_limit),
		family: values.fw_family(section.family) ?? "any",
		runtime: {},
	};
}

function toUci(json) {
	let out = {};
	if (json.name != null) out.name = json.name;
	if (json.input != null) out.input = json.input;
	if (json.output_policy != null) out.output = json.output_policy;
	if (json.forward != null) out.forward = json.forward;
	if (type(json.network) == "array" && length(json.network) > 0) out.network = json.network;
	for (let opt in BOOLS)
		out[opt] = (json[opt] != null) ? (json[opt] ? "1" : "0") : [];
	if (type(json.masq_src) == "array" && length(json.masq_src) > 0) out.masq_src = json.masq_src;
	if (type(json.masq_dest) == "array" && length(json.masq_dest) > 0) out.masq_dest = json.masq_dest;
	out.log = (json.log != null) ? "" + json.log : [];
	out.log_limit = (type(json.log_limit) == "string" && json.log_limit != "") ? json.log_limit : [];
	if (json.family != null && json.family != "any") out.family = json.family;
	return out;
}

// fw4 resolves a bare word against the interfaces that netifd reports, and skips the zone when none has
// the name, where a rule only loses itself. An interface of the config that netifd does not have yet
// passes, and so does one that only netifd has, such as wan_6. netifd never creates a disabled one, and
// it can still list one that a write has just disabled.
function is_network(conn, name) {
	if (conn == null) return true;
	let stored = conn.uci_get("network", name);
	if (stored?.['.type'] == "interface") return !values.platform_bool(stored.disabled, false);
	let dump;
	try { dump = conn.call("network.interface", "dump", {}); }
	catch (e) { return true; }
	return type(dump?.interface) != "array" || length(filter(dump.interface, (i) => i.interface == name)) > 0;
}

function validate(json, conn, id, delta, partial) {
	let errs = [];

	values.require_present(errs, json, "name");
	values.fw_refused_bools(errs, conn, id, delta, partial, BOOLS);
	values.fw_refused_options(errs, conn, id, delta, partial, [ "log" ], (v) => log_bits(v) == null, "an integer or null");
	values.fw_refused_options(errs, conn, id, delta, partial, [ "log_limit" ], (v) => type(v) != "string", "a string or null");
	values.fw_limit_errors(errs, "log_limit", json.log_limit, 0, true);

	for (let key in [ "masq_src", "masq_dest" ]) {
		let nets = values.as_list(json[key]);
		for (let i = 0; i < length(nets); i++) {
			if (type(nets[i]) != "string") continue;
			let field = sprintf("%s[%d]", key, i);
			let v = replace(nets[i], /^[ \t]*![ \t]*/, "!");
			let a = values.address_problem(v);
			if (a != null)
				push(errs, { field, code: a.code, message: a.message + ": fw4 skips the whole zone otherwise" });
			else if (!match(v, /[.:]/) && !is_network(conn, replace(v, "!", "")))
				push(errs, { field, code: "conflict",
				             message: "names no network interface that is enabled, so fw4 would skip the whole zone" });
		}
	}

	return errs;
}

return {
	package: "firewall",
	type: "zone",
	reload: ["firewall"],
	unique_field: "name",
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	openapi_singular: "firewall zone",
	openapi_required: ["name"],
	schema_properties: {
		name:    { type: ["string", "null"], pattern: "^[a-zA-Z_.][a-zA-Z0-9/_.-]*$", "x-uapi-write": { pattern: "^[a-zA-Z_][a-zA-Z0-9_-]*$" },
		           description: "Zone name. A write takes a letter or an underscore, then letters, digits, dashes and underscores, and a read also gives the dots and slashes that firewall4 takes. firewall4 skips a zone whose name starts with a digit or a dash, so a write refuses it, and a stored one blocks every write of the section." },
		input:         { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "string", enum: POLICIES,
		                 description: "Unset, fw4 applies the `input` of firewall/defaults, and DROP when that has none, as LuCI shows it. The read gives null then, so a write of the read keeps the zone on the policy of firewall/defaults. A PUT that leaves the field out, or a null, removes the option, and the zone takes the policy of firewall/defaults again." },
		output_policy: { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "string", enum: POLICIES,
		                 description: "Renamed on the wire from uci's `output` (HCL block keyword). Unset, fw4 applies the `output_policy` of firewall/defaults, and DROP when that has none, as LuCI shows it. The read gives null then, so a write of the read keeps the zone on the policy of firewall/defaults. A PUT that leaves the field out, or a null, removes the option, and the zone takes the policy of firewall/defaults again." },
		forward:       { "x-uapi-read-nullable": true, "x-uapi-clear-on-omit": true, type: "string", enum: POLICIES,
		                 description: "Unset, fw4 applies the `forward` of firewall/defaults, and DROP when that has none, as LuCI shows it. The read gives null then, so a write of the read keeps the zone on the policy of firewall/defaults. A PUT that leaves the field out, or a null, removes the option, and the zone takes the policy of firewall/defaults again." },
		family:  { type: "string", enum: keys(VALID_FAMILIES), default: "any" },
		network: { type: ["array", "null"], items: { type: "string" } },
		masq:    { "x-uapi-read-nullable": true, type: "boolean", default: false,
		           description: "Enable IPv4 masquerading on this zone. " + values.FW_BOOL_REFUSED },
		masq6:   { "x-uapi-read-nullable": true, type: "boolean", default: false,
		           description: "Enable IPv6 masquerading on this zone. " + values.FW_BOOL_REFUSED },
		masq_src:  { type: ["array", "null"], items: { type: "string" },
		             description: "Masquerade only traffic from these sources: addresses, prefixes, address ranges or names of network interfaces, each negated with a leading '!'. An entry limits only the masquerading of its own address family, so with IPv6 prefixes alone `masq` still masquerades all IPv4 traffic. A network without an address of a family, such as one that is down, matches nothing, so fw4 masquerades nothing of that family when no other entry has one. firewall4 before 2026-12-29 masquerades all of it. fw4 skips the whole zone for an entry that it cannot resolve, so a write refuses one, and also the name of an interface that is disabled, or that neither the network config nor netifd has." },
		masq_dest: { type: ["array", "null"], items: { type: "string" },
		             description: "Masquerade only traffic to these destinations, in the forms and with the rules of `masq_src`." },
		masq_allow_invalid: { "x-uapi-read-nullable": true, type: "boolean", default: false,
		                      description: "Leave out the rule that drops forwarded traffic of the conntrack state invalid, which fw4 adds to a zone that masquerades. Asymmetric routes can need it. " + values.FW_BOOL_REFUSED },
		mtu_fix: { "x-uapi-read-nullable": true, type: "boolean", default: false,
		           description: "Clamp MSS to PMTU for traffic in this zone. " + values.FW_BOOL_REFUSED },
		log:     { "x-uapi-read-nullable": true, type: "integer", default: 0, "x-uapi-write": { minimum: 0 },
		           description: "What to log, as a sum of bits: 1 for the packets that the zone rejects or drops, which LuCI calls the filter table, except those of a rule with `log` 0, and 2 for the packets that `mtu_fix` changes, which LuCI calls the mangle table. 0 logs nothing. A stored list or a value that is no number reads null and is an error of the section, because fw4 then skips the zone. A write of the field replaces such a value, and a null removes it." },
		log_limit: { type: ["string", "null"], "x-uapi-clear-on-omit": true,
		             description: "The most log messages of the zone, " + values.LIMIT_FORM + " It also limits the log of a rule or redirect of the zone that has no `log_limit`." },
	},
};
