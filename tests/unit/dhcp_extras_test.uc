let t = require('harness');
let ubus = require('bus');
let handler = require('handler');
let servers = loadfile('src/resources/dhcp.servers.uc')();
let dnsmasq = loadfile('src/resources/dhcp.dnsmasq.uc')();
let odhcpd = loadfile('src/resources/dhcp.odhcpd.uc')();
let hosts = loadfile('src/resources/dhcp.hosts.uc')();

function full_validate(r, body, conn) {
	let out = [];
	for (let e in handler.check_schema_types(handler.request_properties(r.schema_properties), body)) push(out, e);
	for (let e in r.validate(body, conn)) push(out, e);
	return out;
}

t.describe('dhcp.servers contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(servers.package, "dhcp");
		t.assert_equal(servers.type, "dhcp");
		t.assert_equal(servers.reload, null);
		t.assert_deep_equal(servers.reload_if_running, ["dnsmasq", "odhcpd", "unbound"]);
	});
});

// procd reloads dnsmasq, odhcpd and unbound on a LuCI save of dhcp only while they run, and a
// commit through libuci fires none of their triggers. A PATCH of ra answered 200 while odhcpd kept
// its old config, the reload of dnsmasq.init started a dnsmasq that the operator stopped, and a
// write on a router without dnsmasq answered 503.
t.describe('a dhcp write reloads each daemon that reads it while procd runs it', () => {
	let ctx = { request_id: "01hx0000000000000000000000" };
	const WRITES = {
		servers: [ "dnsmasq,odhcpd,unbound", (c, tx) => handler.make(servers, { tx }).patch(c, ctx, 'lan', { ra: 'server' }) ],
		hosts: [ "dnsmasq,odhcpd,unbound", (c, tx) => handler.make(hosts, { tx }).patch(c, ctx, 'printer', { name: 'printer2' }) ],
		dnsmasq: [ "dnsmasq,unbound", (c, tx) => handler.make_singleton(dnsmasq, { tx }).patch(c, ctx, { domain: 'home.arpa' }) ],
		odhcpd: [ "odhcpd,dnsmasq,unbound", (c, tx) => handler.make_singleton(odhcpd, { tx }).patch(c, ctx, { maindhcp: true }) ],
	};
	function write(name, missing, stopped, watch) {
		let ran = [];
		let tx = { acquire: () => ({}), release: () => null, watch: watch ?? (() => null),
		           reload: (s) => { push(ran, ...s); return null; },
		           check_services: (s) => (length(filter(s, (svc) => index(missing, svc) >= 0)) > 0)
		                                  ? "init script not found" : null };
		let c = ubus.stub({ uci: { dhcp: {
			lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', ra: 'disabled' },
			printer: { '.type': 'host', '.anonymous': false, name: 'printer', mac: 'aa:bb:cc:dd:ee:ff', ip: '192.168.1.50' },
			main: { '.type': 'dnsmasq', '.anonymous': false, domain: 'lan' },
			odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0' },
		} } });
		c.set_ubus_response("service", "list", (stopped == null) ? { _error: "ubus call service.list: Request timed out" }
		                                       : (a) => (index(stopped, a.name) >= 0) ? {}
		                                                  : { [a.name]: { instances: { [a.name]: { running: true, pid: 10 } },
		                                                                  triggers: [ [ "config.change", [ "if", [ "eq", "package", "dhcp" ], [ "run_script", "/etc/init.d/" + a.name, "reload" ] ], 1000 ] ] } });
		let r = WRITES[name][1](c, tx);
		return { status: r.status, header: r.headers["X-Reload-Services"], ran: join(",", ran),
		         reload: r.headers["X-Reload-Status"] };
	}
	let without = (list, svc) => join(",", filter(split(list, ","), (s) => s != svc));

	t.it('reloads and names each one that procd runs', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], []), { status: 200, header: w[0], ran: w[0], reload: "ok" }, name);
	});

	t.it('does not reload a stopped dnsmasq, which the reload of dnsmasq.init would start', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], [ "dnsmasq" ]),
			                    { status: 200, header: without(w[0], "dnsmasq"), ran: without(w[0], "dnsmasq"), reload: "ok" }, name);
	});

	t.it('skips a stopped unbound or odhcpd the same way', () => {
		for (let svc in [ "unbound", "odhcpd" ])
			for (let name, w in WRITES)
				t.assert_deep_equal(write(name, [], [ svc ]),
				                    { status: 200, header: without(w[0], svc), ran: without(w[0], svc), reload: "ok" }, name);
	});

	t.it('answers 200 on a router without dnsmasq or without odhcpd, where it answered 503', () => {
		for (let svc in [ "dnsmasq", "odhcpd" ])
			for (let name, w in WRITES)
				t.assert_deep_equal(write(name, [ svc ], []),
				                    { status: 200, header: without(w[0], svc), ran: without(w[0], svc), reload: "ok" }, name);
	});

	t.it('reloads nothing when none of them runs, and says so', () => {
		for (let name in WRITES)
			t.assert_deep_equal(write(name, [], [ "dnsmasq", "odhcpd", "unbound" ]),
			                    { status: 200, header: null, ran: "", reload: "no_reload" }, name);
	});

	// A ubus call that fails or times out tells nothing about the daemons, and skipping them answered
	// 2xx with no_reload while each kept its old config.
	t.it('reloads each of them when the service list call fails', () => {
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], null), { status: 200, header: w[0], ran: w[0], reload: "ok" }, name);
	});

	t.it('answers unverified when the dnsmasq check does not finish, and keeps the write', () => {
		let unfinished = () => () => ({ unverified: "dnsmasq --test did not finish on its config main" });
		for (let name, w in WRITES)
			t.assert_deep_equal(write(name, [], [], unfinished), { status: 200, header: w[0], ran: w[0], reload: "unverified" }, name);
	});
});

