let ids = require("ids");
let errors = require("errors");
let transaction = require("transaction");
let jsonpatch = require("jsonpatch");
let mgmt = require("mgmt");
let values = require("values");

// ETag computation. Uses sha256 from ucode-mod-digest when available (real
// router); falls back to a non-crypto stable string hash for unit-test
// environments where digest may not be installed. ETags exist for cache
// invalidation, not authentication, so the fallback is acceptable.
let _digest = null;
try { _digest = require("digest"); } catch (e) {}

function _fallback_hash(s) {
	let h = 5381;
	for (let i = 0; i < length(s); i++) {
		let c = ord(substr(s, i, 1));
		h = ((h * 33) + c) % 4294967296;
	}
	return sprintf("%08x", h);
}

function _hash(s) {
	let hex = (_digest != null) ? _digest.sha256(s) : _fallback_hash(s);
	return substr(hex, 0, 12);
}

function compute_etag(body) {
	if (body == null) return null;
	// Strip the `runtime` block before hashing: it carries live ubus/file-derived
	// state (uptime, signal, lease counts, active addresses) that drifts second-
	// to-second on an unchanged uci section. Including it would make ETags
	// non-deterministic and trip spurious 412s on every If-Match round-trip.
	let canon = body;
	if (type(body) == "object" && body.runtime != null) {
		canon = { ...body };
		delete canon.runtime;
	}
	return _hash(sprintf("%J", canon));
}

const DEFAULT_LIMIT = 100;
const MAX_LIMIT = 500;
// A lease is paged by its IP, so a cursor takes `.` and `:` too. An IP holds more than one dot
// or a colon, so it never reads as the section name and hash that cursor_after gives.
const CURSOR_RE = /^c_[A-Za-z0-9_.:-]+$/;

// libuci names an anonymous section by its position in the package, so after a delete of an
// earlier section the next one takes its name, and a bare name resumes one item too far. The
// hash covers the ETags and not only the ids: deleting the first of a run of anonymous rules
// shifts each later name down by one, so the ids up to the cursor stay the same.
function cursor_after(items, end, key) {
	let last = items[end - 1];
	if (last.managed !== false) return last[key];
	return last[key] + "." + _hash(join(",", map(slice(items, 0, end), compute_etag)));
}

function paginate(ctx, items, query, id_field, carry) {
	let key = id_field ?? "id";
	let limit = DEFAULT_LIMIT;
	if (query != null && query.limit != null) {
		// Force int conversion: `+s` accepts trailing junk and returns NaN
		// silently. Require digit-only input via the regex, then int().
		if (!values.whole_match(query.limit, /^[1-9][0-9]{0,4}$/))
			return errors.error(ctx, "bad_request",
				sprintf("limit must be a positive integer 1..%d", MAX_LIMIT));
		let n = int(query.limit);
		if (n < 1 || n > MAX_LIMIT)
			return errors.error(ctx, "bad_request",
				sprintf("limit must be between 1 and %d", MAX_LIMIT));
		limit = n;
	}
	let start = 0;
	if (query != null && query.cursor != null) {
		if (!values.whole_match(query.cursor, CURSOR_RE))
			return errors.error(ctx, "invalid_cursor", "cursor is malformed");
		let after = substr(query.cursor, 2);
		let id = values.whole_match(after, /^([A-Za-z0-9_]+)\.[0-9a-f]+$/)?.[1] ?? after;
		while (start < length(items) && items[start][key] != id) start++;
		if (start == length(items))
			return errors.error(ctx, "invalid_cursor", "cursor refers to no current item");
		if (cursor_after(items, start + 1, key) != after)
			return errors.error(ctx, "invalid_cursor", "cursor does not match the current items up to it");
		start++;
	}
	let end = start + limit;
	let page = slice(items, start, end);
	let resp = errors.ok(ctx, page);
	if (end < length(items) && length(page) > 0) {
		let next = "c_" + cursor_after(items, end, key);
		resp.headers["Link"] = sprintf("<?cursor=%s&limit=%d%s>; rel=\"next\"", next, limit, carry ?? "");
		resp.headers["X-Next-Cursor"] = next;
	}
	return resp;
}

// The link to the next page keeps the declared query, or its page lists another set.
function declared_query(ctx, declared, query) {
	let carry = "";
	for (let k, p in declared) {
		let v = query?.[k];
		if (v == null) continue;
		if (index(p.enum, v) < 0)
			return { error: errors.error(ctx, "bad_request", sprintf("%s must be one of %s", k, join(", ", p.enum))) };
		carry += sprintf("&%s=%s", k, v);
	}
	return { carry };
}

const MANAGED_QUERY = { managed: { enum: [ "true", "false" ] } };

function set_etag_header(resp, body) {
	let etag = compute_etag(body);
	if (etag == null) return resp;
	resp.headers["ETag"] = "\"" + etag + "\"";
	return resp;
}

function parse_if_match(header_value) {
	if (type(header_value) != "string") return null;
	let v = trim(header_value);
	if (v == "") return null;
	if (v == "*") return "*";
	let out = [];
	for (let entry in split(v, ",")) {
		let e = trim(entry);
		if (e == "") continue;
		if (substr(e, 0, 2) == "W/") e = trim(substr(e, 2));
		if (substr(e, 0, 1) == "\"") {
			if (length(e) < 2 || substr(e, length(e) - 1) != "\"") continue;
			e = substr(e, 1, length(e) - 2);
		}
		if (e == "") continue;
		push(out, e);
	}
	if (length(out) == 0) return null;
	return out;
}

// RFC 9110 13.1.2: a false If-None-Match is 304 for GET and HEAD, and 412 for every other
// method. uapi parsed the header for every verb and then dropped it on writes, so a caller
// asking for "create only if absent" had the condition discarded and its write performed.
// This runs inside the transaction closure, before uci_commit, which is what 13.2.2
// requires: a refusal here reverts and nothing is written.
//
// Evaluated after If-Match, per 13.2.2's ordering. `*` means "only if the resource does not
// exist", so on a write against an existing section it always fails.
function none_match_check(ctx, existing_body) {
	let want = parse_if_match(ctx.if_none_match);
	if (want == null) return null;
	if (existing_body == null) return null;
	if (want == "*")
		return errors.error(ctx, "precondition_failed",
			"If-None-Match: * requires the resource not to exist");
	let have = compute_etag(existing_body);
	for (let candidate in want)
		if (candidate == have)
			return errors.error(ctx, "precondition_failed",
				sprintf("If-None-Match matched the current ETag (current=\"%s\")", have));
	return null;
}

function precondition_check(ctx, existing_body) {
	let want = parse_if_match(ctx.if_match);
	if (want == null) return none_match_check(ctx, existing_body);
	if (want == "*" && existing_body != null) return none_match_check(ctx, existing_body);
	if (want == "*") return errors.error(ctx, "precondition_failed",
		"If-Match: * requires an existing resource");
	let have = compute_etag(existing_body);
	let matched = false;
	for (let candidate in want)
		if (candidate == have) matched = true;
	if (!matched)
		return errors.error(ctx, "precondition_failed",
			sprintf("If-Match did not match current ETag (current=\"%s\")", have));
	return none_match_check(ctx, existing_body);
}

function build_field_errors(raw_errs) {
	let out = [];
	for (let e in raw_errs)
		push(out, errors.field_error(e.field, e.code, e.message));
	return out;
}

// Without this gate, wrong-type fields fall through resource.validate() and
// reach toUci() where they are silently dropped. Surface as 422 instead.
// Errors merge+dedup with resource.validate's by (field, code).
function _json_type_matches(want, val) {
	if (type(want) == "array") {
		for (let w in want)
			if (_json_type_matches(w, val)) return true;
		return false;
	}
	let got = type(val);
	if (want == "integer") return got == "int";
	if (want == "number")  return got == "int" || got == "double";
	if (want == "boolean") return got == "bool";
	if (want == "null")    return val == null;
	return want == got;
}

// Map ucode's type() names back to JSON Schema vocabulary so error messages
// don't mix vocabularies ("must be string, got int" -> "must be string, got
// integer"). Falls through for shared names (string, array, object, null).
function _json_type_name(val) {
	let got = type(val);
	if (got == "int")    return "integer";
	if (got == "double") return "number";
	if (got == "bool")   return "boolean";
	return got;
}

