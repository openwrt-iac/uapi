import * as fs from 'fs';
let t = require('harness');

const MAKEFILE = fs.readfile("build/openwrt/uapi/Makefile");
const HOOK = fs.readfile("build/openwrt/uapi/files/etc/uci-defaults/99-uapi");
const STORE = fs.readfile("build/openwrt/uapi/files/etc/config/uapi");
// Once no apk runs, the caller has a full 2 s before the stop of uhttpd.
const CALLER_ANSWERS = /^(apk\n1\n)+none\n2\nnone\n/;

function block(name) {
	let start = index(MAKEFILE, "\ndefine " + name + "\n");
	if (start < 0) return "";
	let body = substr(MAKEFILE, start + length(name) + 9);
	return substr(body, 0, index(body, "\nendef\n"));
}

// The postinst runs as a copy whose paths lie in a temp dir, as the hook does. Its uhttpd init
// script logs each call with what the purge leaves of the idempotency cache at that moment.
// With `under_uhttpd` the script finds itself in the cgroup of uhttpd, and `during` is the log
// while its caller, apk on a router, runs.
function run_script(name, enabled, under_uhttpd) {
	let mk = fs.popen("mktemp -d /tmp/postinst-uapi.XXXXXX");
	let dir = trim(mk.read("all") ?? "");
	mk.close();
	let id = fs.popen("id -u");
	let uid = trim(id.read("all") ?? "");
	id.close();
	system([ "mkdir", "-p", dir + "/etc/init.d", dir + "/var/run/uapi-idempotency", dir + "/bin",
	         dir + "/proc/self", dir + "/sys/fs/cgroup" ]);
	fs.writefile(dir + "/proc/self/cgroup", under_uhttpd ? "0::/services/uhttpd/instance1\n" : "0::/services/dropbear/instance1\n");
	fs.writefile(dir + "/etc/init.d/uhttpd", sprintf(
		"#!/bin/sh\n[ \"$1\" = enabled ] && exit %d\n[ -d %s/var/run/uapi-idempotency ] && s=kept || s=purged\necho \"$1 $s\" >> %s/log\n",
		enabled ? 0 : 1, dir, dir));
	fs.chmod(dir + "/etc/init.d/uhttpd", 0o755);
	fs.writefile(dir + "/bin/uci", "#!/bin/sh\n");
	fs.chmod(dir + "/bin/uci", 0o755);
	fs.writefile(dir + "/bin/pidof", sprintf("#!/bin/sh\n[ -e %s/apk ] && echo apk >> %s/waits && exit\necho none >> %s/waits; exit 1\n", dir, dir, dir));
	fs.writefile(dir + "/bin/nap", sprintf("#!/bin/sh\necho $1 >> %s/waits; exec sleep 0.1\n", dir));
	fs.chmod(dir + "/bin/nap", 0o755);
	fs.chmod(dir + "/bin/pidof", 0o755);
	fs.writefile(dir + "/apk", "");
	let script = replace(block("Package/uapi/" + name), "$$", () => "$");
	for (let path in [ "/etc/", "/var/run/", "/tmp/uapi-", "/proc/self/", "/sys/fs/" ])
		script = replace(script, path, () => dir + path);
	script = replace(replace(script, "-user 0", () => "-user " + uid), /sleep ([12])/g, (m, n) => "nap " + n);
	fs.writefile(dir + "/script", script);
	let code = system(sprintf("PATH=%s/bin:$PATH sh -c 'sh %s/script >%s/out 2>&1; r=$?; sleep 0.5; cp %s/log %s/during 2>/dev/null; exit $r'",
	                          dir, dir, dir, dir, dir));
	let during = fs.readfile(dir + "/during");
	fs.unlink(dir + "/apk");
	if (under_uhttpd) system("sleep 1");
	let log = fs.readfile(dir + "/log");
	let cgroup = fs.readfile(dir + "/sys/fs/cgroup/cgroup.procs");
	let waits = fs.readfile(dir + "/waits");
	let out = fs.readfile(dir + "/out");
	let purged = fs.stat(dir + "/var/run/uapi-idempotency") == null;
	system([ "rm", "-rf", dir ]);
	return { code, log, out, purged, during, cgroup, waits };
}

t.describe('the postinst', () => {
	t.it('stops uhttpd before it purges the runtime state, and starts it after', () => {
		let r = run_script("postinst", true);
		t.assert_equal(r.code, 0);
		t.assert_equal(r.log, "stop kept\nstart purged\n");
		t.assert_true(r.purged);
		t.assert_equal(r.out, "");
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
		let r = run_script("postinst", true, true);
		t.assert_deep_equal([ r.code, r.during, r.log, r.cgroup, r.out ], [ 0, null, "stop kept\nstart purged\n", "0\n", "" ]);
		t.assert_match(r.waits, CALLER_ANSWERS);
	});
});

t.describe('the prerm', () => {
	t.it('reloads uhttpd at once, and after apk when uhttpd runs apk', () => {
		let r = run_script("prerm", true);
		t.assert_deep_equal([ r.code, r.during, r.log, r.cgroup ], [ 0, "reload kept\n", "reload kept\n", null ]);
		r = run_script("prerm", true, true);
		t.assert_deep_equal([ r.code, r.during, r.log, r.cgroup ], [ 0, null, "reload kept\n", "0\n" ]);
		t.assert_match(r.waits, CALLER_ANSWERS);
		t.assert_deep_equal([ run_script("prerm", false).log, run_script("prerm", false, true).log ], [ null, null ]);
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
