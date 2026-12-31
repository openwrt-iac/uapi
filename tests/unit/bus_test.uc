let t = require('harness');
let ubus = require('bus');
let fs = require('fs');

t.describe('ubus.stub, ubus call', () => {
	t.it('records each call with normalized args', () => {
		let c = ubus.stub();
		c.call('system', 'info');
		c.call('network', 'reload', { wait: 1 });
		t.assert_deep_equal(c._state.ubus_calls, [
			['system', 'info', {}],
			['network', 'reload', { wait: 1 }],
		]);
	});

	t.it('returns programmed responses', () => {
		let c = ubus.stub({ ubus: { 'system info': { uptime: 42 } } });
		t.assert_deep_equal(c.call('system', 'info'), { uptime: 42 });
	});

	t.it('returns null when no response is programmed', () => {
		let c = ubus.stub();
		t.assert_equal(c.call('whatever', 'thing'), null);
	});

	t.it('supports function responses that see the args', () => {
		let c = ubus.stub({
			ubus: {
				'svc m': function(args) { return { echoed: args.x }; }
			}
		});
		t.assert_deep_equal(c.call('svc', 'm', { x: 7 }), { echoed: 7 });
	});

	t.it('throws when the programmed response has _error', () => {
		let c = ubus.stub({ ubus: { 'network reload': { _error: 'kaboom' } } });
		t.assert_throws(() => c.call('network', 'reload'));
	});

	t.it('set_ubus_response programs responses at runtime', () => {
		let c = ubus.stub();
		c.set_ubus_response('fw4', 'reload', { ok: true });
		t.assert_deep_equal(c.call('fw4', 'reload'), { ok: true });
	});
});

t.describe('ubus.stub, uci read', () => {
	t.it('uci_get returns null for missing package, section, or option', () => {
		let c = ubus.stub();
		t.assert_equal(c.uci_get('network', 'lan', 'proto'), null);
		t.assert_equal(c.uci_get('network', 'lan'), null);
	});

	t.it('uci_get returns the option value when present', () => {
		let c = ubus.stub({
			uci: { network: { lan: { proto: 'static', ipaddr: '10.0.0.1' } } }
		});
		t.assert_equal(c.uci_get('network', 'lan', 'proto'), 'static');
		t.assert_equal(c.uci_get('network', 'lan', 'missing'), null);
	});

	t.it('uci_get without option returns the whole section', () => {
		let c = ubus.stub({
			uci: { sys: { main: { hostname: 'r1' } } }
		});
		t.assert_deep_equal(c.uci_get('sys', 'main'), { hostname: 'r1', '.name': 'main' });
	});
});

t.describe('ubus.stub, uci mutations', () => {
	t.it('uci_set creates the section if absent and records the op', () => {
		let c = ubus.stub();
		c.uci_set('network', 'lan', 'proto', 'static');
		t.assert_equal(c._state.uci.network.lan.proto, 'static');
		t.assert_deep_equal(c._state.uci_ops[0],
		                    ['set', 'network', 'lan', 'proto', 'static']);
	});

	t.it('uci_rename moves a section and records the op', () => {
		let c = ubus.stub({
			uci: { firewall: { cfg00 : { '.type': 'rule', target: 'ACCEPT' } } }
		});
		t.assert_true(c.uci_rename('firewall', 'cfg00', 'r_01hx'));
		t.assert_equal(c._state.uci.firewall.cfg00, null);
		t.assert_equal(c._state.uci.firewall.r_01hx.target, 'ACCEPT');
	});

	t.it('uci_rename returns false when the source section is absent', () => {
		let c = ubus.stub();
		t.assert_false(c.uci_rename('firewall', 'nope', 'whatever'));
	});

	t.it('uci_delete with option deletes that option only', () => {
		let c = ubus.stub({
			uci: { net: { lan: { proto: 'static', ipaddr: '1.2.3.4' } } }
		});
		c.uci_delete('net', 'lan', 'ipaddr');
		t.assert_deep_equal(c._state.uci.net.lan, { proto: 'static' });
	});

	t.it('uci_delete without option deletes the whole section', () => {
		let c = ubus.stub({
			uci: { net: { lan: { proto: 'static' } } }
		});
		c.uci_delete('net', 'lan');
		t.assert_equal(c._state.uci.net.lan, null);
	});

	t.it('uci_commit and uci_revert just record their ops', () => {
		let c = ubus.stub();
		c.uci_commit('firewall');
		c.uci_revert('network');
		t.assert_deep_equal(c._state.uci_ops, [
			['commit', 'firewall'],
			['revert', 'network'],
		]);
	});
});

t.describe('ubus.stub, snapshot round-trip', () => {
	t.it('uci_import restores the snapshot only while the package holds what was committed', () => {
		let c = ubus.stub({
			uci: { fw: { r1: { '.type': 'rule', target: 'ACCEPT' } } }
		});
		let snap = c.uci_export('fw');
		c.uci_set('fw', 'r1', 'target', 'DROP');
		c.uci_commit('fw');
		let committed = c.uci_export('fw');
		c._state.uci.fw.r2 = { '.type': 'rule', name: 'luci' };
		t.assert_equal(c.uci_import('fw', snap, committed), false);
		t.assert_deep_equal([ c._state.uci.fw.r1.target, c._state.uci.fw.r2.name ], [ 'DROP', 'luci' ]);
		delete c._state.uci.fw.r2;
		t.assert_equal(c.uci_import('fw', snap, committed), true);
		t.assert_deep_equal(c._state.uci.fw, { r1: { '.type': 'rule', target: 'ACCEPT' } });
	});
});