function _format_want(want) {
	if (type(want) == "array")
		return length(want) > 0 ? join(" or ", want) : "<unspecified>";
	return "" + want;
}

// _check_value and check_schema_types are mutually recursive (object specs
// recurse into properties, array specs recurse into items). ucode `function`
// declarations do NOT hoist, so we forward-declare with `let` first.
//
// Keys read from `spec` here: type, enum, minimum, maximum, pattern, items,
// properties. `default` is intentionally NOT read: it is OpenAPI documentation
// only. Server-side defaults live in each resource's `fromUci`, and applying
// `default` here would silently fill absent fields on every write, defeating
// PATCH-delta semantics and re-creating the perpetual-diff loop the provider's
// clear-on-omit work depends on `default` NOT having runtime effect.
let _check_value;
let check_schema_types;
const NEWLINE_REFUSAL = "must not contain a newline or carriage return";

_check_value = function(spec, val, field_path, errs) {
	let want = spec.type;
	if (want != null && !_json_type_matches(want, val)) {
		push(errs, {
			field: field_path, code: "invalid_type",
			message: sprintf("must be %s, got %s",
			                 _format_want(want), _json_type_name(val)),
		});
		return;
	}
	if (spec.enum != null && type(spec.enum) == "array") {
		let ok = false;
		for (let e in spec.enum) if (e == val) ok = true;
		if (!ok) push(errs, {
			field: field_path, code: "not_in_enum",
			message: sprintf("must be one of %J", spec.enum),
		});
	}
	let is_num = (type(val) == "int" || type(val) == "double");
	if (is_num && spec.minimum != null && val < spec.minimum)
		push(errs, { field: field_path, code: "out_of_range",
		             message: sprintf("must be >= %d", spec.minimum) });
	if (is_num && spec.maximum != null && val > spec.maximum)
		push(errs, { field: field_path, code: "out_of_range",
		             message: sprintf("must be <= %d", spec.maximum) });
	// A daemon reads most fields as one line, and some end a line at \r too. A field gets one
	// refusal, and a line break is the one to name: whole_match refuses a newline before the regex
	// reads the value, so the rules of the pattern are not the cause.
	if (type(val) == "string" && spec["x-uapi-multiline"] !== true
	    && (index(val, "\n") >= 0 || index(val, "\r") >= 0))
		push(errs, { field: field_path, code: "invalid_format", message: NEWLINE_REFUSAL });
	else if (type(val) == "string" && spec.pattern != null) {
		let re = regexp(spec.pattern);
		if (re != null && !values.whole_match(val, re))
			push(errs, { field: field_path, code: "invalid_format",
			             message: spec["x-uapi-pattern-message"] ?? sprintf("must match %s", spec.pattern) });
	}
	if (type(val) == "array" && spec.items != null) {
		for (let i = 0; i < length(val); i++)
			_check_value(spec.items, val[i],
			             sprintf("%s[%d]", field_path, i), errs);
	}
	if (type(val) == "object" && spec.properties != null) {
		for (let e in check_schema_types(spec.properties, val, field_path))
			push(errs, e);
	}
};

// A field the resource does not declare used to be dropped in silence, so a request that named
// the wrong thing answered 200 and wrote nothing: `{"dest_port": ...}` on a firewall rule, where
// the field lives under `match`, reported success and changed nothing.
//
// The three exceptions are what a read-modify-write cycle unavoidably sends back. They are in
// every response and in no request schema, and every IaC apply is a read-modify-write, so
// rejecting them would break the round trip `47_read_honesty_test.sh` exists to hold. They are
// tolerated at the top level and ignored on write, exactly as before.
const ROUND_TRIP_ONLY = { id: true, managed: true, runtime: true };

check_schema_types = function(schema_properties, body, prefix) {
	let errs = [];
	if (type(body) != "object" || schema_properties == null) return errs;
	let nested = (prefix != null && prefix != "");
	for (let key in body) {
		if (exists(schema_properties, key)) continue;
		if (!nested && ROUND_TRIP_ONLY[key]) continue;
		push(errs, { field: nested ? prefix + "." + key : key, code: "unknown_field",
		             message: sprintf("no such field %J on this resource", key) });
	}
	for (let key in schema_properties) {
		let spec = schema_properties[key];
		if (type(spec) != "object") continue;
		if (!exists(body, key)) continue;
		let val = body[key];
		if (val == null) continue;
		let field_path = (prefix != null && prefix != "") ? prefix + "." + key : key;
		_check_value(spec, val, field_path, errs);
	}
	return errs;
};

// The request half of a property: its x-uapi-write keywords over the rest, at every depth.
function request_spec(spec) {
	if (type(spec) != "object") return spec;
	let o = spec["x-uapi-write"];
	let w = (type(o) == "object") ? { ...spec, ...o } : spec;
	// A message names the rules of the pattern beside it, which a write pattern does not share.
	if (type(o) == "object" && exists(o, "pattern") && !exists(o, "x-uapi-pattern-message"))
		delete w["x-uapi-pattern-message"];
	if (type(w.properties) == "object") {
		let p = {};
		for (let k, s in w.properties) p[k] = request_spec(s);
		w = { ...w, properties: p };
	}
	if (type(w.items) == "object") w = { ...w, items: request_spec(w.items) };
	return w;
}

function request_properties(schema_properties) {
	let out = {};
	for (let k, s in schema_properties ?? {}) out[k] = request_spec(s);
	return out;
}

// LuCI validates every visible field of a form at save, so a value that breaks a rule blocks every
// save of the section until a write fixes it or the change goes through /raw. Each check here
// therefore judges the section as the write leaves it, a stored value too, and the sweep runs the
// same checks over each stored section. A value that the platform takes is no error, so the schema
// declares what a read can give, and an x-uapi-write keyword, which can be narrower, judges only
// what a request sends.
//
// schema_body is the section that check_schema_types judges. It leaves out the write-only secrets
// that the write carries from uci: the read masks them, so the caller can neither see nor send
// them, and the sweep judges the read. validate_body holds them, for validate() and
// validate_new(). `delta` is what the request itself named, for a check of the request rather than
// of the section: a PATCH that switches network/interfaces away from static still carries the old
// addresses in its merged view, and the write drops them, and a proto that uapi does not write is
// refused only where a request sends it. The sweep passes an empty one. `partial` is true for a
// PATCH, which keeps a stored option that the request leaves out, where a PUT removes it.
// `stored` returns the read of the section before the write: a request that sends a field back as
// the read gives it changes nothing, so the x-uapi-write keywords do not judge it. A client that
// PUTs what it read, as the Terraform provider does, then passes. It is a function because a PUT
// reads the section only when the request schema refuses a value.
function _validate_with_schema(resource, schema_body, validate_body, conn, id, delta, partial, stored) {
	// Every resource opened validate() by re-checking this, 43 copies of one guard, so a
	// module that forgot it would fault instead of returning 422. It is a guarantee here
	// now: validate() is only ever called with an object.
	if (type(validate_body) != "object")
		return [ { field: "", code: "invalid_type",
		           message: "body must be a JSON object" } ];
	// The id of a stored section is the name that uci holds, which the create checked. LuCI and
	// a shell take names that the id pattern refuses, such as `4g`, and a body can only echo it.
	if (id != null && type(schema_body) == "object" && exists(schema_body, "id")) {
		schema_body = { ...schema_body };
		delete schema_body.id;
	}
	// A field that the resource does not declare is the check of the section's to report, so a
	// JSON Patch that adds and removes one passes.
	let sent = {};
	for (let k, v in (type(delta) == "object") ? delta : {})
		if (exists(resource.schema_properties ?? {}, k) && !(id != null && k == "id")) sent[k] = v;
	let type_errs = check_schema_types(resource.schema_properties, schema_body);
	let val_errs = resource.validate(validate_body, conn, id, delta, partial) ?? [];
	// `live` reaches the sweep only, because a 422 rebuilds each error through errors.field_error().
	let daemon_errs = map((resource.validate_new != null) ? (resource.validate_new(validate_body, conn) ?? []) : [],
	                      (e) => ({ field: e.field, code: e.code, message: e.message, live: e.live !== false }));
	// Last, so that a rule of validate() or validate_new() that refuses the same value names it.
	let request_errs = check_schema_types(request_properties(resource.schema_properties), sent);
	if (length(request_errs) > 0 && stored != null) {
		let view = stored();
		let changed = {};
		for (let k, v in sent)
			if (!jsonpatch.deep_equal(v, view[k])) changed[k] = v;
		request_errs = check_schema_types(request_properties(resource.schema_properties), changed);
	}
	// The newline refusal of the schema check gives way to a validate_new() error with its code on
	// its field, or on the list that holds it, which a daemon reads as its joined entries: that error
	// says why the daemon cares and carries `live`. Two validate_new() rules on one field are two
	// errors, so that one does not hide the other.
	let daemon_keys = {};
	for (let e in daemon_errs) daemon_keys[e.field + "|" + e.code] = true;
	let seen = {};
	let merged = [];
	let keep = function(e) {
		let k = (e.field ?? "") + "|" + (e.code ?? "");
		if (seen[k] || (e.message == NEWLINE_REFUSAL
		                && (daemon_keys[k] || daemon_keys[replace(e.field, /\[[0-9]+\]$/, "") + "|" + e.code])))
			return false;
		seen[k] = true;
		return true;
	};
	// Where the read and the request schema refuse a sent value with one code, the request's bound
	// is the one that the client has to meet.
	let request_by_key = {};
	for (let e in request_errs) request_by_key[e.field + "|" + e.code] = e;
	for (let e in type_errs)
		if (keep(e)) push(merged, request_by_key[e.field + "|" + e.code] ?? e);
	for (let e in val_errs)
		if (keep(e)) push(merged, e);
	for (let e in daemon_errs)
		if (!seen[e.field + "|" + e.code]) push(merged, e);
	for (let e in request_errs)
		if (!daemon_keys[e.field + "|" + e.code] && keep(e)) push(merged, e);
	return merged;
}

