#!/usr/bin/ucode

'use strict';

push(REQUIRE_SEARCH_PATH, "./src/lib/*.uc");

let fs = require('fs');
let errors_mod = require('errors');

function read_version() {
	let f = fs.open("VERSION", "r");
	if (!f) die("VERSION file not found at repo root");
	let v = trim(f.read("all") ?? "");
	f.close();
	if (v == "") die("VERSION file is empty");
	return v;
}

const VERSION = read_version();

const ENDPOINTS = [
	{ path: "/firewall/rules",        file: "firewall.rules.uc",        kind: "crud", domain: "firewall", subresource: "rules" },
	{ path: "/firewall/zones",        file: "firewall.zones.uc",        kind: "crud", domain: "firewall", subresource: "zones" },
	{ path: "/firewall/redirects",    file: "firewall.redirects.uc",    kind: "crud", domain: "firewall", subresource: "redirects" },
	// Deliberately singular, and the only curated collection that is. Every
	// other segment is the plural of its uci section type, but "nats" reads
	// badly and "nat_rules" would diverge from `config nat`, which is also what
	// LuCI calls it. The path, the `firewall:nat` scope and the FirewallNat
	// schema all became load-bearing at 2.4.0, so this is not a wart to tidy up
	// later; lint_openapi_shape.uc allowlists it so the exception stays a
	// recorded decision rather than a thing someone renames on sight.
	{ path: "/firewall/nat",          file: "firewall.nat.uc",          kind: "crud", domain: "firewall", subresource: "nat" },
	{ path: "/firewall/forwardings",  file: "firewall.forwardings.uc",  kind: "crud", domain: "firewall", subresource: "forwardings" },
	{ path: "/firewall/ipsets",       file: "firewall.ipsets.uc",       kind: "crud", domain: "firewall", subresource: "ipsets" },
	{ path: "/firewall/defaults",     file: "firewall.defaults.uc",     kind: "singleton", domain: "firewall", subresource: "defaults" },
	{ path: "/network/interfaces",       file: "network.interfaces.uc",       kind: "crud", domain: "network", subresource: "interfaces" },
	{ path: "/network/devices",          file: "network.devices.uc",          kind: "crud", domain: "network", subresource: "devices" },
	{ path: "/network/routes",           file: "network.routes.uc",           kind: "crud", domain: "network", subresource: "routes" },
	{ path: "/network/rules",            file: "network.rules.uc",            kind: "crud", domain: "network", subresource: "rules" },
	{ path: "/network/bridge_vlans",     file: "network.bridge_vlans.uc",     kind: "crud", domain: "network", subresource: "bridge_vlans" },
	{ path: "/network/wireguard_peers",  file: "network.wireguard_peers.uc",  kind: "crud", domain: "network", subresource: "wireguard_peers" },
	{ path: "/network/wireguard_kernel_peers", file: "network.wireguard_kernel_peers.uc", kind: "collection", domain: "network", subresource: "wireguard_kernel_peers" },
	{ path: "/wireless/devices",    file: "wireless.devices.uc",    kind: "crud", domain: "wireless", subresource: "devices" },
	{ path: "/wireless/interfaces", file: "wireless.interfaces.uc", kind: "crud", domain: "wireless", subresource: "interfaces" },
	{ path: "/dhcp/hosts",          file: "dhcp.hosts.uc",          kind: "crud", domain: "dhcp",     subresource: "hosts" },
	{ path: "/dhcp/domains",        file: "dhcp.domains.uc",        kind: "crud",       domain: "dhcp", subresource: "domains" },
	{ path: "/dhcp/cnames",         file: "dhcp.cnames.uc",         kind: "crud",       domain: "dhcp", subresource: "cnames" },
	{ path: "/dhcp/leases",         file: "dhcp.leases.uc",         kind: "collection", domain: "dhcp", subresource: "leases" },
	{ path: "/dhcp/servers",        file: "dhcp.servers.uc",        kind: "crud",       domain: "dhcp", subresource: "servers" },
	{ path: "/dhcp/dnsmasq",        file: "dhcp.dnsmasq.uc",        kind: "singleton",  domain: "dhcp", subresource: "dnsmasq" },
	{ path: "/dhcp/odhcpd",         file: "dhcp.odhcpd.uc",         kind: "singleton",  domain: "dhcp", subresource: "odhcpd" },
	{ path: "/system",              file: "system.uc",              kind: "singleton", domain: "system" },
	{ path: "/system/timeservers",  file: "system.timeservers.uc",  kind: "crud",      domain: "system",   subresource: "timeservers" },
	{ path: "/dropbear/instances",  file: "dropbear.instances.uc",  kind: "crud",      domain: "dropbear", subresource: "instances" },
	{ path: "/uhttpd/instances",    file: "uhttpd.instances.uc",    kind: "crud",      domain: "uhttpd",   subresource: "instances" },
	{ path: "/uhttpd/certs",        file: "uhttpd.certs.uc",        kind: "crud",      domain: "uhttpd",   subresource: "certs" },
	{ path: "/unbound/server",      file: "unbound.server.uc",      kind: "singleton", domain: "unbound",  subresource: "server" },
	{ path: "/unbound/srv",         file: "unbound.srv.uc",         kind: "singleton", domain: "unbound",  subresource: "srv" },
	{ path: "/unbound/ext",         file: "unbound.ext.uc",         kind: "singleton", domain: "unbound",  subresource: "ext" },
	{ path: "/sqm/queues",          file: "sqm.queues.uc",          kind: "crud",      domain: "sqm",      subresource: "queues" },
	{ path: "/snmpd/agents",        file: "snmpd.agents.uc",        kind: "crud",      domain: "snmpd",    subresource: "agents" },
	{ path: "/snmpd/com2secs",      file: "snmpd.com2secs.uc",      kind: "crud",      domain: "snmpd",    subresource: "com2secs" },
	{ path: "/snmpd/groups",        file: "snmpd.groups.uc",        kind: "crud",      domain: "snmpd",    subresource: "groups" },
	{ path: "/snmpd/accesses",      file: "snmpd.accesses.uc",      kind: "crud",      domain: "snmpd",    subresource: "accesses" },
	{ path: "/snmpd/system",        file: "snmpd.system.uc",        kind: "singleton", domain: "snmpd",    subresource: "system" },
	{ path: "/lldpd/config",        file: "lldpd.config.uc",        kind: "singleton", domain: "lldpd",    subresource: "config" },
	{ path: "/prometheus_node_exporter_lua/config", file: "prometheus_node_exporter_lua.config.uc", kind: "singleton", domain: "prometheus_node_exporter_lua", subresource: "config" },
	{ path: "/vnstat/config",       file: "vnstat.config.uc",       kind: "singleton", domain: "vnstat",   subresource: "config" },
	{ path: "/mwan3/globals",       file: "mwan3.globals.uc",       kind: "singleton", domain: "mwan3",    subresource: "globals" },
	{ path: "/mwan3/interfaces",    file: "mwan3.interfaces.uc",    kind: "crud",      domain: "mwan3",    subresource: "interfaces" },
	{ path: "/mwan3/members",       file: "mwan3.members.uc",       kind: "crud",      domain: "mwan3",    subresource: "members" },
	{ path: "/mwan3/policies",      file: "mwan3.policies.uc",      kind: "crud",      domain: "mwan3",    subresource: "policies" },
	{ path: "/mwan3/rules",         file: "mwan3.rules.uc",         kind: "crud",      domain: "mwan3",    subresource: "rules" },
	{ path: "/usteer/config",       file: "usteer.config.uc",       kind: "singleton", domain: "usteer",   subresource: "config" },
];

function load_resource(file) {
	return loadfile("./src/resources/" + file, { raw_mode: true })();
}

const RECOVER_TARGETS = (function() {
	let sources = {};
	for (let ep in ENDPOINTS)
		sources[join(":", filter([ ep.domain, ep.subresource ], (s) => s != null))] = load_resource(ep.file);
	return require('transaction').recover_targets(sources);
})();

function pascal(s) {
	let parts = split(s, /[._-]/);
	let out = "";
	for (let p in parts) {
		if (length(p) > 0)
			out += uc(substr(p, 0, 1)) + substr(p, 1);
	}
	return out;
}

// One schema served both directions until v3, which is why `ipaddr` had to be described in
// prose rather than as readOnly, why `tag` kept `string` in its type for writers although
// responses were always an array, and why `runtime` and `managed` needed a readOnly annotation
// to stay out of a generated request model. Split, each half simply says what it is.
function schema_name(endpoint) {
	return pascal(endpoint.domain) + pascal(endpoint.subresource ?? "");
}

function request_name(endpoint) { return schema_name(endpoint) + "Request"; }
function response_name(endpoint) { return schema_name(endpoint) + "Response"; }
function patch_name(endpoint) { return schema_name(endpoint) + "Patch"; }

// A property a caller cannot write. Derived from uci or from ubus, ignored by every toUci, and
// present only so a reader can see it. `id` is deliberately not here: it is the section name at
// create, the universal input that replaced `network/interfaces.name`.
const RESPONSE_ONLY = { "runtime": true, "managed": true };

const OPAQUE_RUNTIME = {
	"type": "object",
	"description": "Live state of this resource as the daemon reports it, read-only and never part of the desired state or of a plan diff. Empty {} when the resource reads no live state.",
	"readOnly": true,
};

const PACKAGE_FEED_PROPS = {
	"id": { "type": "string" },
	"managed": { "type": "boolean", "readOnly": true },
	"name": { "type": "string" },
	"filename": { "type": "string" },
	"url": { "type": "string" },
	"enabled": { "type": "boolean" },
	"runtime": OPAQUE_RUNTIME,
};

const READ_NULLABLE = "x-uapi-read-nullable";
// A field that may hold several lines opts out of the default newline/CR refusal (#276).
const MULTILINE = "x-uapi-multiline";
// Keywords that only the request half declares. A read can return a value that a write does not
// take, such as a proto that uapi does not model or a channel above 233, so the module schema keeps
// the read bound for the type gate and the sweep, and the request half takes these instead. The
// handler checks them against the fields that a request sends, other than a value that the section
// holds, and tests/unit/write_overlay_test.uc ties each one to a refusal.
const WRITE_OVERLAY = "x-uapi-write";
// Keywords that only the response half declares, for a form that a write takes and a read never
// gives: a route table name, which toUci stores as its id. The type gate judges a request by the
// module schema, so that keeps the form, and tests/unit/write_overlay_test.uc reads each fixture
// case against these keywords.
const READ_OVERLAY = "x-uapi-read";
// The text that the handler answers when a value does not match the pattern beside it, for a regex
// that a client cannot read. The spec keeps the pattern.
const PATTERN_MESSAGE = "x-uapi-pattern-message";

function strip_marker(v) {
	if (type(v) != "object" || (!exists(v, READ_NULLABLE) && !exists(v, MULTILINE)
	                            && !exists(v, WRITE_OVERLAY) && !exists(v, READ_OVERLAY)
	                            && !exists(v, PATTERN_MESSAGE))) return v;
	let out = { ...v };
	delete out[READ_NULLABLE];
	delete out[MULTILINE];
	delete out[WRITE_OVERLAY];
	delete out[READ_OVERLAY];
	delete out[PATTERN_MESSAGE];
	return out;
}

function overlaid(v, key) {
	if (!exists(v, key)) return v;
	if (type(v[key]) != "object")
		die(sprintf("%s must be an object of keywords, got %J", key, v[key]));
	return { ...strip_marker(v), ...v[key] };
}

// A property marked READ_NULLABLE is one that fromUci answers null for, for an option the
// operator never set. Both halves admit the null, as request_schema explains, and
// resource.validate() refuses it where a write needs the value.
function widen_null(v) {
		let w = strip_marker(v);
		if (type(w.type) == "string") {
			w.type = [ w.type, "null" ];
		} else if (type(w.type) == "array") {
			let t = [ ...w.type ];
			let has = false;
			for (let x in t) if (x == "null") has = true;
			if (!has) push(t, "null");
			w.type = t;
		}
		// A null value does not satisfy an enum that does not list it, so an enumerated
		// property needs both widened or the response schema still rejects its own body.
		if (type(w.enum) == "array") {
			let e = [ ...w.enum ];
			let has = false;
			for (let x in e) if (x == null) has = true;
			if (!has) push(e, null);
			w.enum = e;
		}
		return w;
}

// A module nests a schema under `properties` and `items`, as `firewall/nat` keeps `device` under
// `match`, so the markers of a property apply there too. A marker anywhere else leaks into the
// document, and lint-openapi-shape stops the build on it.
//
// A pattern describes what a write may send. A read returns a value as uci holds it, and uci,
// LuCI or an older uapi can hold one that breaks the pattern, such as a `clientid` with dashes,
// so only the request half declares it. The sweep still reports such a value.
function response_schema(v) {
	if (type(v) != "object") return v;
	let w = overlaid(v, READ_OVERLAY);
	w = (v[READ_NULLABLE] === true) ? widen_null(w) : strip_marker(w);
	if (exists(w, "pattern")) {
		w = { ...w };
		delete w.pattern;
	}
	if (type(w.properties) == "object") {
		let p = {};
		for (let k, s in w.properties) p[k] = response_schema(s);
		w = { ...w, properties: p };
	}
	if (type(w.items) == "object") w = { ...w, items: response_schema(w.items) };
	return w;
}

// readOnly loses its job in the request half: the property is simply absent from it, at any depth.
function writable(props, half) {
	let out = {};
	for (let k, v in props)
		if (type(v) != "object" || v.readOnly !== true) out[k] = half(v);
	return out;
}

// Both halves widen, because a read-modify-write sends the read view back: a live firewall rule
// answers with ten null-valued keys, and a request schema that forbade them described that round
// trip as invalid while the server answered 200 to it. The type is not what guards a required
// field anyway; resource.validate() is, and it answers 422 naming the field for a null `target`
// on a create. The overlay goes in before the widening, so that an enum it brings admits null too.
// An enum that the overlay brings is the whole request bound: tests/unit/write_overlay_test.uc
// takes each of its values at the server, which still applies the pattern of the read. That
// pattern beside the enum read as a widening, as `any` in the pattern of snmpd/groups.version.
function request_schema(v) {
	if (type(v) != "object") return v;
	let w = overlaid(v, WRITE_OVERLAY);
	if (v[WRITE_OVERLAY]?.enum != null) delete w.pattern;
	w = (v[READ_NULLABLE] === true) ? widen_null(w) : strip_marker(w);
	if (type(w.properties) == "object") w = { ...w, properties: writable(w.properties, request_schema) };
	if (type(w.items) == "object") w = { ...w, items: request_schema(w.items) };
	return w;
}

function request_properties(properties) {
	let out = {};
	for (let k in properties)
		if (!RESPONSE_ONLY[k]) out[k] = properties[k];
	return writable(out, request_schema);
}

function all_declared(names, props) {
	for (let n in names)
		if (!exists(props, n)) return false;
	return true;
}