t.describe('ubus.stub, uci_foreach', () => {
	let initial = {
		uci: {
			fw: {
				z1: { '.type': 'zone', name: 'lan' },
				r1: { '.type': 'rule', target: 'ACCEPT' },
				r2: { '.type': 'rule', target: 'DROP' },
			}
		}
	};

	t.it('iterates all sections when sec_type is null', () => {
		let c = ubus.stub(initial);
		let seen = [];
		c.uci_foreach('fw', null, function(s) { push(seen, s['.name']); });
		t.assert_equal(length(seen), 3);
	});

	t.it('filters by section type', () => {
		let c = ubus.stub(initial);
		let seen = [];
		c.uci_foreach('fw', 'rule', function(s) { push(seen, s['.name']); });
		t.assert_equal(length(seen), 2);
		sort(seen);
		t.assert_deep_equal(seen, ['r1', 'r2']);
	});

	t.it('stops early when the callback returns false', () => {
		let c = ubus.stub(initial);
		let count = 0;
		c.uci_foreach('fw', 'rule', function(s) {
			count++;
			return false;
		});
		t.assert_equal(count, 1);
	});

	t.it('returns true when iteration completes', () => {
		let c = ubus.stub(initial);
		let r = c.uci_foreach('fw', 'zone', function(s) { });
		t.assert_equal(r, true);
	});
});

t.describe('ubus.stub, isolation', () => {
	t.it('mutating initial state does not affect the stub after construction', () => {
		let initial_uci = { net: { lan: { proto: 'static' } } };
		let c = ubus.stub({ uci: initial_uci });
		initial_uci.net.lan.proto = 'dhcp';
		t.assert_equal(c.uci_get('net', 'lan', 'proto'), 'static');
	});
});


const FAKE_UBUS = { connect: () => ({ call: () => null }), error: () => null };

// libuci as the uci and ucode of the OpenWrt SDK behave, in what these tests use. A load by name,
// which get, get_all, set, delete, rename and foreach do on first use, carries what `uci set`
// staged in /tmp/.uci, and reads /var/run/uci/<pkg> in place of the file when that exists. A load
// by path reads the file alone, and fails with "Duplicate entry" for a package that the cursor
// holds. A commit writes the copy that the cursor holds, and a revert also deletes what the shell
// staged. A failed call answers null and leaves its reason for error().
function fake_uci(disk) {
	let copy = (v) => json(sprintf("%J", v));
	return {
		cursor: function() {
			let held = {};
			let last = null;
			let fail = (why) => { last = why; return null; };
			function take(name, by_name) {
				if (held[name] == null) {
					let file = by_name ? (disk.override?.[name] ?? disk.files[name]) : disk.files[name];
					if (file == null) return null;
					held[name] = copy(file);
					if (by_name)
						for (let s, opts in disk.staged[name] ?? {})
							held[name][s] = { ...held[name][s], ...opts };
				}
				return held[name];
			}
			let section = (p, s) => take(p, true)?.[s] ?? fail("Entry not found");
			return {
				load: function(arg) {
					let name = fs.basename(arg);
					if (held[name] != null) return fail("Duplicate entry");
					return (take(name, index(arg, "/") < 0) != null) || fail("Entry not found");
				},
				unload: function(name) {
					let had = held[name] != null;
					delete held[name];
					return had;
				},
				get: (p, s, o) => section(p, s)?.[o],
				get_all: (p, s) => (section(p, s) != null) ? { ...section(p, s), '.name': s } : null,
				set: function(p, s, o, v) {
					if (v == null) {
						let pkg = take(p, true);
						if (pkg == null) return fail("Entry not found");
						pkg[s] = { ...(pkg[s] ?? {}), '.type': o };
						return true;
					}
					let sec = section(p, s);
					if (sec == null) return null;
					sec[o] = v;
					return true;
				},
				delete: function(p, s, o) {
					let sec = section(p, s);
					if (sec == null) return null;
					if (o == null)
						delete held[p][s];
					else if (sec[o] == null)
						return fail("Entry not found");
					else
						delete sec[o];
					return true;
				},
				rename: function(p, s, n) {
					let sec = section(p, s);
					if (sec == null) return null;
					held[p][n] = sec;
					delete held[p][s];
					return true;
				},
				foreach: function(p, sec_type, fn) {
					let pkg = take(p, true);
					if (pkg == null) return fail("Entry not found");
					for (let name, sec in pkg)
						if ((sec_type == null || sec['.type'] == sec_type) && fn({ ...sec, '.name': name }) === false)
							break;
					return true;
				},
				commit: function(p) {
					if (held[p] == null) return fail("Entry not found");
					if (disk.commit_error != null) return fail(disk.commit_error);
					disk.files[p] = copy(held[p]);
					disk.commits = (disk.commits ?? 0) + 1;
					return true;
				},
				revert: function(p) {
					delete disk.staged[p];
					delete held[p];
					return true;
				},
				error: function() {
					let why = last;
					last = null;
					return why;
				},
			};
		},
	};
}

function seeded() {
	return {
		files: { fw: {
			d: { '.type': 'defaults', input: 'ACCEPT', forward: 'REJECT', extra: '1', spare: '1' },
			r1: { '.type': 'rule', name: 'one' },
			r2: { '.type': 'rule', name: 'two' },
		} },
		staged: { fw: { d: { input: 'DROP' } } },
	};
}

function connect_to(disk, opts) {
	return ubus.connect({ ubus: FAKE_UBUS, uci: fake_uci(disk), ...(opts ?? {}) });
}

function temp_dir() {
	let p = fs.popen("mktemp -d /tmp/uapi-bus-restore.XXXXXX");
	let dir = trim(p.read("all") ?? "");
	p.close();
	return dir;
}

function caught(fn) {
	try { fn(); } catch (e) { return e.message; }
	return null;
}

