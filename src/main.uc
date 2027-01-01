{%
'use strict';

push(REQUIRE_SEARCH_PATH, "/usr/share/uapi/lib/*.uc");

let fs = require("fs");
let log = require("log");
let digest = require("digest");
let errors = require("errors");
let auth = require("auth");
let scope = require("scope");
let handler = require("handler");
let transaction = require("transaction");
let bus = require("bus");
let nonuci = require("nonuci");
let limits = require("limits");
let write_journal = require("write_journal");
let token_store = require("token_store");
let ratelimit = require("ratelimit");
let metrics = require("metrics");
let idempotency = require("idempotency");
let error_ring = require("error_ring");
let state_dir = require("state_dir");
let mgmt = require("mgmt");
let values = require("values");

// /schema endpoint needs the raw resource modules; handler.make hides them.
const RESOURCE_SOURCES = {};

// The module filename is the key with `:` swapped for `.`, for all 45 resources.
// Passing it separately meant writing the key twice per entry and left room for the
// two to disagree.
function load_resource(key) {
	let src = loadfile("/usr/share/uapi/resources/" + replace(key, ":", ".") + ".uc",
	                   { raw_mode: true })();
	RESOURCE_SOURCES[key] = src;
	return src;
}

const RESOURCES = {
	"firewall:rules":        handler.make(load_resource("firewall:rules")),
	"firewall:zones":        handler.make(load_resource("firewall:zones")),
	"firewall:redirects":    handler.make(load_resource("firewall:redirects")),
	"firewall:nat":          handler.make(load_resource("firewall:nat")),
	"firewall:forwardings":  handler.make(load_resource("firewall:forwardings")),
	"firewall:ipsets":       handler.make(load_resource("firewall:ipsets")),
	"network:interfaces":    handler.make(load_resource("network:interfaces")),
	"network:devices":       handler.make(load_resource("network:devices")),
	"network:routes":        handler.make(load_resource("network:routes")),
	"network:rules":         handler.make(load_resource("network:rules")),
	"network:bridge_vlans":  handler.make(load_resource("network:bridge_vlans")),
	"network:wireguard_peers": handler.make(load_resource("network:wireguard_peers")),
	"network:wireguard_kernel_peers": handler.make_collection(load_resource("network:wireguard_kernel_peers")),
	"system:timeservers":  handler.make(load_resource("system:timeservers")),
	"dropbear:instances":  handler.make(load_resource("dropbear:instances")),
	"uhttpd:instances":    handler.make(load_resource("uhttpd:instances")),
	"uhttpd:certs":        handler.make(load_resource("uhttpd:certs")),
	"wireless:devices":    handler.make(load_resource("wireless:devices")),
	"wireless:interfaces": handler.make(load_resource("wireless:interfaces")),
	"dhcp:hosts":          handler.make(load_resource("dhcp:hosts")),
	"dhcp:domains":        handler.make(load_resource("dhcp:domains")),
	"dhcp:cnames":         handler.make(load_resource("dhcp:cnames")),
	"dhcp:leases":         handler.make_collection(load_resource("dhcp:leases")),
	"dhcp:servers":        handler.make(load_resource("dhcp:servers")),
	"sqm:queues":          handler.make(load_resource("sqm:queues")),
	"snmpd:agents":        handler.make(load_resource("snmpd:agents")),
	"snmpd:com2secs":      handler.make(load_resource("snmpd:com2secs")),
	"snmpd:groups":        handler.make(load_resource("snmpd:groups")),
	"snmpd:accesses":      handler.make(load_resource("snmpd:accesses")),
	"mwan3:interfaces":   handler.make(load_resource("mwan3:interfaces")),
	"mwan3:members":      handler.make(load_resource("mwan3:members")),
	"mwan3:policies":     handler.make(load_resource("mwan3:policies")),
	"mwan3:rules":        handler.make(load_resource("mwan3:rules")),
};

const SINGLETONS = {
	"system":             handler.make_singleton(load_resource("system")),
	"dhcp:dnsmasq":       handler.make_singleton(load_resource("dhcp:dnsmasq")),
	"dhcp:odhcpd":        handler.make_singleton(load_resource("dhcp:odhcpd")),
	"firewall:defaults":  handler.make_singleton(load_resource("firewall:defaults")),
	"unbound:server":     handler.make_singleton(load_resource("unbound:server")),
	"unbound:srv":        handler.make_singleton(load_resource("unbound:srv")),
	"unbound:ext":        handler.make_singleton(load_resource("unbound:ext")),
	"snmpd:system":       handler.make_singleton(load_resource("snmpd:system")),
	"lldpd:config":       handler.make_singleton(load_resource("lldpd:config")),
	"prometheus_node_exporter_lua:config": handler.make_singleton(load_resource("prometheus_node_exporter_lua:config")),
	"vnstat:config":      handler.make_singleton(load_resource("vnstat:config")),
	"mwan3:globals":      handler.make_singleton(load_resource("mwan3:globals")),
	"usteer:config":      handler.make_singleton(load_resource("usteer:config")),
};

const RECOVER_TARGETS = transaction.recover_targets(RESOURCE_SOURCES);

// BARE variants run inside /uapi/batch's outer multi_transaction (skip own lock,
// snapshot, commit, reload). Read-only collections have no toUci and are
// excluded.
const BARE_RESOURCES = {};
const BARE_SINGLETONS = {};
for (let k in RESOURCE_SOURCES) {
	let src = RESOURCE_SOURCES[k];
	if (src.toUci == null && src.list_fn != null) continue;
	if (SINGLETONS[k] != null) BARE_SINGLETONS[k] = handler.make_singleton(src, { tx: { bare: true } });
	else if (RESOURCES[k] != null) BARE_RESOURCES[k] = handler.make(src, { tx: { bare: true } });
}

let raw = loadfile("/usr/share/uapi/raw.uc", { raw_mode: true })();

// The non-uci special endpoints (packages/*, system/password, authorized_keys,
// cron_jobs) as route handlers. Deliberately not in RESOURCE_SOURCES: /schema,
// /uapi/diagnostics and the metric labels must not see them.
const NONUCI = {};
for (let k in nonuci) NONUCI[k] = handler.make_nonuci(nonuci[k]);

function read_version() {
	let f = fs.open("/usr/share/uapi/VERSION", "r");
	if (!f) return "unknown";
	let v = trim(f.read("all") ?? "");
	f.close();
	return v != "" ? v : "unknown";
}

const VERSION = read_version();
const INSECURE_MARKER = "/etc/uapi.insecure";

const REASON = {
	"200": "OK",
	"204": "No Content",
	"207": "Multi-Status",
	"304": "Not Modified",
	"412": "Precondition Failed",
	"413": "Content Too Large",
	"429": "Too Many Requests",
	"400": "Bad Request",
	"401": "Unauthorized",
	"403": "Forbidden",
	"404": "Not Found",
	"405": "Method Not Allowed",
	"409": "Conflict",
	"422": "Unprocessable Entity",
	"423": "Locked",
	"500": "Internal Server Error",
	"503": "Service Unavailable",
};

log.openlog("uapi", log.LOG_PID, log.LOG_DAEMON);

function tls_check(env) {
	if (env.HTTPS == "on") return { ok: true, via_marker: false };
	let addr = env.REMOTE_ADDR ?? "";
	if (addr == "127.0.0.1" || addr == "::1" || addr == "::ffff:127.0.0.1")
		return { ok: true, via_marker: false };
	if (fs.stat(INSECURE_MARKER) != null) return { ok: true, via_marker: true };
	return { ok: false, via_marker: false };
}

function load_logging_config() {
	let cfg = { access: false, debug: false };
	let conn;
	try { conn = bus.connect(); } catch (e) { return cfg; }
	conn.uci_foreach('uapi', 'logging', function(s) {
		if (s.access == "1" || s.access == "true") cfg.access = true;
		if (s.debug == "1" || s.debug == "true") cfg.debug = true;
		return false;
	});
	return cfg;
}

const LOGGING = load_logging_config();

function send(resp) {
	let reason = REASON["" + resp.status] ?? "Status";
	uhttpd.send(sprintf("Status: %d %s\r\n", resp.status, reason));
	for (let k in resp.headers)
		uhttpd.send(sprintf("%s: %s\r\n", k, resp.headers[k]));
	uhttpd.send("\r\n");
	if (resp.body == null) return;
	if (type(resp.body) == "object" || type(resp.body) == "array")
		uhttpd.send(sprintf("%J", resp.body));
	else
		uhttpd.send("" + resp.body);
}

// The body is read and parsed before the bearer check. json() takes about 1.6 KB for each object or
// array and about 80 bytes for any other value, so 1 MiB of `[{},{},...]` took 560 MB. The
// max_body_bytes and max_body_containers bounds keep the parse of any body under about 13 MB,
// measured with ucode 2026.01.16 on x86_64. Both are options of `config limits` in
// /etc/config/uapi (src/lib/limits.uc), read per request, which can lower them and not raise
// them above limits.DEFAULTS.

// A client that declared a body and stopped sending held its request process, and one of the
// requests that uhttpd runs at a time with LuCI, 3 by default, until the script timeout of uhttpd,
// 60 s. A body at the bound arrives within 10 s at about 210 kbit/s, and the read leaves most of
// that timeout to the write. body_read_s is an option of `config limits` too; this is the
// fallback when the limits were not loaded (public routes answer before ubus connects).
const BODY_READ_S = 10;

// A require that fails stops uhttpd at its start, LuCI with it, and a package built without the
// dependency on ucode-mod-io installs none. Without it, a body is read from the blocking pipe, with
// no deadline. io.new() only wraps the number, so this handle made in the uhttpd parent reads the
// stdin of each request process.
let io = null;
try { io = require("io"); }
catch (e) {
	log.syslog(log.LOG_WARNING, "uapi-body-deadline: ucode-mod-io is not installed, so a request " +
		"body that does not arrive holds its request until the script timeout of uhttpd");
}
const STDIN = io ? io.new(0) : null;

function elapsed_ms(start) {
	let now = clock(true);
	return int((now[0] - start[0]) * 1000 + (now[1] - start[1]) / 1000000);
}

// The next part of the body that uhttpd passes on stdin, "" at its end, or null when the deadline
// passes while the pipe is empty. handle_request makes stdin non-blocking, so the read of the io
// handle returns at once, and uhttpd.recv(1) waits up to 1 s for a byte. uhttpd.recv() alone
// answers null both at the end and after a second without data, and with a larger length it reads
// on while each read fills its buffer: a client that sent 1 KiB every 0.5 s held one call until the
// script timeout.
//
// The deadline is checked only when the pipe is empty, so that the drain after a write that took
// longer still reads a body that has arrived, and does not count it as late. A body that keeps
// arriving faster than it is read is bounded by its Content-Length or its last chunk and by the
// script timeout, not by the deadline. The read stops at the bound of the body anyway.
function body_part(n, start, deadline_s) {
	if (STDIN == null)
		return uhttpd.recv(n) ?? "";
	while (true) {
		let part = STDIN.read(n);
		if (part != null) return part;
		if (elapsed_ms(start) >= (deadline_s ?? BODY_READ_S) * 1000) return null;
		part = uhttpd.recv(1);
		if (part != null) return part;
	}
}

// A body that arrives a byte at a time comes as one part for each byte: 150 KB sent so took 9 MB
// until every 64 parts were joined into one block.
function read_body(n, start, deadline_s) {
	let blocks = [], parts = [], got = 0;
	while (got < n) {
		let chunk = body_part(n - got, start, deadline_s);
		if (chunk == null) return null;
		if (chunk == "") break;
		push(parts, chunk);
		got += length(chunk);
		if (length(parts) == 64) {
			push(blocks, join("", parts));
			parts = [];
		}
	}
	push(blocks, join("", parts));
	return join("", blocks);
}

function parse_query(qs) {
	let out = {};
	if (!qs) return out;
	for (let pair in split(qs, "&")) {
		if (pair == "") continue;
		let kv = split(pair, "=", 2);
		let k = uhttpd.urldecode(kv[0]);
		let v = length(kv) > 1 ? uhttpd.urldecode(kv[1]) : "";
		out[k] = v;
	}
	return out;
}

const READ_HEADERS = [ "authorization", "content-type", "content-length", "transfer-encoding",
                       "if-match", "if-none-match", "idempotency-key", "x-request-id" ];

function holds_line_break(s) {
	return type(s) == "string" && (index(s, "\n") >= 0 || index(s, "\r") >= 0);
}

function line_break_in_request(env, query) {
	if (holds_line_break(env.PATH_INFO)) return "the path";
	for (let k, v in query)
		if (holds_line_break(k) || holds_line_break(v)) return "a query parameter";
	for (let h in READ_HEADERS)
		if (holds_line_break(env.headers?.[h])) return sprintf("the %s header", h);
	return null;
}

function split_path(path) {
	let parts = [];
	for (let s in split(path, "/")) if (s != "") push(parts, s);
	return parts;
}

function hash_bearer(salt, bearer) {
	return digest.sha256(salt + ":" + bearer);
}

function audit_line(ctx, severity, code, method, path, status, duration_ms, token_name) {
	let label = severity == log.LOG_NOTICE  ? "AUDIT"
	          : severity == log.LOG_INFO    ? "ACCESS"
	          : severity == log.LOG_WARNING ? "WARN"
	          :                                "ERROR";
	log.syslog(severity,
		sprintf("%s %s %s %s %s %s %d [%dms]",
			ctx.request_id,
			token_name ?? "-",
			label,
			code ?? "-",
			method, path, status, duration_ms));
}

function method_verb(method) {
	return method == "GET" ? "ro" : "rw";
}

function dispatch_resource(h, scopes, ctx, conn, method, domain, sub, id, extra, body, query) {
	let denied = scope.require_or_deny(errors, ctx, scopes, [domain, sub], method_verb(method),
		sprintf("this operation on %s:%s", domain, sub));
	if (denied != null) return denied;

	if (id == null) {
		if (method == "GET")  return h.list(conn, ctx, query);
		if (method == "POST") return h.create(conn, ctx, body);
		return errors.error(ctx, "method_not_allowed",
		                    sprintf("Method %J not allowed on %s/%s collection", method, domain, sub));
	}

	if (extra == "adopt") {
		if (method != "POST")
			return errors.error(ctx, "method_not_allowed", "adopt requires POST");
		return h.adopt(conn, ctx, id);
	}

	if (extra != null)
		return errors.error(ctx, "not_found", "Unknown sub-path");

	if (method == "GET")    return h.get_one(conn, ctx, id, query);
	if (method == "PUT")    return h.replace(conn, ctx, id, body);
	if (method == "PATCH")  return h.patch(conn, ctx, id, body);
	if (method == "DELETE") return h.remove(conn, ctx, id);
	return errors.error(ctx, "method_not_allowed",
	                    sprintf("Method %J not allowed on %s/%s/<id>", method, domain, sub));
}

function healthz_response(ctx) {
	let checks = { ubus: "ok", uci: "ok", lock_dir: "ok", time_sync: "ok" };
	let errs = [];

	let conn = null;
	try {
		conn = bus.connect({ debug: LOGGING.debug });
		conn.call("system", "info", {});
	} catch (e) {
		checks.ubus = "degraded";
		push(errs, "ubus: " + e);
	}

	if (conn != null) {
		try { conn.uci_foreach('system', 'system', function(_) { return true; }); }
		catch (e) {
			checks.uci = "degraded";
			push(errs, "uci: " + e);
		}
	} else {
		checks.uci = "degraded";
	}

	let st = fs.stat("/var/lock");
	if (st == null || st.type != "directory") {
		checks.lock_dir = "degraded";
		push(errs, "lock_dir: /var/lock missing or not a directory");
	}

	let uptime_s = 0;
	let upf = fs.open("/proc/uptime", "r");
	if (upf) {
		let line = upf.read("line") ?? "";
		upf.close();
		let toks = split(trim(line), " ");
		if (length(toks) > 0) uptime_s = int(toks[0]);
	}
	let now_epoch = 0;
	try { now_epoch = time(); } catch (_) {}
	if (uptime_s < 60 || now_epoch < 1700000000) {
		checks.time_sync = (uptime_s < 60) ? "unknown" : "degraded";
		if (checks.time_sync == "degraded")
			push(errs, "time_sync: clock not synced (epoch below sanity floor)");
	}

	let degraded = false;
	for (let k in checks) if (checks[k] == "degraded") degraded = true;

	let body = { status: degraded ? "degraded" : "ok", version: VERSION, checks };
	if (length(errs) > 0) body.errors = errs;
	return {
		status: degraded ? 503 : 200,
		headers: { "Content-Type": "application/json", "X-Request-Id": ctx.request_id },
		body,
	};
}

function schema_response(ctx, parts) {
	if (length(parts) == 1) {
		let keys = [];
		for (let k in RESOURCE_SOURCES) push(keys, k);
		return errors.ok(ctx, { resources: keys });
	}
	if (length(parts) == 2) {
		let pkg = parts[1];
		let out = {};
		for (let k in RESOURCE_SOURCES) {
			let prefix = pkg + ":";
			if (k == pkg || substr(k, 0, length(prefix)) == prefix)
				out[k] = RESOURCE_SOURCES[k].schema_properties ?? null;
		}
		if (length(out) == 0)
			return errors.error(ctx, "not_found",
			                    sprintf("No schema for package %J", pkg));
		return errors.ok(ctx, out);
	}
	if (length(parts) == 3) {
		let key = parts[1] + ":" + parts[2];
		let src = RESOURCE_SOURCES[key];
		if (src == null)
			return errors.error(ctx, "not_found",
			                    sprintf("No schema for %s/%s", parts[1], parts[2]));
		return errors.ok(ctx, {
			id: key,
			package: src.package ?? null,
			type: src.type ?? null,
			schema_properties: src.schema_properties ?? null,
		});
	}
	return errors.error(ctx, "not_found", "Unknown schema sub-path");
}

function whoami_response(ctx, token, env) {
	return errors.ok(ctx, {
		token_id: token.name,
		scopes: token.scopes,
		source_ip: env.REMOTE_ADDR ?? null,
		expires_at: token.expires_at ?? null,
		allowed_cidrs: token.allowed_cidrs ?? [],
		last_used_at: token.last_used_at ?? null,
		last_used_ip: token.last_used_ip ?? null,
	});
}

function tokens_translate(ctx, r) {
	if (r.ok) return errors.ok(ctx, r.body);
	if (r.kind == "validation") return errors.validation_failed(ctx, r.errors);
	if (r.kind == "conflict") return errors.error(ctx, "conflict", r.message);
	if (r.kind == "not_found") return errors.error(ctx, "not_found", r.message);
	if (r.kind == "scope_escalation_blocked")
		return errors.error(ctx, "scope_escalation_blocked",
			"Requested scopes are not a subset of the caller's scopes");
	if (r.kind == "locked")
		return errors.locked_from(ctx, 1, r);
	// Token writes go through transaction(), which emits this when the lock file
	// itself cannot be opened. Without the branch it fell to the catch-all below and
	// reported "unknown kind", sending the reader after a nonexistent code path
	// instead of an unwritable /var/lock.
	if (r.kind == "lock_unavailable")
		return errors.lock_unavailable(ctx, r.error);
	if (r.kind == "init_script_missing")
		return errors.error(ctx, "init_script_missing", r.message);
	if (r.kind == "config_missing")
		return errors.error(ctx, "config_missing", r.message);
	if (r.kind == "reload_failed_restored")
		return errors.reload_failed_restored(ctx, r.reload_error);
	if (r.kind == "reload_failed_unrecovered")
		return errors.reload_failed_unrecovered(ctx, r.reload_error, r.restore_error);
	return errors.error(ctx, "internal_error",
		sprintf("token transaction returned unknown kind %J", r.kind));
}

function strip_etag_quotes(s) {
	if (s == null) return null;
	let t = trim(s);
	if (substr(t, 0, 2) == "W/") t = trim(substr(t, 2));
	if (length(t) >= 2 && substr(t, 0, 1) == "\"" && substr(t, length(t) - 1, 1) == "\"")
		t = substr(t, 1, length(t) - 2);
	return t;
}

function if_none_match_matches(if_none_match, current_etag) {
	if (current_etag == null || if_none_match == null) return false;
	let want = trim(if_none_match);
	if (want == "*") return true;
	for (let entry in split(want, ",")) {
		if (strip_etag_quotes(entry) == current_etag) return true;
	}
	return false;
}

// The routes that dispatch() serves, as metrics.path_label() writes them. /raw takes any
// package that /etc/config holds, so that one is looked up per request.
const METRIC_ROUTES = {
	labels: {},
	raw_package: (p) => values.whole_match(p, /^[A-Za-z0-9_-]+$/) && fs.stat("/etc/config/" + p)?.type == "file",
};
for (let l in [ "/openapi.json", "/healthz", "/uapi/metrics", "/uapi/batch", "/uapi/diagnostics",
                "/schema", "/uapi/tokens", "/uapi/tokens/:id", "/uapi/whoami", "/uapi/services/:id/recover",
                "/system/password" ])
	METRIC_ROUTES.labels[l] = true;
for (let l in [ "/packages/installed", "/packages/feeds",
                "/system/authorized_keys", "/system/cron_jobs" ]) {
	METRIC_ROUTES.labels[l] = true;
	METRIC_ROUTES.labels[l + "/:id"] = true;
}
for (let k in SINGLETONS) METRIC_ROUTES.labels["/" + replace(k, ":", "/")] = true;
for (let k in RESOURCES)
	for (let s in [ "", "/:id", "/:id/adopt" ])
		METRIC_ROUTES.labels["/" + replace(k, ":", "/") + s] = true;
for (let k in RESOURCE_SOURCES) {
	let d = split(k, ":");
	METRIC_ROUTES.labels["/schema/" + d[0]] = true;
	if (length(d) == 2) METRIC_ROUTES.labels["/schema/" + d[0] + "/:id"] = true;
}

function record_metrics_for(method, path, status, duration_ms, token) {
	let tpl = metrics.path_label(split_path(path), METRIC_ROUTES);
	if (tpl == "/healthz" || tpl == "/uapi/metrics") return;
	let token_id = (token != null) ? token.name : null;
	metrics.record_request(method, tpl, status, duration_ms, token_id);
}

function batch_resolve_target(parts) {
	if (length(parts) < 1) return null;
	let key = (length(parts) == 1) ? parts[0] : parts[0] + ":" + parts[1];
	if (BARE_SINGLETONS[key]) {
		let src = RESOURCE_SOURCES[key];
		return { kind: "singleton", key, h: BARE_SINGLETONS[key],
		         package: src.package, reload: src.reload ?? [],
		         reload_if_running: src.reload_if_running ?? [] };
	}
	if (BARE_RESOURCES[key]) {
		let src = RESOURCE_SOURCES[key];
		return { kind: "resource", key, h: BARE_RESOURCES[key],
		         package: src.package, reload: src.reload ?? [],
		         reload_if_running: src.reload_if_running ?? [] };
	}
	return null;
}

function batch_aborted(ctx, index, envelope) {
	return {
		status: envelope.status,
		headers: { "Content-Type": "application/json",
		           "X-Request-Id": ctx.request_id },
		body: {
			code: "batch_partial_failure",
			message: sprintf("batch aborted at index %d; all changes reverted", index),
			request_id: ctx.request_id,
			aborted_at_index: index,
			error: envelope.body,
			reverted: true,
		},
	};
}

function batch_run_one(conn, sub_ctx, op) {
	if (type(op) != "object" || type(op.method) != "string" || type(op.path) != "string")
		return { status: 400, headers: {},
		         body: { code: "bad_request",
		                 message: "sub-request must have string method + path",
		                 request_id: sub_ctx.request_id } };
	let parts = split_path(op.path);
	let m = op.method;
	let tgt = batch_resolve_target(parts);
	if (tgt == null)
		return errors.error(sub_ctx, "not_found",
			sprintf("No batch-eligible handler for %s", op.path));

	if (op.if_match != null) sub_ctx.if_match = op.if_match;
	sub_ctx.json_patch = false;  // batch sub-requests use merge-patch semantics

	if (tgt.kind == "singleton") {
		if (m == "GET")    return tgt.h.get(conn, sub_ctx);
		if (m == "PATCH")  return tgt.h.patch(conn, sub_ctx, op.body);
		return errors.error(sub_ctx, "method_not_allowed",
			sprintf("Method %s not allowed on %s", m, op.path));
	}

	let id = length(parts) >= 3 ? parts[2] : null;
	if (id == null) {
		if (m == "GET")  return tgt.h.list(conn, sub_ctx, {});
		if (m == "POST") return tgt.h.create(conn, sub_ctx, op.body);
		return errors.error(sub_ctx, "method_not_allowed",
			sprintf("Method %s not allowed on %s", m, op.path));
	}
	if (m == "GET")    return tgt.h.get_one(conn, sub_ctx, id);
	if (m == "PUT")    return tgt.h.replace(conn, sub_ctx, id, op.body);
	if (m == "PATCH")  return tgt.h.patch(conn, sub_ctx, id, op.body);
	if (m == "DELETE") return tgt.h.remove(conn, sub_ctx, id);
	return errors.error(sub_ctx, "method_not_allowed",
		sprintf("Method %s not allowed on %s", m, op.path));
}

function batch_dispatch(conn, ctx, token, method, body) {
	if (method != "POST")
		return errors.error(ctx, "method_not_allowed", "batch only supports POST");
	if (type(body) != "object" || type(body.operations) != "array")
		return errors.error(ctx, "bad_request",
			"body must be {\"operations\": [{path, method, body?, if_match?}, ...]}");
	let ops = body.operations;
	if (length(ops) == 0)
		return errors.error(ctx, "bad_request", "operations must be non-empty");
	if (length(ops) > 50)
		return errors.error(ctx, "bad_request", "operations capped at 50");

	// Pre-resolve targets up-front: a typo aborts before any lock is taken.
	// Only WRITE ops contribute to the lock/reload set. The scopes are checked here, before the
	// transaction answers 503 for a missing config file or init script, which told a token whether
	// a package that it has no scope for is installed.
	let reloads = {};
	let if_running = {};
	for (let i = 0; i < length(ops); i++) {
		let op = ops[i];
		if (type(op) != "object" || type(op.path) != "string")
			return errors.error(ctx, "bad_request",
				sprintf("operations[%d] missing path", i));
		let parts = split_path(op.path);
		let tgt = batch_resolve_target(parts);
		if (tgt == null)
			return errors.error(ctx, "not_found",
				sprintf("operations[%d]: no batch-eligible handler for %s", i, op.path));
		let denied = scope.require_or_deny(errors, { request_id: ctx.request_id + "." + i }, token.scopes,
			slice(parts, 0, 2), method_verb(op.method), sprintf("%s on %s", op.method, op.path));
		if (denied != null) return batch_aborted(ctx, i, denied);
		if (op.method == "POST" || op.method == "PUT"
		    || op.method == "PATCH" || op.method == "DELETE") {
			reloads[tgt.package] = uniq([ ...(reloads[tgt.package] ?? []), ...tgt.reload ]);
			if_running[tgt.package] = uniq([ ...(if_running[tgt.package] ?? []), ...tgt.reload_if_running ]);
		}
	}
	let pkgs = sort(keys(reloads));

	let aborted = null;
	let results = [];
	// One ordered sink shared by every sub-request, so a batch touching the same
	// peer twice ends on its last state. multi_transaction reads it after the
	// commit, by which point run_ops has filled it.
	let kernel_ops = [];
	let run_ops = function(c) {
		for (let i = 0; i < length(ops); i++) {
			let sub_ctx = { request_id: ctx.request_id + "." + i, kernel_sink: kernel_ops, batch_writes: length(pkgs) > 0 };
			let resp = batch_run_one(c, sub_ctx, ops[i]);
			push(results, { status: resp.status, headers: resp.headers ?? {}, body: resp.body });
			if (resp.status >= 400) {
				aborted = { index: i, envelope: resp };
				return { ok: false, kind: "batch_aborted" };
			}
		}
		return { ok: true };
	};

	let r;
	if (length(pkgs) == 0) {
		// Pure-read batch: no flock, no snapshot, no commit, no reload, and no idempotency entry, which
		// would let a token that can only read fill /tmp with one large entry per key.
		ctx.reads_only = true;
		r = run_ops(conn);
	} else {
		r = transaction.multi_transaction(conn, {
			packages: pkgs,
			reload_services: reloads,
			reload_if_running: if_running,
			wg_ops: kernel_ops,
			fn: run_ops,
		});
	}

	if (aborted != null)
		return batch_aborted(ctx, aborted.index, aborted.envelope);

	if (r.kind == "init_script_missing")
		return errors.error(ctx, "init_script_missing", r.message);
	if (r.kind == "config_missing")
		return errors.error(ctx, "config_missing", r.message);
	if (r.kind == "conflict")
		return errors.error(ctx, "conflict", r.message);
	if (r.kind == "reload_failed_restored")
		return errors.reload_failed_restored(ctx, r.reload_error);
	if (r.kind == "reload_failed_unrecovered")
		return errors.reload_failed_unrecovered(ctx, r.reload_error, r.restore_error);
	if (r.kind == "locked")
		return errors.locked_from(ctx, null, r);
	// Not errors.lock_unavailable: this is the batch multi-package acquisition, and
	// the message says which lock failed. Switching to the shared helper would drop
	// that distinction from the response body.
	if (r.kind == "lock_unavailable")
		return errors.error(ctx, "internal_error",
			sprintf("batch lock unavailable: %s", r.error));
	if (!r.ok)
		return errors.error(ctx, "internal_error",
			sprintf("batch returned unknown kind %J", r.kind));

	// The transaction headers, aggregated over the sub-writes. A batch commits and reloads
	// once for the whole set, so there is one reload outcome to report, not one per
	// operation, and this is the only place it can be reported: the headers of each result
	// come from a bare sub-request, which runs no commit and no reload of its own.
	//
	// A pure-read batch takes no lock and runs no transaction, so `r` carries nothing and
	// no header is emitted, which matches a read on any other endpoint.
	return handler.attach_reload_headers({
		status: 207,
		headers: { "Content-Type": "application/json",
		           "X-Request-Id": ctx.request_id },
		body: { results, request_id: ctx.request_id },
	}, r);
}

function metrics_response(ctx) {
	let text;
	try { text = metrics.format_prometheus(); }
	catch (e) { text = ""; }
	return {
		status: 200,
		headers: { "Content-Type": "text/plain; version=0.0.4",
		           "X-Request-Id": ctx.request_id },
		body: text,
	};
}

// Opt-in because it walks every section of every package the caller may read and
// runs the write path's validation over each, which is real work on constrained
// hardware and /uapi/diagnostics is what a monitoring system polls on an interval.
//
// Scoped per resource, not just by uapi:diagnostics:ro: the findings carry
// section names and validation messages that quote configured values, so a
// diagnostics token must not become a universal config reader. What was left out
// for want of scope is named rather than silently omitted, or an operator reads
// an empty result as "nothing wrong" when it means "not allowed to look".
function validation_sweep(conn, scopes) {
	let invalid = [], swept = [], skipped = [];
	let all = {};
	// Singletons are registered separately and are just as capable of holding a
	// section a write would now reject, so both registries are swept.
	for (let k in RESOURCES) all[k] = RESOURCES[k];
	for (let k in SINGLETONS) all[k] = SINGLETONS[k];
	let keys = [];
	for (let k in all) push(keys, k);
	sort(keys);

	for (let key in keys) {
		let h = all[key];
		if (h == null || h.sweep == null) continue;
		let segments = split(key, ":");
		if (!scope.permits(scopes, segments, "ro")) { push(skipped, key); continue; }
		push(swept, key);
		let found;
		// A sweep that throws must say so. Swallowing it into an empty list reports
		// "nothing wrong" for a resource that was never actually checked, which is
		// the one answer this endpoint must never give.
		try { found = h.sweep(conn); }
		catch (e) {
			found = [ { id: null, managed: null,
			            errors: [ { field: "", code: "sweep_failed", message: errors.exception_text(e) } ] } ];
		}
		for (let f in found ?? [])
			push(invalid, { resource: replace(key, ":", "/"), id: f.id,
			                managed: f.managed, errors: f.errors });
	}
	return { invalid_sections: invalid, swept_resources: swept,
	         skipped_for_scope: skipped };
}

function diagnostics_response(ctx, conn, scopes, want_validate) {
	let resources_loaded = [];
	for (let k in RESOURCE_SOURCES) push(resources_loaded, k);
	sort(resources_loaded);

	let uptime_s = 0;
	let upf = fs.open("/proc/uptime", "r");
	if (upf) {
		let line = upf.read("line") ?? "";
		upf.close();
		let toks = split(trim(line), " ");
		if (length(toks) > 0) uptime_s = int(toks[0]);
	}

	let global_held = false;
	let pkg_held = {};
	let lock_dir_entries;
	try { lock_dir_entries = fs.lsdir("/var/lock"); } catch (_) { lock_dir_entries = []; }
	for (let name in lock_dir_entries ?? []) {
		if (name == "uapi.lock") global_held = true;
		else if (substr(name, 0, 9) == "uapi.pkg." && substr(name, length(name) - 5) == ".lock")
			pkg_held[substr(name, 9, length(name) - 14)] = true;
	}

	let body = {
		version: VERSION,
		uptime_seconds: uptime_s,
		resources_loaded,
		lock_state: { global_held, per_package: pkg_held },
		state_dirs: state_dir.used(),
		limits: limits.load(conn),
		interrupted_writes: write_journal.stale(),
		stopped_instances: transaction.stopped_instances(conn),
		recent_errors: error_ring.read(),
		request_id: ctx.request_id,
	};

	// Which interface this request arrived through. The write-time warning can only tell
	// a caller after the fact, and cannot tell them at all if the write strands them, so
	// the same answer is available here before anything is written.
	let mgmt_path = mgmt.inbound_interface(conn, ctx.remote_addr);
	if (mgmt_path != null) body.management_path = mgmt_path;

	if (want_validate && conn != null) {
		let sweep = validation_sweep(conn, scopes);
		body.invalid_sections = sweep.invalid_sections;
		body.swept_resources = sweep.swept_resources;
		body.skipped_for_scope = sweep.skipped_for_scope;
	}

	return errors.ok(ctx, body);
}

// RFC 9110 13.1.2: a false If-None-Match yields 304 only for GET and HEAD, and 412 for
// every other method. Without the method test this ran on writes too, and a write cannot
// be answered with 304 at all: by the time this is reached the transaction has committed
// and reloaded, so `PUT ...?if_none_match=*` returned 304 for a write that really happened,
// dropping X-Reload-Status, X-Kernel-Status and X-Mgmt-Path-Warning with it. Worse, the
// audit branch in handle_request logs 2xx writes only, so appending that query parameter
// kept a write out of the audit trail entirely, and a 304'd POST was never cached for
// idempotency so a retry created a second section.
//
// 412 would be the conforming answer for a write, but preconditions have to be evaluated
// before the method runs (RFC 9110 13.2.2) and this runs after; doing it properly belongs
// with the If-Match seam in handler.uc, not here. Returning the write's real response is
// correct in the meantime, and matches the published spec, which declares 304 on GET only.
function maybe_304(resp, ctx) {
	if (ctx == null || ctx.if_none_match == null) return resp;
	if (ctx.method != "GET" && ctx.method != "HEAD") return resp;
	if (resp.status != 200) return resp;
	if (resp.headers == null) return resp;
	let etag_header = resp.headers.ETag;
	if (etag_header == null) return resp;
	let etag = strip_etag_quotes(etag_header);
	if (!if_none_match_matches(ctx.if_none_match, etag)) return resp;
	let h = { "X-Request-Id": ctx.request_id, "ETag": etag_header };
	if (resp.headers["Cache-Control"] != null)
		h["Cache-Control"] = resp.headers["Cache-Control"];
	return { status: 304, headers: h, body: null };
}

function openapi_route(ctx) {
	let f = fs.open("/usr/share/uapi/openapi.json", "r");
	if (!f)
		return errors.error(ctx, "not_found", "openapi.json not installed");
	let content = f.read("all") ?? "";
	f.close();
	return { status: 200,
	         headers: { "Content-Type": "application/json",
	                    "X-Request-Id": ctx.request_id },
	         body: content };
}

// Routes served before the bearer check, so reachable without a token. Today that
// is exactly /openapi.json, /healthz and anything under /schema, pinned by tests
// 10, 02 and 31. An endpoint added here is public whether or not that was the
// intent.
const PUBLIC_ROUTES = [
	{ path: "/openapi.json", methods: ["GET"], not_allowed: "openapi.json only supports GET",
	  fn: function(ctx, parts) { return openapi_route(ctx); } },
	{ path: "/healthz", methods: ["GET"], not_allowed: "healthz only supports GET",
	  fn: function(ctx, parts) { return healthz_response(ctx); } },
	{ prefix: "schema", methods: ["GET"], not_allowed: "schema only supports GET",
	  fn: function(ctx, parts) { return schema_response(ctx, parts); } },
];

// Exact-path routes served after authentication. `scope` names the token scope the
// request needs, at level `verb`.
const AUTH_EXACT_ROUTES = [
	{ path: "/uapi/metrics", methods: ["GET"], not_allowed: "metrics only supports GET",
	  scope: ["uapi", "metrics"], verb: "ro", scope_what: "reading uapi/metrics",
	  fn: function(conn, ctx, token, parts, method, body, query, env) {
		  return metrics_response(ctx);
	  } },
	{ path: "/uapi/batch",
	  fn: function(conn, ctx, token, parts, method, body, query, env) {
		  return batch_dispatch(conn, ctx, token, method, body);
	  } },
	{ path: "/uapi/diagnostics", methods: ["GET"], not_allowed: "diagnostics only supports GET",
	  scope: ["uapi", "diagnostics"], verb: "ro", scope_what: "reading uapi/diagnostics",
	  fn: function(conn, ctx, token, parts, method, body, query, env) {
		  if (query.validate != null && query.validate != "1")
			  return errors.error(ctx, "bad_request", "validate must be 1");
		  return diagnostics_response(ctx, conn, token.scopes, query.validate == "1");
	  } },
];

function uapi_route(conn, ctx, token, parts, method, body, query, env) {
	if (length(parts) < 2) return null;
	let sub = parts[1];
	if (sub == "whoami" && length(parts) == 2) {
		if (method != "GET")
			return errors.error(ctx, "method_not_allowed",
			                     "uapi/whoami only supports GET");
		return whoami_response(ctx, token, env);
	}
	if (sub == "tokens") {
		let id = length(parts) >= 3 ? parts[2] : null;
		if (length(parts) > 3)
			return errors.error(ctx, "not_found", "Unknown tokens sub-path");
		let verb = method_verb(method);
		let denied = scope.require_or_deny(errors, ctx, token.scopes, ["uapi", "tokens"], verb,
			"this operation on uapi/tokens");
		if (denied != null) return denied;
		let resp;
		if (method == "GET" && id == null) {
			resp = errors.ok(ctx, { tokens: token_store.list_public(conn) });
		} else if (method == "GET") {
			let rec = token_store.get_public(conn, id);
			if (rec == null) resp = errors.error(ctx, "not_found",
				sprintf("Token %J not found", id));
			else resp = errors.ok(ctx, rec);
		} else if (method == "POST" && id == null) {
			let r = token_store.create(conn, body, token.scopes, ctx.now_epoch);
			resp = tokens_translate(ctx, r);
		} else if (method == "DELETE" && id != null) {
			let r = token_store.remove(conn, id, ctx.now_epoch);
			if (r.ok) resp = errors.no_content(ctx);
			else resp = tokens_translate(ctx, r);
		} else {
			resp = errors.error(ctx, "method_not_allowed",
				sprintf("Method %J not allowed on uapi/tokens%s",
					method, id != null ? "/<id>" : ""));
		}
		return resp;
	}
	if (sub == "services") {
		if (length(parts) != 4 || parts[3] != "recover")
			return errors.error(ctx, "not_found", "Unknown services sub-path");
		if (method != "POST")
			return errors.error(ctx, "method_not_allowed", "recover only supports POST");
		let svc = parts[2];
		let target = RECOVER_TARGETS[svc];
		if (target == null)
			return errors.error(ctx, "not_found", sprintf("uapi does not recover the service %J", svc));
		let paths = [ [ "uapi", "services" ], ...map(target.domains, (d) => [ d ]) ];
		if (length(filter(paths, (p) => scope.permits(token.scopes, p, "rw"))) == 0)
			return errors.error(ctx, "insufficient_scope", sprintf("Token does not permit recovering %s, which needs %s",
				svc, join(" or ", map(paths, (p) => join(":", p) + ":rw"))));
		let r = transaction.recover_service(conn, svc, { packages: target.packages });
		if (r.ok) return errors.ok(ctx, { service: svc, recovered: r.recovered });
		if (r.kind == "locked") return errors.locked_from(ctx, 1, r);
		if (r.kind == "lock_unavailable") return errors.lock_unavailable(ctx, r.error);
		return errors.error(ctx, "recover_failed",
			sprintf("procd does not run %s: %s", join(", ", map(r.stopped, (n) => svc + "/" + n)), r.why),
			{ service: svc, stopped: r.stopped });
	}
	return errors.error(ctx, "not_found",
		sprintf("Unknown uapi sub-path %J", sub));
}

function raw_route(conn, ctx, token, parts, method, body, query, env) {
	if (length(parts) < 2) return null;
	let pkg = parts[1];
	let id = length(parts) >= 3 ? parts[2] : null;
	let resp;
	if (id == null) {
		if (method == "GET")  resp = raw.list(conn, ctx, token.scopes, pkg);
		else if (method == "POST") resp = raw.create(conn, ctx, token.scopes, pkg, body);
		else resp = errors.error(ctx, "method_not_allowed",
		                         sprintf("Method %J not allowed on /raw/%s collection", method, pkg));
	} else {
		if (method == "GET")    resp = raw.get_one(conn, ctx, token.scopes, pkg, id);
		else if (method == "PUT")    resp = raw.replace(conn, ctx, token.scopes, pkg, id, body);
		else if (method == "PATCH")  resp = raw.patch(conn, ctx, token.scopes, pkg, id, body);
		else if (method == "DELETE") resp = raw.remove(conn, ctx, token.scopes, pkg, id);
		else resp = errors.error(ctx, "method_not_allowed",
		                         sprintf("Method %J not allowed on /raw/%s/<id>", method, pkg));
	}
	return resp;
}

function nonuci_route(conn, ctx, token, parts, method, body, query, env) {
	if (length(parts) < 2) return null;
	let key = parts[0] + "/" + parts[1];
	let h = NONUCI[key];
	if (h == null) {
		if (parts[0] == "packages")
			return errors.error(ctx, "not_found",
				sprintf("Unknown packages subresource %J", parts[1]));
		return null;
	}
	if (length(parts) > 3)
		return errors.error(ctx, "not_found",
			sprintf("Unknown sub-path under %s", key));
	let id = length(parts) >= 3 ? parts[2] : null;
	let verb = method_verb(method);
	let denied = scope.require_or_deny(errors, ctx, token.scopes, [parts[0], parts[1]], verb,
		sprintf("this operation on %s", key));
	if (denied != null) return denied;
	if (id == null) {
		if (method == "GET" && h.list != null)    return h.list(conn, ctx, query);
		if (method == "POST" && h.create != null) return h.create(conn, ctx, body);
		if (method == "PUT" && h.replace != null) return h.replace(conn, ctx, body);
		return h.na(ctx, method, null);
	}
	if (method == "GET" && h.get_one != null)   return h.get_one(conn, ctx, id);
	if (method == "DELETE" && h.remove != null) return h.remove(conn, ctx, id);
	return h.na(ctx, method, id);
}

// Prefix routes served after authentication, matched on the first path segment,
// in this order. A route fn returns null when the path is not its, and the
// search continues.
const PREFIX_ROUTES = [
	{ seg: "uapi",     fn: uapi_route },
	{ seg: "raw",      fn: raw_route },
	{ seg: "packages", fn: nonuci_route },
	{ seg: "system",   fn: nonuci_route },
];

function dispatch(env, start, seen) {
	let query = parse_query(env.QUERY_STRING);
	let ctx = errors.request_context(env, query);
	seen.ctx = ctx;
	let method = env.REQUEST_METHOD ?? "GET";
	let path = env.PATH_INFO ?? "/";
	ctx.method = method;
	ctx.path = path;
	// Needed by the management-path guard, which has to know which interface the caller
	// arrived through before it can say a write moved it.
	ctx.remote_addr = env.REMOTE_ADDR ?? null;

	let broken = line_break_in_request(env, query);
	if (broken != null)
		return { ctx, resp: errors.error(ctx, "bad_request",
		                                 sprintf("The request holds a newline or a carriage return in %s", broken)) };

	let tls = tls_check(env);
	if (!tls.ok)
		return { ctx, resp: errors.error(ctx, "tls_required",
		                                 "HTTPS required for non-localhost requests") };
	ctx.via_insecure_marker = tls.via_marker;

	let parts = split_path(path);
	for (let r in PUBLIC_ROUTES) {
		let hit = (r.path != null) ? (path == r.path)
		                           : (length(parts) >= 1 && parts[0] == r.prefix);
		if (!hit) continue;
		if (index(r.methods, method) < 0)
			return { ctx, resp: errors.error(ctx, "method_not_allowed", r.not_allowed) };
		return { ctx, resp: r.fn(ctx, parts) };
	}

	// The ubus connection comes before the body read, because the body bounds are options of
	// /etc/config/uapi read over uci.
	let conn;
	try { conn = bus.connect({ debug: LOGGING.debug }); }
	catch (e) {
		return { ctx, resp: errors.error(ctx, "service_unavailable", "ubus unreachable") };
	}
	let lim = limits.load(conn);
	ctx.limits = lim;

	let body = null;
	let body_text = "";
	if (method == "POST" || method == "PUT" || method == "PATCH") {
		// uhttpd reads Content-Length with strtoul() in base 0 into an int: 0x10 and 010 are 16 and
		// 8, an empty value is 0, and a value of 2^32 or more wraps. A value that int() does not
		// read as 0 to the bound answers 413, whatever uhttpd made of it, and handle_request drops
		// the body. A chunked body comes de-chunked and without Content-Length, and ends where
		// uhttpd closes the pipe after the last chunk.
		let n = env.headers["transfer-encoding"] == "chunked"
			? lim.max_body_bytes + 1 : int(env.CONTENT_LENGTH || "0", 0);
		let in_bound = type(n) == "int" && n >= 0 && n <= lim.max_body_bytes + 1;
		body_text = in_bound ? read_body(n, start, lim.body_read_s) : "";
		if (body_text == null) {
			ctx.body_late = true;
			return { ctx, resp: errors.error(ctx, "bad_request",
				sprintf("Request body did not arrive in full within %d s", lim.body_read_s)) };
		}
		if (!in_bound || length(body_text) > lim.max_body_bytes)
			return { ctx, resp: errors.error(ctx, "payload_too_large",
				sprintf("Request body is larger than %d bytes", lim.max_body_bytes)) };
		// On the ucode of OpenWrt main, a bracket expression that starts with ^ matches no newline.
		if (length(replace(replace(body_text, "\n", ""), /[^{[]/g, "")) > lim.max_body_containers)
			return { ctx, resp: errors.error(ctx, "payload_too_large",
				sprintf("Request body holds more than %d { and [ characters", lim.max_body_containers)) };
		if (body_text != "") {
			try { body = json(body_text); }
			catch (e) {
				return { ctx, resp: errors.error(ctx, "bad_request",
				                                 "Request body is not valid JSON") };
			}
			if (values.json_has_nul(body_text))
				return { ctx, resp: errors.error(ctx, "bad_request",
				                                 "Request body holds a NUL, which uci cannot store") };
			let unstorable = values.unstorable_text_path(body);
			if (unstorable != null)
				return { ctx, resp: errors.error(ctx, "bad_request",
					sprintf("Request body: %s holds a control character other than tab, newline and carriage return, which uci cannot store", unstorable)) };
		}
		// A replace or a patch with no body is not a no-op. It fell through with body null,
		// answered 200, and still wrote: the merge folded the read view back in, so a PATCH
		// carrying no instruction materialised defaults into uci. Measured on a box, an empty
		// PATCH added `enabled '1'` to a firewall rule that had no such option.
		//
		// POST is deliberately excluded: `/<resource>/{id}/adopt` is a POST that takes no body
		// at all. Every one of the 74 PUT and PATCH operations declares requestBody.required,
		// so refusing an absent one contradicts nothing in the published contract.
		else if (method == "PUT" || method == "PATCH")
			return { ctx, resp: errors.error(ctx, "bad_request",
			                                 "Request body is required") };
	}
	ctx.body_text = body_text;
	// PATCH with Content-Type: application/json-patch+json switches the
	// handler from merge-patch (RFC 7396, the default) to RFC 6902 ops.
	let ctype = env.CONTENT_TYPE ?? "";
	ctx.json_patch = (method == "PATCH"
	                  && index(ctype, "application/json-patch+json") >= 0);

	// Authentication boundary. Everything in PUBLIC_ROUTES above is reachable without a
	// bearer token, and today that is exactly three endpoints: `/openapi.json`,
	// `/healthz`, and anything under `/schema`, pinned by tests 10, 02 and 31. An endpoint
	// added to PUBLIC_ROUTES is public, whether or not that was the intent, so add new
	// routes below unless the intent is public and tests/integration asserts it.
	//
	// Not the same thing as "nothing happens before auth": the TLS check, the request
	// body parse and the ubus connect all run above this for every path, so an
	// unauthenticated caller can also receive tls_required, bad_request, payload_too_large or
	// service_unavailable. See docs/security.md § Public endpoints.
	let tokens = token_store.list_for_auth(conn);
	let now_epoch;
	try { now_epoch = time(); } catch (_) { now_epoch = null; }
	ctx.now_epoch = now_epoch;
	let auth_result = auth.authorize(tokens, env.HTTP_AUTHORIZATION, hash_bearer,
		{ remote_addr: env.REMOTE_ADDR, now: now_epoch });
	if (!auth_result.ok) {
		let msg;
		if (auth_result.kind == "unauthorized")
			msg = "Missing or malformed Authorization header";
		else if (auth_result.reason == "expired")
			msg = "Token expired";
		else if (auth_result.reason == "ip_not_permitted")
			msg = "Source IP not permitted for this token";
		else
			msg = "Token not recognized";
		return { ctx, resp: errors.error(ctx, auth_result.kind, msg) };
	}
	let token = auth_result.token;
	seen.token = token;

	// Best-effort last-used tracking. Throttled to ~1 write/minute/token by
	// token_store. Auth has already succeeded; any failure here is silent.
	try { token_store.update_last_used(conn, token.name, env.REMOTE_ADDR, now_epoch); }
	catch (_) {}

	// Rate limit. Per-token rate/burst (uci options on the token section)
	// override the global config defaults from /etc/config/uapi.
	let rl_eff = ratelimit.effective_limits(ratelimit.load_config(conn), token);
	let rl = ratelimit.check(token.name, { now: now_epoch,
	                                       rate: rl_eff.rate,
	                                       burst: rl_eff.burst });
	if (!rl.allowed) {
		try { metrics.record_rate_limit_drop(token.name); } catch (_) {}
		let resp = errors.error(ctx, "too_many_requests",
			"Rate limit exceeded for this token");
		resp.headers["Retry-After"] = "" + rl.retry_after_seconds;
		return { ctx, token, resp };
	}

	if (method == "POST" && ctx.idempotency_key != null) {
		if (!idempotency.validate_key(ctx.idempotency_key))
			return { ctx, token,
			         resp: errors.error(ctx, "bad_request",
			                            "Idempotency-Key has an invalid shape") };
		let lk = idempotency.lookup(token.name, ctx.idempotency_key,
		                            body_text, now_epoch);
		if (lk.state == "hit") {
			let cached = lk.response;
			cached.headers = cached.headers ?? {};
			cached.headers["X-Request-Id"] = ctx.request_id;
			cached.headers["Idempotent-Replayed"] = "true";
			return { ctx, token, resp: cached };
		}
		if (lk.state == "conflict")
			return { ctx, token,
			         resp: errors.error(ctx, "idempotency_key_conflict",
			                            "Idempotency-Key was previously used with a different body") };
	}

	// The method first, as before the route table: a POST to /uapi/metrics from a token without the
	// scope answers 405, not 403.
	for (let r in AUTH_EXACT_ROUTES) {
		if (path != r.path) continue;
		if (r.methods != null && index(r.methods, method) < 0)
			return { ctx, token,
			         resp: errors.error(ctx, "method_not_allowed", r.not_allowed) };
		if (r.scope != null) {
			let denied = scope.require_or_deny(errors, ctx, token.scopes, r.scope, r.verb,
				r.scope_what);
			if (denied != null) return { ctx, token, resp: denied };
		}
		return { ctx, token, resp: r.fn(conn, ctx, token, parts, method, body, query, env) };
	}

	for (let r in PREFIX_ROUTES) {
		if (length(parts) < 1 || parts[0] != r.seg) continue;
		let resp = r.fn(conn, ctx, token, parts, method, body, query, env);
		if (resp != null) return { ctx, token, resp };
	}

	let singleton_key = null;
	let singleton_scope_path = null;
	if (length(parts) == 1) {
		singleton_key = parts[0];
		singleton_scope_path = [parts[0]];
	} else if (length(parts) == 2) {
		singleton_key = parts[0] + ":" + parts[1];
		singleton_scope_path = [parts[0], parts[1]];
	}
	if (singleton_key != null) {
		let h = SINGLETONS[singleton_key];
		if (h != null) {
			let denied = scope.require_or_deny(errors, ctx, token.scopes, singleton_scope_path,
				method_verb(method),
				sprintf("this operation on %s", join("/", singleton_scope_path)));
			if (denied != null) return { ctx, token, resp: denied };
			let resp;
			if (method == "GET") resp = h.get(conn, ctx);
			else if (method == "PATCH") resp = h.patch(conn, ctx, body);
			else resp = errors.error(ctx, "method_not_allowed",
			                         sprintf("Method %J not allowed on %s", method,
			                                 join("/", singleton_scope_path)));
			return { ctx, token, resp };
		}
	}
	if (length(parts) >= 2) {
		let h = RESOURCES[parts[0] + ":" + parts[1]];
		if (h != null) {
			let id = length(parts) >= 3 ? parts[2] : null;
			let extra = length(parts) >= 4 ? parts[3] : null;
			return { ctx, token,
			         resp: dispatch_resource(h, token.scopes, ctx, conn,
			                                 method, parts[0], parts[1],
			                                 id, extra, body, query) };
		}
	}

	return { ctx, token, resp: errors.error(ctx, "not_found", "No handler for this path") };
}

global.handle_request = function(env) {
	let start = clock(true);
	// uhttpd hands the body over a blocking pipe, and body_part() keeps the deadline only on a
	// non-blocking one.
	if (STDIN != null)
		STDIN.fcntl(io.F_SETFL, STDIN.fcntl(io.F_GETFL) | io.O_NONBLOCK);
	// dispatch() fills `seen` as it goes, so that a request that throws keeps the id that its client
	// sent and the name of its token in the 500 and in the syslog lines.
	let seen = {};
	let result;
	try {
		result = dispatch(env, start, seen);
	} catch (e) {
		let ctx = seen.ctx ?? errors.new_context();
		log.syslog(log.LOG_ERR,
			sprintf("uapi-internal %s: %s", ctx.request_id, errors.exception_text(e)));
		result = {
			ctx,
			token: seen.token,
			resp: errors.error(ctx, "internal_error", "An internal error occurred"),
		};
	}
	let ctx = result.ctx;
	let resp = maybe_304(result.resp, ctx);
	let token = result.token;
	let method = env.REQUEST_METHOD ?? "GET";
	let path = env.PATH_INFO ?? "/";
	// dispatch() refuses such a path, and each log line below still names it on one line.
	if (holds_line_break(path)) path = join("?", split(replace(path, "\r", "\n"), "\n"));
	let duration_ms = elapsed_ms(start);

	// Idempotency store: cache 2xx POST responses so a repeated key replays.
	// Only when the request actually carried a key (not on replay itself, the
	// replay path returns before metrics/idempotency-store).
	if (method == "POST" && token != null && ctx != null
	    && ctx.idempotency_key != null
	    && resp.status >= 200 && resp.status < 300 && !ctx.reads_only
	    && (resp.headers == null || resp.headers["Idempotent-Replayed"] == null)) {
		try { idempotency.store(token.name, ctx.idempotency_key,
		                        ctx.body_text ?? "", resp); }
		catch (_) {}
	}

	try { record_metrics_for(method, path, resp.status, duration_ms, token); } catch (_) {}
	if (resp.status == 422 && resp.body != null && type(resp.body) == "object"
	    && type(resp.body.errors) == "array") {
		let parts = split_path(path);
		let resource = (length(parts) >= 2) ? (parts[0] + "." + parts[1]) : (parts[0] ?? "_root");
		for (let e in resp.body.errors) {
			try { metrics.record_validate_error(resource, e.code ?? "unknown"); }
			catch (_) {}
		}
	}
	if (resp.status == 423) {
		try { metrics.record_lock_contention("uapi"); } catch (_) {}
	}

	let is_write = method == "POST" || method == "PUT" || method == "PATCH" || method == "DELETE";
	let is_audit_path = path != "/healthz";
	let code = (resp.body != null && type(resp.body) == "object") ? resp.body.code : null;
	let token_name = token != null ? token.name : null;
	let is_auth_failure = resp.status == 401 || resp.status == 403;
	let is_server_err = resp.status >= 500;

	if (resp.status >= 200 && resp.status < 300 && is_write && is_audit_path) {
		audit_line(ctx, log.LOG_NOTICE, null, method, path, resp.status, duration_ms,
		           token_name);
	} else if ((is_auth_failure || is_server_err) && is_audit_path) {
		audit_line(ctx, is_server_err ? log.LOG_ERR : log.LOG_WARNING,
		           code, method, path, resp.status, duration_ms, token_name);
	}

	if (LOGGING.access && is_audit_path) {
		audit_line(ctx, log.LOG_INFO, code, method, path, resp.status, duration_ms,
		           token_name);
	}

	if (ctx != null && ctx.via_insecure_marker && is_audit_path) {
		log.syslog(log.LOG_NOTICE,
			sprintf("uapi-insecure-bypass %s %s %s status=%d remote=%s",
				ctx.request_id, method, path, resp.status,
				env.REMOTE_ADDR ?? "-"));
	}

	// uhttpd parses what the request process leaves unread as the next request on the
	// connection, so what is left of a body, on any path, is read here and dropped, up to the
	// deadline of the read. uhttpd closes the pipe after a body, but never for a request without
	// one that it queued. No answer of the handler makes uhttpd close the connection, so what
	// follows a body that missed the deadline is parsed as a request, and the miss is logged.
	if (env.headers["transfer-encoding"] == "chunked" || int(env.CONTENT_LENGTH || "0", 0) != 0) {
		let deadline = (ctx != null) ? ctx.limits?.body_read_s : null;
		let part = body_part(65536, start, deadline);
		while (part != null && part != "")
			part = body_part(65536, start, deadline);
		if (part == null) ctx.body_late = true;
	}
	if (ctx.body_late)
		log.syslog(log.LOG_WARNING,
			sprintf("uapi-body-deadline %s %s %s status=%d remote=%s",
				ctx.request_id, method, path, resp.status, env.REMOTE_ADDR ?? "-"));
	send(resp);
};