// Caller-supplied section ids (body.id) must meet uci section-name rules and
// must not collide with any existing section in the package. The pattern and
// default length cap match what uci itself accepts; per-resource modules can
// tighten further in their own validate() (e.g. network.interfaces enforces
// the 15-char IFNAMSIZ limit because netifd uses the section name as the
// kernel netdev name).
const SECTION_ID_RE = /^[A-Za-z][A-Za-z0-9_]*$/;
const SECTION_ID_MAX_LEN = 32;

function validate_section_id(conn, pkg, id) {
	let errs = [];
	if (type(id) != "string") {
		push(errs, { field: "id", code: "invalid_type",
		             message: "must be a string" });
		return errs;
	}
	if (length(id) == 0 || length(id) > SECTION_ID_MAX_LEN || !values.whole_match(id, SECTION_ID_RE)) {
		push(errs, { field: "id", code: "invalid_format",
		             message: sprintf("must be 1 to %d characters, start with a letter, and contain only letters, digits, and underscore (uci section-name rules)",
		                              SECTION_ID_MAX_LEN) });
		return errs;
	}
	let existing = null;
	try { existing = conn.uci_get(pkg, id); } catch (_) {}
	if (existing && type(existing) == "object" && existing['.type'] != null) {
		push(errs, { field: "id", code: "conflict",
		             message: sprintf("section '%s.%s' already exists (type=%s)",
		                              pkg, id, existing['.type']) });
	}
	return errs;
}

// Uniqueness for a field whose value other sections key on by value (e.g.
// firewall.zone.name -> src_zone references) or whose duplication breaks the
// daemon (e.g. sqm.queue.interface -> only one queue per interface). Scoped
// to same package, same section type. ignore_section_id excludes the section
// being patched/replaced so an unchanged value passes.
function validate_unique_field(conn, pkg, sec_type, field, value, ignore_section_id) {
	let errs = [];
	if (value == null) return errs;
	let conflict = null;
	conn.uci_foreach(pkg, sec_type, function(s) {
		if (s['.name'] == ignore_section_id) return;
		if (s[field] == value) {
			conflict = s['.name'];
			return false;
		}
	});
	if (conflict != null) {
		push(errs, { field: field, code: "conflict",
		             message: sprintf("section '%s.%s' already uses %s=%J",
		                              pkg, conflict, field, value) });
	}
	return errs;
}

function attach_reload_headers(resp, result) {
	if (result.reload_status != null)
		resp.headers["X-Reload-Status"] = result.reload_status;
	if (type(result.reload_services) == "array" && length(result.reload_services) > 0)
		resp.headers["X-Reload-Services"] = join(",", result.reload_services);
	if (type(result.reload_stopped) == "array" && length(result.reload_stopped) > 0)
		resp.headers["X-Reload-Stopped"] = join(",", result.reload_stopped);
	if (result.kernel_status != null)
		resp.headers["X-Kernel-Status"] = result.kernel_status;
	if (type(result.kernel_applied) == "array" && length(result.kernel_applied) > 0)
		resp.headers["X-Kernel-Applied"] = join(",", result.kernel_applied);
	if (type(result.kernel_blocked) == "array" && length(result.kernel_blocked) > 0)
		resp.headers["X-Kernel-Blocked"] = join(",", result.kernel_blocked);
	return resp;
}

// Advisory: the write already happened. It says "you moved the interface you are
// talking through", which is worth knowing while the connection still works, and is
// deliberately not a refusal, since renumbering the management path is a legitimate
// thing to do. The route lookup runs only after a successful write that actually moved a
// watched field, so the common write pays nothing for it.
//
// Its structural limit, stated because it is easy to expect more: if the write really
// does strand the caller, this response never arrives. It informs the survivable cases,
// which are the majority, and `/uapi/diagnostics` carries the same information ahead of a
// write for anyone who wants to check first.
// Which device a write aims at, for the resources matched by device rather than by
// interface name. The module names its own field because that is where the field names
// live: `network/bridge_vlans` calls it `device`, `network/devices` calls it `name`.
// Falls back to the stored section, so a PATCH that does not resend the field is still
// matched against the device the section already targets. The fallback is the read view, not
// the raw uci section, so both arguments are keyed by API name: the two coincide for today's
// fields, and a future field spelled differently on the wire would otherwise read as absent.
function mgmt_device_of(resource, body, existing) {
	let fields = resource?.mgmt_device_fields;
	if (fields == null) return null;
	let out = [];
	for (let field in fields) {
		let v = (type(body) == "object") ? body[field] : null;
		if (v == null && type(existing) == "object") v = existing[field];
		if (type(v) == "string") v = [ v ];
		for (let d in v ?? [])
			if (type(d) == "string" && d != "") push(out, d);
	}
	return length(out) > 0 ? out : null;
}

// Resolved before the transaction, because afterwards the answer can be gone: the lookup asks
// the kernel for the route back to the caller, and a write that just claimed the caller's
// device leaves nothing to route. Only guarded resources pay for it.
function mgmt_path_before(resource, conn, ctx) {
	if (!resource?.mgmt_path_guard) return null;
	return mgmt.inbound_interface(conn, ctx.remote_addr, ctx.device_lookup);
}

function attach_mgmt_warning(resp, conn, ctx, id, changed, devices, path) {
	if (changed == null || length(changed) == 0) return resp;
	// 200 for a replace or patch, 204 for a delete. Anything else is a write that did
	// not happen, and there is nothing to warn about.
	if (resp.status != 200 && resp.status != 204) return resp;
	// The path is resolved by the caller, before the transaction, and handed in. Resolving
	// it here instead made the guard silent in exactly the case it exists for: the lookup is
	// `ip route get` against the caller, and a write that has already claimed the caller's
	// device leaves no route to find, so `path` came back null and the warning was dropped.
	// Measured on hardware: a create naming an unrelated device resolved `device: eth1`,
	// and the same create naming `eth1` resolved null.
	if (path == null) return resp;

	// Two ways a write reaches the caller. A `network/interfaces` write moves the interface
	// the request arrived through, matched by name. A `bridge-vlan` or `device` write never
	// touches `config interface` and is matched by device instead: it either names the
	// caller's device or the bridge that device is a port of. The second shape is what took
	// a box off the network with no warning, because the guard only knew the first.
	let subject;
	if (devices != null) {
		// Every device the write names, not just the section's own: a `device` write that
		// adds the caller's interface to a bridge moves the path as surely as one aimed at
		// the bridge, and `ports` is where that shows up.
		let hit = mgmt.targets_mgmt_device(conn, path.device, devices);
		if (hit == null) return resp;
		subject = sprintf("device=%s", hit);
	}
	else {
		if (path.interface == null || path.interface != id) return resp;
		subject = sprintf("interface=%s", id);
	}

	resp.headers["X-Mgmt-Path-Warning"] =
		sprintf("%s changed=%s", subject, join(",", changed));
	return resp;
}