function keep_arms(arms, props, where) {
	let out = [];
	for (let a in arms) {
		if (type(a) != "object" || type(a.required) != "array")
			die(sprintf("%s openapi_conditional: anyOf arms must be { required: [...] }", where));
		if (all_declared(a.required, props)) push(out, a);
	}
	return out;
}

// A `required` inside an `if`/`then` or a bare `anyOf` names keys on the instance and has no
// sibling `properties` to be checked against, which is why the shape lint cannot see it and why
// the request half inherited arms naming fields it does not declare. `proto: static` was
// satisfiable by `ipaddr` alone, so the request schema blessed the one body the write path
// ignores outright: a client validating against it would send an address that never lands.
// Nested requirements under a `properties` block are keyed inside that property, not on the
// instance, so they are left alone. Unrecognised shapes stop the build rather than being copied
// through unexamined.
function project_conditional(conditional, props, where, declared) {
	let out = [];
	for (let c in conditional) {
		if (type(c.anyOf) == "array") {
			let arms = keep_arms(c.anyOf, props, where);
			if (length(arms) == 0) continue;
			push(out, { ...c, anyOf: arms });
			continue;
		}
		if (type(c.then) != "object")
			die(sprintf("%s openapi_conditional: entry needs a `then` object or a top-level `anyOf`, got %J", where, c));
		let t = c.then, kept;
		if (type(t.anyOf) == "array") {
			let arms = keep_arms(t.anyOf, props, where);
			// Every arm gone means nothing in the group is writable, so the whole
			// conditional goes: an empty anyOf validates nothing at all.
			if (length(arms) == 0) continue;
			kept = { ...t, anyOf: arms };
		}
		else if (type(t.required) == "array") {
			if (!all_declared(t.required, props)) continue;
			kept = t;
		}
		// Either constrains a sub-object (firewall rules' `match`) or pins top-level fields to
		// null outside the protos they apply to (network interfaces). The keys must exist on
		// this half: a read-only field has no business in a request schema, while a
		// write-only one stays there, since a request can carry it.
		else if (type(t.properties) == "object") {
			let p = {};
			for (let k in t.properties)
				if (exists(declared, k)) p[k] = t.properties[k];
			if (length(p) == 0) continue;
			kept = { ...t, properties: p };
		}
		else die(sprintf("%s openapi_conditional: unsupported `then` shape %J", where, t));
		push(out, { ...c, then: kept });
	}
	return out;
}

// A merge PATCH is merged into the stored section and validate() checks the result, so a body
// may leave out anything. As an allOf of the Request, the body inherited its `required` and its
// conditionals: `{"ssid": "x"}` failed for want of `device`, and `{"proto": "static"}` for want
// of `ipaddrs`, while the server took both. default_merge_for_patch merges a nested object such
// as a redirect's `match` into the stored one too, so a nested `required` goes as well.
//
// The server type-checks the body itself, so the copy keeps the types, enums, patterns and
// bounds. Descriptions and examples stay in the Request, because the document ships on the
// router. A deprecated node keeps its description, which is the only place that says why. A
// default goes: a merge-patch body has none, and a client that fills defaults would send them on
// every PATCH and overwrite what is stored.
function patch_copy(v) {
	if (type(v) == "array") return map(v, (e) => patch_copy(e));
	if (type(v) != "object") return v;
	let out = {};
	for (let k, s in v) {
		if (k == "default" || k == "example" || (k == "description" && v.deprecated !== true)) continue;
		// Source-only markers never reach the Patch half either (x-uapi-clear-on-omit is published on purpose).
		if (substr(k, 0, 7) == "x-uapi-" && k != "x-uapi-clear-on-omit") continue;
		if (k == "properties" && type(s) == "object") {
			out[k] = {};
			for (let name, p in s) out[k][name] = patch_copy(p);
		}
		else out[k] = patch_copy(s);
	}
	return out;
}

// A merge patch removes a field with null, and so does the server: check_schema_types skips a
// null, the merge sets the field to null, and toUci leaves the option out. A field in `keep`
// keeps its Request type, because its null is not a removal: `id`, which a PATCH ignores, a field
// that the Request requires, which validate() refuses on the merged section, and a field that the
// module names in openapi_patch_non_null. So does a write-only secret, which carry_write_only
// keeps for a null. Array items stay as they are, because a merge patch replaces an array whole.
// The copy is there because widen_null writes into a node that carries no marker, and this node
// is the Request's.
// lint-openapi-shape, tests/merge_patch_bodies.py and tests/unit/read_honesty_test.uc check this
// rule against the spec and the server.
function nullable_properties(props, keep) {
	let out = {};
	for (let k, v in props) {
		let w = (type(v.properties) == "object")
		        ? { ...v, properties: nullable_properties(v.properties, v.required ?? []) } : v;
		out[k] = (index(keep, k) >= 0 || v.writeOnly === true) ? w : widen_null({ ...w });
	}
	return out;
}

function patch_schema(req, request_ref, non_null) {
	let props = {};
	for (let k, v in nullable_properties(req.properties, [ "id", ...(req.required ?? []), ...non_null ])) {
		props[k] = patch_copy(v);
		if (type(v) == "object") delete props[k].required;
	}
	let out = { ...req, properties: props,
	            description: sprintf("Merge-patch body (RFC 7396): any subset of %s, which describes the fields.", request_ref) };
	delete out.required;
	delete out.allOf;
	return out;
}

// Each of these stands in for a request header, which wins when it is not empty.
// The spec declares no header parameter, so the query form is the one a generated client sends.
const Q_IF_MATCH = {
	"name": "if_match", "in": "query", "required": false,
	"schema": { "type": "string" },
	"description": "ETag precondition, equivalent to the `If-Match` header, which wins when it is not empty.",
};
const Q_IF_NONE_MATCH = {
	"name": "if_none_match", "in": "query", "required": false,
	"schema": { "type": "string" },
	"description": "Equivalent to the `If-None-Match` header, which wins when it is not empty. `*` matches any existing resource.",
};
// REQUEST_ID_RE of src/lib/errors.uc. Every operation takes it, and a copy in each of them adds
// 90 KB to the spec that the router serves, so the operations refer to one component.
const REQUEST_ID_PARAM = {
	"name": "request_id", "in": "query", "required": false,
	"schema": { "type": "string", "pattern": "^[A-Za-z0-9_-]{8,128}$" },
	"description": "Equivalent to the `X-Request-Id` header, which wins when it matches the pattern. The response echoes the value in `X-Request-Id`, and the log lines of the request carry it. When neither form matches the pattern, the request gets a new ULID.",
};
// CURSOR_RE of src/lib/handler.uc.
const CURSOR_PATTERN = "^c_[A-Za-z0-9_.:-]+$";
const Q_LIMIT = {
	"name": "limit", "in": "query", "required": false,
	"schema": { "type": "integer", "minimum": 1, "maximum": 500 },
	"description": "Items on a page, 100 by default.",
};
const Q_CURSOR = {
	"name": "cursor", "in": "query", "required": false,
	"schema": { "type": "string", "pattern": CURSOR_PATTERN },
	"description": "The `X-Next-Cursor` of the page before. A cursor that is empty, malformed or names no current item answers 400 `invalid_cursor`. A cursor that ends on an unmanaged section holds a hash of the items up to it, because the id of that section is its position in the package, and it answers 400 `invalid_cursor` when one of these items changed.",
};
// KEY_RE of src/lib/idempotency.uc.
const Q_IDEMPOTENCY_KEY = {
	"name": "idempotency_key", "in": "query", "required": false,
	"schema": { "type": "string", "pattern": "^[A-Za-z0-9_-][A-Za-z0-9_.:-]{0,127}$" },
	"description": "Equivalent to the `Idempotency-Key` header, which wins when it is not empty. Replays the cached response for 24 h; the same key with a different body gives 409.",
};

function pretty(s) {
	let parts = split(s, /[._-]/);
	let out = [];
	for (let p in parts) {
		if (length(p) > 0) push(out, uc(substr(p, 0, 1)) + substr(p, 1));
	}
	return join(" ", out);
}

function tag_for(ep) {
	if (ep.subresource != null && ep.subresource != "")
		return pretty(ep.domain) + " / " + pretty(ep.subresource);
	return pretty(ep.domain);
}

function tag_ops(paths_dict, tag) {
	for (let p in paths_dict) {
		for (let verb in paths_dict[p]) {
			if (type(paths_dict[p][verb]) != "object") continue;
			paths_dict[p][verb].tags = [tag];
		}
	}
	return paths_dict;
}

const VALID_VERBS = { get: 1, post: 1, put: 1, patch: 1, delete: 1 };

function error_responses(verb) {
	if (!VALID_VERBS[verb])
		die(sprintf("error_responses: unknown verb %J", verb));
	let r = {
		"400": { "$ref": "#/components/responses/BadRequest" },
		"401": { "$ref": "#/components/responses/Unauthorized" },
		"403": { "$ref": "#/components/responses/Forbidden" },
		"404": { "$ref": "#/components/responses/NotFound" },
		"429": { "$ref": "#/components/responses/TooManyRequests" },
		"500": { "$ref": "#/components/responses/InternalError" },
		"503": { "$ref": "#/components/responses/ServiceUnavailable" },
	};
	if (verb != "get") {
		r["409"] = { "$ref": "#/components/responses/Conflict" };
		r["412"] = { "$ref": "#/components/responses/PreconditionFailed" };
		r["422"] = { "$ref": "#/components/responses/ValidationFailed" };
		r["423"] = { "$ref": "#/components/responses/Locked" };
	}
	if (verb == "post" || verb == "put" || verb == "patch")
		r["413"] = { "$ref": "#/components/responses/PayloadTooLarge" };
	return r;
}

function make_response(status, description, ref) {
	let resp = { "description": description };
	if (ref != null) {
		resp.content = {
			"application/json": { "schema": { "$ref": "#/components/schemas/" + ref } }
		};
	}
	return resp;
}

const SUCCESS_HEADERS_UNIVERSAL = {
	"X-Request-Id": { "$ref": "#/components/headers/XRequestId" },
};
// All five come from attach_reload_headers, on a curated-resource write and on the batch 207,
// which hands it the one result of its transaction. Measured rather than reasoned: on a real
// box a curated write returns the reload pair on POST, PUT, PATCH and DELETE 204, while raw (all four
// verbs), packages, tokens and authorized_keys return none of them. A batch commits and
// reloads once for the whole set, so its 207 reports one outcome for the set rather than one
// per sub-write, which is the only place it can be reported: the `headers` of each result
// come from a bare sub-request, which runs no commit and no reload of its own.
const SUCCESS_HEADERS_UCI_TX = {
	"X-Reload-Status":   { "$ref": "#/components/headers/XReloadStatus" },
	"X-Reload-Services": { "$ref": "#/components/headers/XReloadServices" },
	"X-Reload-Stopped":  { "$ref": "#/components/headers/XReloadStopped" },
	"X-Kernel-Status":   { "$ref": "#/components/headers/XKernelStatus" },
	"X-Kernel-Applied":  { "$ref": "#/components/headers/XKernelApplied" },
	"X-Kernel-Blocked":  { "$ref": "#/components/headers/XKernelBlocked" },
};
const SUCCESS_HEADERS_POST = {
	"Idempotent-Replayed": { "$ref": "#/components/headers/IdempotentReplayed" },
};

// ETag comes from set_etag_header, whose four call sites are all in the curated CRUD and
// singleton handlers. make_collection.get_one returns errors.ok bare, so a collection-kind
// resource (the lease views) carries no ETag even though it is curated, and raw, packages,
// tokens, authorized_keys, whoami and diagnostics carry none either.
const UCI_TX = { uci_tx: true, etag: true };
// A cron job write sets X-Reload-Status alone, and only when its reload of cron was still running.
const CRON_RELOAD = { extra: { "X-Reload-Status": { "$ref": "#/components/headers/XReloadStatus" } } };
const ETAG = { etag: true };

function attach_success_headers(resp, verb, status, opts) {
	let h = {};
	for (let k in SUCCESS_HEADERS_UNIVERSAL) h[k] = SUCCESS_HEADERS_UNIVERSAL[k];
	if (status >= 200 && status < 300 && verb != "get") {
		if (opts?.uci_tx)
			for (let k in SUCCESS_HEADERS_UCI_TX) h[k] = SUCCESS_HEADERS_UCI_TX[k];
		if (verb == "post")
			for (let k in SUCCESS_HEADERS_POST) h[k] = SUCCESS_HEADERS_POST[k];
		// Writes that return a body (PUT/PATCH/POST 200) carry the refreshed
		// ETag so clients can chain If-Match without a separate GET. DELETE
		// 204 has no body and no ETag.
		if (status == 200 && opts?.etag)
			h["ETag"] = { "$ref": "#/components/headers/ETag" };
		for (let k in opts?.extra) h[k] = opts.extra[k];
	}
	// The 304 carries the ETag too: maybe_304 rebuilds the response around it, and it only
	// fires on a 200 that had one, so the two are declared on exactly the same operations.
	if (verb == "get" && (status == 200 || status == 304) && opts?.etag)
		h["ETag"] = { "$ref": "#/components/headers/ETag" };
	if (resp.headers == null) resp.headers = {};
	for (let k in h)
		if (resp.headers[k] == null) resp.headers[k] = h[k];
	return resp;
}

// X-Mgmt-Path-Warning is the one emitted header that is per-resource and per-verb: only a
// write on a resource that can move the caller's own path carries it. Three do, and not only
// through `config interface`: a bridge-vlan on the bridge carrying the request turns on VLAN
// filtering and drops untagged traffic, and a device write can change that bridge's ports.
// Create is included because a new section can claim the management device just as a write to
// an existing one can. It rides the caller-supplied path rather than a global block.
function mgmt_headers(mod, opts) {
	if (!mod?.mgmt_path_guard) return opts;
	return { ...opts,
	         extra: { "X-Mgmt-Path-Warning": { "$ref": "#/components/headers/XMgmtPathWarning" } } };
}

function responses(verb, success, opts) {
	let r = {};
	for (let k in success) {
		let status = int(k);
		r[k] = attach_success_headers(success[k], verb, status, opts);
	}
	let errs = error_responses(verb);
	for (let k in errs) r[k] = errs[k];
	return r;
}