t.describe('bus.connect, changes that the shell staged and did not commit', () => {
	t.it('a read reports what the file holds', () => {
		let c = connect_to(seeded());
		t.assert_equal(c.uci_get('fw', 'd', 'input'), 'ACCEPT');
		t.assert_equal(c.uci_get('fw', 'd').input, 'ACCEPT');
	});

	t.it('a foreach reports what the file holds', () => {
		let seen = [];
		connect_to(seeded()).uci_foreach('fw', 'defaults', (s) => push(seen, s.input));
		t.assert_deep_equal(seen, [ 'ACCEPT' ]);
	});

	t.it('a commit stores the writes of the request and leaves the staged change staged', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		c.uci_commit('fw');
		t.assert_equal(disk.files.fw.d.input, 'ACCEPT');
		t.assert_equal(disk.files.fw.d.forward, 'ACCEPT');
		t.assert_deep_equal(disk.staged.fw, { d: { input: 'DROP' } });
	});

	t.it('a revert drops the writes of the request and keeps the staged change', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		c.uci_revert('fw');
		t.assert_equal(c.uci_get('fw', 'd', 'forward'), 'REJECT');
		t.assert_deep_equal(disk.staged.fw, { d: { input: 'DROP' } });
	});
});

t.describe('bus.connect, a package that does not load by its path', () => {
	t.it('answers null to a read and fails a write, where a load by name would read the override', () => {
		let disk = { files: {}, staged: {}, override: { ov: { s: { '.type': 'x', v: 'override' } } } };
		let c = connect_to(disk);
		let seen = [];
		t.assert_equal(c.uci_get('ov', 's', 'v'), null);
		t.assert_equal(c.uci_foreach('ov', null, (s) => push(seen, s)), null);
		t.assert_deep_equal(seen, []);
		t.assert_equal(caught(() => c.uci_set('ov', 's', 'v', 'mine')), "uci load ov: Entry not found");
	});

	t.it('is every name that uci does not load, such as the temp files of libuci and of the restore', () => {
		let section = { s: { '.type': 'zone', name: 'lan' } };
		let c = connect_to({ files: { '.fw.uci-AbC123': section, '.fw.uapi-restore': section }, staged: {} });
		for (let name in [ '.fw.uci-AbC123', '.fw.uapi-restore' ]) {
			let seen = [];
			t.assert_equal(c.uci_get(name, 's', 'name'), null, name);
			t.assert_equal(c.uci_foreach(name, null, (s) => push(seen, s)), null, name);
			t.assert_deep_equal(seen, [], name);
			t.assert_match(caught(() => c.uci_set(name, 's', 'name', 'x')), /^uci load /, name);
		}
	});
});

t.describe('bus.connect, the commit', () => {
	t.it('replays every kind of write over the file as another writer left it', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		c.uci_set('fw', 'd', 'extra', []);
		c.uci_delete('fw', 'd', 'spare');
		c.uci_create_section('fw', 'z', 'zone');
		c.uci_set('fw', 'z', 'name', 'lan');
		c.uci_rename('fw', 'r1', 'r_one');
		c.uci_delete('fw', 'r2');
		disk.files.fw.d.output = 'DROP';
		t.assert_equal(c.uci_commit('fw'), true);
		t.assert_deep_equal(disk.files.fw, {
			d: { '.type': 'defaults', input: 'ACCEPT', forward: 'ACCEPT', output: 'DROP' },
			z: { '.type': 'zone', name: 'lan' },
			r_one: { '.type': 'rule', name: 'one' },
		});
	});

	t.it('leaves the file alone when the request wrote nothing to the package', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_get('fw', 'd', 'input');
		disk.files.fw.d.output = 'DROP';
		t.assert_equal(c.uci_commit('fw'), false);
		t.assert_equal(disk.commits, null);
		t.assert_equal(disk.files.fw.d.output, 'DROP');
	});

	t.it('answers a conflict that names the package and writes nothing when a write no longer applies', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_set('fw', 'r2', 'name', 'deux');
		delete disk.files.fw.r2;
		t.assert_deep_equal(c.uci_commit('fw'), { conflict:
			"another writer changed the package fw during the request, and the writes of the request no longer apply to it: uci set fw: Entry not found" });
		t.assert_equal(disk.commits, null);
	});

	// The replay ran over a fresh copy of the file, so a failure part way left that copy holding
	// the writes before it, and a refused commit left all of them. The restore after a failed batch
	// then read the copy, and gave the kernel what uci did not store.
	t.it('drops the copy when the replay fails part way, so a read after it reads the file', () => {
		let disk = seeded();
		let c = connect_to(disk);
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		c.uci_set('fw', 'r2', 'name', 'deux');
		delete disk.files.fw.r2;
		t.assert_true(c.uci_commit('fw').conflict != null);
		t.assert_equal(c.uci_get('fw', 'd', 'forward'), 'REJECT');
		t.assert_equal(c.uci_commit('fw'), false);
	});

	t.it('drops the copy and names the package when the cursor refuses the commit', () => {
		let disk = { ...seeded(), commit_error: "No space left on device" };
		let c = connect_to(disk);
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		t.assert_equal(caught(() => c.uci_commit('fw')), "uci commit fw: No space left on device");
		t.assert_equal(c.uci_get('fw', 'd', 'forward'), 'REJECT');
		t.assert_equal(disk.commits, null);
	});
});

