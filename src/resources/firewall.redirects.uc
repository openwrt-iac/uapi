let values = require('values');
let hints = require('openapi_hints');
let fw_bool = values.fw_bool;
let as_list = values.as_list;
let as_list_or_null = values.as_list_or_null;

const TARGETS = [ "DNAT", "SNAT" ];
const VALID_FAMILIES = { "any": true, "ipv4": true, "ipv6": true };
const VALID_REFLECTION_SRC = { "internal": true, "external": true };


// fw4 marks only proto, src_mac and reflection_zone as list options on a `config redirect`;
// the rest are scalars, and its parse_opt refuses a list outright, discarding the whole
// section. They were arrays capped at one entry until 3.0.0, because narrowing the type
// needed a major: the cap was a runtime 422 at apply, where a scalar makes the same mistake a
// type error before anything is written. LuCI models them the same way, passing no multiple
// flag to addIPOption on the forwards form where the rules form passes one.
const SCALAR_MATCH_KEYS = [
	"src_ip", "src_port", "src_dport", "src_dip", "dest_ip", "dest_port",
];

function is_set(v) {
	return type(v) == "string" && v != "";
}

function fromUci(section) {
	let anonymous = !!section['.anonymous'];
	return {
		id: section['.name'],
		managed: !anonymous,
		name: section.name ?? null,
		target: values.fw_target(section.target, TARGETS, "DNAT") ?? "DNAT",
		enabled: fw_bool(section.enabled, true),
		...values.match_limit_from_uci(section),
		log: values.string_or_null(section.log),
		log_limit: values.string_or_null(section.log_limit),
		match: {
			src_zone: section.src ?? null,
			dest_zone: section.dest ?? null,
			src_ip: as_list(section.src_ip)[0] ?? null,
			src_port: as_list(section.src_port)[0] ?? null,
			src_dport: as_list(section.src_dport)[0] ?? null,
			src_dip: as_list(section.src_dip)[0] ?? null,
			dest_ip: as_list(section.dest_ip)[0] ?? null,
			dest_port: as_list(section.dest_port)[0] ?? null,
			proto: values.as_word_list_or_null(section.proto),
			family: values.fw_family(section.family) ?? "any",
			mark: section.mark ?? null,
			ipset: values.as_list_or_null(section.ipset),
			...values.schedule_from_uci(section),
		},
		reflection: fw_bool(section.reflection, null),
		reflection_src: values.fw_enum(section.reflection_src, keys(VALID_REFLECTION_SRC)) ?? null,
		reflection_zone: as_list_or_null(section.reflection_zone),
		runtime: {},
	};
}

function toUci(json) {
	let out = values.match_limit_to_uci(json);
	if (json.name != null) out.name = json.name;
	if (json.target != null) out.target = json.target;
	out.enabled = (json.enabled != null) ? (json.enabled ? "1" : "0") : [];
	out.log = is_set(json.log) ? json.log : [];
	out.log_limit = is_set(json.log_limit) ? json.log_limit : [];
	let m = json.match ?? {};
	out = { ...out, ...values.schedule_to_uci(m) };
	// One option for one set, as LuCI writes it.
	if (type(m.ipset) == "array" && length(m.ipset) > 0) out.ipset = (length(m.ipset) == 1) ? m.ipset[0] : m.ipset;
	if (is_set(m.src_zone)) out.src = m.src_zone;
	if (is_set(m.dest_zone)) out.dest = m.dest_zone;
	for (let key in SCALAR_MATCH_KEYS) {
		if (is_set(m[key])) out[key] = m[key];
	}
	if (type(m.proto) == "array" && length(m.proto) > 0) out.proto = m.proto;
	if (m.family != null && m.family != "any") out.family = m.family;
	if (m.mark != null) out.mark = m.mark;
	out.reflection = (json.reflection != null) ? (json.reflection ? "1" : "0") : [];
	if (json.reflection_src != null) out.reflection_src = json.reflection_src;
	if (type(json.reflection_zone) == "array" && length(json.reflection_zone) > 0)
		out.reflection_zone = json.reflection_zone;
	return out;
}