function build_crud_paths(ep) {
	let schema_ref = response_name(ep);
	let request_ref = request_name(ep);
	let mod = load_resource(ep.file);
	if (type(mod.openapi_singular) != "string" || mod.openapi_singular == "")
		die(sprintf("CRUD resource %s missing required `openapi_singular` declaration "
		            + "(used by the adopt operation summary)", ep.file));
	let singular = mod.openapi_singular;
	let id_param = {
		"name": "id", "in": "path", "required": true,
		"schema": { "type": "string" },
		"description": "Section identifier (uapi-generated ULID for managed sections, uci cfg-name for unmanaged)"
	};

	let paths = {};

	paths[ep.path] = {
		"get": {
			"summary": sprintf("List %s", ep.subresource),
			"parameters": [
				{ "name": "managed", "in": "query", "required": false,
				  "schema": { "type": "string", "enum": ["true", "false"] },
				  "description": "Filter by managed flag. Another value answers 400." },
				Q_LIMIT, Q_CURSOR,
			],
			"responses": responses("get", {
				"200": {
					"description": "OK",
					"headers": {
						"Link":          { "$ref": "#/components/headers/Link" },
						"X-Next-Cursor": { "$ref": "#/components/headers/XNextCursor" },
					},
					"content": { "application/json": {
						"schema": { "type": "array",
						            "items": { "$ref": "#/components/schemas/" + schema_ref } }
					} }
				},
			}),
		},
		"post": {
			"summary": sprintf("Create a %s", ep.subresource),
			"requestBody": {
				"required": true,
				"content": {
					"application/json": {
						"schema": { "$ref": "#/components/schemas/" + request_ref }
					}
				}
			},
			"parameters": [Q_IDEMPOTENCY_KEY],
			"responses": responses("post", { "200": make_response(200, "Created", schema_ref) },
			                        mgmt_headers(mod, UCI_TX)),
		},
	};

	paths[ep.path + "/{id}"] = {
		"parameters": [id_param],
		"get":    { "summary": sprintf("Get one %s", ep.subresource),
		            "description": "Supports conditional GET via `If-None-Match` (or `?if_none_match=`). A matching ETag returns 304 with no body.",
		            "parameters": [Q_IF_NONE_MATCH],
		            "responses": responses("get", {
		              "200": make_response(200, "OK", schema_ref),
		              "304": { "description": "If-None-Match matched current ETag" },
		            }, ETAG) },
		"put":    { "summary": sprintf("Replace a %s", ep.subresource),
		            "description": "Honors `If-Match` and `If-None-Match` (header, or `?if_match=` / `?if_none_match=`). A stale `If-Match`, or an `If-None-Match` that matches, gives 412 with nothing written.",
		            "parameters": [Q_IF_MATCH, Q_IF_NONE_MATCH],
		            "requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/" + request_ref } } } },
		            "responses": responses("put", { "200": make_response(200, "Replaced", schema_ref) },
		                                 mgmt_headers(mod, UCI_TX)) },
		"patch":  { "summary": sprintf("Partially update a %s", ep.subresource),
		            "parameters": [Q_IF_MATCH, Q_IF_NONE_MATCH],
		            "description": "Default content-type uses RFC 7396 merge-patch semantics (partial object). `application/json-patch+json` selects RFC 6902 JSON Patch with ops add/remove/replace/move/copy/test (the test op enables atomic compare-and-swap without If-Match).",
		            "requestBody": { "required": true, "content": {
		              "application/json":            { "schema": { "$ref": "#/components/schemas/" + patch_name(ep) } },
		              "application/json-patch+json": { "schema": { "$ref": "#/components/schemas/JsonPatch" } },
		            } },
		            "responses": responses("patch", { "200": make_response(200, "Updated", schema_ref) },
		                                 mgmt_headers(mod, UCI_TX)) },
		"delete": { "summary": sprintf("Delete a %s", ep.subresource),
		            "parameters": [Q_IF_MATCH, Q_IF_NONE_MATCH],
		            "responses": responses("delete", { "204": { "description": "Deleted" } },
		                                   mgmt_headers(mod, UCI_TX)) },
	};

	paths[ep.path + "/{id}/adopt"] = {
		"parameters": [id_param],
		"post": {
			"summary": sprintf("Adopt an anonymous %s", singular),
			"description": sprintf(
				"Adopt an anonymous %s into uapi management. The section is renamed " +
				"to a uapi-generated ULID and `managed` flips to `true`; subsequent " +
				"writes (PUT, PATCH, DELETE) are then permitted. **The id changes**: " +
				"the response carries the new ULID; any client state pointing at the " +
				"original anonymous id (`cfgXXXXXX`) must be updated. Idempotent: " +
				"adopting an already-managed section returns 409 unmanaged_resource " +
				"(see error envelope).", singular),
			"responses": responses("post", { "200": make_response(200, "Adopted", schema_ref) }, UCI_TX)
		},
	};

	return paths;
}

function build_singleton_paths(ep) {
	let schema_ref = response_name(ep);
	let note = load_resource(ep.file).openapi_description;
	note = (note != null) ? "\n\n" + note : "";
	return {
		[ep.path]: {
			"get":   { "summary": sprintf("Get the %s singleton", ep.domain),
			           "parameters": [Q_IF_NONE_MATCH],
			           "description": "Conditional GET via If-None-Match (or ?if_none_match=)." + note,
			           "responses": responses("get", {
			             "200": make_response(200, "OK", schema_ref),
			             "304": { "description": "If-None-Match matched current ETag" },
			           }, ETAG) },
			"patch": { "summary": sprintf("Update the %s singleton", ep.domain),
			           "description": "Merge-patch by default; `application/json-patch+json` selects RFC 6902 ops." + note,
			           "parameters": [Q_IF_MATCH, Q_IF_NONE_MATCH],
			           // The Patch, as on a CRUD resource. A singleton has no POST or PUT, so no
			           // operation references its Request, which stays for a client that names it.
			           "requestBody": { "required": true, "content": {
			             "application/json":            { "schema": { "$ref": "#/components/schemas/" + patch_name(ep) } },
			             "application/json-patch+json": { "schema": { "$ref": "#/components/schemas/JsonPatch" } },
			           } },
			           "responses": responses("patch", { "200": make_response(200, "Updated", schema_ref) }, UCI_TX) },
		},
	};
}

function build_collection_paths(ep) {
	let schema_ref = response_name(ep);
	let request_ref = request_name(ep);
	let mod = load_resource(ep.file);
	let headers = mod.openapi_headers;
	let one = make_response(200, "OK", schema_ref);
	if (headers != null) one.headers = { ...(one.headers ?? {}), ...headers };
	let declared = map(keys(mod.query ?? {}), (k) => ({ "name": k, "in": "query", "required": false,
		"description": mod.query[k].description, "schema": { "type": "string", "enum": mod.query[k].enum } }));
	return {
		[ep.path]: {
			"get": {
				"summary": sprintf("List %s (read-only)", ep.subresource),
				"parameters": [ Q_LIMIT, Q_CURSOR, ...declared ],
				"responses": responses("get", {
					"200": {
						"description": "OK",
						"headers": {
							"Link":          { "$ref": "#/components/headers/Link" },
							"X-Next-Cursor": { "$ref": "#/components/headers/XNextCursor" },
							...(headers ?? {}),
						},
						"content": { "application/json": {
							"schema": { "type": "array",
							            "items": { "$ref": "#/components/schemas/" + schema_ref } }
						} }
					},
				}),
			},
		},
		[ep.path + "/{id}"]: {
			"parameters": [{ "name": "id", "in": "path", "required": true,
			                 "schema": { "type": "string" } }],
			"get": { "summary": sprintf("Get one %s by id", ep.subresource),
			         ...(length(declared) > 0 ? { "parameters": declared } : {}),
			         "responses": responses("get", { "200": one }) },
		},
	};
}

// Order matters: TAGS order drives the emitted tags[] order, and first-seen
// group order drives the x-tagGroups order.
const TAGS = [
	{ name: "Firewall / Zones",            group: "Firewall", description: "Firewall zones (`config zone`): input/output/forward policies, network lists, masquerading and its source and destination limits, mtu_fix." },
	{ name: "Firewall / Rules",            group: "Firewall", description: "Firewall rules (`config rule`): nested `match` block for src/dest zone, IPs, ports, proto, ICMP type, family, mark, dscp, ipset, schedule, plus the MARK and DSCP targets and their `set_*` values. Cross-refs `firewall/zones`." },
	{ name: "Firewall / Redirects",        group: "Firewall", description: "Port forwards and NAT loopback (`config redirect`). Cross-refs `firewall/zones`." },
	{ name: "Firewall / Nat",              group: "Firewall", description: "Source NAT (`config nat`): SNAT, MASQUERADE, or exemption from address rewriting, keyed on the outbound zone. Cross-refs `firewall/zones`." },
	{ name: "Firewall / Forwardings",      group: "Firewall", description: "Zone-to-zone forwarding (`config forwarding`)." },
	{ name: "Firewall / Ipsets",           group: "Firewall", description: "Sets of addresses, prefixes, ports or MAC addresses (`config ipset`), which `match.ipset` of `firewall/rules` and `firewall/redirects` names." },
	{ name: "Firewall / Defaults",         group: "Firewall", description: "Global firewall defaults singleton: verdicts, syn_flood, tcp_syncookies, flow_offloading." },
	{ name: "Network / Interfaces",        group: "Network",  description: "Network interfaces (`config interface`). proto static/dhcp/dhcpv6/pppoe/wireguard/etc. `runtime` carries ubus state." },
	{ name: "Network / Devices",           group: "Network",  description: "Network devices (`config device`): bridges, VLAN (8021q/8021ad), macvlan, veth, tun/tap." },
	{ name: "Network / Routes",            group: "Network",  description: "Static routes (`config route`)." },
	{ name: "Network / Rules",             group: "Network",  description: "Policy routing rules (`config rule`)." },
	{ name: "Network / Bridge Vlans",      group: "Network",  description: "Bridge VLAN tagging (`config bridge-vlan`)." },
	{ name: "Network / Wireguard Peers",   group: "Network",  description: "WireGuard peers (dynamic uci type `wireguard_<iface>`); preshared_key write-only. `runtime` carries what the kernel holds for the peer, from `wg show`." },
	{ name: "Network / Wireguard Kernel Peers", group: "Network", description: "Read-only collection of the WireGuard peers the kernel holds that no uci section claims, from `wg show`: drift that no other read reports." },
	{ name: "Wireless / Devices",          group: "Wireless", description: "Wifi radios (`config wifi-device`): band, channel, htmode, country, txpower." },
	{ name: "Wireless / Interfaces",       group: "Wireless", description: "SSIDs (`config wifi-iface`). `key`, `r0kh` and `r1kh` are write-only, and runtime carries iwinfo state." },
	{ name: "Dhcp / Hosts",                group: "DHCP",     description: "Static DHCP leases (`config host`)." },
	{ name: "Dhcp / Domains",              group: "DHCP",     description: "Local DNS records that dnsmasq answers (`config domain`), LuCI's Hostnames." },
	{ name: "Dhcp / Cnames",               group: "DHCP",     description: "Aliases that dnsmasq answers with a CNAME (`config cname`), LuCI's CNAME tab." },
	{ name: "Dhcp / Servers",              group: "DHCP",     description: "Per-interface DHCP server config (`config dhcp`). runtime carries lease counts." },
	{ name: "Dhcp / Dnsmasq",              group: "DHCP",     description: "Global dnsmasq tuning singleton." },
	{ name: "Dhcp / Odhcpd",               group: "DHCP",     description: "odhcpd singleton." },
	{ name: "Dhcp / Leases",               group: "DHCP",     description: "Leases parsed from /tmp/dhcp.leases (read-only); ?family=v6 returns the odhcpd IPv6 leases instead." },
	{ name: "System",                      group: "System",   description: "Global system config singleton (`config system`): hostname, timezone, log_size, etc." },
	{ name: "System / Timeservers",        group: "System",   description: "NTP server list (`config timeserver`)." },
	{ name: "System / Password",           group: "System",   description: "Local Unix password (write-only; shells out to passwd).", path_prefix: "/system/password" },
	{ name: "System / SSH authorized keys", group: "System",  description: "Manage `/etc/dropbear/authorized_keys` entries by stable id.", path_prefix: "/system/authorized_keys" },
	{ name: "System / Cron jobs",           group: "System",   description: "Manage `/etc/crontabs/root` entries by stable id, one per line. Lines from packages, comments and environment lines stay as they are.", path_prefix: "/system/cron_jobs" },
	{ name: "Dropbear / Instances",        group: "Other daemons", description: "Per-instance SSH config (`config dropbear`)." },
	{ name: "Uhttpd / Instances",          group: "Other daemons", description: "Per-instance HTTP server config (`config uhttpd`). The `main` instance keeps uapi's own `ucode_prefix` entry." },
	{ name: "Uhttpd / Certs",              group: "Other daemons", description: "px5g certificate generation params (`config cert`)." },
	{ name: "Unbound / Server",            group: "Other daemons", description: "Recursive DNS server singleton (`config unbound`)." },
	{ name: "Unbound / Srv",               group: "Other daemons", description: "Directives rendered into unbound's `server:` clause (`config unbound_srv`). Requires the separate `unbound-uci-ext` package, which owns the uci-to-conf renderer and the init script this resource reloads; without it the first write returns `503 init_script_missing`." },
	{ name: "Unbound / Ext",               group: "Other daemons", description: "Clauses rendered outside `server:`, such as `forward-zone:` or `view:` (`config unbound_ext`). Same install dependency as Unbound / Srv: `unbound-uci-ext` provides the renderer and the init script, and without it the first write returns `503 init_script_missing`." },
	{ name: "Sqm / Queues",                group: "Other daemons", description: "Per-interface SQM shaping (`config queue`)." },
	{ name: "Snmpd / Agents",              group: "Other daemons", description: "SNMP listen addresses (`config agent`)." },
	{ name: "Snmpd / Com2secs",            group: "Other daemons", description: "community-to-security mapping (`config com2sec`)." },
	{ name: "Snmpd / Groups",              group: "Other daemons", description: "SNMP groups (`config group`)." },
	{ name: "Snmpd / Accesses",            group: "Other daemons", description: "group-to-view ACLs (`config access`)." },
	{ name: "Snmpd / System",              group: "Other daemons", description: "SNMPv2-MIB system.* singleton (sys_location, sys_contact, etc.)." },
	{ name: "Lldpd / Config",              group: "Other daemons", description: "LLDP/CDP/etc. toggles singleton." },
	{ name: "Prometheus Node Exporter Lua / Config", group: "Other daemons", description: "node_exporter listen + per-collector toggles singleton." },
	{ name: "Vnstat / Config",             group: "Other daemons", description: "Global vnstat singleton." },
	{ name: "Mwan3 / Globals",             group: "Other daemons", description: "mwan3 multi-WAN tuning singleton (mark mask, logging, route-monitor interval)." },
	{ name: "Mwan3 / Interfaces",          group: "Other daemons", description: "Per-WAN tracking config: track_ip probes, failure/recovery thresholds, family." },
	{ name: "Mwan3 / Members",             group: "Other daemons", description: "(interface, metric, weight) tuples consumed by policies." },
	{ name: "Mwan3 / Policies",            group: "Other daemons", description: "Member groups with a last-resort fallback. Cross-refs `mwan3:members`." },
	{ name: "Mwan3 / Rules",               group: "Other daemons", description: "Traffic-match -> policy bindings. Cross-refs `mwan3:policies`." },
	{ name: "Usteer / Config",             group: "Other daemons", description: "Passive band-steering daemon singleton (signal thresholds, roam scan intervals, SSID filter)." },
	{ name: "Openvpn / Instances",         group: "Other daemons", description: "Per-tunnel OpenVPN config. Filesystem paths for ca/cert/dh; key/tls_auth/pkcs12 are write-only (reads return has_<field>)." },
	{ name: "Raw / Generic uci passthrough", group: "Generic uci passthrough", description: "Escape hatch for any uci section type uapi does not curate. Same atomic-transaction recipe, same auth model. Stable URL/verb/error contract; payload follows uci's moving target.", path_prefix: "/raw/" },
	{ name: "Packages / Installed",        group: "Packages", description: "Manage on-router apk packages (shells out to `apk add`/`del`).", path_prefix: "/packages/installed" },
	{ name: "Packages / Feeds",            group: "Packages", description: "Manage `/etc/apk/repositories.d/*.list` feed files.",          path_prefix: "/packages/feeds" },
	{ name: "Auth / Whoami",               group: "Auth & tokens", description: "Token introspection: read the calling bearer's own metadata.", path_prefix: "/uapi/whoami" },
	{ name: "Auth / Tokens",               group: "Auth & tokens", description: "HTTP token rotation: list, mint, revoke. Mint enforces scope-subset (caller must hold every requested scope).", path_prefix: "/uapi/tokens" },
	{ name: "Operational / Healthz",       group: "Operational endpoints", description: "Liveness + subsystem checks. No auth. Treat `version` as the stable version-skew probe.", path_prefix: "/healthz" },
	{ name: "Operational / OpenAPI spec",  group: "Operational endpoints", description: "Self-describing endpoint serving this OpenAPI document. No auth.", path_prefix: "/openapi.json" },
	{ name: "Operational / Schema discovery", group: "Operational endpoints", description: "Per-resource schema_properties for dynamic clients without parsing the full spec. No auth.", path_prefix: "/schema" },
	{ name: "Operational / Metrics",       group: "Operational endpoints", description: "Prometheus 0.0.4 text. Path-template labels normalize concrete ids.", path_prefix: "/uapi/metrics" },
	{ name: "Operational / Diagnostics",   group: "Operational endpoints", description: "Lock state, uptime, loaded resources.",       path_prefix: "/uapi/diagnostics" },
	{ name: "Operational / Services",      group: "Operational endpoints", description: "Start again a service that procd gave up on.", path_prefix: "/uapi/services" },
	{ name: "Operational / Batch",         group: "Operational endpoints", description: "Multi-package atomic transaction (max 50 ops). 207 Multi-Status on success.", path_prefix: "/uapi/batch" },
];