// A batch commits its packages in order and stops at the first that fails, before its reload and
// its kernel apply, so nothing reached a daemon or the kernel. The restore reloaded all the same, and
// its reconcile set every peer of the interface again, which reset their sessions, removed a peer
// that wg had set by hand, and read uci through the cursor, which still held the writes of the
// packages that the batch did not commit. So it gave the kernel an allowed IP that uci never stored.
t.describe('bus.connect, the restore after a batch whose commit fails', () => {
	let tx = require('transaction');
	const K = 'QDOrIy8Zr31CrRFTGiUoVO0Ib3qSChv5U6gCqjiDrB4=';
	let ran = [];
	let wg = t.load_with_fs({ ...fs, popen: function(cmd) {
		push(ran, cmd);
		return { read: () => "", close: () => 0 };
	} }, [ "wg" ]);
	const UP = { connect: () => ({ call: (o) => (o == "network.interface.wg0") ? { up: true } : null }),
	             error: () => null };
	let paths = { lock: "/tmp/uapi-test-bus-batch.lock", prefix: "/tmp/uapi-test-bus-batch-pkg." };

	function batch(pkgs, fn) {
		let disk = { files: {
			firewall: { r1: { '.type': 'rule', name: 'one' } },
			network: { wg0: { '.type': 'interface', proto: 'wireguard' },
			           lan: { '.type': 'interface', proto: 'static' },
			           p1: { '.type': 'wireguard_wg0', public_key: K, allowed_ips: [ '10.0.0.2/32' ],
			                 route_allowed_ips: '1' } },
		}, staged: {} };
		let dir = temp_dir();
		for (let pkg in pkgs) fs.writefile(dir + "/" + pkg, "");
		let conn = ubus.connect({ ubus: UP, uci: fake_uci(disk), config_dir: dir });
		let reloads = [];
		ran = [];
		let r = tx.multi_transaction(conn, {
			packages: pkgs, lock_path: paths.lock, pkg_lock_prefix: paths.prefix,
			reload_services: { firewall: [ "firewall" ], network: [ "network" ] },
			check_services: () => null, watch: () => null,
			reload: function(s) { push(reloads, s); return null; },
			wg_ops: [ { iface: 'wg0', action: 'set', public_key: K } ],
			wg_apply: () => null, wg_reconcile: wg.reconcile,
			fn: function(c) { fn(c, disk); return { ok: true, body: null }; },
		});
		system([ "rm", "-rf", dir ]);
		for (let f in [ paths.lock, ...map(pkgs, (p) => paths.prefix + p + ".lock") ]) fs.unlink(f);
		return { r, disk, ran: { reloads, commands: ran } };
	}
	const NOTHING = { reloads: [], commands: [] };

	t.it('the replay of an earlier package fails, and a later one holds its writes', () => {
		let b = batch([ "firewall", "network" ], function(c, disk) {
			c.uci_set('network', 'p1', 'allowed_ips', [ '0.0.0.0/0' ]);
			c.uci_set('firewall', 'r1', 'name', 'x');
			delete disk.files.firewall.r1;
		});
		t.assert_equal(b.r.kind, "conflict");
		t.assert_deep_equal(b.ran, NOTHING);
	});

	// Its file changed and was put back, and no daemon read it in between, because the reload of
	// every package comes after the last commit.
	t.it('a later package fails after an earlier one committed', () => {
		let b = batch([ "firewall", "network" ], function(c, disk) {
			c.uci_set('firewall', 'r1', 'name', 'x');
			c.uci_set('network', 'p1', 'allowed_ips', [ '0.0.0.0/0' ]);
			c.uci_set('network', 'lan', 'mtu', '1400');
			delete disk.files.network.lan;
		});
		t.assert_equal(b.disk.commits, 1);
		t.assert_equal(b.r.kind, "conflict");
		t.assert_deep_equal(b.ran, NOTHING);
	});

	t.it('the replay of the package fails part way', () => {
		let b = batch([ "network" ], function(c, disk) {
			c.uci_set('network', 'p1', 'allowed_ips', [ '0.0.0.0/0' ]);
			c.uci_set('network', 'lan', 'mtu', '1400');
			delete disk.files.network.lan;
		});
		t.assert_equal(b.r.kind, "conflict");
		t.assert_deep_equal(b.ran, NOTHING);
	});

	t.it('a full overlay refuses the commit of a batch that only writes the peer', () => {
		let b = batch([ "network" ], function(c, disk) {
			c.uci_set('network', 'p1', 'allowed_ips', [ '0.0.0.0/0' ]);
			disk.commit_error = "No space left on device";
		});
		t.assert_equal(b.r.kind, "reload_failed_restored");
		t.assert_deep_equal(b.ran, NOTHING);
	});

	// The commit replays the writes over a commit of another writer, and fails when one no longer
	// applies. A batch answered reload_failed_restored for it, which says that a daemon refused the
	// config.
	t.it('a replay that no longer applies answers conflict', () => {
		let b = batch([ "firewall", "network" ], function(c, disk) {
			c.uci_set('firewall', 'r1', 'name', 'x');
			delete disk.files.firewall.r1;
		});
		t.assert_equal(b.r.kind, "conflict");
		t.assert_match(b.r.message, /^another writer changed the package firewall during the request, .*: uci set firewall: Entry not found\. Nothing was written\. A retry reads the new state\.$/);
	});
});

