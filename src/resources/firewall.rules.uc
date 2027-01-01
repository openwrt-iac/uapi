let values = require('values');
let fw_bool = values.fw_bool;
let as_list = values.as_list;
let as_list_or_null = values.as_list_or_null;

const VALID_TARGETS = {
	"ACCEPT": true, "REJECT": true, "DROP": true,
	"NOTRACK": true, "MARK": true, "DSCP": true,
};

// fw4 accepts a DSCP as one of its symbolic classes (case-insensitively) or a
// number 0..63. LuCI's equivalent regex omits LE and is case-sensitive; we
// follow fw4 because it is what applies the config, so a value LuCI rejects
// but the box accepts still round-trips. Match options may be negated with a
// leading '!'; the set_* options carry NO_INVERT in fw4, and a negated value
// there makes it skip the whole section.
const DSCP_VAL = '([Cc][Ss][0-7]|[Bb][Ee]|[Ll][Ee]|[Aa][Ff][1-4][1-3]|[Ee][Ff]|0[xX][0-9a-fA-F]{1,2}|[0-9]{1,2})';

const DSCP_RE = '^' + DSCP_VAL + '$';
const DSCP_MATCH_RE = '^(![ \t]*)?' + DSCP_VAL + '$';

const DSCP_MAX = 63;
const VALID_FAMILIES = { "any": true, "ipv4": true, "ipv6": true };

function is_set(v) {
	return type(v) == "string" && v != "";
}

function fromUci(section) {
	let anonymous = !!section['.anonymous'];
	return {
		id: section['.name'],
		managed: !anonymous,
		name: section.name ?? null,
		target: values.fw_target(section.target) ?? null,
		enabled: fw_bool(section.enabled, true),
		set_mark: section.set_mark ?? null,
		set_xmark: section.set_xmark ?? null,
		set_dscp: section.set_dscp ?? null,
		...values.match_limit_from_uci(section),
		log: values.string_or_null(section.log),
		log_limit: values.string_or_null(section.log_limit),
		match: {
			src_zone: section.src ?? null,
			dest_zone: section.dest ?? null,
			src_ip: as_list_or_null(section.src_ip),
			dest_ip: as_list_or_null(section.dest_ip),
			src_port: values.as_word_list_or_null(section.src_port),
			dest_port: values.as_word_list_or_null(section.dest_port),
			proto: values.as_word_list_or_null(section.proto),
			icmp_type: values.as_word_list_or_null(section.icmp_type),
			family: values.fw_family(section.family) ?? "any",
			mark: section.mark ?? null,
			dscp: section.dscp ?? null,
			ipset: values.as_list_or_null(section.ipset),
			...values.schedule_from_uci(section),
		},
		runtime: {},
	};
}

function toUci(json) {
	let out = values.match_limit_to_uci(json);
	if (json.name != null) out.name = json.name;
	if (json.target != null) out.target = json.target;
	out.enabled = (json.enabled != null) ? (json.enabled ? "1" : "0") : [];
	if (json.set_mark != null) out.set_mark = json.set_mark;
	if (json.set_xmark != null) out.set_xmark = json.set_xmark;
	if (json.set_dscp != null) out.set_dscp = json.set_dscp;
	out.log = is_set(json.log) ? json.log : [];
	out.log_limit = is_set(json.log_limit) ? json.log_limit : [];
	let m = json.match ?? {};
	out = { ...out, ...values.schedule_to_uci(m) };
	// One option for one set, as LuCI writes it.
	if (type(m.ipset) == "array" && length(m.ipset) > 0) out.ipset = (length(m.ipset) == 1) ? m.ipset[0] : m.ipset;
	if (is_set(m.src_zone)) out.src = m.src_zone;
	if (is_set(m.dest_zone)) out.dest = m.dest_zone;
	if (type(m.src_ip) == "array" && length(m.src_ip) > 0) out.src_ip = m.src_ip;
	if (type(m.dest_ip) == "array" && length(m.dest_ip) > 0) out.dest_ip = m.dest_ip;
	if (type(m.src_port) == "array" && length(m.src_port) > 0) out.src_port = m.src_port;
	if (type(m.dest_port) == "array" && length(m.dest_port) > 0) out.dest_port = m.dest_port;
	if (type(m.proto) == "array" && length(m.proto) > 0) out.proto = m.proto;
	if (type(m.icmp_type) == "array" && length(m.icmp_type) > 0) out.icmp_type = m.icmp_type;
	if (m.family != null && m.family != "any") out.family = m.family;
	if (m.mark != null) out.mark = m.mark;
	if (m.dscp != null) out.dscp = m.dscp;
	return out;
}