function validate(json, conn, id, delta, partial) {
	let errs = [];
	values.fw_refused_bools(errs, conn, id, delta, partial, [ "enabled", "reflection" ]);
	values.match_limit_errors(errs, json, conn, id, delta, partial);
	values.fw_refused_options(errs, conn, id, delta, partial, [ "log", "log_limit" ],
	                          (v) => type(v) != "string", "a string or null");
	values.fw_log_errors(errs, json, conn, id);

	let m = json.match ?? {};
	if (type(m) != "object") {
		push(errs, { field: "match", code: "invalid_type", message: "must be an object" });
		return errs;
	}
	values.schedule_errors(errs, json, conn, id, delta, partial);
	values.setmatch_errors(errs, json, conn, id, fromUci);

	values.require_present(errs, m, "src_zone", "match.src_zone");

	// target defaults to DNAT in fromUci, but validate sees the raw body, so a
	// request that omits it arrives as null and still means DNAT.
	if ((json.target ?? "DNAT") == "DNAT") {
		let dip = m.dest_ip;
		if (is_set(dip)) {
			if (substr(dip, 0, 1) == "!")
				push(errs, { field: "match.dest_ip", code: "invalid_format",
				             message: "must not be negated when target is DNAT" });
			else if (values.has_noncontiguous_mask(dip))
				push(errs, { field: "match.dest_ip", code: "invalid_format",
				             message: "must not use a non-contiguous mask when target is DNAT" });
		}
	}

	// fw4's snat branch bails out unless the section names a real destination
	// zone and carries a src_dip to rewrite to, and it refuses a negated one.
	// Each of those produces a section the router drops on the floor.
	if (json.target == "SNAT") {
		if (!is_set(m.dest_zone) || m.dest_zone == "*")
			push(errs, { field: "match.dest_zone", code: "required",
			             message: "a named destination zone is required when target is SNAT" });
		let dip = m.src_dip;
		if (!is_set(dip))
			push(errs, { field: "match.src_dip", code: "required",
			             message: "the source address to rewrite to is required when target is SNAT" });
		else if (substr(dip, 0, 1) == "!")
			push(errs, { field: "match.src_dip", code: "invalid_format",
			             message: "must not be negated" });
		else if (values.has_noncontiguous_mask(dip))
			push(errs, { field: "match.src_dip", code: "invalid_format",
			             message: "must not use a non-contiguous mask" });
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

	for (let key in ["src_ip", "dest_ip", "src_dip"]) {
		let a = is_set(m[key]) ? values.address_problem(m[key]) : null;
		if (a != null)
			push(errs, { field: "match." + key, code: a.code, message: a.message });
	}

	let has_port = false;
	for (let key in ["src_port", "src_dport", "dest_port"]) {
		if (!is_set(m[key])) continue;
		has_port = true;
		let p = values.port_problem(m[key], true);
		if (p != null)
			push(errs, { field: "match." + key, code: p.code, message: p.message });
	}

	// A redirect has no ensure_tcpudp rewrite, so even a wildcard drops the ports
	// and leaves a redirect matching the whole protocol. Only worth saying once
	// the protocols themselves parse: an unresolvable token fails the entire
	// ruleset rather than widening one redirect.
	if (proto_ok && has_port && values.port_proto_conflict(protos, false))
		push(errs, { field: "match.proto", code: "conflict",
		             message: "firewall4 keeps a port match only on tcp or udp, so this redirect would match the whole protocol instead" });

	if (values.masked_value_exceeds(m.mark, values.MARK_MAX))
		push(errs, { field: "match.mark", code: "out_of_range",
		             message: sprintf("%J exceeds the maximum of %d", m.mark, values.MARK_MAX) });

	if (conn != null
	    && ((m.src_zone != null && m.src_zone != "")
	        || (m.dest_zone != null && m.dest_zone != ""))) {
		let zones = values.section_index(conn, 'firewall', 'zone', 'name');
		if (m.src_zone != null && m.src_zone != "" && !zones[m.src_zone])
			push(errs, { field: "match.src_zone", code: "conflict",
			             message: sprintf("zone %J does not exist", m.src_zone) });
		if (m.dest_zone != null && m.dest_zone != "" && m.dest_zone != "*" && !zones[m.dest_zone])
			push(errs, { field: "match.dest_zone", code: "conflict",
			             message: sprintf("zone %J does not exist", m.dest_zone) });

		let rzones = as_list(json.reflection_zone);
		for (let i = 0; i < length(rzones); i++) {
			if (!zones[rzones[i]])
				push(errs, { field: sprintf("reflection_zone[%d]", i), code: "conflict",
				             message: sprintf("zone %J does not exist", rzones[i]) });
		}
	}

	return errs;
}

return {
	package: "firewall",
	type: "redirect",
	reload: ["firewall"],
	fromUci: fromUci,
	toUci: toUci,
	validate: validate,
	openapi_singular: "firewall redirect",
	openapi_required: ["match"],
	openapi_conditional: [
		hints.match_requires_src_zone,
		// Mirrors the SNAT branch of validate(): firewall4 discards the section
		// without a named destination zone and an address to rewrite to.
		{ if:   { properties: { target: { const: "SNAT" } }, required: ["target"] },
		  then: { properties: { match: { type: "object",
		                                 required: ["dest_zone", "src_dip"] } },
		          required: ["match"] } },
	],
	schema_properties: {
		target: { type: "string", enum: TARGETS, default: "DNAT",
		          description: "DNAT forwards an incoming connection onward. SNAT rewrites the source of forwarded traffic and additionally needs match.dest_zone and match.src_dip; it is the legacy spelling, and LuCI migrates such sections to firewall/nat, so prefer that resource for new source NAT" },
		...values.match_limit_schema("redirect"),
		log: values.log_schema("redirect"),
		log_limit: values.log_limit_schema("redirect"),
		match: {
			type: "object",
			required: ["src_zone"],
			properties: {
				src_zone:  { type: ["string", "null"] },
				dest_zone: { type: ["string", "null"] },
				src_ip:    { type: ["string", "null"],
				             description: "Match source address. firewall4 accepts one value per redirect, resolving an address, a prefix in either family, or a uci network name" },
				src_port:  { type: ["string", "null"], pattern: values.PORT_MATCH_RE,
				             description: "Match source port or range, one value per redirect" },
				src_dport: { type: ["string", "null"], pattern: values.PORT_MATCH_RE,
				             description: "With target DNAT, the incoming destination port or range to match. With target SNAT, the source port to rewrite to. One value per redirect" },
				src_dip:   { type: ["string", "null"],
				             description: "With target DNAT, the external destination address to match, which also selects the address used for NAT reflection. With target SNAT, the source address to rewrite to, and required. One value per redirect" },
				dest_ip:   { type: ["string", "null"],
				             description: "Rewrite destination address, one value per redirect" },
				dest_port: { type: ["string", "null"], pattern: values.PORT_MATCH_RE,
				             description: "Rewrite destination port or range, one value per redirect" },
				proto:     { type: ["array", "null"], items: { type: "string", pattern: values.PROTO_RE },
				             description: "Match protocols by name or number, e.g. tcp, udp, gre, sctp, 47, or the wildcards all / any / tcpudp. Every protocol must be tcp or udp when a port is matched, because firewall4 keeps a port match only on those and would otherwise emit a redirect matching the whole protocol. Defaults to tcpudp when unset" },
				family:    { type: "string", enum: keys(VALID_FAMILIES), default: "any" },
				mark:      { type: ["string", "null"], pattern: values.MARK_MATCH_RE,
				             description: "Match fwmark as value or value/mask, optionally negated with a leading '!'" },
				ipset:     values.SETMATCH_SCHEMA,
				...values.schedule_schema(),
			},
		},
		reflection: { "x-uapi-read-nullable": true, type: "boolean",
		              description: "Enable NAT loopback / hairpinning for this redirect. Unset, it reads null, and fw4 applies true. " + values.FW_BOOL_REFUSED },
		reflection_src: { "x-uapi-read-nullable": true, type: "string", enum: keys(VALID_REFLECTION_SRC),
		                  description: "Source address used for hairpinned packets: internal LAN or external WAN" },
		reflection_zone: { type: ["array", "null"], items: { type: "string" },
		                   description: "Zones in which NAT reflection is allowed (uci list reflection_zone)" },
		name:    { type: ["string", "null"], "x-uapi-write": { maxLength: values.NAME_MAX },
		           description: sprintf("Human-readable label for this redirect. A write takes at most %d bytes, because firewall4 renders it into an nftables comment. A name with non-ASCII characters reaches that limit with fewer characters.", values.NAME_MAX) },
		enabled: { "x-uapi-read-nullable": true, type: "boolean", default: true, description: values.FW_BOOL_REFUSED },
	},
};
