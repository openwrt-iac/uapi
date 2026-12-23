import * as fs from 'fs';
let t = require('harness');

const MAKEFILE = fs.readfile("build/openwrt/uapi/Makefile");
const HOOK = fs.readfile("build/openwrt/uapi/files/etc/uci-defaults/99-uapi");
const STORE = fs.readfile("build/openwrt/uapi/files/etc/config/uapi");

function block(name) {
	let start = index(MAKEFILE, "\ndefine " + name + "\n");
	if (start < 0) return "";
	let body = substr(MAKEFILE, start + length(name) + 9);
	return substr(body, 0, index(body, "\nendef\n"));
}

// The postinst runs as a copy whose paths lie in a temp dir, as the hook does. Its uhttpd init
// script logs each call with what the purge leaves of the idempotency cache at that moment, and
// its jsonfilter answers `running` for the instances that procd reports.
// With `under_uhttpd` the script finds itself in the cgroup of uhttpd, and `during` and `locked`
// are the log while its caller, apk on a router, runs and while a second apk holds the lock.
function run_script(name, enabled, running, under_uhttpd) {
	let mk = fs.popen("mktemp -d /tmp/postinst-uapi.XXXXXX");
	let dir = trim(mk.read("all") ?? "");
	mk.close();
	let id = fs.popen("id -u");
	let uid = trim(id.read("all") ?? "");
	id.close();
	system([ "mkdir", "-p", dir + "/etc/init.d", dir + "/var/run/uapi-idempotency", dir + "/bin",
	         dir + "/proc/self", dir + "/sys/fs/cgroup", dir + "/lib/apk/db" ]);
	fs.writefile(dir + "/proc/self/cgroup", under_uhttpd ? "0::/services/uhttpd/instance1\n" : "0::/services/dropbear/instance1\n");
	fs.writefile(dir + "/etc/init.d/uhttpd", sprintf(
		"#!/bin/sh\n[ \"$1\" = enabled ] && exit %d\n[ -d %s/var/run/uapi-idempotency ] && s=kept || s=purged\necho \"$1 $s\" >> %s/log\n",
		enabled ? 0 : 1, dir, dir));
	fs.chmod(dir + "/etc/init.d/uhttpd", 0o755);
	fs.writefile(dir + "/bin/ubus", "#!/bin/sh\n");
	fs.writefile(dir + "/bin/jsonfilter", sprintf("#!/bin/sh\nprintf '%s'\n", running ?? ""));
	fs.chmod(dir + "/bin/ubus", 0o755);
	fs.chmod(dir + "/bin/jsonfilter", 0o755);
	fs.writefile(dir + "/bin/uci", "#!/bin/sh\n");
	fs.writefile(dir + "/bin/logger", sprintf("#!/bin/sh\ncat > %s/syslog\n", dir));
	fs.chmod(dir + "/bin/uci", 0o755);
	fs.chmod(dir + "/bin/logger", 0o755);
	fs.writefile(dir + "/bin/pidof", sprintf("#!/bin/sh\n[ -e %s/apk ]\n", dir));
	fs.chmod(dir + "/bin/pidof", 0o755);
	fs.writefile(dir + "/apk", "");
	let script = replace(block("Package/uapi/" + name), "$$", () => "$");
	for (let path in [ "/etc/", "/var/run/", "/tmp/uapi-", "/proc/self/", "/sys/fs/", "/lib/apk/db/" ])
		script = replace(script, path, () => dir + path);
	script = replace(replace(script, "-user 0", () => "-user " + uid), /sleep [12]/g, () => "sleep 0.1");
	fs.writefile(dir + "/script", script);
	let code = system(sprintf("PATH=%s/bin:$PATH sh -c 'sh %s/script >%s/out 2>&1; r=$?; sleep 0.5; cp %s/log %s/during 2>/dev/null; exit $r'",
	                          dir, dir, dir, dir, dir));
	let during = fs.readfile(dir + "/during");
	// A second apk holds the lock after the first one ends.
	let second = fs.open(dir + "/lib/apk/db/lock", "a");
	second.lock("x");
	fs.unlink(dir + "/apk");
	if (under_uhttpd) system("sleep 0.5");
	let locked = fs.readfile(dir + "/log");
	second.close();
	if (under_uhttpd) system("sleep 1");
	let log = fs.readfile(dir + "/log");
	let cgroup = fs.readfile(dir + "/sys/fs/cgroup/cgroup.procs"), syslog = fs.readfile(dir + "/syslog");
	let out = fs.readfile(dir + "/out");
	let purged = fs.stat(dir + "/var/run/uapi-idempotency") == null;
	system([ "rm", "-rf", dir ]);
	return { code, log, out, purged, during, locked, cgroup, syslog };
}