// '*' is firewall4's only wildcard zone reference; the stock OpenWrt config
// ships rules with `option dest '*'` (e.g. Allow-ICMPv6-Forward). 'any' is NOT
// a synonym: parse_zone_ref resolves it against zone names, finds nothing, and
// fw4 discards the whole section, so it has to fail the existence check.
const WILDCARD_ZONES = { "*": true };

function load_zones(conn) {
	return values.section_index(conn, 'firewall', 'zone', 'name');
}

// fw4 derives the chain name from the zone (`notrack_<zone>`), so a wildcard is
// as unusable as an absent one: both leave rule.src.zone unset and fw4 discards
// the section.
const ZONE_REQUIRED_TARGETS = { "NOTRACK": true };

function range_error(field, value, max, errs) {
	if (values.masked_value_exceeds(value, max))
		push(errs, { field, code: "out_of_range",
		             message: sprintf("%J exceeds the maximum of %d", value, max) });
}

const ICMP_PROTOS = { "icmp": true, "1": true, "icmpv6": true, "ipv6-icmp": true, "58": true };
const ICMP_LABELS = { ipv4: "ICMP", ipv6: "ICMPv6" };

// A name is a network, whose addresses can be of both families.
function address_families(v) {
	let out = {};
	for (let entry in as_list(v))
		for (let a in filter(split(replace(entry, "!", " "), /[ \t]+/), (w) => w != "")) {
			let v6 = index(a, ":") >= 0;
			if (v6 || !match(a, /^[0-9]+\./)) out.ipv6 = true;
			if (!v6) out.ipv4 = true;
		}
	return out;
}

function one_family(families) {
	return (length(families) == 1) ? keys(families)[0] : null;
}

function zone_family(conn, names) {
	let found = null;
	if (conn == null) return null;
	conn.uci_foreach("firewall", "zone", function(z) {
		if (index(names, z.name) < 0) return;
		let f = values.fw_family(z.family);
		found ??= (f == "ipv4" || f == "ipv6") ? f : one_family(address_families(z.subnet));
	});
	return found;
}

// The families in which fw4 renders the rule for the protocol icmp or icmpv6. The rule, its addresses,
// a zone or a set can give one. fw4 skips icmpv6 when one of the others gives IPv4. Without one, it
// renders icmp in each family that a type, an address or the DSCP match gives, and in both when uci
// holds the family `any`.
function icmp_rule_families(m, types, conn, v6_proto, holds_any) {
	let src = address_families(m.src_ip), dest = address_families(m.dest_ip);
	let sets = values.setmatch_scope(conn, m.ipset);
	if (sets.ports) return [];
	let given = one_family(src) ?? one_family(dest) ?? zone_family(conn, [ m.src_zone, m.dest_zone ]) ?? sets.family;
	if (v6_proto) return (given == "ipv4") ? [] : [ "ipv6" ];
	let family = (m.family == "ipv4" || m.family == "ipv6") ? m.family : given;
	if (family != null) return [ family ];
	return filter(keys(ICMP_LABELS), (f) => holds_any || types[f] || src[f] || dest[f] || m.dscp != null);
}

function check_icmp_type(m, protos, changed, conn, holds_any, errs) {
	let types = as_list(m.icmp_type);
	if (length(types) == 0) return;
	let families = {}, refused = false;
	for (let i = 0; i < length(types); i++) {
		let f = values.fw_icmp_families(types[i]);
		if (f == null && type(types[i]) == "string")
			push(errs, { field: sprintf("match.icmp_type[%d]", i), code: "invalid_format",
			             message: "must be an ICMP type name that firewall4 knows, or a type or type/code of 0-255: firewall4 skips the rule otherwise" });
		refused ||= (f == null);
		families = { ...families, ...(f ?? {}) };
	}
	if (refused || !changed) return;

	let icmp = filter(map(protos, (p) => (type(p) == "string") ? lc(p) : null), (p) => ICMP_PROTOS[p]);
	if (length(icmp) == 0) {
		push(errs, { field: "match.icmp_type", code: "conflict",
		             message: "needs the protocol icmp or icmpv6: firewall4 ignores the type on any other, so this rule would match the whole protocol instead" });
		return;
	}
	let rendered = [];
	for (let p in icmp)
		push(rendered, ...icmp_rule_families(m, families, conn, p != "icmp" && p != "1", holds_any));
	for (let f in uniq(rendered))
		if (!families[f])
			push(errs, { field: "match.icmp_type", code: "conflict",
			             message: sprintf("holds no type of %s, which the protocols, the family, the addresses or the DSCP of this rule include: firewall4 leaves out a type of the other family, so this rule would match all of %s there. Add a type of it, or limit the rule to the other family",
			                              ICMP_LABELS[f], ICMP_LABELS[f]) });
}