t.describe('bus.connect, the restore of a snapshot', () => {
	const BEFORE = "config defaults 'd'\n\toption forward 'ACCEPT'\n";
	const SNAPSHOT = "config defaults 'd'\n\toption forward 'REJECT'\n";

	function restore_with(fs_mod) {
		let dir = temp_dir();
		fs.writefile(dir + "/fw", BEFORE);
		fs.chmod(dir + "/fw", 0o640);
		let c = connect_to({ files: {}, staged: {} }, { config_dir: dir, fs: fs_mod ?? fs });
		let replaced = null;
		let err = caught(() => { replaced = c.uci_import('fw', SNAPSHOT, BEFORE); });
		let out = { dir, err, replaced, content: fs.readfile(dir + "/fw"), mode: fs.stat(dir + "/fw").mode,
		            files: fs.lsdir(dir) };
		system([ "rm", "-rf", dir ]);
		return out;
	}

	t.it('replaces the file, keeps its mode and leaves no temp file', () => {
		let r = restore_with(null);
		t.assert_deep_equal([ r.err, r.replaced ], [ null, true ]);
		t.assert_equal(r.content, SNAPSHOT);
		t.assert_equal(r.mode, 0o640);
		t.assert_deep_equal(r.files, [ "fw" ]);
	});

	t.it('holds the flock that libuci takes on the package across the rename', () => {
		let free_during = "no rename";
		let r = restore_with({ ...fs, rename: function(from, to) {
			let probe = fs.open(to, "r");
			free_during = probe.lock("sn");
			probe.close();
			return fs.rename(from, to);
		} });
		t.assert_equal(r.content, SNAPSHOT);
		t.assert_equal(free_during, null);
	});

	t.it('gives up on a lock that another process holds, naming the file and leaving it whole', () => {
		let dir = temp_dir();
		fs.writefile(dir + "/fw", BEFORE);
		let holder = fs.open(dir + "/fw", "r");
		holder.lock("x");
		let c = connect_to({ files: {}, staged: {} }, { config_dir: dir, lock_wait_ms: 100 });
		let err = caught(() => c.uci_import('fw', SNAPSHOT, BEFORE));
		holder.lock("u");
		holder.close();
		let content = fs.readfile(dir + "/fw"), files = fs.lsdir(dir);
		system([ "rm", "-rf", dir ]);
		t.assert_equal(err, sprintf("restore of %s/fw: another process held its lock for 100 ms", dir));
		t.assert_equal(content, BEFORE);
		t.assert_deep_equal(files, [ "fw" ]);
	});

	t.it('replaces the target of a symlinked package and keeps the link', () => {
		let dir = temp_dir();
		fs.mkdir(dir + "/real");
		fs.writefile(dir + "/real/fw", BEFORE);
		fs.symlink(dir + "/real/fw", dir + "/fw");
		let c = connect_to({ files: {}, staged: {} }, { config_dir: dir });
		let err = caught(() => c.uci_import('fw', SNAPSHOT, BEFORE));
		let link = fs.lstat(dir + "/fw").type, content = fs.readfile(dir + "/real/fw"), files = fs.lsdir(dir + "/real");
		system([ "rm", "-rf", dir ]);
		t.assert_equal(err, null);
		t.assert_equal(link, "link");
		t.assert_equal(content, SNAPSHOT);
		t.assert_deep_equal(files, [ "fw" ]);
	});

	// A full overlay takes part of the buffer, and the failure reaches only the fclose that
	// ucode's close() does not report.
	t.it('fails naming the file and leaves it whole when the filesystem cannot hold the snapshot', () => {
		let r = restore_with({ ...fs, open: function(path, mode, perm) {
			let f = fs.open(path, mode, perm);
			if (f == null || substr(mode, 0, 1) != "w") return f;
			return { write: (s) => { f.write(substr(s, 0, 10)); return length(s); },
			         close: () => f.close() };
		} });
		t.assert_match(r.err, regexp("^restore of " + r.dir + "/fw: cannot write "));
		t.assert_equal(r.content, BEFORE);
		t.assert_deep_equal(r.files, [ "fw" ]);
	});

	t.it('fails naming the file and leaves it whole when the mode cannot be set', () => {
		let r = restore_with({ ...fs, chmod: () => null });
		t.assert_match(r.err, regexp("^restore of " + r.dir + "/fw: cannot set the mode of "));
		t.assert_equal(r.content, BEFORE);
		t.assert_deep_equal(r.files, [ "fw" ]);
	});

	t.it('fails naming the file and leaves it whole when the rename fails', () => {
		let r = restore_with({ ...fs, rename: () => null });
		t.assert_match(r.err, regexp("^restore of " + r.dir + "/fw: cannot rename "));
		t.assert_equal(r.content, BEFORE);
		t.assert_deep_equal(r.files, [ "fw" ]);
	});

	t.it('fails naming the file when it cannot read it under the lock, and leaves it whole', () => {
		let r = restore_with({ ...fs, readfile: (path) => (index(path, ".uapi-restore") < 0) ? null : fs.readfile(path) });
		t.assert_match(r.err, regexp("^restore of " + r.dir + "/fw: cannot read it"));
		t.assert_equal(r.content, BEFORE);
		t.assert_deep_equal(r.files, [ "fw" ]);
	});

	// An empty string is also what an empty package exports, so it read as a commit by another writer.
	t.it('exports null for a file that it cannot open', () => {
		let c = connect_to({ files: {}, staged: {} }, { config_dir: "/nonexistent" });
		t.assert_equal(c.uci_export('fw'), null);
	});

	t.it('fails naming the file when the package is gone', () => {
		let c = connect_to({ files: {}, staged: {} }, { config_dir: "/nonexistent" });
		t.assert_equal(caught(() => c.uci_import('fw', SNAPSHOT, BEFORE)), "restore of /nonexistent/fw: cannot open it");
	});

	t.it('discards the writes of the request, so the commit that follows has nothing to apply', () => {
		let disk = seeded();
		let dir = temp_dir();
		fs.writefile(dir + "/fw", BEFORE);
		let c = connect_to(disk, { config_dir: dir });
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		c.uci_import('fw', SNAPSHOT, BEFORE);
		let committed = c.uci_commit('fw');
		system([ "rm", "-rf", dir ]);
		t.assert_equal(committed, false);
		t.assert_equal(disk.files.fw.d.forward, 'REJECT');
	});

	// LuCI or a shell committed to the package during the reload, into the file that the request
	// committed, and the snapshot written back undid that commit too.
	t.it('leaves a file that no longer holds what the request committed, and drops the writes', () => {
		let disk = seeded();
		let dir = temp_dir();
		fs.writefile(dir + "/fw", BEFORE + "\toption input 'DROP'\n");
		let c = connect_to(disk, { config_dir: dir });
		c.uci_set('fw', 'd', 'forward', 'ACCEPT');
		let replaced = c.uci_import('fw', SNAPSHOT, BEFORE);
		let committed = c.uci_commit('fw'), content = fs.readfile(dir + "/fw"), files = fs.lsdir(dir);
		system([ "rm", "-rf", dir ]);
		t.assert_equal(replaced, false);
		t.assert_equal(content, BEFORE + "\toption input 'DROP'\n");
		t.assert_deep_equal(files, [ "fw" ]);
		t.assert_equal(committed, false);
	});
});