function translate_tx(ctx, result) {
	if (result.ok) {
		let resp = attach_reload_headers(errors.ok(ctx, result.body), result);
		return (result.body != null) ? set_etag_header(resp, result.body) : resp;
	}
	if (result.kind == "locked")
		return errors.locked_from(ctx, null, result);
	if (result.kind == "lock_unavailable")
		return errors.lock_unavailable(ctx, result.error);
	if (result.kind == "validation")
		return errors.validation_failed(ctx, build_field_errors(result.errors));
	if (result.kind == "not_found")
		return errors.error(ctx, "not_found", result.message);
	if (result.kind == "unmanaged_resource")
		return errors.error(ctx, "unmanaged_resource", result.message);
	if (result.kind == "conflict")
		return errors.error(ctx, "conflict", result.message);
	if (result.kind == "precondition_failed")
		return errors.error(ctx, "precondition_failed", result.message);
	if (result.kind == "init_script_missing")
		return errors.error(ctx, "init_script_missing", result.message);
	if (result.kind == "config_missing")
		return errors.error(ctx, "config_missing", result.message);
	if (result.kind == "reload_failed_restored")
		return errors.reload_failed_restored(ctx, result.reload_error);
	if (result.kind == "reload_failed_unrecovered")
		return errors.reload_failed_unrecovered(ctx, result.reload_error, result.restore_error);
	return errors.error(ctx, "internal_error",
	                    sprintf("transaction returned unknown kind %J", result.kind));
}

// PUT/replace semantics: the body is the whole resource, so any uci option
// not in new_opts is removed. Iterates the RAW existing section, so options
// the resource does not model are normalized away too (uapi owns the section
// on replace). The leading-dot keys (.name/.type/.anonymous) are pseudo.
// As a PATCH does, it skips a set of the value that uci holds, a clear of an option that uci does
// not hold, and a default that the read filled in for an option that uci does not hold, such as
// the `enabled '1'` that a POST or LuCI leaves out. The bus counts each as a write, so a PUT of the
// read rewrote the package, reloaded its daemons and set its peers again.
function diff_apply(c, p, id, existing, old_opts, new_opts, defaults) {
	let eq = (a, b) => sprintf("%J", a) == sprintf("%J", b);
	let wrote = false;
	for (let k in existing) {
		if (substr(k, 0, 1) == ".") continue;
		if (exists(new_opts, k)) continue;
		c.uci_delete(p, id, k);
		wrote = true;
	}
	for (let k, v in new_opts) {
		let held;
		if (v == null || (type(v) == "array" && length(v) == 0))
			held = !exists(existing, k);
		else if (exists(existing, k))
			held = eq(existing[k], v);
		else
			held = eq(old_opts[k], v) && eq(defaults[k], v);
		if (held) continue;
		c.uci_set(p, id, k, v);
		wrote = true;
	}
	return wrote;
}

// PATCH semantics: a partial update must not wipe options the resource does
// not model. old_opts is toUci(fromUci(existing)) with the masked secrets put
// back -- exactly the modeled keys the section currently carries. We only delete
// within that footprint (a key the patch cleared, or one that toUci drops, as it
// drops private_key on a switch away from wireguard); raw uci options outside it
// (toUci cannot emit them) are left untouched. Without this, a PATCH that touches
// one field would delete every stock/operator option the resource happens not to
// model.
// The modeled keys the section would carry after this write if every key that is absent from uci
// and unchanged by the request stayed absent: fromUci's defaults, given the rest of the section.
// A default can depend on another key, as a field that applies to one proto exists only under
// that proto. An empty section was projected here before, and read as proto none it gave a
// wireguard interface no `nohostroute` default, so every PATCH wrote `nohostroute '0'`.
// Projected with a null connection because only the uci-derived half is wanted and `runtime`
// never reaches toUci anyway. A PUT also removes each option that toUci does not emit.
function default_footprint(resource, existing, old_opts, new_opts, replace) {
	let post = { ...existing };
	for (let k in (replace ? existing : old_opts))
		if (substr(k, 0, 1) != "." && !exists(new_opts, k)) delete post[k];
	for (let k, v in new_opts) {
		if (v == null || (type(v) == "array" && length(v) == 0))
			delete post[k];
		else if (exists(existing, k) || sprintf("%J", old_opts[k]) != sprintf("%J", v))
			post[k] = v;
	}
	return resource.toUci(resource.fromUci(post, null));
}

// `rewrite_when_named` maps a field to its uci option, or is a function that returns such a map from
// the section after the write and the section that uci holds.
function named_rewrites(resource, delta, merged, existing) {
	let map = resource.rewrite_when_named ?? {};
	if (type(map) == "function") map = map(merged, existing);
	let out = {};
	for (let field, opt in map)
		if (type(delta) == "object" && exists(delta, field)) out[opt] = true;
	return out;
}

function diff_apply_patch(c, p, id, existing, old_opts, new_opts, defaults, named) {
	let wrote = false;
	for (let k in old_opts) {
		if (substr(k, 0, 1) == ".") continue;
		if (exists(new_opts, k) || !exists(existing, k)) continue;
		c.uci_delete(p, id, k);
		wrote = true;
	}
	for (let k in new_opts) {
		// Write only what the patch moved. old_opts is toUci(fromUci(existing)), so a key
		// whose normalized value is unchanged is one the request never named, and writing it
		// anyway is uapi editing a section it was not asked to edit: a stored `enabled 'on'`
		// came back as '1', and a key that was absent, and therefore reading as its default,
		// got pinned to today's default and stopped following any later change to it.
		//
		// A key missing from raw uci but present in the projection got its value from
		// somewhere other than the section, and the two somewheres need telling apart.
		// unbound reads `dnssec_enabled` and writes `validator`, so on a box carrying only
		// the legacy key the projection says validator='1' while uci has no such option, and
		// skipping there leaves the real key unwritten and the daemon unconfigured. Comparing
		// against the projection of the section without such keys separates the cases: toUci
		// clears the legacy key, so there validator reads its own default of '0' and the
		// legacy-derived '1' differs, while a firewall rule's `enabled '1'` is exactly what the
		// rest of the rule implies.
		//
		// Null and the empty list are how toUci says "this key should not be there", so
		// neither is ever a skip: unbound clears the legacy name with `[]`, and comparing two
		// sentinels equal would have left the operator's stale key in place. A clear of a key that
		// the section does not hold is skipped, here and in the loop above, because the bus counts
		// the delete as a write and commits, which rewrites the package.
		let nv = new_opts[k];
		let clearing = (nv == null) || (type(nv) == "array" && length(nv) == 0);
		if (clearing && !exists(existing, k))
			continue;
		// A value that uci already holds is no write either, such as a secret that the read of the
		// old proto hides and that a switch to a proto that reads it carries back.
		if (!clearing && exists(existing, k) && sprintf("%J", existing[k]) == sprintf("%J", nv))
			continue;
		let unchanged = exists(old_opts, k) && sprintf("%J", old_opts[k]) == sprintf("%J", nv);
		let is_default = (defaults != null) && exists(defaults, k)
		                 && sprintf("%J", defaults[k]) == sprintf("%J", nv);
		// An option of rewrite_when_named is written when the request names it, because the read
		// gives one value for spellings that two daemons read differently.
		if (!clearing && unchanged && (exists(existing, k) || is_default) && !named[k])
			continue;
		c.uci_set(p, id, k, new_opts[k]);
		wrote = true;
	}
	return wrote;
}