t.describe('dhcp.servers.validate', () => {
	t.it('rejects missing interface', () => {
		let errs = servers.validate({ start: 100, limit: 50 }, null);
		t.assert_equal(errs[0].field, "interface");
		t.assert_equal(errs[0].code, "required");
	});
	t.it('rejects bad leasetime', () => {
		let errs = full_validate(servers, { interface: 'lan', leasetime: 'forever' }, null);
		let le = filter(errs, function(e) { return e.field == "leasetime"; });
		t.assert_equal(le[0].code, "invalid_format");
	});
	t.it('rejects bad ra enum', () => {
		let errs = servers.validate({ interface: 'lan', ra: 'bogus' }, null);
		let re = filter(errs, function(e) { return e.field == "ra"; });
		t.assert_equal(re[0].code, "not_in_enum");
	});
	t.it('accepts dangling interface refs (stock OpenWrt ships dhcp.wan against absent network.wan on x86)', () => {
		let conn = ubus.stub({ uci: { network: {
			lan: { '.type': 'interface' },
		} } });
		let errs = servers.validate({ interface: 'wan' }, conn);
		let ie = filter(errs, function(e) { return e.field == "interface"; });
		t.assert_equal(length(ie), 0);
	});
});

t.describe('dhcp.dnsmasq contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(dnsmasq.package, "dhcp");
		t.assert_equal(dnsmasq.type, "dnsmasq");
		t.assert_equal(dnsmasq.reload, null);
		t.assert_deep_equal(dnsmasq.reload_if_running, ["dnsmasq", "unbound"]);
	});
});

t.describe('dhcp.dnsmasq.fromUci', () => {
	t.it('normalizes booleans + surfaces server/address lists', () => {
		let r = dnsmasq.fromUci({
			'.name': 'cfg01', '.type': 'dnsmasq',
			noresolv: '1', server: ['127.0.0.1#5353'],
			address: ['/int.example/192.168.1.1'],
		});
		t.assert_true(r.noresolv);
		t.assert_deep_equal(r.server, ['127.0.0.1#5353']);
		t.assert_deep_equal(r.address, ['/int.example/192.168.1.1']);
	});
});

// dnsmasq.init passes server and address with config_list_foreach, which reads only the entries of
// a list, so dnsmasq gets nothing from an option.
t.describe('dhcp.dnsmasq server and address', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make_singleton(dnsmasq, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: { dhcp: { main: { '.type': 'dnsmasq', '.anonymous': false, ...opts } } } });
	let two = (o) => [ o.server, o.address ];

	t.it('reads an option as null and a list as its entries', () => {
		t.assert_deep_equal(two(h.get(stored({ server: '192.0.2.53', address: '/x.lan/192.0.2.1' }), ctx).body), [ null, null ]);
		t.assert_deep_equal(two(h.get(stored({ server: [ '192.0.2.53' ], address: [ '/x.lan/192.0.2.1' ] }), ctx).body),
		                    [ [ '192.0.2.53' ], [ '/x.lan/192.0.2.1' ] ]);
	});

	t.it('a PATCH of the read keeps the option, and a PATCH of a list stores the list in its place', () => {
		let c = stored({ server: '192.0.2.53', address: '/x.lan/192.0.2.1' });
		let body = h.get(c, ctx).body;
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.patch(c, ctx, body).status, 200);
		t.assert_deep_equal(two(c._state.uci.dhcp.main), [ '192.0.2.53', '/x.lan/192.0.2.1' ]);
		t.assert_equal(h.patch(c, ctx, { server: [ '192.0.2.54' ] }).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.main.server, [ '192.0.2.54' ]);
	});
});

t.describe('dhcp.dnsmasq.validate', () => {
	t.it('rejects port out of range', () => {
		let errs = full_validate(dnsmasq, { port: 99999 }, null);
		let pe = filter(errs, function(e) { return e.field == "port"; });
		t.assert_equal(pe[0].code, "out_of_range");
	});
	t.it('accepts a minimal recursive setup', () => {
		let errs = dnsmasq.validate({
			domain: 'home.arpa', local: '/home.arpa/',
			noresolv: true, server: ['127.0.0.1#5353'],
		});
		t.assert_equal(length(errs), 0);
	});
});