// The bus commits only a package that the request wrote, and a write of the value that uci holds
// still counts. A PATCH that names nothing wrote each stored secret again, because the read masks
// it, so on any section with one the commit rewrote the package and dropped its comments. On the
// goto rule nr3 it deleted the `action` that toUci clears and the rule does not hold. A PUT set
// every option that toUci emits, so a PUT of the read rewrote the package too.
t.describe('bus.connect, a write that changes nothing commits nothing', () => {
	let handler = require('handler');
	let fx = require('resource_fixtures');
	let ph = require('property_harness');
	let reloaded = [], kernel_ops = [];
	let tx = { acquire: () => ({}), release: () => null, check_services: () => null, watch: () => null,
	           reload: function(s) { push(reloaded, ...s); return null; },
	           wg_apply: function(c, ops, applied) {
	               push(kernel_ops, ...ops);
	               for (let o in ops) if (index(applied, o.iface) < 0) push(applied, o.iface);
	               return null;
	           },
	           wg_reconcile: () => null };
	function run(c, fn) {
		let files = fx.world();
		files[c.pkg] = { ...(files[c.pkg] ?? {}), [c.id]: { ...c.section } };
		let disk = { files, staged: {} };
		let dir = temp_dir();
		for (let pkg in files) fs.writefile(dir + "/" + pkg, "");
		let conn = connect_to(disk, { config_dir: dir });
		let mod = loadfile('src/resources/' + c.file)();
		reloaded = [];
		kernel_ops = [];
		let r = fn(c.singleton ? handler.make_singleton(mod, { tx }) : handler.make(mod, { tx }), conn, disk);
		system([ "rm", "-rf", dir ]);
		return { r, disk };
	}
	function patch(c, body, ctx) {
		ctx = { request_id: "01hx0000000000000000000000", ...(ctx ?? {}) };
		return run(c, (h, conn) => c.singleton ? h.patch(conn, ctx, body) : h.patch(conn, ctx, c.id, body));
	}
	// A singleton has no PUT, and the PATCH of its read is its round trip.
	function write_read(h, conn, c, ctx) {
		ctx ??= { request_id: "01hx0000000000000000000000" };
		let read = c.singleton ? h.get(conn, ctx) : h.get_one(conn, ctx, c.id);
		let body = { ...read.body };
		delete body.runtime;
		return c.singleton ? h.patch(conn, ctx, body) : h.replace(conn, ctx, c.id, body);
	}
	// It reloaded the daemon anyway, and on a WireGuard peer without an endpoint the kernel apply
	// removed the peer and set it again, which resets its session. The headers said that both ran.
	function assert_noop(w) {
		t.assert_equal(w.r.status, 200, w.r.body);
		t.assert_equal(w.disk.commits, null);
		t.assert_deep_equal(reloaded, []);
		t.assert_deep_equal(kernel_ops, []);
		t.assert_deep_equal(map([ "X-Reload-Status", "X-Reload-Services", "X-Kernel-Status", "X-Kernel-Applied" ],
		                        (h) => w.r.headers[h]),
		                    [ "no_reload", null, "no_kernel", null ]);
	}
	for (let id in [ "wg0", "p1", "w1", "vpn0", "nr3", "defaults" ]) {
		let c = filter(fx.CASES, (x) => x.id == id)[0];
		t.it(sprintf("%s/%s", c.file, id), () => assert_noop(patch(c, {})));
	}
	t.it('a JSON Patch that only tests a value', () => {
		let c = filter(fx.CASES, (x) => x.id == "p1")[0];
		assert_noop(patch(c, [ { op: "test", path: "/public_key", value: fx.WG_PUB } ], { json_patch: true }));
	});

	// The seeds that store values validate_new() refuses: v4 (#308) answers 422 for a write of
	// their read, with these errors, instead of committing nothing.
	const STORED_ERRORS = {
		"network.rules.uc/nr5": [ "tos not_in_enum", "sport out_of_range" ],
	};
	// A PUT stores some reads in another form, such as a default that the seed does not hold, a list
	// that uci holds as an option, a number in hex or a legacy option name, so the PUT of the read
	// after it is the one that must commit nothing. A first one that leaves uci as it was commits
	// nothing either.
	for (let c in fx.CASES)
		t.it(sprintf("a %s of the read of %s, and of the read after it", c.singleton ? "PATCH" : "PUT", c.file + "/" + c.id), () => {
			let w = run(c, function(h, conn, disk) {
				let seed = json(sprintf("%J", disk.files));
				let first = write_read(h, conn, c);
				if (first.status == 422) {
					// v4 (#308): LuCI's model, the seed stores values that validate_new()
					// refuses, so the write of the read answers 422 naming them all.
					t.assert_equal(first.body.code, "validation_failed");
					t.assert_deep_equal(sort(map(first.body.errors, (e) => e.field + " " + e.code)),
					                    sort(STORED_ERRORS[c.file + "/" + c.id] ?? []), sprintf("%J", first.body));
					return first;
				}
				t.assert_equal(first.status, 200, first.body);
				if (ph.json_eq(disk.files, seed)) t.assert_equal(disk.commits, null);
				disk.commits = null;
				reloaded = [];
				kernel_ops = [];
				return write_read(h, conn, c);
			});
			if (w.r.status == 422) {
				t.assert_equal(w.disk.commits, null);
				t.assert_deep_equal(reloaded, []);
				t.assert_deep_equal(kernel_ops, []);
			} else assert_noop(w);
		});

	// LuCI's flags store nothing for their default, and a POST stores no field that it leaves out.
	// A PUT of the read wrote the default that the read fills in for such an option, `enabled '1'`
	// on a rule, `disabled '0'` and `route_allowed_ips '0'` on a peer, so it reloaded the daemon and
	// set the peer again.
	t.it('a PUT of the read of a peer that LuCI wrote without its defaults', () => {
		let c = { file: "network.wireguard_peers.uc", id: "luci1", pkg: "network",
		          section: { '.type': 'wireguard_wg0', public_key: fx.WG_PUB, allowed_ips: [ '10.9.0.7/32' ],
		                     endpoint_host: '198.51.100.7', endpoint_port: '51820', persistent_keepalive: '25' } };
		assert_noop(run(c, (h, conn) => write_read(h, conn, c)));
	});
	t.it('a PUT of the read of a rule that a POST created', () => {
		let c = filter(fx.CASES, (x) => x.id == "r1")[0];
		assert_noop(run(c, function(h, conn, disk) {
			let created = h.create(conn, { request_id: "01hx0000000000000000000000" },
			                       { name: "posted", target: "ACCEPT", match: { src_zone: "lan", proto: [ "tcp" ], dest_port: [ "5657" ] } });
			t.assert_equal(created.status, 200, created.body);
			t.assert_equal(disk.commits, 1);
			disk.commits = null;
			reloaded = [];
			return write_read(h, conn, { ...c, id: created.body.id });
		}));
	});

	// A batch commits a package only when one of its operations wrote to it.
	t.it('a batch that PUTs the read of a peer and of a rule', () => {
		let cases = map([ "p1", "r1" ], (id) => filter(fx.CASES, (x) => x.id == id)[0]);
		let files = fx.world();
		for (let c in cases) files[c.pkg][c.id] = { ...c.section };
		let disk = { files, staged: {} };
		let dir = temp_dir();
		for (let pkg in files) fs.writefile(dir + "/" + pkg, "");
		let paths = { lock: "/tmp/uapi-test-bus-noop.lock", prefix: "/tmp/uapi-test-bus-noop-pkg." };
		let bare = map(cases, (c) => handler.make(loadfile('src/resources/' + c.file)(), { tx: { bare: true } }));
		let sink = [];
		reloaded = [];
		kernel_ops = [];
		let r = require('transaction').multi_transaction(connect_to(disk, { config_dir: dir }), {
			...tx, packages: [ "firewall", "network" ], reload_services: { firewall: [ "firewall" ], network: [ "network" ] },
			lock_path: paths.lock, pkg_lock_prefix: paths.prefix, wg_ops: sink,
			fn: function(c) {
				for (let i = 0; i < length(cases); i++) {
					let w = write_read(bare[i], c, cases[i], { request_id: "01hx0000000000000000000000." + i, kernel_sink: sink });
					if (w.status != 200) return { ok: false, kind: "batch_aborted", body: w.body };
				}
				return { ok: true };
			},
		});
		system([ "rm", "-rf", dir ]);
		for (let f in [ paths.lock, paths.prefix + "firewall.lock", paths.prefix + "network.lock" ]) fs.unlink(f);
		t.assert_equal(r.ok, true, r);
		t.assert_equal(disk.commits, null);
		t.assert_deep_equal(reloaded, []);
		t.assert_deep_equal(sink, []);
		t.assert_deep_equal([ r.reload_status, r.reload_services, r.kernel_status, r.kernel_applied ],
		                    [ "no_reload", [], "no_kernel", [] ]);
	});

	let peer = (psk) => ({ file: "network.wireguard_peers.uc", id: "p9", pkg: "network",
	                       section: { '.type': 'wireguard_wg0', public_key: fx.WG_PUB, allowed_ips: [ '10.9.0.9/32' ],
	                                  preshared_key: psk } });
	const PSK2 = 'cHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHNrcHM=';
	t.it('a PATCH that sends the stored preshared key of an enabled peer', () => {
		assert_noop(patch(peer(fx.WG_KEY), { preshared_key: fx.WG_KEY }));
	});
	t.it('a PATCH that changes only the preshared key still reloads and applies it', () => {
		let w = patch(peer(fx.WG_KEY), { preshared_key: PSK2 });
		t.assert_equal(w.r.status, 200, w.r.body);
		t.assert_equal(w.disk.files.network.p9.preshared_key, PSK2);
		t.assert_deep_equal(reloaded, [ "network" ]);
		t.assert_deep_equal(map(kernel_ops, (o) => [ o.action, o.preshared_key ]), [ [ "set", PSK2 ] ]);
		t.assert_deep_equal(map([ "X-Reload-Status", "X-Reload-Services", "X-Kernel-Status", "X-Kernel-Applied" ],
		                        (h) => w.r.headers[h]),
		                    [ "ok", "network", "ok", "wg0" ]);
	});
});

