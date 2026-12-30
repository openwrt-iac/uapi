let fs = require('fs');
let cmd_output = require('cmd_output');
let errors = require('errors');
let non_uci = require('non_uci');
let transaction = require('transaction');
let values = require('values');

const PKG_NAME_RE  = /^[A-Za-z0-9_+][A-Za-z0-9_+.-]*$/;
const FEED_NAME_RE = /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/;
const FEEDS_DIR = "/etc/apk/repositories.d";

function apk_exec(args) {
	let cmd = "apk " + args + " 2>&1";
	let p = fs.popen(cmd, "r");
	if (p == null) return { ok: false, exit_code: -1,
	                        output: sprintf("could not exec apk %s", args) };
	let output = cmd_output.read_tail(p);
	let exit_code = p.close();
	return { ok: exit_code == 0, exit_code: exit_code, output: trim(output) };
}

// procd kills the cgroup of uhttpd when a package script stops uhttpd, and apk then dies before it
// writes its database. The name keeps the prefix that the postinst and the prerm of uapi look for:
// they wait for the answer of this request before they restart uhttpd.
const APK_CGROUP = "/sys/fs/cgroup/services/uhttpd-apk";

function leave_uhttpd_cgroup() {
	fs.mkdir(APK_CGROUP);
	fs.writefile(APK_CGROUP + "/cgroup.procs", "0");
}

// apk gives up on a fetch that makes no progress after 60 s by default, so a feed host that did not
// answer outlasted uhttpd's 60 s script timeout: the request got no answer, and apk ran on with its
// database lock, so the next apk write answered 500. Each apk write passes the reload bound of
// `config limits` as --timeout, and apk update is also killed at that bound. apk opens its lock
// with O_CLOEXEC, so the lock ends with apk and the wget that a kill leaves running holds no copy.
// apk writes each index through a temporary file, so a kill keeps the previous one. apk add and
// del are not killed: a kill in the middle of an install leaves a package half done.
function apk_update(budget_s) {
	let r = transaction.run_bounded([ "apk", "--timeout", sprintf("%d", budget_s), "update" ], budget_s * 1000, true);
	return { ok: r.code == 0, exit_code: r.code, output: trim(r.output), killed: r.code == -9 };
}

// apk update prints the URL of each feed, from each line of each file under repositories.d and from
// /etc/apk/repositories, with a token in its user name, path or query: apk masks only a password. A
// feed read gives the first line of a feed file, and packages:feeds:rw does not grant root, so the
// client gets the lines that name no URL or only its feed: its user name, host and path, or the path
// /<arch>/APKINDEX.tar.gz that apk adds to a URL that does not name a .adb index. A URL that starts
// with the feed's can be another feed, with its token in the rest of the path. A host in brackets
// is read whole, since a URL cut at its "]" would leave the rest of the line unchecked.
const URL_RE = /[A-Za-z][A-Za-z0-9+.-]*:\/\/([^\/@ \t]*@)?(\[[^] \t]*\])?[^] \t]*/g;

function bare_url(u) {
	return replace(rtrim(u, ":"), /^[A-Za-z][A-Za-z0-9+.-]*:\/\/(([^\/@:]*)(:[^\/@]*)?@)?/,
		(m, userinfo, user) => (user ?? "") + "@");
}

function own_feed_lines(output, url) {
	let mine = rtrim(bare_url(url), "/");
	let names_mine = (u) => (u == mine || u == mine + "/" || (substr(u, 0, length(mine) + 1) == mine + "/"
		&& values.whole_match(substr(u, length(mine) + 1), /^[^\/]+\/APKINDEX\.tar\.gz$/) != null));
	return join("\n", filter(split(output, "\n"), (line) =>
		length(filter(match(line, URL_RE) ?? [], (m) => !names_mine(bare_url(m[0])))) == 0));
}

// The output of apk goes only to the client that sent the write, in command_output or
// update_output: a package script can print any value, and syslog can go off-box.
function audit_apk_failure(ctx, action, name, r) {
	non_uci.audit_warning(ctx, "pkg-failure", { action: action, name: name, exit: r.exit_code });
}

function list_installed() {
	// On apk-tools 3.x (OpenWrt 25+), `apk info --installed` returns nothing;
	// plain `apk info` prints one installed package name per line. Older
	// apk-tools 2.x accepted `--installed` but on a uapi router we only
	// target apk-tools 3.x, so the older flag is gone.
	let p = fs.popen("apk info 2>&1", "r");
	if (p == null) return [];
	let raw = p.read("all") ?? "";
	p.close();
	let names = [];
	for (let line in split(raw, "\n")) {
		let t = trim(line);
		if (t == "") continue;
		// Defensive: apk info on some versions can return diagnostic lines
		// that don't look like package names. Filter to the package-name
		// charset we already enforce for writes.
		if (!match(t, /^[A-Za-z0-9_+][A-Za-z0-9_+.-]*$/)) continue;
		push(names, t);
	}
	return names;
}