t.describe('the postinst', () => {
	t.it('stops uhttpd before it purges the runtime state, and starts it after', () => {
		let r = run_script("postinst", true, "true\\n");
		t.assert_equal(r.code, 0);
		t.assert_equal(r.log, "stop kept\nstart purged\n");
		t.assert_true(r.purged);
		t.assert_equal(r.out, "");
	});

	t.it('says so when an instance of uhttpd does not run after the start', () => {
		for (let running in [ "true\\nfalse\\n", null ]) {
			let r = run_script("postinst", true, running);
			t.assert_equal(r.code, 0);
			t.assert_match(r.out, /uhttpd is not running after its restart/);
		}
	});

	t.it('purges the runtime state and leaves a disabled uhttpd stopped', () => {
		let r = run_script("postinst", false);
		t.assert_equal(r.code, 0);
		t.assert_equal(r.log, null);
		t.assert_true(r.purged);
		t.assert_equal(r.out, "");
	});

	// procd kills every process of the cgroup of uhttpd when uhttpd stops.
	t.it('leaves the cgroup of uhttpd and restarts uhttpd after apk, when uhttpd runs apk', () => {
		let r = run_script("postinst", true, "false\\n", true);
		t.assert_deep_equal([ r.code, r.during, r.locked, r.log, r.cgroup, r.out ], [ 0, null, null, "stop kept\nstart purged\n", "0\n", "" ]);
		t.assert_match(r.syslog, /uhttpd is not running after its restart/);
	});
});

t.describe('the prerm', () => {
	t.it('reloads uhttpd at once, and after apk when uhttpd runs apk', () => {
		let r = run_script("prerm", true);
		t.assert_deep_equal([ r.code, r.during, r.log, r.cgroup ], [ 0, "reload kept\n", "reload kept\n", null ]);
		r = run_script("prerm", true, null, true);
		t.assert_deep_equal([ r.code, r.during, r.locked, r.log, r.cgroup ], [ 0, null, null, "reload kept\n", "0\n" ]);
		t.assert_deep_equal([ run_script("prerm", false).log, run_script("prerm", false, null, true).log ], [ null, null ]);
	});
});

t.describe('the package Makefile', () => {
	// VERSION feeds /healthz and the spec, PKG_VERSION the name of the source tarball and the APK.
	t.it('builds the version that VERSION names', () => {
		let m = match(MAKEFILE, /^PKG_VERSION:=(.*)$/s);
		t.assert_equal(m ? m[1] : null, replace(trim(fs.readfile("VERSION")), "-", "_"));
	});

	// apk keeps a conffile that differs from the shipped one, at an upgrade, a reinstall and a
	// removal, and INSTALL_CONF gives it mode 0600, which libuci keeps at each commit.
	t.it('installs the token store as a conffile of mode 0600', () => {
		t.assert_match(block("Package/uapi/install"), /\n\t\$\(INSTALL_CONF\) \.\/files\/etc\/config\/uapi \$\(1\)\/etc\/config\/\n/);
		t.assert_match(block("Package/uapi/conffiles"), /^\/etc\/config\/uapi$/s);
	});

	t.it('ships a token store without a token', () => {
		t.assert_match(STORE, /^# \/etc\/config\/uapi\n/);
		t.assert_equal(match(STORE, /^[ \t]*(config|package)[ \t]/s), null);
	});

	t.it('leaves the token store to apk, in the hook', () => {
		t.assert_equal(index(HOOK, "/etc/config/uapi"), -1);
	});

	// default_postinst runs the hook before the postinst, which removes the runtime state after
	// its stop. A reload in the hook would let a request of the new version write state there.
	t.it('leaves the restart of uhttpd to the postinst, in the hook', () => {
		t.assert_equal(index(HOOK, "/etc/init.d/uhttpd"), -1);
	});
});

t.describe('the SBOM', () => {
	t.it('refuses a package tree of another version', () => {
		let mk = fs.popen("mktemp -d /tmp/sbom-uapi.XXXXXX");
		let dir = trim(mk.read("all"));
		mk.close();
		system([ "mkdir", "-p", dir + "/usr/share/uapi" ]);
		fs.writefile(dir + "/usr/share/uapi/VERSION", "4.0.0\n");
		let sbom = (v) => system(sprintf("sh tools/gen_sbom.sh %s --version %s >/dev/null 2>%s/err", dir, v, dir));
		t.assert_equal(sbom("4.0.0"), 0);
		t.assert_true(sbom("4.1.1") != 0);
		t.assert_match(fs.readfile(dir + "/err"), /holds uapi 4\.0\.0, not 4\.1\.1/);
		system([ "rm", "-rf", dir ]);
	});
});