// A later change of a zone or a set can take the family of the types away, and no write of the rule
// judges that.
function sweep_errors(section, conn) {
	let json = fromUci(section), errs = [];
	let protos = as_list(json.match.proto);
	// Any other protocol matches as the rule says, with the stored types or without them.
	if (!length(filter(protos, (p) => type(p) == "string" && ICMP_PROTOS[lc(p)]))) return errs;
	check_icmp_type(json.match, protos, true, conn, values.fw_family(section.family) == "any", errs);
	return map(filter(errs, (e) => e.code == "conflict"), (e) => ({ ...e, live: json.enabled !== false }));
}

function check_target_coupling(json, errs) {
	let t = json.target;
	let mark = is_set(json.set_mark);
	let xmark = is_set(json.set_xmark);

	if (t == "MARK") {
		if (!mark && !xmark)
			push(errs, { field: "set_mark", code: "required",
			             message: "one of set_mark or set_xmark is required when target is MARK" });
		if (mark && xmark)
			push(errs, { field: "set_xmark", code: "conflict",
			             message: "set_mark and set_xmark are mutually exclusive" });
	} else {
		if (mark)
			push(errs, { field: "set_mark", code: "conflict",
			             message: "is only valid when target is MARK; send null to clear it" });
		if (xmark)
			push(errs, { field: "set_xmark", code: "conflict",
			             message: "is only valid when target is MARK; send null to clear it" });
	}

	if (t == "DSCP") {
		if (!is_set(json.set_dscp))
			push(errs, { field: "set_dscp", code: "required",
			             message: "is required when target is DSCP" });
	} else if (is_set(json.set_dscp)) {
		push(errs, { field: "set_dscp", code: "conflict",
		             message: "is only valid when target is DSCP; send null to clear it" });
	}

}