t.describe('dhcp.dnsmasq DNS options', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make_singleton(dnsmasq, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: { dhcp: { main: { '.type': 'dnsmasq', '.anonymous': false, ...opts } } } });
	// /etc/config/dhcp of the dnsmasq package.
	const STOCK = {
		domainneeded: '1', boguspriv: '1', filterwin2k: '0', localise_queries: '1', rebind_protection: '1',
		rebind_localhost: '1', local: '/lan/', domain: 'lan', expandhosts: '1', nonegcache: '0', cachesize: '1000',
		authoritative: '1', readethers: '1', leasefile: '/tmp/dhcp.leases',
		resolvfile: '/tmp/resolv.conf.d/resolv.conf.auto', nonwildcard: '1', localservice: '1',
		ednspacket_max: '1232', filter_aaaa: '0', filter_a: '0',
	};
	const BOOLS = [ 'strictorder', 'allservers', 'rebind_localhost', 'localservice', 'localise_queries', 'nonegcache',
	                'filter_aaaa', 'filter_a', 'logqueries', 'nohosts' ];
	const VALUES = {
		min_cache_ttl: [ 60, '60' ], max_cache_ttl: [ 3600, '3600' ], dnsforwardmax: [ 300, '300' ],
		ednspacket_max: [ 1400, '1400' ], queryport: [ 5300, '5300' ],
		rebind_domain: [ [ 'a.lan', '/b.lan/c.lan/' ] ], addnhosts: [ [ '/etc/hosts.lab' ] ],
		bogusnxdomain: [ [ '192.0.2.1', '192.0.2.0/24', '2001:db8::/32' ] ], interface: [ [ 'lan', 'br-guest', 'eth*' ] ],
		notinterface: [ [ 'wan' ] ], listen_address: [ [ '192.168.1.1', '::1' ] ],
	};

	t.it('reads the stock section, and a PATCH of the read changes no option', () => {
		let c = stored(STOCK);
		let body = h.get(c, ctx).body;
		t.assert_deep_equal([ body.localise_queries, body.rebind_localhost, body.localservice, body.ednspacket_max, body.filter_a ],
		                    [ true, true, true, 1232, false ]);
		t.assert_equal(length(full_validate(dnsmasq, body, null)), 0);
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.patch(c, ctx, body).status, 200);
		for (let k, v in STOCK) t.assert_equal(c._state.uci.dhcp.main[k], v, k);
		let all = { ...STOCK, noresolv: '1', port: '54', server: [ '192.0.2.53' ], address: [ '/x.lan/192.0.2.1' ] };
		let out = dnsmasq.toUci(dnsmasq.fromUci(all));
		for (let k, v in all) t.assert_deep_equal(out[k], v, k);
	});

	t.it('stores each field under its uci option, and a null removes the option', () => {
		for (let f in BOOLS) {
			let c = stored({});
			t.assert_equal(h.get(c, ctx).body[f], false, f);
			t.assert_equal(h.patch(c, ctx, { [f]: true }).body[f], true, f);
			t.assert_equal(c._state.uci.dhcp.main[f], '1', f);
			h.patch(c, ctx, { [f]: false });
			t.assert_equal(c._state.uci.dhcp.main[f], '0', f);
			t.assert_equal(h.patch(c, ctx, { [f]: null }).status, 200, f);
			t.assert_equal(c._state.uci.dhcp.main[f], null, f);
		}
		for (let f, v in VALUES) {
			let c = stored({});
			t.assert_equal(h.get(c, ctx).body[f], null, f);
			let r = h.patch(c, ctx, { [f]: v[0] });
			t.assert_deep_equal([ r.status, r.body[f] ], [ 200, v[0] ], f);
			t.assert_deep_equal(c._state.uci.dhcp.main[f], v[1] ?? v[0], f);
			t.assert_deep_equal([ h.patch(c, ctx, { [f]: null }).body[f], c._state.uci.dhcp.main[f] ], [ null, null ], f);
		}
	});

	t.it('reads an option of a list field, which dnsmasq.init skips, as null', () => {
		for (let f, v in VALUES)
			if (type(v[0]) == 'array')
				t.assert_equal(h.get(stored({ [f]: v[0][0] }), ctx).body[f], null, f);
	});

	t.it('refuses a queryport that is the port of dnsmasq, unless both are stored', () => {
		let status = (uci, body) => h.patch(stored(uci), ctx, body).status;
		t.assert_equal(status({ port: '5353' }, { queryport: 5353 }), 422);
		t.assert_equal(status({ queryport: '5353' }, { port: 5353 }), 422);
		t.assert_equal(status({ port: '5353', queryport: '53' }, { port: null }), 422);
		t.assert_equal(status({ port: '5353' }, { queryport: 53 }), 200);
		t.assert_equal(status({ port: '0' }, { queryport: 0 }), 200);
		t.assert_equal(status({ queryport: '53' }, { nohosts: true }), 200);
	});

	t.it('refuses what stops or crashes dnsmasq, or adds to its config line', () => {
		let label = '';
		for (let i = 0; i < 64; i++) label += 'a';
		let long = 'lan';
		for (let i = 0; i < 16; i++) long = substr(label, 1) + '.' + long;
		const BAD = {
			min_cache_ttl: [ -1, 2147483648 ], max_cache_ttl: [ -1, 2147483648 ], dnsforwardmax: [ -1, 2147483648 ],
			ednspacket_max: [ -1, 65536 ], queryport: [ -1, 65536, 53 ],
			rebind_domain: [ [ label + '.com' ], [ long ], [ '/a.lan/' + label + '/' ], [ 'é.com' ], [ "a.lan\nport=0" ] ],
			addnhosts: [ [ '' ], [ '/etc/a b' ], [ '/etc/*' ], [ "/etc/a\nport=0" ] ],
			bogusnxdomain: [ [ '' ], [ 'lan' ], [ '192.0.2.0/33' ], [ '192.0.2.1,192.0.2.2' ], [ "192.0.2.1\nport=0" ] ],
			interface: [ [ '' ], [ 'lan guest' ], [ 'lan,guest' ], [ "lan'" ], [ "lan\nport=0" ] ],
			notinterface: [ [ '' ], [ 'lan guest' ], [ 'lan,guest' ], [ "lan'" ], [ "lan\nport=0" ] ],
			listen_address: [ [ '' ], [ 'lan' ], [ 'fe80::1%lo' ], [ '192.0.2.1 ::1' ], [ "::1\nport=0" ] ],
		};
		for (let f, bad in BAD)
			for (let v in bad) {
				let c = stored({});
				t.assert_equal(h.patch(c, ctx, { [f]: v }).status, 422, sprintf('%s %J', f, v));
				t.assert_equal(c._state.uci.dhcp.main[f], null, f);
			}
		t.assert_equal(h.patch(stored({}), ctx, { rebind_domain: [ substr(label, 1) + '.com' ] }).status, 200);
		// 2.93 answers with a name of 253 characters, and segfaults with one of 254.
		let name = (n) => { let three = substr(label, 1) + '.'; return three + three + three + substr(label, 0, n - 192); };
		for (let end in [ '', '.' ]) {
			t.assert_equal(h.patch(stored({}), ctx, { rebind_domain: [ name(253) + end ] }).status, 200, end);
			t.assert_equal(h.patch(stored({}), ctx, { rebind_domain: [ name(254) + end ] }).status, 422, end);
		}
	});
});