// A write-only field is masked on read, so a client that reads a section and
// writes it back never carries the secret. Every write path therefore has to
// restore it from uci, or a read-modify-write either erases the secret (PUT is
// full-replace) or trips a conditional-required rule (encryption=psk2 needs a
// key). Absent and explicit null both mean "keep": an IaC client that emits
// null for every unset optional attribute must not destroy a working key, so
// clearing a secret is deliberately not expressible.
function carry_write_only(resource, body, existing) {
	let sp = (resource != null) ? resource.schema_properties : null;
	if (type(sp) != "object" || type(body) != "object" || type(existing) != "object")
		return body;

	if (resource.stored_options != null) existing = resource.stored_options(existing);
	let out = { ...body };
	for (let k in sp)
		if (type(sp[k]) == "object" && sp[k].writeOnly
		    && out[k] == null && existing[k] != null)
			out[k] = existing[k];
	return out;
}

// A PATCH that writes an option of `other_names` removes the other name that uci holds for it, which
// could win over the new value. One that leaves the option alone leaves both names as they are. A PUT
// removes the other name with every option that toUci does not emit.
function settle_other_names(resource, existing, named, old_opts, new_opts) {
	for (let other, opt in resource.other_names ?? {}) {
		if (!exists(existing, other)) continue;
		if (exists(named ?? {}, opt) || sprintf("%J", old_opts[opt]) != sprintf("%J", new_opts[opt])) {
			new_opts[other] = [];
			// The old value came from the other name, so it says nothing of what uci holds for this one.
			if (exists(new_opts, opt)) delete old_opts[opt];
		}
		else {
			delete old_opts[opt];
			delete new_opts[opt];
		}
	}
}

// A write that changes a key of `clear_on_switch`, against the read of the section that uci holds,
// sets each field that the key lists to null unless the request names it with a value. Without
// this, carry_write_only puts a secret back, and a PATCH keeps a field that the read of the old
// value hides. toUci then writes a clear for each null. The section is read only for a resource
// that declares the key, so another one still reports a validation error before that read. A key that
// the write unsets, as a PUT that leaves it out does, is compared as its default, so that an unset
// key stays unchanged. A function of the section after the write and of that read can give the map.
function clear_on_switch(resource, body, named, read_old) {
	if (resource.clear_on_switch == null || type(body) != "object" || read_old == null)
		return body;
	let old_view = read_old();
	let out = { ...body };
	let map = resource.clear_on_switch;
	if (type(map) == "function") map = map(body, old_view);
	for (let key, fields in map) {
		let v = out[key], unset = v == null || v == "" || (type(v) == "array" && length(v) == 0);
		if (jsonpatch.deep_equal(v, old_view[key])
		    || (unset && jsonpatch.deep_equal(resource.schema_properties[key]?.default, old_view[key])))
			continue;
		for (let f in fields)
			if (named[f] == null) out[f] = null;
	}
	return out;
}

// The top-level fields a JSON Patch names, taken from the first segment of each op path. A
// `merge_for_patch` hook needs to know which fields the caller actually named, and under
// merge-patch that is simply the body's keys; JSON Patch has to be told. The mirrored-name
// pairs this was written for are gone as of 3.0.0, but the hook that remains, on
// `network/wireguard_peers`, carries write-only secrets forward and needs the same distinction.
function patch_touched_fields(ops, patched) {
	if (type(ops) != "array" || type(patched) != "object") return null;
	let out = {};
	for (let op in ops) {
		// A test op asserts a value without writing it, so it names nothing, even on the root.
		if (type(op) == "object" && op.op == "test") continue;
		if (type(op) != "object" || type(op.path) != "string" || op.path == "") return null;
		// A move also removes the field that it reads from.
		for (let p in (op.op == "move") ? [ op.path, op.from ] : [ op.path ]) {
			let seg = split(p, "/")[1];
			if (seg == null || seg == "") return null;
			out[seg] = patched[seg];
		}
	}
	return out;
}

// Reduce a PATCH body against existing state to the section as the write leaves it. Returns
// either { ok: true, merged, schema_body, delta } or an error result that the caller
// short-circuits with. Both flavours schema-check the whole post-image, before the write-only
// secrets come back from uci, as the sweep checks the read. `delta` holds only the fields the
// request named, with their requested values.
function apply_patch_body(existing, existing_view, body, ctx, merge_fn, resource) {
	if (ctx != null && ctx.json_patch == true) {
		let jp = jsonpatch.apply(existing_view, body);
		if (!jp.ok) {
			if (jp.code == "precondition_failed")
				return { ok: false, kind: "precondition_failed",
				         message: jp.message };
			return { ok: false, kind: "validation",
			         errors: [errors.field_error(
			           sprintf("[%d]", jp.op_index ?? 0),
			           "invalid_format", jp.message)] };
		}
		let post = carry_write_only(resource, jp.value, existing);
		// Run the resource's own merge over just the fields the patch named, so both
		// patch flavours resolve an aliased field the same way.
		let touched = (resource != null && resource.merge_for_patch != null)
		              ? patch_touched_fields(body, post) : null;
		if (touched != null)
			post = carry_write_only(resource,
			                        resource.merge_for_patch(post, touched), existing);
		// From jp.value, not post: post carries the write-only secret back in from uci, which
		// the caller did not send.
		let delta = patch_touched_fields(body, jp.value) ?? jp.value;
		return { ok: true, merged: post, schema_body: jp.value, delta };
	}
	// A merge patch is a partial object. Anything else used to be folded into the read
	// view and answered 200 without writing anything, so a malformed body was
	// indistinguishable from a successful no-op. Only the merge flavour is restricted:
	// the JSON Patch branch above takes an array of ops by definition.
	//
	// A null body is not the same thing and stays a no-op. That is a request naming no
	// fields, which is what an empty request body has always meant here. A literal `null`
	// body lands here too, and deliberately so: it is indistinguishable from an absent one
	// by this point, and the raw text that would separate them is the whole batch document
	// for a sub-request, so there is no reading of it that holds at both entry points.
	if (body != null && type(body) != "object")
		return { ok: false, kind: "validation",
		         errors: [ { field: "", code: "invalid_type",
		                     message: "body must be a JSON object" } ] };
	let view = merge_fn(existing_view, body);
	return { ok: true, merged: carry_write_only(resource, view, existing), schema_body: view, delta: body ?? {} };
}

function default_merge_for_patch(existing_json, body) {
	let merged = { ...existing_json };
	for (let k in body) {
		if (type(merged[k]) == "object" && type(body[k]) == "object")
			merged[k] = { ...merged[k], ...body[k] };
		else
			merged[k] = body[k];
	}
	return merged;
}

// `.name` comes from the cursor, not from `id`: uci also resolves `@rule[0]` and `@[-1]`, and
// a read then named the section by that position instead of its name. A write takes the name
// from here too, so its response, its ETag and its uniqueness check name the same section.
// A write answers with the section as staged, read back through here, as a GET reads it. Built
// from toUci's output, a PATCH answered null for an option that it kept and toUci does not emit,
// such as a listen_port that the read of the old proto hides.
function load_section(conn, pkg, id) {
	let s = conn.uci_get(pkg, id);
	return type(s) == "object" ? s : null;
}

