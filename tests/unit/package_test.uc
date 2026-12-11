import * as fs from 'fs';
let t = require('harness');

const MAKEFILE = fs.readfile("build/openwrt/uapi/Makefile");
const HOOK = fs.readfile("files/etc/uci-defaults/99-uapi");
const STORE = fs.readfile("files/etc/config/uapi");

function block(name) {
	let start = index(MAKEFILE, "\ndefine " + name + "\n");
	if (start < 0) return "";
	let body = substr(MAKEFILE, start + length(name) + 9);
	return substr(body, 0, index(body, "\nendef\n"));
}

// The postinst runs as a copy whose paths lie in a temp dir, as the hook does. Its uhttpd init
// script logs each call with what the purge leaves of the idempotency cache at that moment.
function run_postinst(enabled) {
	let mk = fs.popen("mktemp -d /tmp/postinst-uapi.XXXXXX");
	let dir = trim(mk.read("all") ?? "");
	mk.close();
	let id = fs.popen("id -u");
	let uid = trim(id.read("all") ?? "");
	id.close();
	system([ "mkdir", "-p", dir + "/etc/init.d", dir + "/var/run/uapi-idempotency" ]);
	fs.writefile(dir + "/etc/init.d/uhttpd", sprintf(
		"#!/bin/sh\n[ \"$1\" = enabled ] && exit %d\n[ -d %s/var/run/uapi-idempotency ] && s=kept || s=purged\necho \"$1 $s\" >> %s/log\n",
		enabled ? 0 : 1, dir, dir));
	fs.chmod(dir + "/etc/init.d/uhttpd", 0o755);
	let script = replace(block("Package/uapi/postinst"), "$$", () => "$");
	for (let path in [ "/etc/", "/var/run/", "/tmp/uapi-" ])
		script = replace(script, path, () => dir + path);
	script = replace(replace(script, "-user 0", () => "-user " + uid), "sleep 1", () => ":");
	fs.writefile(dir + "/postinst", script);
	let code = system(sprintf("sh %s/postinst >/dev/null 2>&1", dir));
	let log = fs.readfile(dir + "/log");
	let purged = fs.stat(dir + "/var/run/uapi-idempotency") == null;
	system([ "rm", "-rf", dir ]);
	return { code, log, purged };
}

t.describe('the postinst', () => {
	t.it('stops uhttpd before it purges the runtime state, and starts it after', () => {
		let r = run_postinst(true);
		t.assert_equal(r.code, 0);
		t.assert_equal(r.log, "stop kept\nstart purged\n");
		t.assert_true(r.purged);
	});

	t.it('purges the runtime state and leaves a disabled uhttpd stopped', () => {
		let r = run_postinst(false);
		t.assert_equal(r.code, 0);
		t.assert_equal(r.log, null);
		t.assert_true(r.purged);
	});
});

t.describe('the package Makefile', () => {
	// apk keeps a conffile that differs from the shipped one, at an upgrade, a reinstall and a
	// removal, and INSTALL_CONF gives it mode 0600, which libuci keeps at each commit.
	t.it('installs the token store as a conffile of mode 0600', () => {
		t.assert_match(block("Package/uapi/install"), /\n\t\$\(INSTALL_CONF\) \.\/files\/etc\/config\/uapi \$\(1\)\/etc\/config\/uapi\n/);
		t.assert_match(block("Package/uapi/conffiles"), /^\/etc\/config\/uapi$/s);
	});

	t.it('ships a token store without a token', () => {
		t.assert_match(STORE, /^# \/etc\/config\/uapi\n/);
		t.assert_equal(match(STORE, /^[ \t]*(config|package)[ \t]/s), null);
	});

	t.it('leaves the token store to apk, in the hook', () => {
		t.assert_equal(index(HOOK, "/etc/config/uapi"), -1);
	});
});