t.describe('dhcp.odhcpd contract', () => {
	t.it('declares package, type, reload', () => {
		t.assert_equal(odhcpd.package, "dhcp");
		t.assert_equal(odhcpd.type, "odhcpd");
		t.assert_equal(odhcpd.reload, null);
		t.assert_deep_equal(odhcpd.reload_if_running, ["odhcpd", "dnsmasq", "unbound"]);
	});
	// odhcpd keeps the low 3 bits of any number.
	t.it('takes a loglevel outside 0 to 7, which odhcpd masks', () => {
		t.assert_deep_equal(filter(full_validate(odhcpd, { loglevel: 10 }, null), (e) => e.field == "loglevel"), []);
	});

	// odhcpd takes 1 and true, and dnsmasq.init a number above 0 in the section named odhcpd.
	t.it('reads maindhcp true only for a 1 in the section named odhcpd, which both daemons take', () => {
		let read = (v, name) => odhcpd.fromUci({ '.name': name ?? 'odhcpd', '.type': 'odhcpd', maindhcp: v }).maindhcp;
		t.assert_true(read('1'));
		for (let v in [ null, '0', 'true', 'yes', 'on', 'enabled', '2', '01', ' 1', [ '1' ] ])
			t.assert_false(read(v), sprintf("%J", v));
		t.assert_false(read('1', 'cfg01'));
	});

	// odhcpd keeps main_dhcpv4 across a reload when the option is absent or holds a value that its
	// converter drops, so a write that names the field stores 1 or 0, also when the read gives it.
	t.it('a PATCH that names maindhcp stores 1 or 0 over any other value, and one that does not keeps it', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let stored = (v) => ubus.stub({ uci: { dhcp: { odhcpd: { '.type': 'odhcpd', '.anonymous': false, leasefile: '/tmp/x',
		                                                         ...((v != null) ? { maindhcp: v } : {}) } } } });
		for (let c in [ [ 'true', false, '0' ], [ 'yes', false, '0' ], [ null, false, '0' ], [ '2', true, '1' ], [ '0', false, '0' ] ]) {
			let conn = stored(c[0]);
			t.assert_equal(h.patch(conn, ctx, { maindhcp: c[1] }).status, 200, sprintf("%J", c));
			t.assert_equal(conn._state.uci.dhcp.odhcpd.maindhcp, c[2], sprintf("%J", c));
		}
		let conn = stored('true');
		t.assert_equal(h.patch(conn, ctx, { leasefile: '/tmp/y' }).status, 200);
		t.assert_equal(conn._state.uci.dhcp.odhcpd.maindhcp, 'true');
		t.assert_equal(h.patch(conn, ctx, { maindhcp: null }).status, 200);
		t.assert_false(exists(conn._state.uci.dhcp.odhcpd, 'maindhcp'));
	});

	// odhcpd applies each odhcpd section in order, while unbound of OpenWrt 25.12 reads the first one,
	// which uapi models (#520).
	t.it('reads and writes the first section, and the sweep lists each field that a later section sets', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let later = { '.type': 'odhcpd', '.anonymous': true, hostsdir: '/tmp/hosts' };
		for (let k in keys(odhcpd.schema_properties)) later[k] = '1';
		let conn = ubus.stub({ uci: { dhcp: {
			odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0', loglevel: '4' },
			cfg02a1b2: later,
		} } });
		t.assert_deep_equal(map(h.sweep(conn), (e) => [ e.id, sort(map(e.errors, (x) => x.field)) ]),
		                    [ [ 'odhcpd', sort(keys(odhcpd.schema_properties)) ] ]);
		let notes = map(h.sweep(conn)[0].errors, (x) => [ x.field, index(x.message, 'cfg02a1b2') >= 0,
		                                                 index(x.message, 'odhcpd of OpenWrt 25.12 uses') >= 0 &&
		                                                 index(x.message, 'odhcpd of OpenWrt main ignores') >= 0 ]);
		t.assert_deep_equal(notes, [ [ 'maindhcp', true, false ], [ 'leasedir', true, false ],
		                             [ 'leasefile', true, true ], [ 'leasetrigger', true, true ],
		                             [ 'loglevel', true, false ] ]);
		conn._state.uci.dhcp.cfg02a1b2 = { '.type': 'odhcpd', '.anonymous': true, maindhcp: 'yes',
		                                   loglevel: '7 ', leasefile: [ '/tmp/a', '/tmp/b' ] };
		t.assert_deep_equal(h.sweep(conn), []);
		conn._state.uci.dhcp.cfg02a1b2 = { '.type': 'odhcpd', '.anonymous': true, maindhcp: 'false', loglevel: '' };
		t.assert_deep_equal(map(h.sweep(conn)[0].errors, (x) => x.field), [ 'maindhcp', 'loglevel' ]);
		conn._state.uci.dhcp.cfg02a1b2 = later;
		t.assert_equal(h.get(conn, ctx).body.loglevel, 4);
		t.assert_equal(h.patch(conn, ctx, { loglevel: 5 }).status, 200);
		t.assert_deep_equal([ conn._state.uci.dhcp.odhcpd.loglevel, conn._state.uci.dhcp.cfg02a1b2.loglevel ], [ '5', '1' ]);
		delete conn._state.uci.dhcp.cfg02a1b2;
		t.assert_deep_equal(h.sweep(conn), []);
	});

	t.it('reads, writes and removes leasedir, which odhcpd of OpenWrt main takes in place of leasefile', () => {
		let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
		let h = handler.make_singleton(odhcpd, { tx });
		let ctx = { request_id: "01hx0000000000000000000000" };
		let conn = ubus.stub({ uci: { dhcp: { odhcpd: { '.type': 'odhcpd', '.anonymous': false, maindhcp: '0',
		                                                 leasedir: '/tmp/odhcpd/leases' } } } });
		t.assert_equal(h.get(conn, ctx).body.leasedir, '/tmp/odhcpd/leases');
		t.assert_equal(h.patch(conn, ctx, { leasedir: '/tmp/leases' }).status, 200);
		t.assert_equal(conn._state.uci.dhcp.odhcpd.leasedir, '/tmp/leases');
		t.assert_equal(h.patch(conn, ctx, { leasedir: null }).status, 200);
		t.assert_false(exists(conn._state.uci.dhcp.odhcpd, 'leasedir'));
		t.assert_equal(h.get(conn, ctx).body.leasedir, null);
	});
});