// `apk info` prints "<name>-<version>", and a name can itself end in a dash and digits, so
// no split of that line is right for every package: `uapi-3.0.0-r1` came out as version
// `r1`. `apk query` reports the version as a field of its own. apk_exec merges stderr into
// the output, and a warning there would break the JSON, so that case reads as no version
// rather than as a package that is not installed.
function version_of(name, query_output) {
	let found = null;
	try { found = filter(json(query_output), p => p.name == name)[0]; } catch (e) {}
	return found?.version ?? null;
}

function info_one(name) {
	if (!values.whole_match(name, PKG_NAME_RE)) return null;
	let exists = apk_exec(sprintf("info -e -- %s", name));
	if (!exists.ok || exists.output == "") return null;
	let query = apk_exec(sprintf("query --from installed --fields name,version --format json -- %s", name));
	return { id: name, managed: true, name: name, installed: true,
	         version: query.ok ? version_of(name, query.output) : null, runtime: {} };
}

function list_handler(ctx) {
	let names = list_installed();
	let out = [];
	for (let n in names)
		push(out, { id: n, managed: true, name: n, installed: true,
		            version: null, runtime: {} });
	return errors.ok(ctx, out);
}

function get_one_handler(ctx, name) {
	if (!values.whole_match(name, PKG_NAME_RE))
		return errors.error(ctx, "not_found", sprintf("invalid package name %J", name));
	let info = info_one(name);
	if (!info)
		return errors.error(ctx, "not_found", sprintf("package %J is not installed", name));
	return errors.ok(ctx, info);
}

// apk add refreshes an index only once its cached copy is 4 hours old. A feed that rebuilt
// a package in place inside that window is still listed at the old revision, whose download
// now 404s, and a package added to the feed in that window is not listed at all. A refresh
// and one more attempt cover both, at no cost when the first attempt works. The retry runs
// whatever `apk update` returns: it exits with the count of feeds it could not refresh, so
// one unreachable feed makes it fail after it has refreshed all the others. A refresh killed at
// its bound skips the retry: the feed that held it is still stale, so the retry would wait on it as
// long again, and the install would outlast uhttpd's timeout.
function add_with_refresh(add, update) {
	let r = add();
	if (!r.ok && !update().killed)
		r = add();
	return r;
}

function install_handler(ctx, body) {
	if (type(body) != "object")
		return errors.error(ctx, "bad_request", "Request body must be a JSON object");
	let name = body.name;
	if (type(name) != "string" || name == "")
		return errors.validation_failed(ctx,
			[errors.field_error("name", "required", "is required")]);
	if (!values.whole_match(name, PKG_NAME_RE))
		return errors.validation_failed(ctx,
			[errors.field_error("name", "invalid_format",
			                    "must match ^[A-Za-z0-9_+][A-Za-z0-9_+.-]*$")]);

	let budget_s = ctx.limits.reload_budget_s;
	let lr = non_uci.with_lock_translated(ctx, function() {
		leave_uhttpd_cgroup();
		let exec = add_with_refresh(() => apk_exec(sprintf("--timeout %d add -- %s", budget_s, name)),
		                            () => apk_update(budget_s));
		return { ok: exec.ok, exec: exec };
	});
	if (lr.envelope) return lr.envelope;
	let r = lr.result;
	if (!r.exec.ok) {
		audit_apk_failure(ctx, "install", name, r.exec);
		return errors.error(ctx, "internal_error", sprintf("apk add failed (exit %d)", r.exec.exit_code),
		                    { command_output: r.exec.output });
	}
	let info = info_one(name);
	if (!info)
		return errors.error(ctx, "internal_error",
			sprintf("apk add reported success but %J is not visible to apk info", name));
	return errors.ok(ctx, info);
}

function remove_handler(ctx, name) {
	if (!values.whole_match(name, PKG_NAME_RE))
		return errors.error(ctx, "bad_request", sprintf("invalid package name %J", name));
	if (!info_one(name))
		return errors.error(ctx, "not_found", sprintf("package %J is not installed", name));

	let lr = non_uci.with_lock_translated(ctx, function() {
		leave_uhttpd_cgroup();
		let exec = apk_exec(sprintf("--timeout %d del -- %s", ctx.limits.reload_budget_s, name));
		return { ok: exec.ok, exec: exec };
	});
	if (lr.envelope) return lr.envelope;
	let r = lr.result;
	if (!r.exec.ok) {
		audit_apk_failure(ctx, "remove", name, r.exec);
		return errors.error(ctx, "internal_error", sprintf("apk del failed (exit %d)", r.exec.exit_code),
		                    { command_output: r.exec.output });
	}
	return errors.no_content(ctx);
}

function feed_path(name) {
	return FEEDS_DIR + "/" + name + ".list";
}

function list_feeds_handler(ctx) {
	let entries = fs.lsdir(FEEDS_DIR) ?? [];
	let out = [];
	for (let f in entries) {
		if (!match(f, /\.list$/)) continue;
		let id = substr(f, 0, length(f) - 5);
		let fp = fs.open(FEEDS_DIR + "/" + f, "r");
		let url = fp ? trim(fp.read("line") ?? "") : "";
		if (fp) fp.close();
		push(out, {
			id: id, managed: true, name: id, filename: f,
			url: url, enabled: true, runtime: {},
		});
	}
	return errors.ok(ctx, out);
}