function validate(json, conn, id, delta, partial) {
	let errs = [];
	values.fw_refused_bools(errs, conn, id, delta, partial, [ "enabled" ]);
	values.match_limit_errors(errs, json, conn, id, delta, partial);
	values.fw_refused_options(errs, conn, id, delta, partial, [ "log", "log_limit" ],
	                          (v) => type(v) != "string", "a string or null");
	values.fw_log_errors(errs, json, conn, id);

	// The request, not the stored section: LuCI stores a HELPER rule with its set_helper, and fw4 applies it.
	if (!partial && (delta ?? json).target == "HELPER")
		push(errs, { field: "target", code: "not_in_enum",
		             message: sprintf("must be one of %s: firewall4 skips a HELPER rule without set_helper, which uapi does not write, and a PUT removes it. A PATCH can send a stored HELPER back",
		                              join(", ", keys(VALID_TARGETS))) });
	if (json.target == null)
		push(errs, { field: "target", code: "required", message: "is required" });

	let m = json.match ?? {};
	if (type(m) != "object") {
		push(errs, { field: "match", code: "invalid_type",
		             message: "must be an object" });
		return errs;
	}
	values.schedule_errors(errs, json, conn, id, delta, partial);
	values.setmatch_errors(errs, json, conn, id, fromUci);

	if (ZONE_REQUIRED_TARGETS[json.target] && !(is_set(m.src_zone) && !WILDCARD_ZONES[m.src_zone])) {
		push(errs, { field: "match.src_zone", code: "required",
		             message: sprintf("a named source zone is required when target is %s", json.target) });
	}

	for (let key in ["src_port", "dest_port"]) {
		let ports = as_list(m[key]);
		for (let i = 0; i < length(ports); i++) {
			let p = values.port_problem(ports[i], true);
			if (p != null)
				push(errs, { field: sprintf("match.%s[%d]", key, i), code: p.code, message: p.message });
		}
	}

	for (let key in ["src_ip", "dest_ip"]) {
		let addrs = as_list(m[key]);
		for (let i = 0; i < length(addrs); i++) {
			let a = values.address_problem(addrs[i]);
			if (a != null)
				push(errs, { field: sprintf("match.%s[%d]", key, i), code: a.code, message: a.message });
		}
	}

	if (type(json.name) == "string" && length(json.name) > values.NAME_MAX)
		push(errs, { field: "name", code: "out_of_range",
		             message: sprintf("must be at most %d bytes: firewall4 renders it into an nftables comment, which nft caps at 128 bytes", values.NAME_MAX) });

	let protos = as_list(m.proto);
	let proto_ok = true;
	for (let i = 0; i < length(protos); i++) {
		let pp = values.proto_problem(protos[i]);
		if (pp != null)
			push(errs, { field: sprintf("match.proto[%d]", i), code: pp.code, message: pp.message });
		if (pp != null || type(protos[i]) != "string")
			proto_ok = false;
	}

	// A rule has no ensure_tcpudp rewrite, so even a wildcard drops the ports and
	// leaves a rule matching the whole protocol. Only worth saying once the
	// protocols themselves parse: an unresolvable token fails the entire ruleset
	// rather than widening one rule, so claiming the latter would misdescribe it.
	if (proto_ok
	    && (length(as_list(m.src_port)) > 0 || length(as_list(m.dest_port)) > 0)
	    && values.port_proto_conflict(protos, false))
		push(errs, { field: "match.proto", code: "conflict",
		             message: "firewall4 keeps a port match only on tcp or udp, so this rule would match the whole protocol instead" });

	if (proto_ok) {
		let stored = (conn != null && id != null) ? conn.uci_get("firewall", id) : null;
		let enables = json.enabled !== false && fw_bool(stored?.enabled, true) === false;
		let changed = enables || values.match_changed(conn, id, fromUci, m,
			[ "icmp_type", "proto", "family", "src_ip", "dest_ip", "dscp", "ipset", "src_zone", "dest_zone" ]);
		// A PUT removes a stored `any`, and a PATCH keeps it.
		let holds_any = partial && m.family == "any" && values.fw_family(stored?.family) == "any";
		check_icmp_type(m, protos, changed, conn, holds_any, errs);
	}

	check_target_coupling(json, errs);
	range_error("set_mark", json.set_mark, values.MARK_MAX, errs);
	range_error("set_xmark", json.set_xmark, values.MARK_MAX, errs);
	range_error("set_dscp", json.set_dscp, DSCP_MAX, errs);
	range_error("match.mark", m.mark, values.MARK_MAX, errs);
	range_error("match.dscp", m.dscp, DSCP_MAX, errs);

	if (conn != null && m.src_zone != null && m.src_zone != "" && !WILDCARD_ZONES[m.src_zone]) {
		let zones = load_zones(conn);
		if (!zones[m.src_zone]) {
			push(errs, { field: "match.src_zone", code: "conflict",
			             message: sprintf("zone %J does not exist", m.src_zone) });
		}
	}
	if (conn != null && m.dest_zone != null && m.dest_zone != "" && !WILDCARD_ZONES[m.dest_zone]) {
		let zones = load_zones(conn);
		if (!zones[m.dest_zone]) {
			push(errs, { field: "match.dest_zone", code: "conflict",
			             message: sprintf("zone %J does not exist", m.dest_zone) });
		}
	}

	return errs;
}