// LuCI writes `list domain`, which the read answered as an array where the schema declares a
// string, so a PUT of the read answered 422.
t.describe('dhcp.servers domain', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };

	t.it('reads a list as its words joined with spaces, and a PUT of the read keeps them', () => {
		let c = ubus.stub({ uci: {
			dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', domain: [ 'lan', 'home.arpa' ] } },
			network: { lan: { '.type': 'interface' } },
		} });
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_equal(body.domain, 'lan home.arpa');
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_equal(c._state.uci.dhcp.lan.domain, 'lan home.arpa');
	});
});

// dnsmasq.init splits an option into words and passes each entry of a list whole. A read of the
// option as one entry made a PUT store it as one list entry, and dnsmasq refuses that line.
t.describe('dhcp.servers dhcp_option', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (v) => ubus.stub({ uci: {
		dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', dhcp_option: v } },
		network: { lan: { '.type': 'interface' } },
	} });

	t.it('reads an option as its words, and a PUT of the read stores them as a list', () => {
		let c = stored('3,1.2.3.4 6,8.8.8.8');
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_deep_equal(body.dhcp_option, [ '3,1.2.3.4', '6,8.8.8.8' ]);
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, [ '3,1.2.3.4', '6,8.8.8.8' ]);
	});

	t.it('reads each entry of a list whole', () => {
		t.assert_deep_equal(h.get_one(stored([ '67,"a b"', '3,1.2.3.4' ]), ctx, 'lan').body.dhcp_option,
		                    [ '67,"a b"', '3,1.2.3.4' ]);
	});

	// dnsmasq read `dhcp-option=lan,3,10.99.0.1 6,10.99.0.1` as option 3, refused the address
	// `10.99.0.1 6`, and did not start, while the write answered 200.
	t.it('refuses an entry that holds a second option, and takes a text option with spaces', () => {
		let c = stored([ '3,10.99.0.1' ]);
		let r = h.patch(c, ctx, 'lan', { dhcp_option: [ '3,10.99.0.1', '3,10.99.0.1 6,10.99.0.1' ] });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'dhcp_option[1]');
		t.assert_equal(r.body.errors[0].code, 'invalid_format');
		t.assert_true(index(r.body.errors[0].message, 'reads each entry as one option') >= 0);
		t.assert_true(index(r.body.errors[0].message, 'its own entry') >= 0);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, [ '3,10.99.0.1' ]);
		let opts = [ '3,10.99.0.1', '6,10.99.0.1', '15,my domain', '15,my 6,domain', '15,"a 6,b"' ];
		t.assert_equal(h.patch(c, ctx, 'lan', { dhcp_option: opts }).status, 200);
		t.assert_deep_equal(c._state.uci.dhcp.lan.dhcp_option, opts);
	});

	// LuCI stores any entry, so a section can hold one that the rule refuses. v4 (#308):
	// LuCI's model, such a stored entry blocks every write of the section until one replaces
	// it, not only a write that changes the option.
	t.it('refuses a write that leaves such a stored entry as it is, and the sweep lists the entry', () => {
		let c = stored([ '3,10.99.0.1 6,10.99.0.1' ]);
		let r = h.patch(c, ctx, 'lan', { leasetime: '1h' });
		t.assert_equal(r.status, 422, r.body);
		t.assert_deep_equal(map(r.body.errors, (e) => [ e.field, e.code ]), [ [ 'dhcp_option[0]', 'invalid_format' ] ]);
		t.assert_equal(h.patch(c, ctx, 'lan', { dhcp_option: [ '3,10.99.0.1 6,10.99.0.1', '3,1.2.3.4' ] }).status, 422);
		t.assert_deep_equal(map(h.sweep(c), (s) => [ s.id, map(s.errors, (e) => [ e.field, e.live ]) ]),
		                    [ [ 'lan', [ [ 'dhcp_option[0]', true ] ] ] ]);
	});

	// dnsmasq.init writes no option of an ignored section, so the entry does not stop dnsmasq
	// until a write clears `ignore`, and the sweep still lists it as not live.
	t.it('refuses a write that clears ignore on a section that holds such an entry', () => {
		let c = stored([ '3,10.99.0.1 6,10.99.0.1' ]);
		c._state.uci.dhcp.lan.ignore = '1';
		// v4 (#308): the stored entry blocks the write even while ignore keeps it dormant.
		let w = h.patch(c, ctx, 'lan', { leasetime: '1h' });
		t.assert_equal(w.status, 422, w.body);
		t.assert_deep_equal(map(w.body.errors, (e) => [ e.field, e.code ]), [ [ 'dhcp_option[0]', 'invalid_format' ] ]);
		t.assert_deep_equal(map(h.sweep(c)[0].errors, (e) => e.live), [ false ]);
		let r = h.patch(c, ctx, 'lan', { ignore: false });
		t.assert_equal(r.status, 422);
		t.assert_equal(r.body.errors[0].field, 'dhcp_option[0]');
		t.assert_equal(c._state.uci.dhcp.lan.ignore, '1');
	});
});