function make(resource, opts) {
	let pkg = resource.package;
	let sec_type = resource.type;
	let reload_services = resource.reload ?? [];
	let tx_overrides = (opts != null && opts.tx != null) ? opts.tx : {};

	let type_predicate = resource.type_predicate ?? function(t) { return t == sec_type; };
	let create_type = resource.create_type ?? function(body) { return sec_type; };
	let id_prefix = resource.id_prefix ?? substr(sec_type, 0, 1);
	let id_for_create = resource.id_for_create ?? function(body) { return null; };

	// unique_field on a dynamic-type resource would iterate by the sentinel
	// sec_type and silently miss every real section. Refuse to load so the
	// gap surfaces at startup rather than as a quiet runtime no-op.
	if (resource.unique_field != null && resource.type_predicate != null)
		die(sprintf("resource %s.%s: unique_field is not supported on dynamic-type resources",
		            pkg, sec_type));

	function check_unique_field(c, source, ignore_id) {
		if (resource.unique_field == null) return [];
		let val = source[resource.unique_field];
		if (type(val) != "string" || length(val) == 0) return [];
		return validate_unique_field(c, pkg, sec_type, resource.unique_field, val, ignore_id);
	}

	function tx_params(ctx, extra) {
		let p = { package: pkg, reload_services: reload_services,
		          reload_if_running: resource.reload_if_running,
		          request_id: ctx?.request_id };
		for (let k in tx_overrides) p[k] = tx_overrides[k];
		for (let k in extra) p[k] = extra[k];
		return p;
	}

	// What a write has to push to the kernel is only knowable inside the tx fn: for
	// wireguard peers the parent interface is encoded in the uci section type
	// rather than stored as an option, so a DELETE can only read it off the section
	// it is about to remove, and the preshared key has to come from the uci options
	// because the read view masks it. The array is handed to the transaction before
	// fn runs and read after the commit, so fn filling it in between is the whole
	// point. /uapi/batch passes its own sink in ctx so every sub-request accumulates
	// into one ordered list applied once. A PUT or a PATCH that wrote nothing
	// collects nothing: the ops come from opts, which it builds either way, and a
	// peer without an endpoint is removed and set again, which resets its session.
	function collect_kernel_ops(sink, kind, opts, sec_type, existing, staged) {
		if (resource.kernel_ops == null) return;
		let ops = resource.kernel_ops(kind, opts, sec_type, existing, staged);
		if (type(ops) != "array") return;
		for (let op in ops) push(sink, op);
	}

	// `read_runtime` is a runtime that a GET reads and a write does not, such as the `wg show` of
	// network/wireguard_peers. Read in a write, it would run under the package lock and come from
	// before the kernel apply, so the write would answer as drift what its apply then changes. A GET
	// in a /uapi/batch that writes runs before the apply of the batch too.
	function read_view(s, conn, ctx) {
		let r = resource.fromUci(s, conn);
		if (resource.read_runtime != null && !ctx.batch_writes) r.runtime = resource.read_runtime(s, conn);
		return r;
	}

	function list(conn, ctx, query) {
		let q = declared_query(ctx, MANAGED_QUERY, query);
		if (q.error) return q.error;
		let want_managed = query.managed;
		let out = [];
		conn.uci_foreach(pkg, null, function(s) {
			if (!type_predicate(s['.type'])) return;
			let r = read_view(s, conn, ctx);
			if (want_managed == "true" && !r.managed) return;
			if (want_managed == "false" && r.managed) return;
			push(out, r);
		});
		return paginate(ctx, out, query, null, q.carry);
	}

	function get_one(conn, ctx, id) {
		let s = load_section(conn, pkg, id);
		if (!s || !type_predicate(s['.type']))
			return errors.error(ctx, "not_found",
			                    sprintf("No %s with id %J", sec_type, id));
		let body = read_view(s, conn, ctx);
		return set_etag_header(errors.ok(ctx, body), body);
	}

	function create(conn, ctx, body) {
		let kops = ctx.kernel_sink ?? [];
		let mgmt_path = mgmt_path_before(resource, conn, ctx);
		let result = transaction.transaction(conn, tx_params(ctx, {
			wg_ops: kops,
			fn: function(c, p) {
				// Section-name resolution: caller's body.id wins, else the
				// per-resource id_for_create hook (wireguard's wg_<rand>
				// IFNAMSIZ-tight fallback), else a server-emitted ULID.
				let caller_id = (type(body) == "object" && body.id != null) ? body.id : null;
				let hook_id = (caller_id == null) ? id_for_create(body) : null;
				let new_id = caller_id ?? hook_id ?? ids.new_id(id_prefix);

				// Validate anything that wasn't a server-emitted ULID: body.id
				// is caller-supplied, and hook_id is server-derived but short
				// enough to collide. Both match the rules by construction; we
				// validate anyway so the cost is just one extra uci_get per
				// non-ULID create.
				if (caller_id != null || hook_id != null) {
					let id_errs = validate_section_id(c, p, new_id);
					if (length(id_errs) > 0)
						return { ok: false, kind: "validation", errors: id_errs };
				}

				let errs = _validate_with_schema(resource, body, body, c, null, body);
				if (length(errs) > 0)
					return { ok: false, kind: "validation", errors: errs };

				let uf_errs = check_unique_field(c, body, null);
				if (length(uf_errs) > 0)
					return { ok: false, kind: "validation", errors: uf_errs };

				let new_opts = resource.toUci(body);
				let resolved_type = create_type(body);
				c.uci_create_section(p, new_id, resolved_type);
				for (let k in new_opts) c.uci_set(p, new_id, k, new_opts[k]);
				let staged = load_section(c, p, new_id);
				let out = resource.fromUci(staged, conn);
				collect_kernel_ops(kops, "create", new_opts, resolved_type, null, staged);
				return { ok: true, body: out };
			},
		}));

		return attach_mgmt_warning(translate_tx(ctx, result), conn, ctx, null,
		                           resource.mgmt_path_guard ? [ "created" ] : null,
		                           mgmt_device_of(resource, body, null), mgmt_path);
	}

	function replace(conn, ctx, id, body) {
		let kops = ctx.kernel_sink ?? [];
		let mgmt_changed = null, mgmt_device = null;
		let mgmt_path = mgmt_path_before(resource, conn, ctx);
		let result = transaction.transaction(conn, tx_params(ctx, {
			wg_ops: kops,
			fn: function(c, p) {
				// Read before validating so a masked secret can be restored first,
				// but keep reporting validation ahead of not_found. Kept in its own
				// binding rather than reassigning body, because it holds a plaintext
				// secret and must not outlive the write.
				let existing = load_section(c, p, id);
				if (existing) id = existing['.name'];
				let found = existing != null && type_predicate(existing['.type']);
				let existing_view = null;
				let read_existing = () => (existing_view ??= resource.fromUci(existing, conn));
				let write_body = clear_on_switch(resource, carry_write_only(resource, body, existing), body,
				                                 found ? read_existing : null);
				let errs = _validate_with_schema(resource, body, write_body, c, id, body, false,
				                                 found ? read_existing : null);
				if (length(errs) > 0)
					return { ok: false, kind: "validation", errors: errs };
				if (!found)
					return { ok: false, kind: "not_found",
					         message: sprintf("No %s with id %J", sec_type, id) };
				if (!read_existing().managed)
					return { ok: false, kind: "unmanaged_resource",
					         message: "Section is not uapi-managed; adopt it first" };
				let pc = precondition_check(ctx, existing_view);
				if (pc != null)
					return { ok: false, kind: "precondition_failed",
					         message: pc.body.message };

				let uf_errs = check_unique_field(c, write_body, id);
				if (length(uf_errs) > 0)
					return { ok: false, kind: "validation", errors: uf_errs };

				if (resource.mgmt_path_guard)
					mgmt_changed = mgmt.changed_fields(existing_view, write_body, true);
				mgmt_device = mgmt_device_of(resource, write_body, existing_view);

				let new_opts = resource.toUci(write_body);
				let old_opts = resource.toUci(existing_view);
				let wrote = diff_apply(c, p, id, existing, old_opts, new_opts,
				                       default_footprint(resource, existing, old_opts, new_opts, true));
				c.uci_require(p, id);
				let staged = load_section(c, p, id);
				let out = resource.fromUci(staged, conn);
				if (wrote)
					collect_kernel_ops(kops, "update", new_opts, existing['.type'], existing, staged);
				return { ok: true, body: out };
			},
		}));

		return attach_mgmt_warning(translate_tx(ctx, result), conn, ctx, id, mgmt_changed, mgmt_device, mgmt_path);
	}

	function patch(conn, ctx, id, body) {
		let kops = ctx.kernel_sink ?? [];
		let mgmt_changed = null, mgmt_device = null;
		let mgmt_path = mgmt_path_before(resource, conn, ctx);
		let result = transaction.transaction(conn, tx_params(ctx, {
			wg_ops: kops,
			fn: function(c, p) {
				let existing = load_section(c, p, id);
				if (!existing || !type_predicate(existing['.type']))
					return { ok: false, kind: "not_found",
					         message: sprintf("No %s with id %J", sec_type, id) };
				id = existing['.name'];
				let existing_view = resource.fromUci(existing, conn);
				if (!existing_view.managed)
					return { ok: false, kind: "unmanaged_resource",
					         message: "Section is not uapi-managed; adopt it first" };
				let pc = precondition_check(ctx, existing_view);
				if (pc != null)
					return { ok: false, kind: "precondition_failed",
					         message: pc.body.message };

				let merge_fn = resource.merge_for_patch ?? default_merge_for_patch;
				let r = apply_patch_body(existing, existing_view, body, ctx, merge_fn, resource);
				if (!r.ok) return r;
				r.merged = clear_on_switch(resource, r.merged, r.delta, () => existing_view);

				let errs = _validate_with_schema(resource, r.schema_body, r.merged, c, id, r.delta, true, () => existing_view);
				if (length(errs) > 0)
					return { ok: false, kind: "validation", errors: errs };

				let uf_errs = check_unique_field(c, r.merged, id);
				if (length(uf_errs) > 0)
					return { ok: false, kind: "validation", errors: uf_errs };

				// Against the merged body, not the request body: a PATCH naming only
				// `proto` still has to be compared field by field against what was there.
				if (resource.mgmt_path_guard)
					mgmt_changed = mgmt.changed_fields(existing_view, r.merged, false);
				mgmt_device = mgmt_device_of(resource, r.merged, existing_view);

				let new_opts = resource.toUci(r.merged);
				let old_opts = resource.toUci(carry_write_only(resource, existing_view, existing));
				settle_other_names(resource, existing, r.delta, old_opts, new_opts);
				let wrote = diff_apply_patch(c, p, id, existing, old_opts, new_opts,
				                             default_footprint(resource, existing, old_opts, new_opts),
				                             named_rewrites(resource, r.delta, r.merged, existing));
				c.uci_require(p, id);
				let staged = load_section(c, p, id);
				let out = resource.fromUci(staged, conn);
				if (wrote)
					collect_kernel_ops(kops, "update", new_opts, existing['.type'], existing, staged);
				return { ok: true, body: out };
			},
		}));

		return attach_mgmt_warning(translate_tx(ctx, result), conn, ctx, id, mgmt_changed, mgmt_device, mgmt_path);
	}

	function remove(conn, ctx, id) {
		// The transaction refuses a write into a missing config file, and a section cannot exist
		// there. A client reads a 404 on DELETE as already gone, as a Terraform destroy does after
		// the package that ships the file was removed.
		if (!conn.uci_package_exists(pkg))
			return errors.error(ctx, "not_found", sprintf("No %s with id %J", sec_type, id));
		let kops = ctx.kernel_sink ?? [];
		// Deleting the interface the caller arrived through strands them as surely as
		// renumbering it, and none of LuCI's four field names covers a delete.
		let mgmt_changed = resource.mgmt_path_guard ? [ "removed" ] : null;
		let mgmt_device = null;
		let mgmt_path = mgmt_path_before(resource, conn, ctx);
		let result = transaction.transaction(conn, tx_params(ctx, {
			wg_ops: kops,
			fn: function(c, p) {
				let existing = load_section(c, p, id);
				if (!existing || !type_predicate(existing['.type']))
					return { ok: false, kind: "not_found",
					         message: sprintf("No %s with id %J", sec_type, id) };
				id = existing['.name'];
				let existing_view = resource.fromUci(existing, conn);
				if (!existing_view.managed)
					return { ok: false, kind: "unmanaged_resource",
					         message: "Section is not uapi-managed" };
				let pc = precondition_check(ctx, existing_view);
				if (pc != null)
					return { ok: false, kind: "precondition_failed",
					         message: pc.body.message };
				if (resource.validate_remove != null) {
					let errs = resource.validate_remove(existing_view, c);
					if (length(errs) > 0)
						return { ok: false, kind: "validation", errors: errs };
				}
				mgmt_device = mgmt_device_of(resource, null, existing_view);
				c.uci_delete(p, id);
				collect_kernel_ops(kops, "remove", null, existing['.type'], existing);
				return { ok: true, body: null };
			},
		}));

		if (result.ok)
			return attach_mgmt_warning(attach_reload_headers(errors.no_content(ctx), result),
			                           conn, ctx, id, mgmt_changed, mgmt_device, mgmt_path);
		return translate_tx(ctx, result);
	}

	function adopt(conn, ctx, id) {
		// Named sections (the box's default `lan` / `wan` zones, anything
		// uci-set out-of-band) are addressable as-is; adopt is an idempotent
		// acknowledgement that doesn't change uci state. Short-circuit
		// before the transaction so we don't acquire a per-package lock or
		// fire a service reload for a no-op. The previous transactional
		// path called reload(services) unconditionally on the success path,
		// which meant N adopts during a Terraform import triggered N
		// firewall/network reloads with brief visible glitches each.
		let preview = load_section(conn, pkg, id);
		if (!preview || !type_predicate(preview['.type']))
			return errors.error(ctx, "not_found",
			                    sprintf("No %s with id %J", sec_type, id));
		id = preview['.name'];
		if (!preview['.anonymous']) {
			let view = resource.fromUci(preview, conn);
			return set_etag_header(errors.ok(ctx, view), view);
		}
		// Anonymous (cfgXXXXXX) section: needs a uci_rename to a stable
		// name, so we go through the full transaction (snapshot + commit +
		// reload + restore-on-failure).
		let result = transaction.transaction(conn, tx_params(ctx, {
			fn: function(c, p) {
				let existing = load_section(c, p, id);
				if (!existing || !type_predicate(existing['.type']))
					return { ok: false, kind: "not_found",
					         message: sprintf("No %s with id %J", sec_type, id) };
				if (!existing['.anonymous']) {
					// Section was renamed between the preview load and the
					// transaction; treat as the named-ack path.
					return { ok: true, body: resource.fromUci(existing, conn) };
				}
				let new_id = id_for_create(resource.fromUci(existing, conn))
				             ?? ids.new_id(id_prefix);
				c.uci_rename(p, id, new_id);
				let view = { ...existing };
				view['.name'] = new_id;
				view['.anonymous'] = false;
				return { ok: true, body: resource.fromUci(view, conn) };
			},
		}));

		return translate_tx(ctx, result);
	}

	// The same pre-validate path a write takes, run over what is already in uci.
	// Both steps matter and neither is obvious: carry_write_only, or every section
	// holding a masked secret reports its own secret as missing, which on a
	// wireguard-heavy router condemns the most important sections on the box; and
	// check_schema_types, because most enum and range constraints live in
	// schema_properties rather than in validate(), so skipping it would miss a
	// whole class of tightening while looking thorough.
	//
	// The schema check runs over the read view and not over the carried secrets, as on a write:
	// a stored secret is whatever uci holds, and validate() is what judges it. The sweep judges
	// no request, so the delta is empty: a rule on what a request may send, such as the proto of
	// network/interfaces, lists no stored value.
	//
	// carry_write_only makes this the only path that puts a real secret into a body
	// whose error messages are returned to a caller holding just `:ro`, which the
	// masked read view never exposes. So no validate() message may interpolate a
	// writeOnly value; see docs/adding-a-resource.md § Write-only fields.
	function sweep(conn) {
		let out = [];
		conn.uci_foreach(pkg, null, function(s) {
			if (!type_predicate(s['.type'])) return;
			let id = s['.name'];
			let view, errs;
			try {
				view = resource.fromUci(s, conn);
				errs = _validate_with_schema(resource, view, carry_write_only(resource, view, s),
				                             conn, id, {});
				if (resource.sweep_errors != null)
					errs = [ ...errs, ...resource.sweep_errors(s, conn) ];
			} catch (e) {
				// A resource that throws on a section it cannot read is itself a
				// finding, and must not take the whole sweep down with it.
				errs = [ { field: "", code: "unreadable", message: errors.exception_text(e) } ];
			}
			if (length(errs ?? []) > 0)
				push(out, { id: id, managed: (view != null) ? !!view.managed : null,
				            errors: errs });
		});
		return out;
	}

	return { list, get_one, create, replace, patch, remove, adopt, sweep };
}