// The commit replays the writes over a commit of another writer, and fails when one no longer
// applies. A single write answered 500 for it from the catch-all of main.uc. A write that changes
// nothing has nothing to replay, and answered 200 with the section that the other writer deleted.
t.describe('bus.connect, a write whose replay no longer applies', () => {
	let handler = require('handler');
	let fx = require('resource_fixtures');
	let ctx = { request_id: "01hx0000000000000000000000" };
	function racing(write) {
		let disk = { files: { network: { ...fx.world().network,
			p1: { '.type': 'wireguard_wg0', public_key: fx.WG_PUB, allowed_ips: [ '10.9.0.2/32' ] } } }, staged: {} };
		let dir = temp_dir();
		fs.writefile(dir + "/network", "");
		let conn = connect_to(disk, { config_dir: dir });
		let commit = conn.uci_commit;
		conn.uci_commit = function(pkg) {
			delete disk.files.network.p1;
			return commit(pkg);
		};
		let ran = [];
		let h = handler.make(loadfile('src/resources/network.wireguard_peers.uc')(), { tx: {
			acquire: () => ({}), release: () => null, check_services: () => null, watch: () => null,
			reload: function(s) { push(ran, ...s); return null; },
			wg_apply: function(c, ops) { push(ran, ...ops); return null; }, wg_reconcile: () => null,
		} });
		let r = null;
		try { r = write(h, conn); }
		catch (e) { r = { status: e.message }; }
		system([ "rm", "-rf", dir ]);
		t.assert_equal(r.status, 409);
		t.assert_equal(r.body.code, "conflict");
		t.assert_match(r.body.message, /^another writer changed the package network during the request, .* A retry reads the new state\.$/);
		t.assert_equal(disk.commits, null);
		t.assert_deep_equal(ran, []);
	}

	t.it('answers 409 conflict, writes nothing and reloads nothing', () => {
		racing((h, conn) => h.patch(conn, ctx, "p1", { allowed_ips: [ '10.9.0.3/32' ] }));
	});

	t.it('answers 409 conflict to a PUT of the read and to a PATCH that names nothing', () => {
		racing(function(h, conn) {
			let read = h.get_one(conn, ctx, "p1").body;
			delete read.runtime;
			return h.replace(conn, ctx, "p1", read);
		});
		racing((h, conn) => h.patch(conn, ctx, "p1", {}));
	});
});