return {
	package: "firewall",
	type: "rule",
	reload: ["firewall"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	sweep_errors: sweep_errors,
	openapi_singular: "firewall rule",
	// `match` was genuinely required while every rule needed a source zone.
	// Relaxing src_zone to NOTRACK-only made a match-less rule valid (it lands
	// in the output chain), and the server accepts one, so listing it here
	// described a constraint that no longer exists. The NOTRACK case that does
	// need a match is expressed conditionally below.
	openapi_required: ["target"],
	openapi_conditional: [
		{ if:   { properties: { target: { const: "NOTRACK" } }, required: ["target"] },
		  then: { properties: { match: { type: "object", required: ["src_zone"] } },
		          required: ["match"] } },
		{ if:   { properties: { target: { const: "MARK" } }, required: ["target"] },
		  then: { anyOf: [ { required: ["set_mark"] }, { required: ["set_xmark"] } ] } },
		{ if:   { properties: { target: { const: "DSCP" } }, required: ["target"] },
		  then: { required: ["set_dscp"] } },
	],
	schema_properties: {
		name:    { type: ["string", "null"], "x-uapi-write": { maxLength: values.NAME_MAX },
		           description: sprintf("Human-readable label for this rule. A write takes at most %d bytes, because firewall4 renders it into an nftables comment. A name with non-ASCII characters reaches that limit with fewer characters.", values.NAME_MAX) },
		target:  { "x-uapi-read-nullable": true, type: "string", enum: [ ...keys(VALID_TARGETS), "HELPER" ],
		           "x-uapi-write": { enum: keys(VALID_TARGETS) },
		           description: "A read also gives HELPER, which LuCI writes for a conntrack helper rule. uapi does not model the helper, so a write refuses a change to it. A PATCH that sends a stored HELPER back passes, and a PUT answers 422 for it, because a PUT removes the set_helper option, and firewall4 skips a HELPER rule without it. A target of NOTRACK requires `match.src_zone`, a named zone other than `*`" },
		enabled: { "x-uapi-read-nullable": true, type: "boolean", default: true, description: values.FW_BOOL_REFUSED },
		set_mark: { type: ["string", "null"], pattern: values.MARK_RE,
		            description: "Mark to set, as value or value/mask (decimal or 0x hex, 32-bit). Requires target MARK; mutually exclusive with set_xmark" },
		set_xmark: { type: ["string", "null"], pattern: values.MARK_RE,
		             description: "Mark to XOR, as value or value/mask (decimal or 0x hex, 32-bit). Requires target MARK; mutually exclusive with set_mark" },
		set_dscp: { type: ["string", "null"], pattern: DSCP_RE,
		            description: "DSCP class to apply: a symbolic name (CS0-CS7, BE, LE, AF11-AF43, EF, case-insensitive) or a number 0-63. Requires target DSCP" },
		...values.match_limit_schema("rule"),
		log: values.log_schema("rule", ", and a rule of target REJECT or DROP then also keeps its packets out of the log of the zone. firewall4 before 2026-12-29 still logs them there"),
		log_limit: values.log_limit_schema("rule"),
		match: {
			type: "object",
			description: "A target of NOTRACK requires `src_zone` here, a named zone other than `*`.",
			properties: {
				src_zone:  { type: ["string", "null"] },
				dest_zone: { type: ["string", "null"] },
				src_ip:    { type: ["array", "null"], items: { type: "string" } },
				dest_ip:   { type: ["array", "null"], items: { type: "string" } },
				src_port:  { type: ["array", "null"], items: { type: "string", pattern: values.PORT_MATCH_RE } },
				dest_port: { type: ["array", "null"], items: { type: "string", pattern: values.PORT_MATCH_RE } },
				proto:     { type: ["array", "null"], items: { type: "string", pattern: values.PROTO_RE },
				             description: "Match protocols by name or number, e.g. tcp, udp, gre, sctp, 47, or the wildcards all / any / tcpudp. Every protocol must be tcp or udp when a port is matched, because firewall4 keeps a port match only on those and would otherwise emit a rule matching the whole protocol. Defaults to tcpudp when unset" },
				icmp_type: { type: ["array", "null"], items: { type: "string" },
				             description: "Match ICMP types by the names of firewall4, such as echo-request, or by number, as type or type/code, such as 130/0. A type name that only ICMP or only ICMPv6 has matches in that family alone. `any` matches only the type 255, so leave the field out to match every type. Needs icmp or icmpv6 in `proto`, because firewall4 ignores it on any other protocol and would match the whole protocol instead. The list must hold a type of each family that the rule matches, for the same reason. These are the `family`, or the one of the addresses or of the zone, or both, and always IPv6 for the protocol icmpv6." },
				family:    { type: "string", enum: keys(VALID_FAMILIES), default: "any" },
				mark:      { type: ["string", "null"], pattern: values.MARK_MATCH_RE,
				             description: "Match fwmark as value or value/mask, optionally negated with a leading '!'" },
				dscp:      { type: ["string", "null"], pattern: DSCP_MATCH_RE,
				             description: "Match DSCP class or value, optionally negated with a leading '!'" },
				ipset:     values.SETMATCH_SCHEMA,
				...values.schedule_schema(),
			},
		},
	},
};