function build_tags() {
	let out = [];
	for (let t in TAGS) push(out, { name: t.name, description: t.description });
	return out;
}

function build_tag_groups() {
	let order = [];
	let groups = {};
	for (let t in TAGS) {
		if (groups[t.group] == null) {
			groups[t.group] = { name: t.group, tags: [] };
			push(order, t.group);
		}
		push(groups[t.group].tags, t.name);
	}
	let out = [];
	for (let g in order) push(out, groups[g]);
	return out;
}

function build_static_path_tags() {
	let out = [];
	for (let t in TAGS)
		if (t.path_prefix != null) push(out, [t.path_prefix, t.name]);
	return out;
}

function build_paths() {
	let paths = {};
	for (let ep in ENDPOINTS) {
		let p;
		if (ep.kind == "crud") p = build_crud_paths(ep);
		else if (ep.kind == "singleton") p = build_singleton_paths(ep);
		else if (ep.kind == "collection") p = build_collection_paths(ep);
		tag_ops(p, tag_for(ep));
		// An endpoint being retired says so on every operation, not only in the ledger.
		// `deprecated` on the operation is what a code generator surfaces; prose in the
		// spec description reaches a human reading the document and nothing else.
		if (type(ep.deprecated) == "string") {
			for (let path in p) {
				for (let verb in p[path]) {
					if (verb == "parameters") continue;
					p[path][verb].deprecated = true;
					p[path][verb].description = ep.deprecated
						+ (p[path][verb].description != null ? "\n\n" + p[path][verb].description : "");
				}
			}
		}
		for (let k in p) paths[k] = p[k];
	}

	paths["/raw/{package}"] = {
		"parameters": [{ "name": "package", "in": "path", "required": true,
		                 "schema": { "type": "string" } }],
		"get": {
			"summary": "List raw uci sections for a package",
			"responses": responses("get", { "200": make_response(200, "OK", "RawSection") })
		},
		"post": {
			"summary": "Create a raw uci section",
			"requestBody": { "required": true, "content": { "application/json": { "schema": {
				"allOf": [ { "$ref": "#/components/schemas/RawSectionRequest" }, { "required": [".type"] } ] } } } },
			"responses": responses("post", { "200": make_response(200, "Created", "RawWriteResult") })
		},
	};
	paths["/raw/{package}/{id}"] = {
		"parameters": [
			{ "name": "package", "in": "path", "required": true, "schema": { "type": "string" } },
			{ "name": "id", "in": "path", "required": true, "schema": { "type": "string" } },
		],
		"get":    { "summary": "Get a raw uci section",
		            "responses": responses("get", { "200": make_response(200, "OK", "RawSection") }) },
		"put":    { "summary": "Replace a raw uci section",
		            "requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/RawSectionRequest" } } } },
		            "responses": responses("put", { "200": make_response(200, "Replaced", "RawWriteResult") }) },
		"patch":  { "summary": "Partially update a raw uci section",
		            "requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/RawSectionRequest" } } } },
		            "responses": responses("patch", { "200": make_response(200, "Updated", "RawWriteResult") }) },
		"delete": { "summary": "Delete a raw uci section",
		            "responses": responses("delete", { "204": { "description": "Deleted" } }) },
	};

	paths["/packages/installed"] = {
		"get": {
			"summary": "List installed apk packages",
			"responses": responses("get", { "200": {
				"description": "OK",
				"content": { "application/json": { "schema": {
					"type": "array",
					"items": { "$ref": "#/components/schemas/InstalledPackage" } } } },
			} })
		},
		"post": {
			"summary": "Install a package (apk add)",
			"requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/PackageInstallRequest" } } } },
			"responses": responses("post", { "200": make_response(200, "Installed", "InstalledPackage") })
		},
	};
	paths["/packages/installed/{name}"] = {
		"parameters": [
			{ "name": "name", "in": "path", "required": true, "schema": { "type": "string" } },
		],
		"get":    { "summary": "Get info on an installed package",
		            "responses": responses("get", { "200": make_response(200, "OK", "InstalledPackage") }) },
		"delete": { "summary": "Remove a package (apk del)",
		            "responses": responses("delete", { "204": { "description": "Removed" } }) },
	};
	paths["/packages/feeds"] = {
		"get": {
			"summary": "List apk feeds under /etc/apk/repositories.d",
			"responses": responses("get", { "200": {
				"description": "OK",
				"content": { "application/json": { "schema": {
					"type": "array",
					"items": { "$ref": "#/components/schemas/PackageFeed" } } } },
			} })
		},
		"post": {
			"summary": "Create a new apk feed file and run apk update",
			"requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/PackageFeedCreateRequest" } } } },
			"responses": responses("post", { "200": make_response(200, "Created", "PackageFeedCreated") })
		},
	};
	paths["/packages/feeds/{id}"] = {
		"parameters": [
			{ "name": "id", "in": "path", "required": true, "schema": { "type": "string" } },
		],
		"get":    { "summary": "Get one apk feed by id",
		            "responses": responses("get", { "200": make_response(200, "OK", "PackageFeed") }) },
		"delete": { "summary": "Delete an apk feed and re-run apk update",
		            "responses": responses("delete", { "204": { "description": "Removed" } }) },
	};

	paths["/system/password"] = {
		"post": {
			"summary": "Set the password for a local user (write-only; shells out to passwd)",
			"requestBody": { "required": true,
			                 "content": { "application/json": { "schema": { "$ref": "#/components/schemas/SystemPasswordRequest" } } } },
			"responses": responses("post", { "204": { "description": "Password set" } })
		},
	};
	paths["/system/authorized_keys"] = {
		"get": {
			"summary": "List installed SSH public keys",
			"responses": responses("get", { "200": {
				"description": "OK",
				"content": { "application/json": { "schema": {
					"type": "array",
					"items": { "$ref": "#/components/schemas/SSHAuthorizedKey" } } } },
			} })
		},
		"post": {
			"summary": "Add a single SSH public key",
			"requestBody": { "required": true,
			                 "content": { "application/json": { "schema": { "$ref": "#/components/schemas/SSHKeyAddRequest" } } } },
			"responses": responses("post", { "200": make_response(200, "Added", "SSHAuthorizedKey") })
		},
		"put": {
			"summary": "Replace the authorized_keys list wholesale",
			"requestBody": { "required": true,
			                 "content": { "application/json": { "schema": { "$ref": "#/components/schemas/SSHKeyReplaceRequest" } } } },
			"responses": responses("put", { "200": {
				"description": "Replaced",
				"content": { "application/json": { "schema": {
					"type": "array",
					"items": { "$ref": "#/components/schemas/SSHAuthorizedKey" } } } },
			} })
		},
	};
	paths["/system/authorized_keys/{id}"] = {
		"parameters": [
			{ "name": "id", "in": "path", "required": true, "schema": { "type": "string", "pattern": "^[a-f0-9]{12}$" } },
		],
		"get":    { "summary": "Get a single SSH key by stable id",
		            "responses": responses("get", { "200": make_response(200, "OK", "SSHAuthorizedKey") }) },
		"delete": { "summary": "Remove a single SSH key by stable id",
		            "responses": responses("delete", { "204": { "description": "Removed" } }) },
	};

	paths["/system/cron_jobs"] = {
		"get": {
			"summary": "List the entries crond runs from /etc/crontabs/root",
			"responses": responses("get", { "200": {
				"description": "OK",
				"content": { "application/json": { "schema": {
					"type": "array",
					"items": { "$ref": "#/components/schemas/CronJob" } } } },
			} })
		},
		"post": {
			"summary": "Add one cron job and reload cron",
			"requestBody": { "required": true,
			                 "content": { "application/json": { "schema": { "$ref": "#/components/schemas/CronJobCreateRequest" } } } },
			"responses": responses("post", { "200": make_response(200, "Added", "CronJob") }, CRON_RELOAD)
		},
	};
	paths["/system/cron_jobs/{id}"] = {
		"parameters": [
			{ "name": "id", "in": "path", "required": true, "schema": { "type": "string", "pattern": "^[a-f0-9]{12}$" } },
		],
		"get":    { "summary": "Get one cron job by stable id",
		            "responses": responses("get", { "200": make_response(200, "OK", "CronJob") }) },
		"delete": { "summary": "Remove every line holding this cron job and reload cron",
		            "responses": responses("delete", { "200": make_response(200, "Removed; the body is the removed job, with crond's state after the reload", "CronJob") }, CRON_RELOAD) },
	};

	paths["/healthz"] = {
		"get": {
			"summary": "Liveness check (no auth required)",
			"security": [],
			"responses": {
				"200": { "description": "All subsystems ok",
				          "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Healthz" } } } },
				"503": { "description": "At least one subsystem degraded",
				          "content": { "application/json": { "schema": { "$ref": "#/components/schemas/Healthz" } } } },
			},
		},
	};

	paths["/openapi.json"] = {
		"get": {
			"summary": "Retrieve this OpenAPI document (no auth required)",
			"security": [],
			"responses": {
				"200": { "description": "OK",
				          "content": { "application/json": { "schema": { "type": "object" } } } },
			},
		},
	};

	paths["/schema"] = {
		"get": {
			"summary": "List every curated resource key (no auth)",
			"security": [],
			"responses": {
				"200": { "description": "OK",
				          "content": { "application/json": { "schema": {
				            "type": "object", "properties": { "resources": { "type": "array", "items": { "type": "string" } } } } } } },
			},
		},
	};
	paths["/schema/{package}"] = {
		"parameters": [{ "name": "package", "in": "path", "required": true, "schema": { "type": "string" } }],
		"get": { "summary": "Schemas for every resource in one package (no auth)", "security": [],
		         "responses": { "200": { "description": "OK", "content": { "application/json": { "schema": { "type": "object" } } } }, "404": { "$ref": "#/components/responses/NotFound" } } },
	};
	paths["/schema/{package}/{resource}"] = {
		"parameters": [
			{ "name": "package", "in": "path", "required": true, "schema": { "type": "string" } },
			{ "name": "resource", "in": "path", "required": true, "schema": { "type": "string" } },
		],
		"get": { "summary": "Schema for one curated resource (no auth)", "security": [],
		         "responses": { "200": { "description": "OK", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ResourceSchema" } } } }, "404": { "$ref": "#/components/responses/NotFound" } } },
	};

	paths["/uapi/whoami"] = {
		"get": {
			"summary": "Introspection: the calling token's own metadata",
			"description": "No additional scope check. Any authenticated bearer can read its own metadata.",
			"responses": responses("get", {
				"200": { "description": "OK", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/WhoamiResponse" } } } },
			}),
		},
	};

	paths["/uapi/tokens"] = {
		"get": {
			"summary": "List all tokens (no secrets surfaced)",
			"description": "Scope: uapi:tokens:ro (or *:ro). Each entry omits salt and hash.",
			"responses": responses("get", {
				"200": { "description": "OK", "content": { "application/json": { "schema": {
				  "type": "object",
				  "properties": { "tokens": { "type": "array", "items": { "$ref": "#/components/schemas/TokenMetadata" } } } } } } },
			}),
		},
		"post": {
			"summary": "Mint a new token over HTTP",
			"description": "Scope: uapi:tokens:rw (or *:rw). Each requested scope MUST be in the scope tree of the server, and a scope outside it returns 422 validation_failed. Requested scopes MUST be equal to or narrower than the caller's own. A scope that the caller does not hold returns 403 scope_escalation_blocked. The cleartext bearer is returned exactly once.",
			"requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/TokenCreateRequest" } } } },
			"responses": responses("post", {
				"200": { "description": "Created", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/TokenCreateResponse" } } } },
			}),
		},
	};
	paths["/uapi/tokens/{id}"] = {
		"parameters": [{ "name": "id", "in": "path", "required": true, "schema": { "type": "string" } }],
		"get":    { "summary": "Get one token's metadata",
		            "responses": responses("get", { "200": { "description": "OK", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/TokenMetadata" } } } } }) },
		"delete": { "summary": "Revoke a token",
		            "responses": responses("delete", { "204": { "description": "Revoked" } }) },
	};

	paths["/uapi/metrics"] = {
		"get": {
			"summary": "Prometheus 0.0.4 text exposition",
			"description": "Scope: uapi:metrics:ro (or *:ro). Series: uapi_requests_total, uapi_request_duration_seconds_bucket, uapi_request_duration_seconds_count, uapi_rate_limit_drops_total, uapi_lock_contention_total, uapi_validate_errors_total. Path-template labels normalize concrete ids to :id to keep cardinality bounded.",
			"responses": responses("get", {
				"200": { "description": "OK", "content": { "text/plain": { "schema": { "type": "string" }, "example": "uapi_requests_total{method=\"GET\",path=\"/firewall/rules\",status=\"200\"} 42\n" } } },
			}),
		},
	};

	paths["/uapi/diagnostics"] = {
		"get": {
			"summary": "Operational snapshot (lock state, uptime, loaded resources)",
			"description": "Scope: uapi:diagnostics:ro (or *:ro). With `?validate=1` the response also carries the validation sweep, which walks every section the token may read and reports each one that holds an error, also where the daemon does not read the value yet. Each write of such a section answers 422 until it fixes each error, except for an error that a write does not judge, which only the sweep lists: a `network/wireguard_peers` peer that keeps its interface down, a `dhcp/odhcpd` field that a later `config odhcpd` section sets, a stored `bss_transition`, `wnm_sleep_mode`, `wnm_sleep_mode_no_keys`, `proxy_arp`, `ocv`, `ieee80211w`, `time_advertisement` or `time_zone` of `wireless/interfaces` that stops the daemon or the radio, as long as the write does not change the option, enable the SSID or put it on another enabled radio, a stored `ieee80211w_max_timeout` or `ieee80211w_retry_timeout` of an SSID that stays disabled, and a `firewall/rules` rule whose `icmp_type` holds no type of a family that the rule matches, as after a change of the family of a zone or a set. A write answers 2xx for those. The sweep is opt-in because it reads the whole configuration and this endpoint is normally polled.",
			"parameters": [
				{ "name": "validate", "in": "query", "required": false,
				  "schema": { "type": "string", "enum": ["1"] },
				  "description": "Set to `1` to include the validation sweep. Another value answers 400." },
			],
			"responses": responses("get", {
				"200": { "description": "OK", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/DiagnosticsResponse" } } } },
			}),
		},
	};

	let recover_responses = responses("post", {
		"200": { "description": "Every instance that procd had given up on runs, or procd had given up on none and uapi stopped and started nothing",
		         "content": { "application/json": { "schema": { "$ref": "#/components/schemas/RecoverResult" } } } },
	});
	recover_responses["500"] = { "description": "An instance that procd had given up on is still down after the stop and the start (code: recover_failed), or another server error (code: internal_error)",
	                             "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } };
	paths["/uapi/services/{name}/recover"] = {
		"parameters": [{ "name": "name", "in": "path", "required": true, "schema": { "type": "string" },
		                 "description": "The init script of the service: " + join(", ", map(keys(RECOVER_TARGETS), (s) => "`" + s + "`")) + "." }],
		"post": {
			"summary": "Stop and start a service once when procd gave up on one of its instances",
			"description": "procd gives up on an instance that dies too often soon after a start, and does not start it again until the next reload or start of its service. `GET /uapi/diagnostics` lists such an instance under `stopped_instances`, and a write after which one stays down answers `X-Reload-Status: stopped`. This action runs what such a write runs once, on request.\n\n"
			               + "`{name}` takes the services that uapi reloads and whose init script sets `respawn` on every instance that it starts. Another name answers 404 `not_found`, whatever the scopes of the token. `network`, `uhttpd` and `dropbear` are not in the list, because the stop acts on the whole service: a stop of `network` or `uhttpd` cuts off the request, and a stop of `dropbear` stops the instance that serves the management SSH session, so a start that fails leaves the router without SSH.\n\n"
			               + "Scope: `uapi:services:rw`, or `rw` on a domain whose writes reload the service, as `dhcp:rw` for `dnsmasq`. The domains of each service: "
			               + join(", ", map(keys(RECOVER_TARGETS), (s) => sprintf("`%s` (%s)", s, join(", ", map(RECOVER_TARGETS[s].domains, (d) => "`" + d + ":rw`")))))
			               + ". `*:rw` and `uapi:rw` pass too.\n\n"
			               + "When procd gave up on no instance of the service, uapi stops and starts nothing and answers 200 with an empty `recovered`, also for a service that runs, that the operator stopped, or that the router lacks. Otherwise uapi runs `/etc/init.d/{name} stop`, waits until procd lists no instance of the service, and runs `/etc/init.d/{name} start`, with bounds of 3 s, 2 s and 5 s. The stop and the start act on the whole service, so every instance of it stops and starts again, the ones that ran included, such as the other dnsmasq instances. A start sends no SIGHUP, and procd counts the deaths of each new instance from zero. The steps take their time from `reload_budget_s`, and when it is below 10 s, uapi skips them and answers 500 `recover_failed`. A stop still running after 3 s gets no start.\n\n"
			               + "The request holds the global lock shared and the lock of each package whose writes reload the service, so it answers 423 `locked` while such a write runs. Such a write, and a non-uci write, answers 423 while the request runs, 10 s at most.\n\n"
			               + "200 when every instance that procd had given up on runs after the start: `recovered` names them. 500 `recover_failed` when one is still down: `stopped` names each one, and the message says why. A 200 with an `Idempotency-Key` replays for 24 h.",
			"responses": recover_responses,
		},
	};

	paths["/uapi/batch"] = {
		"post": {
			"summary": "Multi-package atomic transaction",
			"description": "Each sub-request is scope-checked independently. Pure-read batches acquire no lock. Writes acquire per-package EX locks in sorted order (deadlock-free) under one combined snapshot/restore. First sub-request failure aborts the batch and reverts all packages; success returns 207 Multi-Status with the per-sub-request results. Max 50 ops.",
			"requestBody": { "required": true, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/BatchRequest" } } } },
			"responses": responses("post", {
				"207": { "description": "Multi-Status: every sub-request succeeded", "headers": SUCCESS_HEADERS_UCI_TX, "content": { "application/json": { "schema": { "$ref": "#/components/schemas/BatchResponse" } } } },
			}),
		},
	};

	// Tag non-curated paths. Longest-prefix-wins so /system/password doesn't
	// get the bare "System" tag.
	let static_path_tags = build_static_path_tags();
	for (let p in paths) {
		if (type(paths[p]) != "object") continue;
		let any_op = null;
		for (let v in paths[p]) {
			if (v == "parameters") continue;
			if (type(paths[p][v]) == "object") { any_op = paths[p][v]; break; }
		}
		if (any_op == null || type(any_op.tags) == "array") continue;
		let best_tag = null, best_len = -1;
		for (let pair in static_path_tags) {
			let prefix = pair[0], tag = pair[1];
			if (substr(p, 0, length(prefix)) == prefix && length(prefix) > best_len) {
				best_tag = tag;
				best_len = length(prefix);
			}
		}
		if (best_tag != null) {
			for (let v in paths[p]) {
				if (v == "parameters") continue;
				if (type(paths[p][v]) == "object") paths[p][v].tags = [best_tag];
			}
		}
	}

	// Every POST, not a per-endpoint decision: main.uc gates the idempotency cache on the
	// method alone, so any POST honours the key. Declared in one pass rather than at each
	// build site so a new POST endpoint carries it the day it is added, which is how the
	// hand-built ones came to be missing it while the generated ones had it.
	for (let p in paths) {
		let op = paths[p].post;
		if (type(op) != "object") continue;
		let declared = false;
		for (let prm in op.parameters ?? [])
			if (prm.name == "idempotency_key") declared = true;
		if (!declared)
			op.parameters = [ ...(op.parameters ?? []), Q_IDEMPOTENCY_KEY ];
	}

	// main.uc reads `request_id` before it routes, so every operation honours it.
	for (let p in paths)
		for (let verb, op in paths[p])
			if (VALID_VERBS[verb])
				op.parameters = [ ...(op.parameters ?? []), { "$ref": "#/components/parameters/RequestId" } ];

	return paths;
}

function build_schemas() {
	let schemas = {
		"ErrorEnvelope": {
			"type": "object",
			"required": ["code", "message", "request_id"],
			"properties": {
				"code": { "type": "string",
				          "enum": errors_mod.ALL_CODES,
				          "description": "Machine-readable error code. Stable within a major. Clients should branch on HTTP status first and treat unknown codes gracefully (the project's additive contract permits new codes within a major)." },
				"message": { "type": "string", "description": "Human-readable English. Do not parse." },
				"request_id": { "type": "string", "description": "ULID echoed in the X-Request-Id response header. Pair with audit log for server-side tracing." },
				"errors": { "type": "array",
				            "items": { "$ref": "#/components/schemas/FieldError" },
				            "description": "Per-field error list (validation_failed only)." },
				"reload_error":  { "type": "string", "description": "reload_failed_restored / reload_failed_unrecovered only. The text of uapi can be followed by the output of the daemon or of the command, the output of an init script cut to the end that fits in 4096 bytes, from the start of a line, after a line `...`. That output can quote any value of the config, a write-only key among them. A client must not copy it into a log that others read." },
				"restore_error": { "type": "string", "description": "reload_failed_unrecovered only. Like reload_error, it can quote the output of a command, cut the same way." },
				"command_output": { "type": "string", "description": "internal_error only, when a command that uapi ran failed, today `apk add` or `apk del`: the end of what the command printed that fits in 4096 bytes, from the start of a line when it can, after a line `...` when it printed more. It is the text of the command, not of uapi. It can quote any value of the config, a write-only key among them, and what a package script prints. A client must not copy it into a log that others read." },
				"service": { "type": "string", "description": "recover_failed only: the `{name}` of the path." },
				"stopped": { "type": "array", "items": { "type": "string" },
				             "description": "recover_failed only: the instances of the service that are still down, by their names in `service list`, as `recovered` of RecoverResult names them." },
				"aborted_at_index": { "type": "integer", "description": "batch_partial_failure only: 0-based index of the sub-request that failed." },
				"reverted": { "type": "boolean", "description": "batch_partial_failure only: true if all packages were restored." },
				"error": { "$ref": "#/components/schemas/ErrorEnvelope", "description": "batch_partial_failure only: the failing sub-request's envelope." },
			},
		},
		"FieldError": {
			"type": "object",
			"required": ["field", "code", "message"],
			"properties": {
				"field": { "type": "string" },
				"code": { "type": "string", "enum": keys(errors_mod.FIELD_CODES) },
				"message": { "type": "string" },
			},
		},
		"RawSection": {
			"type": "object",
			"required": [".type"],
			"properties": {
				"id": { "type": "string", "description": "The section name. A stored `option id` does not replace it." },
				".type": { "type": "string" },
				"managed": { "type": "boolean", "readOnly": true },
			},
			"additionalProperties": true,
		},
		// What raw.uc's writable_options and create take. A `.type` leaves out the five characters
		// that uci writes unquoted, and `managed` and the reload fields of a write response are
		// accepted so that a read-modify-write passes, and ignored.
		"RawSectionRequest": {
			"type": "object",
			"propertyNames": { "pattern": "^(\\.type|[A-Za-z0-9_]+)$" },
			"properties": {
				"id": { "type": ["string", "null"], "pattern": "^[A-Za-z0-9_]+$",
				        "description": "The section name. Generated on create if absent or null. On PUT and PATCH, it must name the section in the path." },
				".type": { "type": "string", "pattern": "^[!$-&(-:<-\\[\\]-~]+$",
				           "description": "Required on create. On PUT and PATCH, it must be the type of the section." },
			},
			"additionalProperties": {
				"type": ["string", "number", "boolean", "null", "array"],
				"items": { "type": ["string", "number", "boolean"] },
				"description": "A uci option. null, an empty string and an empty array remove it. uci stores text, so a read gives back a number or a boolean as a string.",
			},
		},
		"RawWriteResult": {
			"allOf": [
				{ "$ref": "#/components/schemas/RawSection" },
				{ "type": "object", "properties": {
					"reloaded": { "type": "boolean" },
					"reload_services": { "type": "array", "items": { "type": "string" } },
					"reload_note": { "type": "string" },
				} },
			],
		},
		"InstalledPackage": {
			"type": "object",
			"required": ["id", "name", "installed", "runtime"],
			"properties": {
				"id": { "type": "string", "description": "Package name (same as name)" },
				"managed": { "type": "boolean", "readOnly": true },
				"name": { "type": "string" },
				"version": { "type": ["string", "null"],
				             "description": "The installed apk version, such as `3.0.0-r1`. Null in the list response, which does not query versions." },
				"installed": { "type": "boolean" },
				"runtime": OPAQUE_RUNTIME,
			},
		},
		"PackageInstallRequest": {
			"type": "object",
			"required": ["name"],
			"properties": {
				"name": { "type": "string",
				          "description": "apk package name (^[A-Za-z0-9_+.-]+$)" },
			},
		},
		"PackageFeed": {
			"type": "object",
			"required": ["id", "url", "runtime"],
			"properties": PACKAGE_FEED_PROPS,
		},
		"PackageFeedCreated": {
			"type": "object",
			"required": ["id", "url", "update_status", "update_output", "runtime"],
			"properties": {
				...PACKAGE_FEED_PROPS,
				"update_status": { "type": "string",
				                   "description": "`ok` when the `apk update` after the write refreshed every feed. Otherwise why it failed, or that it did not finish within `reload_budget_s` of `config limits` and was killed. The feed file is written in every case." },
				"update_output": { "type": ["string", "null"],
				                   "description": "Null when `update_status` is `ok`. Otherwise the lines that `apk update` printed and that name no URL or only this feed: apk prints the URL of every feed, a token in its path or query among them. uapi reads only the last whole lines of the output that fit in 4096 bytes, after a line `...` when apk printed more. It is the text of apk, not of uapi. A client must not copy it into a log that others read." },
			},
		},
		"PackageFeedCreateRequest": {
			"type": "object",
			"required": ["name", "url"],
			"properties": {
				"name": { "type": "string",
				          "description": "Feed name (^[A-Za-z0-9_.-]+$); becomes <name>.list" },
				"url":  { "type": "string", "description": "HTTP(S) URL of the package repository" },
			},
		},
		"SystemPasswordRequest": {
			"type": "object",
			"required": ["user", "password"],
			"properties": {
				"user":     { "type": "string", "pattern": "^(root|[a-z][a-z0-9_-]*)$",
				              "description": "Local Unix user to update, usually `root`. A user that `/etc/passwd` does not hold answers 422 `conflict`, and passwd does not run." },
				"password": { "type": "string", "minLength": 8,
				              "writeOnly": true,
				              "description": "New password (min 8 chars). Never echoed back." },
			},
		},
		"SSHAuthorizedKey": {
			"type": "object",
			"required": ["id", "type", "runtime"],
			"properties": {
				"id":      { "type": "string", "pattern": "^[a-f0-9]{12}$",
				             "description": "Stable id: sha256 prefix of the public-key blob (or non-crypto djb2 fallback in test environments)" },
				"type":    { "type": "string",
				             "description": "SSH key type (e.g. ssh-ed25519, ssh-rsa, ecdsa-sha2-nistp256)" },
				"comment": { "type": "string",
				             "description": "Optional comment (trailing text on the key line)" },
				"runtime": OPAQUE_RUNTIME,
			},
		},
		"CronJob": {
			"type": "object",
			"required": ["id", "schedule", "command", "runtime"],
			"properties": {
				"id":       { "type": "string", "pattern": "^[a-f0-9]{12}$",
				              "description": "Stable id: sha256 prefix of `<schedule> <command>`. A change to either gives a new id." },
				"schedule": { "type": "string",
				              "description": "The five time fields as crond reads them, joined by single spaces." },
				"command":  { "type": "string",
				              "description": "The command as crond runs it: lines ending in `\\` joined to the next, cut at the first `#`, surrounding whitespace stripped." },
				"runtime":  {
					"type": "object",
					"readOnly": true,
					"required": ["crond_running", "runs_as_written"],
					"properties": {
						"crond_running": { "type": ["boolean", "null"],
						                   "description": "Whether procd reports a running crond. False means no entry runs, whatever the file says: the init script does not start crond while `/etc/crontabs` is empty, and stops it when `system.cronloglevel` is invalid. Null when procd could not be asked." },
						"runs_as_written": { "type": "boolean",
						                     "description": "False when crond runs this schedule differently from how it reads, such as minute 75 (every minute), weekday 7 (every day) or `@daily` (never). uapi refuses such a schedule on write, so only another writer can leave one." },
					},
				},
			},
		},
		"CronJobCreateRequest": {
			"type": "object",
			"required": ["schedule", "command"],
			"properties": {
				"schedule": { "type": "string", "minLength": 1,
				              "description": "Five fields separated by single spaces: minute 0-59, hour 0-23, day 1-31, month 1-12 or jan-dec, weekday 0-6 or sun-sat. Each takes lists, ranges and `*`, and a `/step` after `*` or a range. Refused because OpenWrt's busybox crond does not run them as written: weekday 7, `@daily`-style schedules, and `*/N` in the day field (write `1-31/N`)." },
				"command":  { "type": "string", "minLength": 1,
				              "description": "Shell command run as root. Must not contain `#` or control characters, start or end with whitespace, or end with `\\`: crond would cut, strip or join them, and the entry would read back different." },
			},
		},
		"SSHKeyAddRequest": {
			"type": "object",
			"required": ["key"],
			"properties": {
				"key": { "type": "string",
				         "description": "Full SSH public key line: <type> <base64-blob> [comment]" },
			},
		},
		"SSHKeyReplaceRequest": {
			"type": "object",
			"required": ["keys"],
			"properties": {
				"keys": { "type": "array",
				          "items": { "type": "string" },
				          "description": "Full key lines; replaces /etc/dropbear/authorized_keys wholesale" },
			},
		},

		"Healthz": {
			"type": "object",
			"required": ["status", "version", "checks"],
			"properties": {
				"status":  { "type": "string", "enum": ["ok", "degraded"] },
				"version": { "type": "string",
				             "description": "Package version. STABLE: clients may rely on this for version-skew detection." },
				"checks":  { "type": "object",
				             "required": ["ubus", "uci", "lock_dir", "time_sync"],
				             "properties": {
				               "ubus":      { "type": "string", "enum": ["ok", "degraded"] },
				               "uci":       { "type": "string", "enum": ["ok", "degraded"] },
				               "lock_dir":  { "type": "string", "enum": ["ok", "degraded"] },
				               "time_sync": { "type": "string", "enum": ["ok", "degraded", "unknown"],
				                              "description": "unknown for first 60s after boot; degraded if wall-clock epoch < 2023-11-15 sanity floor" },
				             } },
				"errors":  { "type": "array", "items": { "type": "string" },
				             "description": "Present when status=degraded; one human-readable line per failing subsystem." },
			},
		},
		"ResourceSchema": {
			"type": "object",
			"required": ["id", "package", "type", "schema_properties"],
			"properties": {
				"id":      { "type": "string", "description": "<package>:<resource> key" },
				"package": { "type": "string" },
				"type":    { "type": "string", "description": "uci section type" },
				"schema_properties": { "type": "object", "description": "JSON-Schema fragment as the resource module declares it: every property, without the request and response split the OpenAPI document makes. A property marked readOnly here is absent from that resource's *Request schema, the keywords under a property's `x-uapi-write` apply to the *Request schema only, those under its `x-uapi-read` to the *Response schema only, an `x-uapi-pattern-message` is no keyword but the message of a refusal by the `pattern` beside it, and `id`, `managed` and `runtime` are stamped by the framework rather than declared here. Use the *Request and *Response components when you need the two halves." },
			},
		},
		"RecoverResult": {
			"type": "object",
			"required": ["service", "recovered"],
			"properties": {
				"service": { "type": "string", "description": "The `{name}` of the path.", "example": "dnsmasq" },
				"recovered": { "type": "array", "items": { "type": "string" }, "example": ["cfg01411c"],
				               "description": "The instances of the service that procd had given up on and that run after the stop and the start, by their names in `service list`, as `instance` of `stopped_instances` names them. Empty when procd had given up on none, and uapi then stopped and started nothing." },
			},
		},
		"WhoamiResponse": {
			"type": "object",
			"required": ["token_id", "scopes", "source_ip", "expires_at", "allowed_cidrs", "last_used_at", "last_used_ip"],
			"properties": {
				"token_id":    { "type": "string" },
				"scopes":      { "type": "array", "items": { "type": "string" } },
				"source_ip":   { "type": ["string", "null"] },
				"expires_at":  { "type": ["integer", "null"], "description": "Unix epoch seconds; null if never expires" },
				"allowed_cidrs": { "type": "array", "items": { "type": "string" } },
				"last_used_at": { "type": ["integer", "null"], "description": "Unix epoch seconds of last authed request; throttled to ~1/minute" },
				"last_used_ip": { "type": ["string", "null"] },
				// No minimum on the read shape: it surfaces what is stored in
				// uci, which may be hand-edited to a non-positive value.
				// TokenCreateRequest carries minimum: 1 as the policy boundary
				// on new mints.
				"rate":  { "type": ["integer", "null"], "description": "Per-token rate-limit override (req/s); null means use global" },
				"burst": { "type": ["integer", "null"], "description": "Per-token burst override; null means use global" },
			},
		},
		// Deliberately standalone rather than composed from WhoamiResponse. It used to be
		// `allOf` over it, which inherited that schema's `required` and so demanded
		// `token_id` and `source_ip` from every entry of `GET /uapi/tokens`, neither of which the
		// token endpoints return: the listing names the token `name`, and `source_ip` is the
		// caller's address, meaningful only for whoami. Every entry the live endpoint
		// returned therefore violated its own published schema, so a strict generated client
		// rejected the whole response.
		"TokenMetadata": {
			"type": "object",
			"required": ["name", "scopes", "expires_at", "allowed_cidrs", "last_used_at",
			             "last_used_ip", "rate", "burst"],
			"properties": {
				"name":   { "type": "string", "description": "The token's identifier, as passed to `uapi-token`" },
				"scopes": { "type": "array", "items": { "type": "string" } },
				"expires_at":    { "type": ["integer", "null"], "description": "Unix epoch seconds; null if never expires" },
				"allowed_cidrs": { "type": "array", "items": { "type": "string" } },
				"last_used_at":  { "type": ["integer", "null"], "description": "Unix epoch seconds of last authed request; throttled to ~1/minute" },
				"last_used_ip":  { "type": ["string", "null"] },
				"rate":  { "type": ["integer", "null"], "description": "Per-token rate-limit override (req/s); null means use global" },
				"burst": { "type": ["integer", "null"], "description": "Per-token burst override; null means use global" },
			},
		},
		"TokenCreateRequest": {
			"type": "object",
			"required": ["name", "scopes"],
			"properties": {
				"name":   { "type": "string", "pattern": "^[A-Za-z0-9_]{1,63}$" },
				"scopes": { "type": "array", "items": { "type": "string" }, "minItems": 1,
				            "description": "Each entry MUST be in the scope tree of the server, as `uapi-token create` takes it (see [docs/tokens.md](https://github.com/openwrt-iac/uapi/blob/main/docs/tokens.md) `Scope tree`). Another string returns 422 validation_failed with code not_in_enum on its entry, such as `scopes[1]`, before the caller's scopes are checked. The scopes MUST be equal to or narrower than the caller's own. A scope that the caller does not hold returns 403 scope_escalation_blocked" },
				"expires_in_seconds": { "type": ["integer", "null"], "minimum": 1 },
				"allowed_cidrs":      { "type": "array", "items": { "type": "string", "description": "IPv4 or IPv6 CIDR; a caller matches entries of its own family only" } },
				"rate":  { "type": ["integer", "null"], "minimum": 1,
				           "description": "Per-token rate limit: requests per second. Overrides the global rate (default 100). Absent or null inherits the global." },
				"burst": { "type": ["integer", "null"], "minimum": 1,
				           "description": "Per-token burst: token-bucket capacity. Overrides the global burst (default 200). Absent or null inherits the global." },
			},
		},
		"TokenCreateResponse": {
			"type": "object",
			"required": ["bearer", "name"],
			"properties": {
				"bearer": { "type": "string", "writeOnly": true,
				            "description": "Cleartext bearer token. Shown exactly once at mint time; uapi keeps only the salted sha256 on disk. Store securely and pass back as `Authorization: Bearer <bearer>` on subsequent requests." },
				"name":   { "type": "string",
				            "description": "Stable token id (also the uci section name). Use as the path segment in `GET /uapi/tokens/{name}`, `DELETE /uapi/tokens/{name}`. Must match `[A-Za-z0-9_]+` (uci section-name charset)." },
			},
		},
		"DiagnosticsResponse": {
			"type": "object",
			"required": ["version", "uptime_seconds", "resources_loaded", "lock_state", "state_dirs", "limits", "interrupted_writes", "stopped_instances", "request_id"],
			"properties": {
				"version":          { "type": "string" },
				"uptime_seconds":   { "type": "integer" },
				"resources_loaded": { "type": "array", "items": { "type": "string" } },
				"limits": { "type": "object",
				            "description": "The effective request bounds, from `config limits` in /etc/config/uapi with the compiled defaults where the option is absent or out of bounds.",
				            "required": ["max_body_bytes", "max_body_containers", "body_read_s", "reload_budget_s"],
				            "properties": {
				              "max_body_bytes":      { "type": "integer" },
				              "max_body_containers": { "type": "integer" },
				              "body_read_s":         { "type": "integer" },
				              "reload_budget_s":     { "type": "integer" },
				            } },
				"lock_state": { "type": "object",
				                "required": ["global_held", "per_package"],
				                "properties": {
				                  "global_held": { "type": "boolean" },
				                  "per_package": { "type": "object", "additionalProperties": { "type": "boolean" } },
				                } },
				"state_dirs": { "type": "object", "additionalProperties": { "type": ["boolean", "null"] },
				                "description": "Each state directory under /var/run, keyed by its path, as uapi finds it. The read creates and changes nothing. true: a directory owned by the effective uid of the request process, with mode 0700, which uapi uses. false: the path holds anything else, and uapi does not use it as it stands. null: the path does not exist yet, and uapi creates it at its first write there." },
				"interrupted_writes": { "type": "array",
				                       "description": "Write journal records whose request process no longer exists: uhttpd killed it (client disconnect or script_timeout) after the commit, so the write landed in uci with no check, no restore and no answer. Read-only report; uapi corrects nothing. Empty when no write was interrupted.",
				                       "items": { "type": "object",
				                                  "required": ["pid", "request_id", "packages", "started_at", "reload_started"],
				                                  "properties": {
				                                    "pid":            { "type": "integer" },
				                                    "request_id":     { "type": ["string", "null"] },
				                                    "packages":       { "type": "array", "items": { "type": "string" } },
				                                    "staged":         { "type": ["array", "null"], "items": { "type": "string" } },
				                                    "started_at":     { "type": "integer" },
				                                    "reload_started": { "type": "boolean" },
				                                  } } },
				"stopped_instances": { "type": "array",
				                       "description": "Each instance that procd gave up on after too many deaths soon after a start, and that it will not start again on its own, of the services that `POST /uapi/services/{name}/recover` takes. `service list` shows such an instance not running and without its `respawn` table. An instance without respawn that ended looks the same, so the instances of other services are not listed. The names are those of `X-Reload-Stopped`. A write that leaves dnsmasq so answers `X-Reload-Status: stopped`. `POST /uapi/services/{name}/recover`, or a start or a reload of the service, starts the instance again. Empty when there is none, and when procd did not answer.",
				                       "items": { "type": "object",
				                                  "required": ["service", "instance"],
				                                  "properties": {
				                                    "service":  { "type": "string", "example": "dnsmasq" },
				                                    "instance": { "type": "string", "example": "cfg01411c" },
				                                  } } },
				// Present only when the route lookup resolved; `interface` is null when no
				// uci interface claims the device the request arrived on.
				"management_path": {
					"type": "object",
					"description": "Which interface this request arrived through. Absent when the inbound address or its route could not be determined.",
					"required": ["address", "device", "interface"],
					"properties": {
						"address":   { "type": "string" },
						"device":    { "type": "string" },
						"interface": { "type": ["string", "null"] },
					},
				},
				// The three sweep fields appear together, and only with ?validate=1.
				"invalid_sections": {
					"type": "array",
					"description": "Sections that hold an error. Each write of such a section answers 422 until it fixes each error, except for an error that a write does not judge, which only the sweep lists: a `network/wireguard_peers` peer that keeps its interface down, a `dhcp/odhcpd` field that a later `config odhcpd` section sets, a stored `bss_transition`, `wnm_sleep_mode`, `wnm_sleep_mode_no_keys`, `proxy_arp`, `ocv`, `ieee80211w`, `time_advertisement` or `time_zone` of `wireless/interfaces` that stops the daemon or the radio, as long as the write does not change the option, enable the SSID or put it on another enabled radio, a stored `ieee80211w_max_timeout` or `ieee80211w_retry_timeout` of an SSID that stays disabled, and a `firewall/rules` rule whose `icmp_type` holds no type of a family that the rule matches, as after a change of the family of a zone or a set. A write answers 2xx for those. Present only with ?validate=1.",
					"items": {
						"type": "object",
						"required": ["resource", "id", "managed", "errors"],
						"properties": {
							"resource": { "type": "string", "example": "firewall/rules",
							              "description": "Slash form, unlike swept_resources" },
							"id":       { "type": ["string", "null"] },
							"managed":  { "type": ["boolean", "null"] },
							"errors": { "type": "array", "items": {
								"type": "object",
								"required": ["field", "code", "message"],
								"properties": {
									"field":   { "type": "string" },
									"code":    { "type": "string",
									             "enum": ["required", "invalid_type", "invalid_format",
									                      "out_of_range", "not_in_enum", "conflict",
									                      "read_only", "unreadable", "sweep_failed"] },
									"message": { "type": "string" },
									"live":    { "type": "boolean",
									             "description": "Present on an error of a rule on what a daemon reads. false means that the daemon does not read the value yet, for example because the section is disabled. A write is refused for the error either way, except for an error that only the sweep lists." },
								},
							} },
						},
					},
				},
				"swept_resources": {
					"type": "array", "items": { "type": "string", "example": "firewall:rules" },
					"description": "Resources the sweep checked, in colon form. Present only with ?validate=1.",
				},
				"skipped_for_scope": {
					"type": "array", "items": { "type": "string", "example": "firewall:rules" },
					"description": "Resources left out because the token lacks :ro on them. An empty invalid_sections beside a long list here means \"not allowed to look\", not \"nothing wrong\". Present only with ?validate=1.",
				},
				"recent_errors": {
					"type": "array",
					"maxItems": 20,
					"description": "Best-effort ring of the last 20 error envelopes emitted by this uhttpd parent VM. May be empty (no errors yet, or /tmp ring file unreadable).",
					"items": { "type": "object",
					           "required": ["ts", "request_id", "code", "status"],
					           "properties": {
					             "ts":         { "type": "integer", "description": "Unix epoch seconds when the error was recorded." },
					             "request_id": { "type": "string" },
					             "code":       { "type": "string" },
					             "status":     { "type": "integer" },
					             "method":     { "type": ["string", "null"] },
					             "path":       { "type": ["string", "null"] },
					             "message":    { "type": "string", "description": "The message of the envelope, clipped to 512 bytes with `...`, without the output of a command that the envelope quotes." },
					             "reload_error":  { "type": ["string", "null"], "description": "reload_failed_restored and reload_failed_unrecovered only: the text that uapi wrote for the reload_error of the envelope, without the output of the daemon or of the command that it quotes. Clipped like message. Null for another code." },
					             "restore_error": { "type": ["string", "null"], "description": "reload_failed_unrecovered only: the text that uapi wrote for the restore_error of the envelope, without the output of a command. Clipped like message. Null for another code." },
					           } },
				},
				"request_id":       { "type": "string" },
			},
		},
		"BatchRequest": {
			"type": "object",
			"required": ["operations"],
			"properties": {
				"operations": { "type": "array", "minItems": 1, "maxItems": 50,
				                "items": { "$ref": "#/components/schemas/BatchOperation" } },
			},
		},
		"BatchOperation": {
			"type": "object",
			"required": ["path", "method"],
			"properties": {
				"path":     { "type": "string", "description": "Resource path (e.g. /firewall/rules)" },
				"method":   { "type": "string", "enum": ["GET", "POST", "PUT", "PATCH", "DELETE"] },
				// Typed rather than left open: the payload is whatever the target
				// resource accepts, so it cannot be described further here, but an
				// untyped schema is where a malformed value hides from every check
				// that walks the document.
				"body":     { "type": "object", "additionalProperties": true,
				              "description": "Request body for POST/PUT/PATCH; shape is the target resource's own schema. Omit for GET/DELETE" },
				"if_match": { "type": "string", "description": "Optional per-sub-request If-Match ETag" },
			},
		},
		"BatchResponse": {
			"type": "object",
			"required": ["results", "request_id"],
			"properties": {
				"results": { "type": "array",
				             "items": { "type": "object",
				                        "required": ["status", "headers"],
				                        "properties": {
				                          "status": { "type": "integer" },
				                          "headers": { "type": "object",
				                                       "description": "The headers of the sub-request's own response: always its X-Request-Id, `<request_id>.<index>`, and on a 200 also Content-Type, the security headers and the ETag of the body. Never the transaction headers (X-Reload-Status, X-Reload-Services, X-Kernel-Status, X-Kernel-Applied), which the 207 itself carries for the whole batch, and never X-Mgmt-Path-Warning, because a sub-request has no caller address." },
				                          "body": {},
				                        } } },
				"request_id": { "type": "string" },
			},
		},
		"JsonPatch": {
			"type": "array",
			"description": "RFC 6902 JSON Patch document. Sent with Content-Type: application/json-patch+json on PATCH. Supports ops: add, remove, replace, move, copy, test.",
			"items": {
				"type": "object",
				"required": ["op", "path"],
				"properties": {
				  "op":    { "type": "string", "enum": ["add", "remove", "replace", "move", "copy", "test"] },
				  "path":  { "type": "string", "description": "RFC 6901 JSON Pointer" },
				  "value": { "description": "Required for add, replace, test" },
				  "from":  { "type": "string", "description": "Required for move, copy" },
				},
			},
		},
	};

	for (let ep in ENDPOINTS) {
		let mod = load_resource(ep.file);
		let properties = {};

		if (ep.kind == "collection") {
			if (type(mod.schema_properties) == "object") {
				for (let k in mod.schema_properties) properties[k] = mod.schema_properties[k];
			}
		} else {
			let example_in;
			try {
				if (mod.fromUci != null) {
					example_in = mod.fromUci({ '.name': 'cfg00', '.anonymous': false, '.type': mod.type });
				} else {
					example_in = { id: "example", managed: false };
				}
			} catch (e) {
				example_in = { id: "example", managed: false };
			}

			for (let k in example_in) {
				let v = example_in[k];
				let prop;
				if (type(v) == "bool") prop = { "type": "boolean" };
				else if (type(v) == "int" || type(v) == "double") prop = { "type": "number" };
				else if (type(v) == "array") prop = { "type": "array", "items": { "type": "string" } };
				else if (type(v) == "object") prop = { "type": "object" };
				else prop = { "type": ["string", "null"] };
				properties[k] = prop;
			}
			if (type(mod.schema_properties) == "object") {
				for (let k in mod.schema_properties) properties[k] = mod.schema_properties[k];
			}
		}

		// readOnly because toUci ignores it, so it can never be written: a generator treating it
		// as writable would produce a diff no configuration can resolve.
		if (ep.kind == "collection")
			properties.runtime = { ...OPAQUE_RUNTIME,
				"description": "Always {}: the item is itself the live state that the daemon or the kernel reports." };
		else if (type(mod.openapi_runtime) == "object")
			properties.runtime = { ...mod.openapi_runtime, readOnly: true };
		else
			properties.runtime = OPAQUE_RUNTIME;

		// Same reasoning for `managed`, which is derived from uci's `.anonymous` flag: no
		// toUci reads it, and the write path hardcodes `.anonymous = false`, so a PUT
		// sending `managed: false` answers 200 with `managed: true`. Management state
		// moves only through the adopt endpoint. Emitted bare, it reads to a generator as
		// an ordinary writable boolean, so it lands in the request model and every
		// read-modify-write client sends a field the server ignores.
		//
		// Annotated here rather than in the modules on purpose: adding `managed` to a
		// resource's schema_properties would also add it to the runtime type checker, and
		// `managed: "true"` would go from 200 to 422. This is a documentation fix and
		// should not change what the server accepts.
		if (type(properties.managed) == "object")
			properties.managed = { ...properties.managed, readOnly: true };

		// 2.2.0: every CRUD resource accepts an optional `id` at create
		// that becomes both the uci section name and the response id. If
		// the resource module didn't supply its own id schema entry (only
		// network.interfaces does, with IFNAMSIZ specifics for wireguard),
		// inject a standard description so the spec uniformly documents
		// the universal create-time input. The fromUci sample loop above
		// populated `properties.id` with `{"type": ["string", "null"]}`
		// and no description; we detect that case via the missing
		// description and replace.
		if (ep.kind == "crud") {
			let id_entry = properties.id ?? {};
			if (id_entry.description == null) {
				properties.id = {
					"type": "string",
					"pattern": "^[A-Za-z][A-Za-z0-9_]{0,31}$",
					"description": "Optional at create: caller-supplied uci section name; becomes the response `id`. When omitted, the server emits a ULID. Read-only after create (rename via DELETE + POST). Charset and length follow uci section-name rules: 1 to 32 characters, start with a letter, alphanumerics and underscore only. Per-resource modules may tighten further (e.g. proto=wireguard interfaces are IFNAMSIZ-tight at 15 chars).",
				};
			}
		}

		let resp_props = {};
		for (let k in properties) resp_props[k] = response_schema(properties[k]);
		let s = {
			"type": "object",
			"description": sprintf("uapi resource backed by uci %s.%s", mod.package, mod.type),
			"properties": resp_props,
		};

		// A collection finds an item by its id_field, and a lease has no id.
		s.required = [ ...((ep.kind == "collection") ? [] : [ "id" ]), "runtime",
		               ...(mod.openapi_required ?? []), ...(mod.openapi_read_required ?? []) ];

		// A response carries its writeOnly properties so the request half stays a subset of it,
		// which is what keeps a generated client from treating a settable field as computed.
		// They are masked on read, though, so a write-side rule that requires one demands
		// something no response can supply: wireless/interfaces requires `key` when encryption
		// is psk2, and every read of an encrypted interface violated its own schema. The
		// conditional is therefore projected over what a response can actually satisfy.
		if (type(mod.openapi_conditional) == "array" && length(mod.openapi_conditional) > 0) {
			let readable = {};
			for (let k in resp_props)
				if (type(resp_props[k]) != "object" || resp_props[k].writeOnly !== true)
					readable[k] = resp_props[k];
			let cond = project_conditional(mod.openapi_conditional, readable, ep.path, resp_props);
			if (length(cond) > 0) s.allOf = cond;
		}

		schemas[response_name(ep)] = s;

		let req_props = request_properties(properties);
		// A conditional may not require a masked field. `key` is writeOnly, so a read never
		// returns it and a read-modify-write body cannot carry it, yet wireless/interfaces
		// requires it when encryption is a PSK variant: every round-trip body was invalid
		// against the schema it was published under, while the server accepts it by carrying
		// the stored secret forward. Nothing is lost by dropping the arm, because the runtime
		// never reads openapi_conditional: resource.validate() enforces the rule and answers
		// 422 with field `key`, code `required`, on a keyless PSK create.
		let req_satisfiable = {};
		for (let k in req_props)
			if (type(req_props[k]) != "object" || req_props[k].writeOnly !== true)
				req_satisfiable[k] = req_props[k];
		let req = {
			"type": "object",
			"description": sprintf("Request body for the uapi resource backed by uci %s.%s.",
			                       mod.package, mod.type),
			"properties": req_props,
		};
		if (type(mod.openapi_required) == "array" && length(mod.openapi_required) > 0)
			req.required = mod.openapi_required;
		let req_conditional = [ ...(mod.openapi_conditional ?? []), ...(mod.openapi_write_conditional ?? []) ];
		if (length(req_conditional) > 0) {
			let cond = project_conditional(req_conditional, req_satisfiable, ep.path, req_props);
			if (length(cond) > 0) req.allOf = cond;
		}
		// Only for an endpoint that can actually be written. A generated client reads a
		// missing Request as "not writable, or gone", and that inference is what made the
		// removal of vnstat/interfaces fail codegen loudly instead of quietly; minting one
		// for a read-only endpoint would blunt it.
		if (ep.kind != "collection") {
			schemas[request_name(ep)] = req;
			schemas[patch_name(ep)] = patch_schema(req, request_name(ep), mod.openapi_patch_non_null ?? []);
		}
	}

	return schemas;
}


function build_doc() {
	return {
		"openapi": "3.1.0",
		"info": {
			"title": "uapi",
			"version": VERSION,
			"description": "Native HTTP REST API for OpenWrt. Translates standard REST verbs into ubus/uci operations so edge routers become first-class targets for Infrastructure-as-Code workflows.\n\n## Quickstart\n\nMint a token on the router (one-time):\n\n```sh\nuapi-token create --name terraform_prod --scope '*:rw' --expires-in 90d\n```\n\nThen call the API:\n\n```sh\ncurl -H \"Authorization: Bearer $TOKEN\" https://router/api/v4/firewall/rules\n```\n\n## Two surfaces\n\n- **Curated resources** under `/api/v4/<domain>/...` - hand-written schemas, stable across the major. Field names are `snake_case`; uci booleans normalize to JSON booleans; uci list options surface as JSON arrays.\n- **Raw passthrough** under `/api/v4/raw/<package>/<id>` - generic uci access for the long tail. Same atomic-transaction recipe and same auth model, but payloads follow uci's field names directly (and move when upstream OpenWrt does).\n\n## Resource shape\n\nEvery curated resource carries `id` (the uci section name) and `managed: bool` at the top level. `managed` is false for an anonymous section, whose name libuci derives from its position in the file at each load, until `POST /<resource>/<id>/adopt` renames it to a stable one. Server-derived state lives under `runtime: {...}`: it is read-only and never part of the desired state or of a plan diff. Where it shows what a daemon or the kernel holds beside what uci holds, a client can report the difference.\n\n## Auth\n\nBearer tokens with hierarchical scopes (e.g. `firewall:rules:rw`, `*:ro`). See the **Auth / Tokens** group for mint/list/revoke and the `/uapi/whoami` endpoint for introspection.\n\n## Optimistic concurrency\n\nEvery curated-resource GET and write returns an `ETag` header that is a stable hash of the resource's own body (the `runtime` block is excluded so live ubus state never trips a 412). Honor with `If-Match` on writes (or the `?if_match=<etag>` query param). `If-None-Match` is honoured on writes too, per RFC 9110 13.1.2: a match, or `*` against an existing resource, gives 412. Preconditions are evaluated before the transaction, so a 412 never leaves a partial write. Conditional GET via `If-None-Match` returns 304 when matching, and the 304 carries the same `ETag`. Raw passthrough, the non-uci endpoints and the read-only lease views carry no `ETag` and so support neither conditional GET nor `If-Match`. Sibling sections in the same package do not influence each other's ETags; If-Match fires only when *this* resource has actually changed.\n\n## Idempotency\n\n`Idempotency-Key` on POST caches the response for 24 h; a repeat with the same key replays. Same key with a different body returns `409 idempotency_key_conflict`.\n\nA client that cannot set a header can pass `?idempotency_key=` instead. In the same way, `?if_match=`, `?if_none_match=` and `?request_id=` stand in for `If-Match`, `If-None-Match` and `X-Request-Id`. A header that is not empty wins over its query form, and an `X-Request-Id` header only when it matches the pattern of `?request_id=`. Each query form is declared on the operations that honour it.\n\n## Sensitive fields (write-only + `has_<field>` presence flag)\n\nFields holding secret material (passphrases, private keys, PSKs, PKCS#12 paths) are write-only on the wire: GET responses omit the value and surface a read-only `has_<field>: bool` companion indicating presence. Examples: `wireless.interfaces.key`/`has_key`, `network.interfaces.private_key`/`has_private_key`, `network.wireguard_peers.preshared_key`/`has_preshared_key`, `network.interfaces.key`/`has_key` on proto openvpn, and `network.interfaces.password`/`has_password` on proto pppoe, ppp, wwan and openvpn. PATCH that omits a sensitive field carries the existing value forward; rotation is explicit.\n\n## Atomicity\n\nEvery write is one transaction: validate, stage, snapshot, commit, reload, restore-on-failure. A write that leaves uci as it was commits and reloads nothing.  `POST /uapi/batch` extends this across N packages under one combined snapshot/restore.\n\n## IMPORTANT - Success != runtime convergence\n\nA 2xx response means that the reload action of each init script that ran **exited 0**, and `X-Reload-Status: no_reload` says that none ran, because the write changed nothing in uci, or because procd runs none of the daemons that read a `dhcp` write. It does NOT mean the daemon has finished re-converging (`network/interfaces` is the dangerous one: a bad change can drop the management link, and the API has already reported success). The `X-Reload-Status` response header surfaces the reload outcome explicitly:\n\n- `X-Reload-Status: ok` - init script ran and exited 0 (not a convergence promise)\n- `X-Reload-Status: no_reload` - no init script ran, because the write changed nothing in uci or no daemon that reads it runs\n- `X-Reload-Status: unverified` - the write kept its commit, and whether its daemons take the new config is unknown: an init script was still running when uapi stopped waiting for the reloads, 20 s after the first started, or the `dnsmasq --test` check after a dhcp write did not finish within 10 s, or dnsmasq.init was still probing for other DHCP servers after 6 s, or procd restarted unbound and unbound did not run again in the 2 s of its watch\n- `X-Reload-Status: stopped` - the write kept its commit, but a daemon that it reloaded is down and procd will not start it again on its own, and `X-Reload-Stopped` names it. Only dnsmasq meets it today, after uapi stopped and started it once in the request. `POST /uapi/services/dnsmasq/recover` starts it again\n\nFor high-stakes writes (management interface, firewall defaults, uhttpd itself) verify convergence out-of-band. See [`docs/operations.md`](https://github.com/openwrt-iac/uapi/blob/main/docs/operations.md) `Success != converged` for the full contract.\n\n## Compatibility & versioning\n\nA given uapi installation serves exactly one API major. Within a major, additions are backwards-compatible: new endpoints, new optional fields, new error codes, new scopes. Breaking changes require the next major, apart from the carve-outs that docs/versioning.md lists. Operators who need an older major keep that package version installed.\n\n## Schema annotations\n\nProperty schemas under `components.schemas.*.properties` carry two annotations beyond the standard OpenAPI shape:\n\n- **`default`**: the value uapi's `fromUci` synthesizes when the underlying uci option is absent. Standard OpenAPI 3.1 / JSON Schema 2020-12 keyword. The framework does NOT apply this default to incoming requests; it is documentation of the server-side fallback so IaC clients can keep the field sticky (Optional+Computed) instead of mistakenly treating it as caller-owned.\n- **`x-uapi-clear-on-omit`** (vendor extension, boolean): when present and `true`, the field is caller-owned and an IaC client (e.g. the terraform-provider-uapi) can safely send an explicit JSON null on `PUT`/`PATCH` to clear the underlying uci option. Absence of this flag means the field should be treated as sticky. A field with `default:` MUST NOT carry this flag, and vice versa (the framework's `lint-defaults` enforces this).\n\n## More\n\n- **GitHub:** https://github.com/openwrt-iac/uapi\n- **Terraform provider:** https://registry.terraform.io/providers/openwrt-iac/uapi\n- **APK feed install:** [/install/](../install/)\n- **Architecture, security, migration, release-process docs:** [in repo](https://github.com/openwrt-iac/uapi/tree/main/docs)",
			"contact": { "name": "uapi", "url": "https://github.com/openwrt-iac/uapi" },
			"license": { "name": "MIT", "identifier": "MIT" },
		},
		"servers": [
			{ "url": "https://{host}/api/v4",
			  "variables": { "host": { "default": "192.168.1.1" } } },
		],
		"tags": build_tags(),
		"x-tagGroups": build_tag_groups(),
		"security": [{ "bearerAuth": [] }],
		"paths": build_paths(),
		"components": {
			"schemas": build_schemas(),
			"securitySchemes": {
				"bearerAuth": {
					"type": "http",
					"scheme": "bearer",
					"description": "Token created via uapi-token on the router. Hashed (salted sha256) at rest.",
				},
			},
			"parameters": { "RequestId": REQUEST_ID_PARAM },
			"headers": {
				"WWWAuthenticateBearer": {
					"description": "RFC 7235 challenge on 401 responses",
					"schema": { "type": "string", "example": "Bearer realm=\"uapi\", error=\"invalid_token\"" },
				},
				"RetryAfter": {
					"description": "Seconds the client should wait before retrying (RFC 7231 6.6.4)",
					"schema": { "type": "integer", "minimum": 1 },
				},
				"ETag": {
					"description": "Quoted hash of the resource body (minus volatile `runtime` state). Stable across unchanged sibling sections; mutates only when the resource itself changes. Use with `If-Match` (or `?if_match=`) on writes for optimistic concurrency.",
					"schema": { "type": "string", "example": "\"a8a93ccd3144\"" },
				},
				"XRequestId": {
					"description": "The `X-Request-Id` header of the request when it matches `^[A-Za-z0-9_-]{8,128}$`, else `?request_id=` when it matches, else a new ULID.",
					"schema": { "type": "string" },
				},
				"Link": {
					"description": "RFC 8288 link relations; rel=\"next\" present when more paginated items exist.",
					"schema": { "type": "string", "example": "<?cursor=c_r_01HX&limit=100>; rel=\"next\"" },
				},
				"XKernelUnread": {
					"description": "Comma-separated up interfaces with proto=wireguard whose kernel peers uapi could not read, because `wg show <interface> dump` failed or printed a shape that uapi does not read. The list holds no entry for them, so an absent header is what says that the list covers every up interface.",
					"schema": { "type": "string", "example": "wg0" },
				},
				"XNextCursor": {
					"description": "Convenience companion to Link rel=next: the bare next-cursor token.",
					"schema": { "type": "string", "pattern": CURSOR_PATTERN },
				},
				"IdempotentReplayed": {
					"description": "Set to true when a POST response was served from the Idempotency-Key cache instead of being re-applied.",
					"schema": { "type": "string", "enum": ["true"] },
				},
				"XReloadStatus": {
					"description": "Outcome of the post-commit daemon reload. `ok` = init script exited 0 (NOT a runtime-convergence promise, see docs/operations.md). `no_reload` = no init script ran, because the write changed nothing in uci, such as a PATCH that names no field, or a PUT or a PATCH that sends the values that uci holds, or because procd runs none of the daemons that read the write. Only a `dhcp` write meets the second case: dnsmasq, odhcpd and unbound are each reloaded only while procd runs them. `unverified` = the write keeps its commit, and whether its daemons take the new config is unknown. Either an init script was still running when uapi stopped waiting for the reloads of the request, 20 s after the first started, and uapi did not kill it, so it and the reloads after it run on. Or every init script exited 0, but the `dnsmasq --test` check that follows a dhcp write did not finish: it was killed after 10 s, or by another SIGKILL, or dnsmasq.init was still probing for other DHCP servers after 6 s, and writes the DHCP sections of the probed devices later. Or procd restarted unbound, and unbound did not run again in the 2 s of its watch. `stopped` = the write keeps its commit, but a daemon that it reloaded is down, and procd will not start it again on its own. `X-Reload-Stopped` names each such instance. Only dnsmasq meets it today: the SIGHUP that the reload of dnsmasq.init sends right after procd restarts an instance can kill the new dnsmasq, and procd gives up on an instance at its sixth such death in a row, because a reload does not reset the count. uapi then stops and starts dnsmasq once, which sends no SIGHUP and starts the instance with a count of zero, and answers `ok` when dnsmasq runs again. The stop and the start take their time from what is left of `reload_budget_s`, and uapi skips them when less than 10 s are left. `unverified` wins over `stopped`: when the start of dnsmasq has not ended within its 5 s, or another check did not finish, the value is `unverified`, and `X-Reload-Stopped` comes beside it when the check found an instance down. The recovery is `POST /uapi/services/dnsmasq/recover`, which stops and starts dnsmasq once more. `service dnsmasq restart` on the router and a write that changes the dhcp config start it too. `GET /uapi/diagnostics` lists such an instance under `stopped_instances` until then. Present on curated-resource writes and the `POST /uapi/batch` 207, where it covers the services of the packages that the batch changed. A `system/cron_jobs` write answers it alone, as `unverified`, when its reload of cron was still running, and syslog then holds the note. Raw passthrough and the other non-uci writes return no reload headers.",
					"schema": { "type": "string", "enum": ["ok", "no_reload", "unverified", "stopped"] },
				},
				"XReloadServices": {
					"description": "Comma-separated list of init scripts that were reloaded after the write committed, in the order in which they ran. With `unverified`, one of them can still be running, and those after it run when it ends, unless it fails. A daemon that reads the config but that the router can lack, or that the operator stopped, is reloaded and listed only while procd runs it: a `dhcp/servers` or `dhcp/hosts` write answers `dnsmasq,odhcpd,unbound`, and leaves out each of them that does not run. A `system` write answers `system,log,dnsmasq,odhcpd,unbound`, and a `network` write `network,odhcpd`, in the same way. The `POST /uapi/batch` 207 lists its services sorted. Present when X-Reload-Status is `ok`, `unverified` or `stopped`, absent when it is `no_reload`, and absent wherever X-Reload-Status itself is.",
					"schema": { "type": "string", "example": "firewall,dnsmasq" },
				},
				"XReloadStopped": {
					"description": "Comma-separated list of the procd instances that are down after the write, and that procd will not start again on its own, each as `<service>/<instance>`. Present when X-Reload-Status is `stopped`, and beside `unverified` when the check found an instance down. Absent otherwise.",
					"schema": { "type": "string", "example": "dnsmasq/cfg01411c" },
				},
				"XKernelStatus": {
					"description": "Whether the write reached the kernel as well as uci. `ok` = every targeted interface was applied. `partial` = some were applied, and others were skipped or blocked. `skipped` = none was, because the interface is down or netifd does not know it, and uci is still committed and the change takes effect on the next ifup. netifd restarts the interface on each peer change, and uapi waits up to 8 s for that restart. A restart that does not end in time fails a write that sets a peer, with a restore. When the write only removes peers of the interface, by a DELETE or a write that disables them, the interface is skipped instead and the write keeps its commit: the next setup reads uci, which no longer holds them. `blocked` = an enabled `network/wireguard_peers` of a targeted interface holds a value for which wg refuses the config of the whole interface, so the interface does not come up, and the write applied no other interface. X-Kernel-Blocked names each such peer. The write keeps its commit, with no restore. uapi neither waits for the restart of such an interface nor applies the write to it, and netifd sets the peers from uci at the next setup once the peer is fixed, disabled or deleted. A write of `network/interfaces` that leaves a wireguard interface enabled answers `blocked` too, because netifd restarts the interface, and `no_kernel` otherwise. `omitted` = the apply set a peer without the endpoint that uci holds for it, as the proto handler does: the handler leaves out the endpoint of a host that does not resolve, or of a port that it cannot read. A read shows the endpoint that the kernel holds in `runtime.endpoint`, null after the restart of the handler. It takes the place of `ok`, and of `partial` when the write also skipped or blocked an interface: X-Kernel-Applied then names only the interfaces that were applied, so a skipped one is an interface that the write targets and the header does not name. `no_kernel` = the write had nothing for the kernel, because the resource has no kernel path, which is the value on most writes, or the write changed nothing in uci. Absent on raw and non-uci writes, which do not run the kernel apply.",
					"schema": { "type": "string", "enum": ["ok", "partial", "omitted", "blocked", "skipped", "no_kernel"] },
				},
				"XKernelApplied": {
					"description": "Comma-separated list of the interfaces whose kernel state was actually changed. Absent when nothing was applied, so also absent whenever X-Kernel-Status is `skipped`, `blocked` or `no_kernel`.",
					"schema": { "type": "string", "example": "wg0" },
				},
				"XKernelBlocked": {
					"description": "Comma-separated list of the `network/wireguard_peers` that keep an interface of the write down, each as `<interface>/<id>`, where `id` is the one that `GET /network/wireguard_peers/{id}` takes, an unmanaged section included. Each is enabled and holds a value for which wg refuses the config of the whole interface, such as an allowed IP that wg cannot parse, or an IPv6 link-local host whose %zone names no interface of the router. A write refuses each such value that it sends. Only another writer, such as LuCI, stores one, or the interface of a zone goes away. `GET /uapi/diagnostics?validate=1` lists each such peer. Present with X-Kernel-Status `blocked`, and beside `partial` or `omitted` when the write also applied another interface. Absent otherwise.",
					"schema": { "type": "string", "example": "wg0/cfg0a3b7c" },
				},
				"XMgmtPathWarning": {
					"description": "Advisory: the write reached the path this request arrived through, so the connection carrying it may be about to break. Two shapes. `interface=<name> changed=<fields>` when a `network/interfaces` write moved or removed the interface the request came in on. `device=<name> changed=<fields>` when a `network/bridge_vlans` or `network/devices` write targeted the caller's device, or the bridge that device is a port of: a bridge-vlan enables VLAN filtering for the whole bridge and drops untagged traffic, and a device write can change that bridge's ports. Emitted on create as well as on the three item writes, because a new section can claim the management device. The write already happened and was not refused; severing your own path is a legitimate operation. Absent when the write could not be shown to reach the caller, which includes the case where uapi cannot resolve the inbound device at all.",
					"schema": { "type": "string", "example": "interface=lan changed=ipaddr" },
				},
			},
			"responses": {
				"BadRequest":         { "description": "Malformed request (codes: bad_request, invalid_cursor)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } }, "headers": { "WWW-Authenticate": { "$ref": "#/components/headers/WWWAuthenticateBearer" } } },
				"Unauthorized":       { "description": "Missing/invalid bearer (codes: unauthorized, invalid_token; the latter also covers expired tokens and source-IP-not-permitted)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } }, "headers": { "WWW-Authenticate": { "$ref": "#/components/headers/WWWAuthenticateBearer" } } },
				"Forbidden":          { "description": "Scope or TLS check failed (codes: insufficient_scope, tls_required, scope_escalation_blocked)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"NotFound":           { "description": "Resource not found", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"Conflict":           { "description": "Conflict (codes: conflict, unmanaged_resource, idempotency_key_conflict)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"PreconditionFailed": { "description": "A precondition failed: If-Match did not match the current ETag, If-None-Match matched it (or was `*` against an existing resource), or a JSON-Patch test op failed. Preconditions are evaluated before the transaction runs, so a 412 means nothing was written", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"PayloadTooLarge":    { "description": "The request body is over 262144 bytes (256 KiB), its Content-Length is not a whole number from 0 to 262144, or it holds more than 2000 `{` and `[` characters. Checked before the bearer check (code: payload_too_large)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"ValidationFailed":   { "description": "Request body failed validation (per-field errors in `errors[]`). A write of a uci section is checked as the section that it leaves, so a stored value that breaks a rule fails it too, until a write replaces the value or the change goes through `/raw`.", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"Locked":             { "description": "Another write holds the same per-package lock; retry after Retry-After seconds", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } }, "headers": { "Retry-After": { "$ref": "#/components/headers/RetryAfter" } } },
				"TooManyRequests":    { "description": "Per-token rate limit exceeded; retry after Retry-After seconds", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } }, "headers": { "Retry-After": { "$ref": "#/components/headers/RetryAfter" } } },
				"InternalError":      { "description": "Server error (codes: internal_error, reload_failed_restored, reload_failed_unrecovered)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
				"ServiceUnavailable": { "description": "Service unavailable (codes: service_unavailable, init_script_missing, config_missing)", "content": { "application/json": { "schema": { "$ref": "#/components/schemas/ErrorEnvelope" } } } },
			},
		},
	};
}

let doc = build_doc();
let out_path = null;
for (let i = 0; i < length(ARGV); i++) {
	if (ARGV[i] == "-o") out_path = ARGV[++i];
}

let json_text = sprintf("%.J", doc);
if (out_path == null) {
	print(json_text);
	print("\n");
} else {
	let f = fs.open(out_path, "w");
	f.write(json_text);
	f.write("\n");
	f.close();
}