// odhcpd.defaults writes these options into the stock lan section, and a PUT removed every option
// that the resource did not model, so the router advertisements lost the managed flag.
t.describe('dhcp.servers dhcpv4, ra_flags and ra_slaac', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: {
		dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', ...opts } },
		network: { lan: { '.type': 'interface' } },
	} });
	let three = (o) => [ o.dhcpv4, o.ra_flags, o.ra_slaac ];

	t.it('a PUT of the read of the stock lan keeps them', () => {
		let c = stored({ dhcpv4: 'server', ra_slaac: '1', ra_flags: [ 'managed-config', 'other-config' ] });
		let body = h.get_one(c, ctx, 'lan').body;
		t.assert_deep_equal(three(body), [ 'server', [ 'managed-config', 'other-config' ], true ]);
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_deep_equal(three(c._state.uci.dhcp.lan), [ 'server', [ 'managed-config', 'other-config' ], '1' ]);
	});

	t.it('a PUT of the read keeps a dhcpv4 mode that LuCI does not offer', () => {
		let c = stored({ dhcpv4: 'relay' });
		let body = h.get_one(c, ctx, 'lan').body;
		for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
		t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
		t.assert_equal(c._state.uci.dhcp.lan.dhcpv4, 'relay');
	});

	t.it('reads what odhcpd takes when they are absent', () => {
		t.assert_deep_equal(three(h.get_one(stored({}), ctx, 'lan').body), [ null, null, true ]);
	});

	// uci's blob converter drops a bool other than 1, true, 0 and false, and odhcpd keeps its default.
	t.it('reads ra_slaac as odhcpd does', () => {
		for (let v in [ [ '0', false ], [ 'false', false ], [ 'no', true ], [ 'off', true ], [ '1', true ] ])
			t.assert_equal(h.get_one(stored({ ra_slaac: v[0] }), ctx, 'lan').body.ra_slaac, v[1]);
	});

	t.it('reads an ra_flags option as its words', () => {
		t.assert_deep_equal(h.get_one(stored({ ra_flags: 'managed-config other-config' }), ctx, 'lan').body.ra_flags,
		                    [ 'managed-config', 'other-config' ]);
	});

	// uci's blob converter gives odhcpd the words of an option split at spaces and tabs, or each
	// list entry whole, and odhcpd stops at the first word that is no flag. Read as null or as the
	// raw words, a PUT of the read removed the option or stored flags that odhcpd did not set.
	t.it('reads the ra_flags that odhcpd sets, and a PUT of the read stores them', () => {
		for (let v in [ [ '  ', [ 'none' ] ], [ '\t', [ 'none' ] ], [ [ '  ' ], [ 'none' ] ], [ 'managed-config\n', [ 'none' ] ],
		                [ 'managed-config other-config\n', [ 'managed-config' ] ], [ [ 'none', 'other-config' ], [ 'other-config' ] ] ]) {
			let c = stored({ ra_flags: v[0] });
			let body = h.get_one(c, ctx, 'lan').body;
			t.assert_deep_equal(body.ra_flags, v[1], sprintf("%J", v[0]));
			t.assert_equal(h.patch(c, ctx, 'lan', { leasetime: '24h' }).status, 200);
			t.assert_deep_equal(c._state.uci.dhcp.lan.ra_flags, v[0]);
			for (let k in [ 'id', 'managed', 'runtime' ]) delete body[k];
			t.assert_equal(h.replace(c, ctx, 'lan', body).status, 200);
			t.assert_deep_equal(c._state.uci.dhcp.lan.ra_flags, v[1]);
		}
	});

	t.it('stores none, and removes ra_flags for []', () => {
		let c = stored({ ra_flags: [ 'managed-config' ] });
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_flags: [ 'none' ], ra_slaac: false }).status, 200);
		t.assert_deep_equal([ c._state.uci.dhcp.lan.ra_flags, c._state.uci.dhcp.lan.ra_slaac ], [ [ 'none' ], '0' ]);
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_flags: [] }).status, 200);
		t.assert_false(exists(c._state.uci.dhcp.lan, 'ra_flags'));
	});

	t.it('refuses a flag or a dhcpv4 mode that odhcpd does not take', () => {
		let r = h.patch(stored({}), ctx, 'lan', { dhcpv4: 'on', ra_flags: [ 'other-config', 'M' ] });
		t.assert_equal(r.status, 422);
		t.assert_deep_equal(sort(map(r.body.errors, (e) => e.field + ' ' + e.code)),
		                    [ 'dhcpv4 not_in_enum', 'ra_flags[1] not_in_enum' ]);
	});
});