function get_feed_handler(ctx, id) {
	if (!values.whole_match(id, FEED_NAME_RE))
		return errors.error(ctx, "not_found", sprintf("invalid feed name %J", id));
	let path = feed_path(id);
	let fp = fs.open(path, "r");
	if (!fp) return errors.error(ctx, "not_found",
		sprintf("feed %J not found", id));
	let url = trim(fp.read("line") ?? "");
	fp.close();
	return errors.ok(ctx, {
		id: id, managed: true, name: id, filename: id + ".list",
		url: url, enabled: true, runtime: {},
	});
}

function create_feed_handler(ctx, body) {
	if (type(body) != "object")
		return errors.error(ctx, "bad_request", "Request body must be a JSON object");
	let name = body.name;
	let url  = body.url;
	let errs = [];
	if (type(name) != "string" || name == "")
		push(errs, errors.field_error("name", "required", "is required"));
	else if (!values.whole_match(name, FEED_NAME_RE))
		push(errs, errors.field_error("name", "invalid_format",
		                              "must match ^[A-Za-z0-9_][A-Za-z0-9_.-]*$"));
	if (type(url) != "string" || url == "")
		push(errs, errors.field_error("url", "required", "is required"));
	else if (values.has_control_chars(url))
		push(errs, errors.field_error("url", "invalid_format",
		                              "must not contain control characters (newline, NUL, etc.)"));
	else if (!match(url, /^https?:\/\/[^[:space:]]+$/))
		push(errs, errors.field_error("url", "invalid_format",
		                              "must start with http:// or https:// and contain no whitespace"));
	if (length(errs) > 0)
		return errors.validation_failed(ctx, errs);

	let lr = non_uci.with_lock_translated(ctx, function() {
		let path = feed_path(name);
		if (fs.stat(path) != null) return { ok: false, kind: "conflict" };
		// O_EXCL: if a concurrent writer created the file between the stat
		// above and this open, fail (don't truncate someone else's content).
		let fp = fs.open(path, "wx");
		if (!fp) {
			// Either the file appeared in the TOCTOU window (treat as
			// conflict) or the open failed for an unrelated reason.
			if (fs.stat(path) != null) return { ok: false, kind: "conflict" };
			return { ok: false, kind: "io_error" };
		}
		// An empty file left by a write that the overlay cannot hold read as a feed with no URL,
		// and its name made every retry answer 409. close() drops fclose's error, and flush()
		// answers inverted on the ucode that CI runs, so the size on disk is what shows it.
		let content = url + "\n";
		fp.write(content);
		fp.close();
		if (fs.stat(path)?.size != length(content)) {
			fs.unlink(path);
			return { ok: false, kind: "io_error" };
		}
		return { ok: true, update: apk_update(ctx.limits.reload_budget_s) };
	}, {
		conflict: sprintf("feed %J already exists", name),
		io_error: sprintf("could not create feed %J", name),
	});
	if (lr.envelope) return lr.envelope;
	let r = lr.result;

	let update_status = "ok";
	let update_output = null;
	if (!r.update.ok) {
		audit_apk_failure(ctx, "feed_create_update", name, r.update);
		update_status = r.update.killed
			? sprintf("apk update did not finish within %d s and was killed", ctx.limits.reload_budget_s)
			: sprintf("apk update failed (exit %d)", r.update.exit_code);
		update_output = own_feed_lines(r.update.output, url);
	}
	return errors.ok(ctx, { id: name, managed: true, name: name,
	                        filename: name + ".list", url: url, enabled: true,
	                        update_status, update_output, runtime: {} });
}

function remove_feed_handler(ctx, id) {
	if (!values.whole_match(id, FEED_NAME_RE))
		return errors.error(ctx, "bad_request", sprintf("invalid feed name %J", id));
	let path = feed_path(id);
	if (fs.stat(path) == null)
		return errors.error(ctx, "not_found",
			sprintf("feed %J not found", id));

	let lr = non_uci.with_lock_translated(ctx, function() {
		if (fs.stat(path) == null) return { ok: false, kind: "gone" };
		if (!fs.unlink(path)) return { ok: false, kind: "io_error" };
		apk_update(ctx.limits.reload_budget_s);
		return { ok: true };
	}, {
		gone:     sprintf("feed %J vanished", id),
		io_error: sprintf("could not remove feed %J", id),
	});
	if (lr.envelope) return lr.envelope;
	return errors.no_content(ctx);
}

return {
	list_installed: list_handler,
	get_installed: get_one_handler,
	install: install_handler,
	remove_installed: remove_handler,
	list_feeds: list_feeds_handler,
	get_feed: get_feed_handler,
	create_feed: create_feed_handler,
	remove_feed: remove_feed_handler,
	add_with_refresh: add_with_refresh,
	version_of: version_of,
};