function make_singleton(resource, opts) {
	let pkg = resource.package;
	let sec_type = resource.type;
	let reload_services = resource.reload ?? [];
	let tx_overrides = (opts != null && opts.tx != null) ? opts.tx : {};
	// Opt-in upsert for singletons where the underlying uci package can be
	// absent entirely (e.g. unbound-uci-ext's extension UCIs that ship a
	// default `main` section the operator could conceivably wipe). Without
	// the flag, a missing section returns 404 so the operator notices that
	// the wrapping package isn't installed correctly.
	let create_if_missing = !!resource.create_if_missing;
	let singleton_section_name = resource.singleton_section_name ?? "main";

	function tx_params(ctx, extra) {
		let p = { package: pkg, reload_services: reload_services,
		          reload_if_running: resource.reload_if_running,
		          request_id: ctx?.request_id };
		for (let k in tx_overrides) p[k] = tx_overrides[k];
		for (let k in extra) p[k] = extra[k];
		return p;
	}

	function find(conn) {
		let found = null;
		conn.uci_foreach(pkg, sec_type, function(s) {
			found = s;
			return false;
		});
		return found;
	}

	function get(conn, ctx) {
		let s = find(conn);
		if (!s)
			return errors.error(ctx, "not_found",
			                    sprintf("singleton %s.%s missing", pkg, sec_type));
		let body = resource.fromUci(s, conn);
		return set_etag_header(errors.ok(ctx, body), body);
	}

	function patch(conn, ctx, body) {
		let result = transaction.transaction(conn, tx_params(ctx, {
			fn: function(c, p) {
				let existing = find(c);
				let synthesized = false;
				if (!existing) {
					if (!create_if_missing)
						return { ok: false, kind: "not_found",
						         message: sprintf("singleton %s.%s missing", pkg, sec_type) };
					// Synthesize the section. uci_create_section makes a
					// named section that subsequent find() calls would see;
					// we also build a local stub here so the patch logic
					// below treats it as if it had pre-existed empty.
					c.uci_create_section(p, singleton_section_name, sec_type);
					existing = {};
					existing['.name'] = singleton_section_name;
					existing['.anonymous'] = false;
					existing['.type'] = sec_type;
					synthesized = true;
				}
				let id = existing['.name'];

				let existing_view = resource.fromUci(existing, conn);
				// A synthesized section did not exist when the request arrived, and a
				// precondition asks about the resource the caller addressed, not about the
				// stub staged a few lines up. Passing the stub made `If-None-Match: *`
				// answer 412 for a resource GET reports as 404, which is exactly the
				// create-if-absent case RFC 9110 13.1.2 says must proceed.
				let pc = precondition_check(ctx, synthesized ? null : existing_view);
				if (pc != null)
					return { ok: false, kind: "precondition_failed",
					         message: pc.body.message };

				let singleton_merge = function(view, b) {
					let merged = { ...view };
					for (let k in b) merged[k] = b[k];
					return merged;
				};
				let r = apply_patch_body(existing, existing_view, body, ctx, singleton_merge, resource);
				if (!r.ok) return r;

				let errs = _validate_with_schema(resource, r.schema_body, r.merged, c, id, r.delta, true, () => existing_view);
				if (length(errs) > 0)
					return { ok: false, kind: "validation", errors: errs };

				let new_opts = resource.toUci(r.merged);
				let old_opts = resource.toUci(carry_write_only(resource, existing_view, existing));
				diff_apply_patch(c, p, id, existing, old_opts, new_opts,
				                 default_footprint(resource, existing, old_opts, new_opts),
				                 named_rewrites(resource, r.delta, r.merged, existing));
				return { ok: true, body: resource.fromUci(load_section(c, p, id), conn) };
			},
		}));

		return translate_tx(ctx, result);
	}

	// Same reasoning as the CRUD sweep above; a singleton has one section to check.
	function sweep(conn) {
		// By type, via the same finder `get` uses. Looking it up by
		// singleton_section_name misses every singleton whose uci section is not
		// called `main`, which includes firewall/defaults.
		let s = null;
		try { s = find(conn); } catch (e) { return []; }
		if (!s) return [];
		let id = s['.name'] ?? singleton_section_name;
		let view, errs;
		try {
			view = resource.fromUci(s, conn);
			errs = _validate_with_schema(resource, view, carry_write_only(resource, view, s),
			                             conn, id, {});
			if (resource.sweep_errors != null)
				errs = [ ...errs, ...resource.sweep_errors(s, conn) ];
		} catch (e) {
			errs = [ { field: "", code: "unreadable", message: errors.exception_text(e) } ];
		}
		if (length(errs ?? []) == 0) return [];
		return [ { id: id, managed: true, errors: errs } ];
	}

	return { get, patch, sweep };
}