t.describe('dhcp.servers settings of the router advertisements and DHCPv6 of odhcpd', () => {
	let tx = { acquire: () => ({}), release: () => null, reload: () => null, check_services: () => null };
	let h = handler.make(servers, { tx });
	let ctx = { request_id: "01hx0000000000000000000000" };
	let stored = (opts) => ubus.stub({ uci: {
		dhcp: { lan: { '.type': 'dhcp', '.anonymous': false, interface: 'lan', ...opts } },
		network: { lan: { '.type': 'interface' } },
	} });
	// Each option: what uci holds, and what the wire gives.
	const FIELDS = {
		ra_preference: [ 'high', 'high' ], ra_lifetime: [ '1800', 1800 ], ra_maxinterval: [ '300', 300 ],
		ra_mininterval: [ '100', 100 ], ra_mtu: [ '1400', 1400 ], ra_hoplimit: [ '64', 64 ],
		ra_reachabletime: [ '30000', 30000 ], ra_retranstime: [ '1000', 1000 ], ra_pref64: [ '64:ff9b::/96', '64:ff9b::/96' ],
		max_preferred_lifetime: [ '3h', '3h' ], max_valid_lifetime: [ 'infinite', 'infinite' ],
		dhcpv6_pd: [ '0', false ], dhcpv6_pd_min_len: [ '60', 60 ], master: [ '1', true ],
		ndproxy_routing: [ '0', false ], ndproxy_slave: [ '1', true ], dns_service: [ '0', false ],
		dnr: [ [ '100 dns.example.com 2001:db8::53,192.0.2.53 alpn=doq port=853', '1 dns.example.net' ],
		       [ '100 dns.example.com 2001:db8::53,192.0.2.53 alpn=doq port=853', '1 dns.example.net' ] ],
		ntp: [ [ '2001:db8::123', '192.0.2.123', 'ntp.example.com' ], [ '2001:db8::123', '192.0.2.123', 'ntp.example.com' ] ],
		ipv6_only_preferred: [ '1800', 1800 ],
	};
	const ABSENT = { dhcpv6_pd: true, master: false, ndproxy_routing: true, ndproxy_slave: false, dns_service: true };
	let side = (i) => { let o = {}; for (let k, v in FIELDS) o[k] = v[i]; return o; };
	let of_fields = (o) => { let r = {}; for (let k in FIELDS) r[k] = o[k]; return r; };

	t.it('reads what uci holds, and what odhcpd does without the options', () => {
		t.assert_deep_equal(of_fields(h.get_one(stored(side(0)), ctx, 'lan').body), side(1));
		let absent = {};
		for (let k in FIELDS) absent[k] = ABSENT[k];
		t.assert_deep_equal(of_fields(h.get_one(stored({}), ctx, 'lan').body), absent);
	});

	t.it('stores each field, and a PATCH of null or a PUT without the field removes the option', () => {
		for (let k, v in FIELDS) {
			let c = stored({});
			t.assert_equal(h.patch(c, ctx, 'lan', { [k]: v[1] }).status, 200, k);
			t.assert_deep_equal(c._state.uci.dhcp.lan[k], v[0], k);
			t.assert_equal(h.patch(c, ctx, 'lan', { [k]: null }).status, 200, k);
			t.assert_false(exists(c._state.uci.dhcp.lan, k), k);
			c = stored({ [k]: v[0] });
			t.assert_equal(h.replace(c, ctx, 'lan', { interface: 'lan' }).status, 200, k);
			t.assert_false(exists(c._state.uci.dhcp.lan, k), k);
		}
	});

	t.it('takes the bounds, and refuses a value past them', () => {
		let status = (k, v) => {
			let r = h.patch(stored({}), ctx, 'lan', { [k]: v });
			return (r.status == 422) ? r.body.errors[0].field + ' ' + r.body.errors[0].code : r.status;
		};
		for (let r in [ [ 'ra_lifetime', 0, 65535 ], [ 'ra_mtu', 1280, 65535 ], [ 'ra_hoplimit', 0, 255 ],
		                [ 'ra_reachabletime', 0, 3600000 ], [ 'ra_retranstime', 0, 60000 ], [ 'dhcpv6_pd_min_len', 0, 64 ],
		                [ 'ra_mininterval', 0, 2147483647 ],
		                [ 'ipv6_only_preferred', 0, 2147483647 ] ]) {
			for (let v in [ r[1], r[2] ]) t.assert_equal(status(r[0], v), 200, sprintf("%s %d", r[0], v));
			for (let v in [ r[1] - 1, r[2] + 1 ])
				t.assert_equal(status(r[0], v), r[0] + ' out_of_range', sprintf("%s %d", r[0], v));
		}
		for (let v in [ 'low', 'medium', 'high' ]) t.assert_equal(status('ra_preference', v), 200, v);
		t.assert_equal(status('ra_preference', 'highest'), 'ra_preference not_in_enum');
		for (let k in [ 'max_preferred_lifetime', 'max_valid_lifetime' ]) {
			for (let v in [ '300', '300s', '5m', '3h', '7d', '1w', 'infinite' ]) t.assert_equal(status(k, v), 200, v);
			for (let v in [ '3H', '1y', '1.5h', 'forever', '-1', 'm', '1h30m' ])
				t.assert_equal(status(k, v), k + ' invalid_format', v);
		}
		for (let v in [ '64:ff9b::/96', '2001:db8::/64', '2001:db8::/56', '2001:db8::/48', '2001:db8::/40', '2001:db8::/32' ])
			t.assert_equal(status('ra_pref64', v), 200, v);
		for (let v in [ '64:ff9b::/97', '64:ff9b::/0', '64:ff9b::', ':::/96', '10.0.0.0/32', 'x/96' ])
			t.assert_equal(status('ra_pref64', v), 'ra_pref64 invalid_format', v);
	});

	t.it('needs a ra_mininterval with a ra_maxinterval below the 200 that odhcpd keeps for an unset one', () => {
		let status = (uci, body) => { let r = h.patch(stored(uci), ctx, 'lan', body); return r.body?.errors?.[0]?.field ?? r.status; };
		t.assert_equal(status({}, { ra_maxinterval: 199 }), 'ra_mininterval');
		t.assert_equal(status({ ra_maxinterval: '60', ra_mininterval: '20' }, { ra_mininterval: null }), 'ra_mininterval');
		t.assert_equal(status({ ra_maxinterval: '60' }, { ra_maxinterval: 50 }), 'ra_mininterval');
		t.assert_equal(status({}, { ra_maxinterval: -1, ra_mininterval: 20 }), 'ra_maxinterval');
		t.assert_equal(status({}, { ra_maxinterval: 2147483648 }), 'ra_maxinterval');
		t.assert_equal(status({}, { ra_maxinterval: 200 }), 200);
		t.assert_equal(status({}, { ra_maxinterval: 0, ra_mininterval: 20 }), 200);
		t.assert_equal(status({ ra_mininterval: '20' }, { ra_maxinterval: 60 }), 200);
		t.assert_equal(status({ ra_maxinterval: '60' }, { leasetime: '1h' }), 200);
		t.assert_equal(status({ ra_maxinterval: '100', ra_mininterval: '0x20' }, { leasetime: '1h' }), 200);
	});

	t.it('needs a valid lifetime that is not below the shortest interval, to which odhcpd lowers the longest one', () => {
		let status = (uci, body) => { let r = h.patch(stored(uci), ctx, 'lan', body); return r.body?.errors?.[0]?.field ?? r.status; };
		for (let v in [ '1m', '199', '0' ]) t.assert_equal(status({}, { max_valid_lifetime: v }), 'ra_mininterval', v);
		for (let v in [ '200', '4m', '1h', 'infinite' ]) t.assert_equal(status({}, { max_valid_lifetime: v }), 200, v);
		t.assert_equal(status({}, { max_valid_lifetime: '1m', ra_mininterval: 61 }), 'max_valid_lifetime');
		// odhcpd raises a lifetime to 60 seconds, and lowers the interval to 3/4 of ra_maxinterval.
		t.assert_equal(status({}, { max_valid_lifetime: '1s', ra_mininterval: 60 }), 200);
		t.assert_equal(status({}, { max_valid_lifetime: '1m', ra_mininterval: 500, ra_maxinterval: 80 }), 200);
		t.assert_equal(status({ max_valid_lifetime: '1m', ra_mininterval: '30' }, { ra_mininterval: null }), 'ra_mininterval');
		t.assert_equal(status({ max_valid_lifetime: '1m' }, { leasetime: '1h' }), 200);
		t.assert_equal(status({ max_valid_lifetime: '1m', ra: 'disabled' }, { ra: 'server' }), 'ra_mininterval');
		// Unset, and for a number past uint32, odhcpd takes 5400 seconds.
		let long = { ra_maxinterval: 20000, ra_mininterval: 5401 };
		t.assert_equal(status({}, long), 'ra_mininterval');
		t.assert_equal(status({}, { ...long, ra_mininterval: 5400 }), 200);
		t.assert_equal(status({}, { ...long, max_valid_lifetime: '99999999w' }), 'max_valid_lifetime');
		for (let v in [ 'infinite', '2h' ]) t.assert_equal(status({}, { ...long, max_valid_lifetime: v }), 200, v);
	});

	t.it('refuses an ntp entry for which odhcpd drops the interface, in each spelling', () => {
		let status = (v) => { let r = h.patch(stored({}), ctx, 'lan', { ntp: [ 'ntp.example.com', v ] }); return r.body?.errors?.[0]?.field ?? r.status; };
		for (let v in [ '0.0.0.0', '::', '0::0', '0:0:0:0:0:0:0:0', '::0.0.0.0', '', 'a b' ]) t.assert_equal(status(v), 'ntp[1]', v);
		for (let v in [ '::1', '10.0.0.0', '0.pool.ntp.org', 'ff05::101' ]) t.assert_equal(status(v), 200, v);
	});

	t.it('refuses a dnr entry without a priority or a name, or with a parameter without a name', () => {
		let status = (v) => { let r = h.patch(stored({}), ctx, 'lan', { dnr: [ v ] }); return r.body?.errors?.[0]?.field ?? r.status; };
		for (let v in [ '', '100', 'dns.example.com 2001:db8::53', '0 dns.example.com', '65536 dns.example.com', '99999 dns.example.com', '100 dns.example.com 2001:db8::53 =',
		                '100 dns.example.com 2001:db8::53 port=853 =853', "100 dns.example.com 192.0.2.1 \x0b=",
		                "100 dns.example.com 192.0.2.1 a\x0c=", "100 dns.example.com 192.0.2.1 a\r=" ])
			t.assert_equal(status(v), 'dnr[0]', v);
		for (let v in [ '1 dns.example.com', '065535 dns.example.com', '9999 dns.example.com', '100 dns.example.com 192.0.2.53', '100  dns.example.com. 2001:db8::53 _lifetime=0 no-default-alpn' ])
			t.assert_equal(status(v), 200, v);
	});

	t.it('reads an option as its words where odhcpd takes a list', () => {
		let b = h.get_one(stored({ ntp: '192.0.2.1  ntp.example.com', dnr: '100 dns.example.com' }), ctx, 'lan').body;
		t.assert_deep_equal([ b.ntp, b.dnr ], [ [ '192.0.2.1', 'ntp.example.com' ], [ '100', 'dns.example.com' ] ]);
	});

	t.it('refuses a stored ra_pref64 that odhcpd ignores only where a request changes it', () => {
		let c = stored({ ra_pref64: ':::/96' });
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_pref64: ':::/96', leasetime: '1h' }).status, 200);
		t.assert_equal(h.patch(c, ctx, 'lan', { ra_pref64: '::::/96' }).status, 422);
		t.assert_equal(h.create(c, ctx, { interface: 'lan', ra_pref64: ':::/96' }).status, 422);
	});
});