// A raw write reports whether it reloaded, and one that changes nothing reloads nothing.
t.describe('bus.connect, the reload fields of a raw write', () => {
	let real = require('transaction');
	let reloaded = [];
	global.modules.transaction = { ...real, transaction: (conn, p) => real.transaction(conn, { ...p,
		acquire: () => ({}), release: () => null, check_services: () => null, watch: () => null,
		reload: function(s) { push(reloaded, ...s); return null; } }) };
	let raw = loadfile('src/raw.uc')();
	global.modules.transaction = real;

	function write(verb, body) {
		let disk = { files: { firewall: { r1: { '.type': 'rule', name: 'one', enabled: '0', proto: [ 'tcp', 'udp' ] } } },
		             staged: {} };
		let dir = temp_dir();
		fs.writefile(dir + "/firewall", "");
		reloaded = [];
		let r = raw[verb](connect_to(disk, { config_dir: dir }), { request_id: "01hx0000000000000000000000" },
		                  [ "*:rw" ], "firewall", "r1", body);
		system([ "rm", "-rf", dir ]);
		return { ...r, commits: disk.commits };
	}

	t.it('a PATCH that changes nothing says that no daemon was reloaded', () => {
		let r = write("patch", {});
		t.assert_equal(r.status, 200, r.body);
		t.assert_deep_equal(reloaded, []);
		t.assert_deep_equal([ r.body.reloaded, r.body.reload_services, r.body.reload_note ],
		                    [ false, [], "the write changed nothing, so no daemon was reloaded" ]);
	});

	t.it('a PATCH that writes names the services that it reloaded', () => {
		let r = write("patch", { name: "two" });
		t.assert_equal(r.status, 200, r.body);
		t.assert_deep_equal(reloaded, [ "firewall" ]);
		t.assert_deep_equal([ r.body.reloaded, r.body.reload_services, r.body.reload_note ],
		                    [ true, [ "firewall" ], null ]);
	});

	// Each set counted as a write, so a PUT of the read committed and reloaded. uci stores a boolean
	// as 1 or 0 and a number as its text, so those are what it holds too.
	t.it('a PUT or a PATCH of what uci holds commits nothing and says that no daemon was reloaded', () => {
		let read = { id: "r1", ".type": "rule", name: "one", enabled: "0", proto: [ "tcp", "udp" ], managed: true };
		for (let w in [ [ "replace", read ], [ "replace", { ...read, enabled: false } ], [ "patch", read ], [ "patch", { name: "one" } ] ]) {
			let r = write(...w);
			t.assert_equal(r.status, 200, r.body);
			t.assert_equal(r.commits, null, w);
			t.assert_deep_equal(reloaded, []);
			t.assert_deep_equal([ r.body.reloaded, r.body.reload_note ],
			                    [ false, "the write changed nothing, so no daemon was reloaded" ]);
		}
	});

	t.it('a PUT or a PATCH of what uci holds answers 409 when another writer deleted the section during the request', () => {
		for (let verb in [ "replace", "patch" ]) {
			let disk = { files: { firewall: { r1: { '.type': 'rule', name: 'one' } } }, staged: {} };
			let dir = temp_dir();
			fs.writefile(dir + "/firewall", "");
			let conn = connect_to(disk, { config_dir: dir });
			let commit = conn.uci_commit;
			conn.uci_commit = function(pkg) {
				delete disk.files.firewall.r1;
				return commit(pkg);
			};
			reloaded = [];
			let r = raw[verb](conn, { request_id: "01hx0000000000000000000000" }, [ "*:rw" ], "firewall", "r1", { name: "one" });
			system([ "rm", "-rf", dir ]);
			t.assert_equal(r.status, 409, verb);
			t.assert_equal(r.body.code, "conflict");
			t.assert_deep_equal(reloaded, []);
		}
	});

	t.it('a PUT that changes one option, or turns a list into an option, commits and reloads', () => {
		for (let body in [ { name: "one", enabled: true, proto: [ "tcp", "udp" ] }, { name: "one", enabled: 0, proto: "tcp udp" } ]) {
			let r = write("replace", body);
			t.assert_equal(r.status, 200, r.body);
			t.assert_equal(r.commits, 1, body);
			t.assert_deep_equal(reloaded, [ "firewall" ]);
		}
	});
});

t.describe('bus.connect daemon_feature', () => {
	t.it('answers null for a daemon that is not installed, and no WEP', () => {
		let conn = connect_to({ files: {}, staged: {} });
		t.assert_equal(conn.daemon_feature('uapi-no-such-daemon', 'eap'), null);
		t.assert_equal(conn.wep_support('uapi-no-such-daemon'), false);
	});
	t.it('answers from the exit code of the probe', () => {
		let conn = connect_to({ files: {}, staged: {} });
		t.assert_equal(conn.daemon_feature('../../bin/true', 'eap'), true);
		t.assert_equal(conn.daemon_feature('../../bin/false', 'eap'), false);
	});
});