function make_collection(resource) {
	let pkg = resource.package;
	let sec_type = resource.type;

	function method_not_allowed(ctx, method) {
		return errors.error(ctx, "method_not_allowed",
		                    sprintf("%s/%s is read-only (%s not supported)",
		                            pkg, sec_type, method));
	}

	// A list_fn answers the items, or { items, headers } when the read has more to say than the
	// items, such as the interfaces whose kernel it could not read. Every resource answers
	// `runtime` (#322), and a collection item is itself live state, so its own is empty.
	function listed(conn, query) {
		let r = resource.list_fn(conn, query);
		if (type(r) != "object") r = { items: r, headers: {} };
		return { items: map(r.items, (i) => ({ ...i, runtime: {} })), headers: r.headers };
	}
	function with_headers(resp, headers) {
		for (let k, v in headers) resp.headers[k] = v;
		return resp;
	}

	function list(conn, ctx, query) {
		let q = declared_query(ctx, resource.query ?? {}, query);
		if (q.error) return q.error;
		let r = listed(conn, query);
		return with_headers(paginate(ctx, r.items, query, resource.cursor_field ?? resource.id_field, q.carry), r.headers);
	}

	function get_one(conn, ctx, id, query) {
		// id_field may depend on the query (dhcp/leases: mac for v4, ip for v6).
		let idf = (type(resource.id_field) == "function") ? resource.id_field(query) : resource.id_field;
		if (idf == null)
			return method_not_allowed(ctx, "individual lookup");
		let q = declared_query(ctx, resource.query ?? {}, query);
		if (q.error) return q.error;
		let r = listed(conn, query);
		for (let item in r.items)
			if (item[idf] == id) return with_headers(errors.ok(ctx, item), r.headers);
		return with_headers(errors.error(ctx, "not_found",
		                                 sprintf("No %s with %s=%J", sec_type, idf, id)), r.headers);
	}

	return {
		list,
		get_one,
		create:  function(conn, ctx, body)       { return method_not_allowed(ctx, "POST"); },
		replace: function(conn, ctx, id, body)   { return method_not_allowed(ctx, "PUT"); },
		patch:   function(conn, ctx, id, body)   { return method_not_allowed(ctx, "PATCH"); },
		remove:  function(conn, ctx, id)         { return method_not_allowed(ctx, "DELETE"); },
		adopt:   function(conn, ctx, id)         { return method_not_allowed(ctx, "adopt"); },
	};
}

// A non-uci resource (apk packages, feeds, ssh keys, cron jobs, the root password)
// declares its verbs as functions of (ctx, conn, arg) that return full responses,
// plus list_fn returning the items array. Verbs it does not declare come back
// null, and the route answers them 405 through na().
function make_nonuci(resource) {
	function na(ctx, method, id) {
		return errors.error(ctx, "method_not_allowed",
			sprintf("Method %J not allowed on %s%s", method, resource.path,
			        id != null ? "/" + resource.id_noun : ""));
	}
	function wrap(fn) {
		if (fn == null) return null;
		return function(conn, ctx, arg) { return fn(ctx, conn, arg); };
	}
	return {
		list:    resource.list_fn != null
			? function(conn, ctx, query) { return errors.ok(ctx, resource.list_fn(ctx, conn)); } : null,
		get_one: wrap(resource.get_fn),
		create:  wrap(resource.create_fn),
		replace: wrap(resource.replace_fn),
		remove:  wrap(resource.remove_fn),
		na,
	};
}

return { make, make_singleton, make_collection, make_nonuci, translate_tx, load_section,
         check_schema_types, request_properties, attach_reload_headers };
